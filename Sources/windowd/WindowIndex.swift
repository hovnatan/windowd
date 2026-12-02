import AppKit
import ApplicationServices
import WindowdCore

/// The windows known, by WindowServer id, and the apps they belong to. Used
/// on the main thread only.
final class WindowIndex {
  struct App {
    let pid: pid_t
    let bundleId: String
    let name: String
  }

  struct Entry {
    let id: UInt32
    let pid: pid_t
    let element: AXUIElement
    var facts: WindowFacts
  }

  /// A list waits this long on the apps for their windows' titles. An app
  /// that has not answered by then is shown with the titles of the last time.
  static let refreshDeadline = 0.15

  private(set) var apps: [pid_t: App] = [:]
  private(set) var entries: [UInt32: Entry] = [:]
  private let readers = DispatchQueue(label: "windowd.refresh", attributes: .concurrent)

  func add(_ app: App) {
    apps[app.pid] = app
  }

  /// The ids of the windows that went with the app.
  @discardableResult
  func removeApp(pid: pid_t) -> [UInt32] {
    apps[pid] = nil
    let gone = entries.values.filter { $0.pid == pid }.map(\.id)
    for id in gone {
      entries[id] = nil
    }
    return gone
  }

  /// The ids that were not known before. Nothing for an app that has quit
  /// since the search began.
  @discardableResult
  func merge(pid: pid_t, _ found: [FoundWindow]) -> [UInt32] {
    guard apps[pid] != nil else { return [] }
    var added: [UInt32] = []
    for window in found {
      if entries[window.id] == nil {
        added.append(window.id)
      }
      entries[window.id] = Entry(
        id: window.id, pid: pid, element: window.element, facts: window.facts)
    }
    return added
  }

  func remove(id: UInt32) {
    entries[id] = nil
  }

  struct Refresh {
    var closed: [UInt32] = []
    /// Windows whose app did not answer in time, by bundle id.
    var unanswered: [String: Int] = [:]
    var focus: FocusReading?
  }

  /// Re-read every window's title and state, the apps side by side, and
  /// what has the keyboard in `focusOf` with them. Windows that are gone are
  /// dropped.
  func refresh(focusOf frontPid: pid_t?) -> Refresh {
    final class Answers {
      let lock = NSLock()
      var facts: [UInt32: AxRead<WindowFacts>] = [:]
      var focus: FocusReading?
    }
    let answers = Answers()
    let group = DispatchGroup()
    for (_, windows) in Dictionary(grouping: entries.values, by: \.pid) {
      readers.async(group: group) {
        var read: [UInt32: AxRead<WindowFacts>] = [:]
        for window in windows {
          read[window.id] = Ax.facts(window.element)
        }
        answers.lock.lock()
        answers.facts.merge(read) { _, new in new }
        answers.lock.unlock()
      }
    }
    if let frontPid {
      readers.async(group: group) {
        let reading = FocusReading.read(pid: frontPid)
        answers.lock.lock()
        answers.focus = reading
        answers.lock.unlock()
      }
    }
    _ = group.wait(timeout: .now() + Self.refreshDeadline)
    answers.lock.lock()
    let facts = answers.facts
    var refresh = Refresh(focus: answers.focus)
    answers.lock.unlock()

    for (id, entry) in entries {
      switch facts[id] {
      case .value(let read):
        entries[id]?.facts = read
      case .failed(.invalidUIElement):
        entries[id] = nil
        refresh.closed.append(id)
      case .failed, nil:
        refresh.unanswered[apps[entry.pid]?.bundleId ?? "pid \(entry.pid)", default: 0] += 1
      }
    }
    return refresh
  }

  func wire(_ id: UInt32, isCurrent: Bool) -> Wire.Window? {
    guard let entry = entries[id], let app = apps[entry.pid] else { return nil }
    return Wire.Window(
      id: id, title: entry.facts.title, appBundleId: app.bundleId, appName: app.name,
      isMinimized: entry.facts.isMinimized, isFullscreen: entry.facts.isFullscreen,
      isCurrent: isCurrent)
  }
}
