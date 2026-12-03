import AppKit
import ApplicationServices
import WindowdCore

/// The wiring. What tells it of a change, and what it does then:
///
///   an app launched         its windows searched for on every Space, now and
///                           5 s on (an app restores its windows late), and
///                           watched from here on
///   a search cut short      the app searched once more, 5 s on: it stopped
///                           answering, as one still starting does
///   an app activated        the windows it lists added; the focus read
///   a window created        added, once accessibility calls it a window
///   focus moved in the      the focus read: the window's dwell starts
///     app in front            (FocusTracker.swift)
///   the Space changed       every app's listed windows added; the focus read
///   the screen unlocked     if anything was searched for while it was locked,
///                           every app searched again: locked, an app shows
///                           accessibility no window at all
///   an app quit             its windows dropped
///
/// A window that closed is noticed at the next list, when its title is asked
/// for. All state is the main thread's; whatever waits on an app runs on
/// `ax` and comes back.
final class Daemon {
  private(set) static var shared: Daemon!

  private static let notifications = [
    kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
    kAXMainWindowChangedNotification,
  ]

  private let index = WindowIndex()
  private let tracker = FocusTracker()
  private lazy var server = Server { [unowned self] request in self.handle(request) }
  private let ax = DispatchQueue(label: "windowd.ax", attributes: .concurrent)
  private var observers: [pid_t: AXObserver] = [:]
  private var frontPid: pid_t?
  /// Only the last focus read asked for is applied.
  private var focusReads = 0
  private var scansRunning = 0
  /// Apps with a search due, by pid: whether that one, cut short, is
  /// followed by one more.
  private var searchesDue: [pid_t: Bool] = [:]
  private static let searchAgainAfter = 5.0
  /// Searches not yet done: those running, and those due for an app that is
  /// listed (every launch asks for one, a helper's too).
  private var searching: Int {
    scansRunning + searchesDue.keys.filter { index.apps[$0] != nil }.count
  }
  private var trusted = false
  private var trustTimer: Timer?
  private var locked = Daemon.screenIsLocked()
  /// A search or a new window came while the screen was locked, and found
  /// nothing for it: to be made up for at unlock.
  private var missedWhileLocked = false

  private static func screenIsLocked() -> Bool {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    return session?["CGSSessionScreenIsLocked"] != nil
  }

  func start() {
    Daemon.shared = self
    log("windowd started, pid \(getpid()), \(ProcessInfo.processInfo.operatingSystemVersionString)")
    server.start()
    if AXIsProcessTrusted() {
      begin()
      return
    }
    log("ERROR no Accessibility permission: asked for; every request fails until it is given")
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    AXIsProcessTrustedWithOptions(prompt)
    trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [unowned self] timer in
      if AXIsProcessTrusted() {
        timer.invalidate()
        self.trustTimer = nil
        self.begin()
      }
    }
  }

  private func begin() {
    PrivateApi.requireAll()
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Ax.messagingTimeout)
    trusted = true
    log("Accessibility permission held")

    let workspace = NSWorkspace.shared.notificationCenter
    func onApp(_ name: Notification.Name, _ body: @escaping (NSRunningApplication) -> Void) {
      workspace.addObserver(forName: name, object: nil, queue: .main) { note in
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
          body(app)
        }
      }
    }
    onApp(NSWorkspace.didLaunchApplicationNotification) { [unowned self] app in
      self.track(app, why: "launched")
      self.discoverLater(app.processIdentifier, why: "5 s after launch", againIfCutShort: true)
    }
    onApp(NSWorkspace.didTerminateApplicationNotification) { [unowned self] app in
      self.untrack(app.processIdentifier)
    }
    onApp(NSWorkspace.didActivateApplicationNotification) { [unowned self] app in
      self.frontPid = app.processIdentifier
      // An app can turn into one with a Dock icon after its launch.
      self.track(app, why: "activated")
      self.discover(app.processIdentifier, scan: false, why: "activated")
      self.syncFocus(why: "activated \(app.bundleIdentifier ?? "pid \(app.processIdentifier)")")
    }
    workspace.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      for pid in self.index.apps.keys {
        self.discover(pid, scan: false, why: "Space changed")
      }
      self.syncFocus(why: "Space changed")
    }
    let distributed = DistributedNotificationCenter.default()
    distributed.addObserver(
      forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
    ) { [unowned self] _ in
      self.locked = true
    }
    distributed.addObserver(
      forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
    ) { [unowned self] _ in
      self.locked = false
      if self.missedWhileLocked {
        self.missedWhileLocked = false
        self.rescan(why: "screen unlocked")
      } else {
        self.syncFocus(why: "screen unlocked")
      }
    }

    for app in NSWorkspace.shared.runningApplications {
      track(app, why: "running at start")
    }
    frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    syncFocus(why: "start")
  }

  // MARK: apps and their windows

  private func track(_ app: NSRunningApplication, why: String) {
    let pid = app.processIdentifier
    guard app.activationPolicy == .regular, pid > 0, pid != getpid(), index.apps[pid] == nil else {
      return
    }
    // A bare executable with a window has neither: it is listed without.
    let bundleId = app.bundleIdentifier ?? ""
    index.add(.init(pid: pid, bundleId: bundleId, name: app.localizedName ?? ""))
    log("app \(bundleId) pid \(pid): \(why)")
    watch(pid, attempt: 1)
    discover(pid, scan: true, why: why)
  }

  private func untrack(_ pid: pid_t) {
    guard let app = index.apps[pid] else { return }
    let gone = index.removeApp(pid: pid)
    if let observer = observers.removeValue(forKey: pid) {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
    log("app \(app.bundleId) pid \(pid) quit: \(gone.count) windows dropped")
  }

  private func name(_ pid: pid_t) -> String {
    "\(index.apps[pid]?.bundleId ?? "?") pid \(pid)"
  }

  /// The app's windows into the index: those it lists, and with `scan` those
  /// on other Spaces.
  private func discover(_ pid: pid_t, scan: Bool, why: String, againIfCutShort: Bool = true) {
    guard index.apps[pid] != nil else { return }
    if scan {
      scansRunning += 1
      missedWhileLocked = missedWhileLocked || locked
    }
    ax.async {
      var found: [FoundWindow] = []
      var notes: [String] = []
      var cutShort = false
      switch Discovery.listed(pid: pid) {
      case .value(let windows):
        found = windows
        notes.append("\(windows.count) listed")
      case .failed(let error):
        notes.append("AXWindows failed (AXError \(error.rawValue))")
      }
      if scan {
        let scanned = Discovery.scanned(pid: pid)
        found += scanned.windows
        notes.append(
          String(
            format: "%d by scan in %.2f s (elements up to %llu, windows up to %llu)",
            scanned.windows.count, scanned.seconds, scanned.highestLive, scanned.highestWindow))
        if let number = scanned.gaveUpAt {
          cutShort = true
          notes.append(
            "ERROR the app stopped answering at element \(number): scan cut short, "
              + (againIfCutShort
                ? "searched again in \(Int(Self.searchAgainAfter)) s" : "not searched again"))
        }
        if scanned.hitCap {
          notes.append("ERROR still finding elements at \(Discovery.scanCap): scan cut short")
        }
      }
      DispatchQueue.main.async {
        if scan {
          self.scansRunning -= 1
        }
        let added = self.index.merge(pid: pid, found)
        if scan || !added.isEmpty {
          let ids = added.sorted().map(String.init).joined(separator: " ")
          log(
            "windows of \(self.name(pid)) (\(why)): \(notes.joined(separator: ", ")); new: [\(ids)]"
          )
        }
        if cutShort, againIfCutShort {
          self.discoverLater(pid, why: "\(why), cut short", againIfCutShort: false)
        }
      }
    }
  }

  /// One search of the app `searchAgainAfter` from now, however many ask for
  /// it meanwhile: a launching app's first search is cut short at once, and
  /// its retry falls together with the search 5 s after launch.
  private func discoverLater(_ pid: pid_t, why: String, againIfCutShort: Bool) {
    let due = searchesDue[pid]
    searchesDue[pid] = (due ?? false) || againIfCutShort
    guard due == nil else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.searchAgainAfter) {
      guard let again = self.searchesDue.removeValue(forKey: pid) else {
        preconditionFailure("the search due for pid \(pid) was taken by something else")
      }
      self.discover(pid, scan: true, why: why, againIfCutShort: again)
    }
  }

  private func rescan(why: String) {
    log("searching every app's windows again: \(why)")
    for pid in index.apps.keys {
      discover(pid, scan: true, why: why)
    }
    syncFocus(why: why)
  }

  /// Have the app tell of its new windows and of its focus moving.
  private func watch(_ pid: pid_t, attempt: Int) {
    ax.async {
      var observer: AXObserver?
      var failed: [String] = []
      var retry = false
      let created = AXObserverCreate(pid, axNotified, &observer)
      if created == .success, let observer {
        let app = AXUIElementCreateApplication(pid)
        let refcon = UnsafeMutableRawPointer(bitPattern: Int(pid))
        for notification in Self.notifications {
          let error = AXObserverAddNotification(observer, app, notification as CFString, refcon)
          if error != .success {
            failed.append("\(notification) (AXError \(error.rawValue))")
            retry = retry || error == .cannotComplete
          }
        }
      } else {
        failed.append("AXObserverCreate (AXError \(created.rawValue))")
        retry = true
      }
      DispatchQueue.main.async {
        guard self.index.apps[pid] != nil else { return }
        // An app still starting does not answer yet.
        if retry, attempt < 5 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.watch(pid, attempt: attempt + 1)
          }
          return
        }
        if let observer {
          CFRunLoopAddSource(
            CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
          self.observers[pid] = observer
        }
        if !failed.isEmpty {
          log(
            "ERROR \(self.name(pid)) will not tell of \(failed.joined(separator: ", ")): "
              + "its windows are found when it is activated instead")
        }
      }
    }
  }

  fileprivate func notified(pid: pid_t, element: AXUIElement, notification: String) {
    if notification == kAXWindowCreatedNotification {
      consider(element, pid: pid, attempt: 1)
    } else if pid == frontPid {
      syncFocus(why: notification)
    }
  }

  /// A new window is not one to accessibility at once: its subrole and id
  /// come a moment later. Menus and tooltips are announced as windows too,
  /// and never become one.
  private func consider(_ element: AXUIElement, pid: pid_t, attempt: Int) {
    guard !locked else {
      missedWhileLocked = true
      return
    }
    ax.async {
      let window = Ax.window(element)
      DispatchQueue.main.async {
        if let window {
          if !self.index.merge(pid: pid, [window]).isEmpty {
            log("window \(window.id) of \(self.name(pid)) created")
          }
        } else if attempt < 3 {
          DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 1 ? 0.5 : 2)) {
            self.consider(element, pid: pid, attempt: attempt + 1)
          }
        }
      }
    }
  }

  // MARK: the focus

  private func syncFocus(why: String) {
    focusReads += 1
    let read = focusReads
    guard let pid = frontPid, index.apps[pid] != nil else {
      tracker.paused(why: "\(why): no app with listed windows in front")
      return
    }
    ax.async {
      let reading = FocusReading.read(pid: pid)
      DispatchQueue.main.async {
        if read == self.focusReads {
          self.apply(reading, pid: pid, why: why)
        }
      }
    }
  }

  private func apply(_ reading: FocusReading, pid: pid_t, why: String) {
    switch reading {
    case .window(let window):
      index.merge(pid: pid, [window])
      tracker.focused(window.id, why: why)
    case .none:
      tracker.focused(nil, why: why)
    case .other:
      tracker.paused(why: "\(why): what is focused in \(name(pid)) is no listed window")
    case .failed(let error):
      log("ERROR focus of \(name(pid)) not read (\(why)): AXError \(error.rawValue)")
    }
  }

  // MARK: requests

  private func handle(_ request: Wire.Request) -> Data {
    if case .status = request {
      return Wire.ok(
        status: Wire.Status(
          pid: getpid(), trusted: trusted, log: log.path, apps: index.apps.count,
          watched: observers.count, windows: index.entries.count, scansRunning: searching,
          frontPid: frontPid, dwellSeconds: tracker.dwellSeconds, currentId: tracker.currentId,
          committed: tracker.committed))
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
      rescan(why: "asked to")
      return Wire.ok()
    case .list:
      return list()
    case .focus(let id):
      guard let entry = index.entries[id] else {
        log("ERROR focus \(id): no such window")
        return Wire.failure("no window \(id): it has closed, or was never listed")
      }
      do {
        try Focuser.bringForward(entry)
      } catch let failure as FocusFailure {
        if failure.closed {
          index.remove(id: id)
        }
        log("ERROR focus \(id): \(failure.message)")
        return Wire.failure(failure.message)
      } catch {
        preconditionFailure("Focuser throws FocusFailure only, got \(error)")
      }
      tracker.broughtForward(id)
      log("brought forward \(id) of \(name(entry.pid))")
      return Wire.ok()
    }
  }

  private func list() -> Data {
    let started = Date()
    let front = frontPid.flatMap { index.apps[$0] != nil && !tracker.inGrace ? $0 : nil }
    let refresh = index.refresh(focusOf: front)
    if let front, let reading = refresh.focus {
      focusReads += 1
      apply(reading, pid: front, why: "list")
    }
    // Never focused since the daemon began: the newest first.
    let ids = tracker.order(index.entries.keys.sorted(by: >))
    // No title, no row, until the window has had the focus: what apps keep
    // as untitled windows are helpers nobody is ever in (a hidden Electron
    // window, Calendar's toolbar in fullscreen). Asked at each list, as a
    // new window gets its title a moment after it opens.
    let current = tracker.currentId
    let known = ids.compactMap { index.wire($0, isCurrent: $0 == current) }
    let windows = known.filter { !$0.title.isEmpty || tracker.hasHadFocus($0.id) }
    var line = String(
      format: "list: %d windows in %.1f ms", windows.count,
      Date().timeIntervalSince(started) * 1000)
    if known.count > windows.count {
      line += ", \(known.count - windows.count) untitled left out"
    }
    if !refresh.closed.isEmpty {
      line += ", closed: \(refresh.closed.sorted().map(String.init).joined(separator: " "))"
    }
    for (bundleId, count) in refresh.unanswered.sorted(by: { $0.key < $1.key }) {
      line += ", ERROR \(bundleId) did not answer for \(count) windows: last titles shown"
    }
    if searching > 0 {
      line += ", \(searching) searches running or due"
    }
    log(line)
    return Wire.ok(windows: windows, searching: searching)
  }
}

private let axNotified: AXObserverCallback = { _, element, notification, refcon in
  Daemon.shared.notified(
    pid: pid_t(Int(bitPattern: refcon)), element: element, notification: notification as String)
}
