import Foundation
import WindowdCore

/// The dwelled order kept across restarts of the daemon:
/// ~/Library/Application Support/windowd/mru.json, e.g.
///   {"windowServerStart":1796221532,"committed":[37705,21300,14960]}
/// Window ids start over with the WindowServer, which a logout or a crash of
/// it restarts without a boot, so an order saved under another one names
/// other windows and is left behind.
struct MruStore {
  private struct Saved: Codable {
    var windowServerStart: Int
    var committed: [UInt32]
  }

  let path: String
  let windowServerStart: Int

  /// When the WindowServer process that runs now started, in seconds.
  private static func startOfWindowServer() -> Int {
    var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else {
      die("sysctl kern.proc.all failed: \(String(cString: strerror(errno)))")
    }
    // Processes started between the two calls need the room.
    size += 64 * MemoryLayout<kinfo_proc>.stride
    var processes = [kinfo_proc](
      repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
    guard sysctl(&name, 3, &processes, &size, nil, 0) == 0 else {
      die("sysctl kern.proc.all failed: \(String(cString: strerror(errno)))")
    }
    let servers = processes.prefix(size / MemoryLayout<kinfo_proc>.stride).filter { process in
      withUnsafeBytes(of: process.kp_proc.p_comm) { bytes in
        String(cString: bytes.bindMemory(to: CChar.self).baseAddress!) == "WindowServer"
      }
    }
    guard servers.count == 1 else {
      die("\(servers.count) processes named WindowServer, where one was expected")
    }
    return servers[0].kp_proc.p_starttime.tv_sec
  }

  init() {
    let directory = NSHomeDirectory() + "/Library/Application Support/windowd"
    path = directory + "/mru.json"
    windowServerStart = MruStore.startOfWindowServer()
    do {
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    } catch {
      die("cannot create \(directory): \(error.localizedDescription)")
    }
  }

  func load() -> [UInt32] {
    guard let data = FileManager.default.contents(atPath: path) else {
      log("no saved order at \(path): starting empty")
      return []
    }
    guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
      die(
        "\(path) is not a saved order ({\"windowServerStart\":..,\"committed\":[..]}): delete it and start again"
      )
    }
    guard saved.windowServerStart == windowServerStart else {
      log("the saved order is from another WindowServer: starting empty")
      return []
    }
    return saved.committed
  }

  func save(_ committed: [UInt32]) {
    do {
      let data = try JSONEncoder().encode(
        Saved(windowServerStart: windowServerStart, committed: committed))
      try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    } catch {
      die("cannot save the order to \(path): \(error.localizedDescription)")
    }
  }
}

/// MruState with its clock and timer. Main thread only.
final class FocusTracker {
  /// After a window is brought forward the app in front before can stay in
  /// front this long, while a fullscreen Space slides in: what it reports
  /// as focused is not asked for then.
  static let focusGrace = 0.5

  private var state: MruState
  private let store = MruStore()
  private var timer: Timer?
  private var broughtForwardAt: Date?

  init() {
    state = MruState(committed: store.load(), dwellSeconds: ServeOptions.given.dwellSeconds)
    log("order loaded: \(state.committed.count) windows, dwell \(state.dwellSeconds) s")
  }

  var currentId: UInt32? { state.currentId }
  var committed: [UInt32] { state.committed }
  var dwellSeconds: Double { state.dwellSeconds }

  func hasHadFocus(_ id: UInt32) -> Bool { state.hasHadFocus(id) }

  var inGrace: Bool {
    guard let broughtForwardAt else { return false }
    return Date().timeIntervalSince(broughtForwardAt) < Self.focusGrace
  }

  /// The window `id` has the focus, or none has.
  func focused(_ id: UInt32?, why: String) {
    let action = state.onFocus(id, now: Date().timeIntervalSinceReferenceDate)
    if action == .noop {
      return
    }
    stopTimer()
    guard let id else {
      log("focus on no window (\(why))")
      return
    }
    switch action {
    case .noop:
      return
    case .stop:
      log("focus \(id) (\(why)): leads already")
    case .committed:
      store.save(state.committed)
      log("focus \(id) (\(why)): leads the order of \(state.committed.count)")
    case .start:
      log("focus \(id) (\(why)): dwell \(state.dwellSeconds) s")
      timer = Timer.scheduledTimer(withTimeInterval: state.dwellSeconds, repeats: false) {
        [weak self] _ in
        guard let self else { return }
        self.timer = nil
        if self.state.commitDwell(id, now: Date().timeIntervalSinceReferenceDate) {
          self.store.save(self.state.committed)
          log("dwelled: \(id) leads the order of \(self.state.committed.count)")
        }
      }
    }
  }

  /// Something that is no listed window has the focus.
  func paused(why: String) {
    guard state.focusedAt != nil else { return }
    stopTimer()
    state.pauseDwell()
    log("dwell paused (\(why)), current \(state.currentId.map(String.init) ?? "none")")
  }

  /// The daemon brought `id` forward itself: known before the app says so.
  func broughtForward(_ id: UInt32) {
    broughtForwardAt = Date()
    focused(id, why: "brought forward")
  }

  func order(_ ids: [UInt32]) -> [UInt32] {
    state.order(ids)
  }

  private func stopTimer() {
    timer?.invalidate()
    timer = nil
  }
}
