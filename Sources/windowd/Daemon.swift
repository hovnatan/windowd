import WindowdCore

@MainActor
final class Daemon {
  private let tracker: FocusTracker
  private let verbose: Bool
  private lazy var server = Server { [unowned self] request in self.handle(request) }
  private var trusted = false
  private var trustTimer: Timer?
  private var syncPending = false
  private var tracked = Set<UInt32>()
  private var hasListed = false

  init(dwellSeconds: Double, verbose: Bool) {
    tracker = FocusTracker(dwellSeconds: dwellSeconds)
    self.verbose = verbose
  }

  func start() {
    log("windowd started, pid \(getpid()), \(ProcessInfo.processInfo.operatingSystemVersionString)")
    server.start()
    if AXIsProcessTrusted() {
      begin()
      return
    }
    log.error("no Accessibility permission: asked for; every request fails until it is given")
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    AXIsProcessTrustedWithOptions(prompt)
    trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [unowned self] _ in
      MainActor.assumeIsolated {
        if AXIsProcessTrusted() {
          self.trustTimer?.invalidate()
          self.trustTimer = nil
          self.begin()
        }
      }
    }
  }

  private func begin() {
    trusted = true
    log("Accessibility permission held")
    App.changed = { [unowned self] in MainActor.assumeIsolated { self.syncSoon() } }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [unowned self] _ in MainActor.assumeIsolated { self.syncSoon() } }
    AltTabHost.start(verbose: verbose)
    log("AltTab's window tracking started")
  }

  /// AltTab calls out in the middle of changing its model, and many times
  /// for one event: read the model once, after it is done.
  private func syncSoon() {
    guard !syncPending else { return }
    syncPending = true
    DispatchQueue.main.async { [self] in
      syncPending = false
      sync()
    }
  }

  private func sync() {
    let now = Set(Windows.list.compactMap { $0.isWindowlessApp ? nil : $0.cgWindowId })
    if now != tracked {
      func ids(_ set: Set<UInt32>) -> String {
        set.sorted().map { "\($0)" }.joined(separator: " ")
      }
      log(
        "windows tracked: \(now.count), new: [\(ids(now.subtracting(tracked)))], "
          + "gone: [\(ids(tracked.subtracting(now)))]")
      tracked = now
    }
    syncFocus()
  }

  private func syncFocus() {
    guard !tracker.inGrace else { return }
    let filters = WindowFilters.snapshot()
    // A tab behind another is not shown, and can have the focus for a
    // moment as the tabs change places: its window is the one listed.
    func isListed(_ window: Window) -> Bool {
      ([window.cgWindowId!] + (window.tabbedSiblingWids ?? [])).contains { id in
        Windows.byWindowId[id].map { Windows.shouldShowTheUser($0, filters) } ?? false
      }
    }
    guard let pid = Applications.frontmostPid,
      let app = Applications.list.first(where: { $0.pid == pid }),
      let window = app.focusedWindow, !window.isWindowlessApp, let id = window.cgWindowId,
      isListed(window)
    else {
      tracker.paused(why: "no listed window has the focus")
      return
    }
    tracker.focused(id, why: "focus")
  }

  private func handle(_ request: Wire.Request) -> Data {
    if case .status = request {
      return Wire.ok(
        status: Wire.Status(
          pid: getpid(), trusted: trusted, log: log.path, apps: Applications.list.count,
          windows: trusted ? shown().count : 0, searching: searching,
          frontPid: Applications.frontmostPid, dwellSeconds: tracker.dwellSeconds,
          currentId: tracker.currentId, committed: tracker.committed))
    }
    guard trusted else {
      return Wire.failure(
        "windowd has no Accessibility permission: switch it on in "
          + "System Settings > Privacy & Security > Accessibility")
    }
    switch request {
    case .status:
      preconditionFailure("answered above")
    case .rescan:
      guard !ScreenLockEvents.isScreenLocked else {
        return Wire.failure(
          "the screen is locked, and apps show no windows then: AltTab's tracking looks "
            + "them over again at unlock")
      }
      log("looking every app's windows over again: asked to")
      Applications.manuallyRefreshAllWindows()
      return Wire.ok()
    case .list:
      return list()
    case .surfaces:
      return Wire.ok(surfaces: surfaceReports())
    case .focus(let id):
      return focus(id)
    }
  }

  private var searching: Bool {
    trusted && WindowSurfaceInventory.isDiscoveryPending
  }

  private func shown() -> [Window] {
    // False while Mission Control is up, when AltTab shows no switcher and
    // leaves its flags as they were: the list is then as it last stood.
    _ = Windows.updatesBeforeShowing()
    return Windows.list.filter {
      $0.shouldShowTheUser && !$0.isWindowlessApp && $0.cgWindowId != nil
    }
  }

  /// AltTab falls back to the app's name where accessibility gave no title
  /// and the WindowServer's is not to be had (no Screen Recording
  /// permission). What a read of the title gives right then tells a title
  /// AltTab had not yet read again from one the app does not have.
  private func logWindowsListedUntitled(_ shown: [Window]) {
    for window in shown
    where window.axTitleIsEmpty || window.title == window.application.localizedName {
      let id = window.cgWindowId!
      let pid = window.application.pid
      let held = "window \(id) listed untitled (accessibility's title empty: \(window.axTitleIsEmpty))"
      guard let axElement = window.axUiElement else {
        log("\(held); no element to ask")
        continue
      }
      nonisolated(unsafe) let element = axElement
      let appName = window.application.localizedName
      DispatchQueue.global(qos: .utility).async {
        do {
          let title = try element.attributes([kAXTitleAttribute], pid: pid).title
          if title == appName { return }
          log("\(held); asked now, accessibility gives \(title?.count ?? 0) characters")
        } catch {
          log("\(held); asked now, accessibility gives no answer: \(error)")
        }
      }
    }
  }

  private func rowsWithTabsBehind(_ shown: [Window]) -> [[UInt32]] {
    var taken = Set(shown.map { $0.cgWindowId! })
    return shown.map { window in
      [window.cgWindowId!] + (window.tabbedSiblingWids ?? []).filter { taken.insert($0).inserted }
    }
  }

  private func list() -> Data {
    let started = Date()
    if !hasListed {
      hasListed = true
      Windows.endStartupOrderSeeding()
    }
    let shown = shown()
    syncFocus()
    logWindowsListedUntitled(shown)
    let rows = rowsWithTabsBehind(shown)
    let current = rows.first { row in row.contains { $0 == tracker.currentId } }?[0]
    let windows = tracker.order(rows: rows).map { id -> Wire.Window in
      let window = Windows.byWindowId[id]!
      return Wire.Window(
        id: id, title: window.title,
        appBundleId: window.application.bundleIdentifier ?? "",
        appName: window.application.localizedName ?? "", isMinimized: window.isMinimized,
        isFullscreen: window.isFullscreen, isCurrent: id == current)
    }
    if !ScreenLockEvents.isScreenLocked {
      DispatchQueue.main.async { Applications.manuallyRefreshAllWindows() }
    }
    log(
      String(
        format: "list: %d windows in %.1f ms", windows.count,
        Date().timeIntervalSince(started) * 1000))
    return Wire.ok(windows: windows, searching: searching)
  }

  private func focus(_ id: UInt32) -> Data {
    guard let window = Windows.byWindowId[id], !window.isWindowlessApp else {
      return Wire.failure(
        "no window \(id): it closed, or AltTab's tracking does not have it (windowd surfaces)")
    }
    window.focus()
    tracker.broughtForward(id)
    DispatchQueue.main.asyncAfter(deadline: .now() + FocusTracker.focusGrace + 0.05) { [self] in
      syncSoon()
    }
    log(
      "brought forward \(id) of \(window.application.bundleIdentifier ?? "?") "
        + "pid \(window.application.pid)")
    return Wire.ok()
  }

  private func surfaceReports() -> [Wire.SurfaceReport] {
    _ = shown()
    var names = [pid_t: String]()
    for app in Applications.list where app.runningApplication.activationPolicy == .regular {
      names[app.pid] = app.localizedName ?? "pid \(app.pid)"
    }
    return WindowSurfaceInventory.byWindowId.values
      .sorted { ($0.pid, $0.wid) < ($1.pid, $1.wid) }
      .compactMap { raw -> Wire.SurfaceReport? in
        guard let name = names[raw.pid] else { return nil }
        let window = Windows.byWindowId[raw.wid]
        let couldBe =
          raw.parentWid == 0 && raw.level == 0 && raw.bounds.width >= 100 && raw.bounds.height >= 50
        guard window != nil || couldBe else { return nil }
        let verdict: String
        if let window {
          verdict =
            window.shouldShowTheUser
            ? "listed"
            : window.isPhantom
              ? "tracked: phantom" : window.isTabbed ? "tracked: tab behind" : "tracked: filtered"
        } else {
          verdict = "not tracked"
        }
        return Wire.SurfaceReport(
          id: raw.wid, appName: name, level: raw.level, width: Int(raw.bounds.width),
          height: Int(raw.bounds.height), title: window?.title, verdict: verdict)
      }
  }
}
