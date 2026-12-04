import Foundation

/// The order windows were last used in. With a dwell, a window counts as
/// used only once it has kept the focus for `dwellSeconds`: a glance at one
/// on the way to another does not displace the window before it.
///
///   focus A (stays) -> B (0.5 s) -> C     order from C: C, A, ..., B
///   focus A (stays) -> B (0.5 s) -> A     order from A: A, <before A>, ..., B
///
/// With a dwell of 0 every focus counts at once: C, B, A.
///
/// No clock and no timer in here: the caller passes the time, runs the timer
/// `onFocus` asks for, and calls `commitDwell` when it fires.
public struct MruState: Equatable {
  public static let defaultMaxEntries = 100

  public enum FocusAction: Equatable {
    /// Run a timer of `dwellSeconds` for the window, replacing any other.
    case start
    /// Stop the timer: no window has the focus, or this one leads already.
    case stop
    /// Stop the timer: with no dwell the window leads at once, and
    /// `committed` changed.
    case committed
    /// The window being timed again: leave the timer alone.
    case noop
  }

  public let dwellSeconds: Double
  public let maxEntries: Int
  /// The windows that dwelled, the last one first.
  public private(set) var committed: [UInt32]
  /// Every window that had the focus, however briefly, the last one first:
  /// the order of those that never dwelled.
  public private(set) var glanced: [UInt32] = []
  public private(set) var currentId: UInt32?
  public private(set) var focusedAt: Double?

  public init(
    committed saved: [UInt32] = [],
    dwellSeconds: Double,
    maxEntries: Int = MruState.defaultMaxEntries
  ) {
    precondition(
      dwellSeconds >= 0 && dwellSeconds.isFinite,
      "dwellSeconds must be 0 or more, got \(dwellSeconds)")
    precondition(maxEntries >= 1, "maxEntries must be 1 or more, got \(maxEntries)")
    self.dwellSeconds = dwellSeconds
    self.maxEntries = maxEntries
    var seen = Set<UInt32>()
    committed = Array(saved.filter { seen.insert($0).inserted }.prefix(maxEntries))
  }

  /// The window `id` has the focus at `now`; nil when no window has.
  public mutating func onFocus(_ id: UInt32?, now: Double) -> FocusAction {
    guard let id else {
      currentId = nil
      focusedAt = nil
      return .stop
    }
    if id == currentId, focusedAt != nil {
      return .noop
    }
    currentId = id
    focusedAt = now
    Self.promote(id, in: &glanced, cap: maxEntries)
    if committed.first == id {
      return .stop
    }
    if dwellSeconds == 0 {
      Self.promote(id, in: &committed, cap: maxEntries)
      return .committed
    }
    return .start
  }

  /// Something that is no window of the list took the focus (a panel over
  /// the window, the lock screen): the window stays the current one, and its
  /// dwell starts over when the focus is back on it.
  public mutating func pauseDwell() {
    focusedAt = nil
  }

  /// The timer for `id` fired at `now`. True if the window is still focused,
  /// has dwelled and was not leading already, i.e. `committed` changed.
  public mutating func commitDwell(_ id: UInt32, now: Double) -> Bool {
    guard currentId == id, let focusedAt else { return false }
    guard now - focusedAt + 1e-6 >= dwellSeconds else { return false }
    guard committed.first != id else { return false }
    Self.promote(id, in: &committed, cap: maxEntries)
    return true
  }

  /// `windows` (ids that exist now, in the order to fall back on) as the
  /// switcher shows them: the current window, even before it has dwelled,
  /// then those that dwelled, then those only glanced at, then the rest.
  public func order(_ windows: [UInt32]) -> [UInt32] {
    let existing = Set(windows)
    var out: [UInt32] = []
    var seen = Set<UInt32>()
    func emit(_ id: UInt32) {
      if existing.contains(id), seen.insert(id).inserted {
        out.append(id)
      }
    }
    if let currentId { emit(currentId) }
    committed.forEach(emit)
    glanced.forEach(emit)
    windows.forEach(emit)
    return out
  }

  /// The same for rows that each stand for several windows, the one listed
  /// first and the others it has behind it (a window's tabs): a row is
  /// placed as its most recently used window is, and named by its first.
  public func order(rows: [[UInt32]]) -> [UInt32] {
    var rowOf: [UInt32: UInt32] = [:]
    for row in rows {
      precondition(!row.isEmpty, "a row stands for one window at least")
      for id in row {
        precondition(rowOf[id] == nil, "window \(id) is in two rows")
        rowOf[id] = row[0]
      }
    }
    var seen = Set<UInt32>()
    return order(rows.flatMap { $0 }).compactMap { id in
      let first = rowOf[id]!
      return seen.insert(first).inserted ? first : nil
    }
  }

  private static func promote(_ id: UInt32, in list: inout [UInt32], cap: Int) {
    list.removeAll { $0 == id }
    list.insert(id, at: 0)
    if list.count > cap {
      list.removeLast(list.count - cap)
    }
  }
}
