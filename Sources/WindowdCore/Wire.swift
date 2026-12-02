import Foundation

/// What goes over the message port between a client and the daemon. A request is a message id and, for `focus`,
/// the window id in decimal as the message's bytes. Every reply is JSON:
///
///   list    {"ok":true,"windows":[{"id":19321,"title":"[vm/api]",
///            "appBundleId":"com.mitchellh.ghostty","appName":"Ghostty",
///            "isMinimized":false,"isFullscreen":true}, ...]}   most recent first
///   focus   {"ok":true}
///   status  {"ok":true,"status":{...}}
///   rescan  {"ok":true}
///   any     {"ok":false,"error":"<what went wrong and what to do>"}
public enum Wire {
  public static let portName = "com.hovnatan.windowd"

  public enum Request: Equatable {
    case list
    case focus(UInt32)
    case status
    case rescan

    public static let listId: Int32 = 1
    public static let focusId: Int32 = 2
    public static let statusId: Int32 = 3
    public static let rescanId: Int32 = 4

    public var messageId: Int32 {
      switch self {
      case .list: return Self.listId
      case .focus: return Self.focusId
      case .status: return Self.statusId
      case .rescan: return Self.rescanId
      }
    }

    public var body: Data {
      if case .focus(let id) = self {
        return Data(String(id).utf8)
      }
      return Data()
    }
  }

  public struct ParseError: Error, Equatable, CustomStringConvertible {
    public let description: String
  }

  public static func parse(messageId: Int32, body: Data) throws -> Request {
    switch messageId {
    case Request.listId: return .list
    case Request.statusId: return .status
    case Request.rescanId: return .rescan
    case Request.focusId:
      let text = String(decoding: body, as: UTF8.self)
      guard let id = UInt32(text), id > 0 else {
        throw ParseError(description: "focus needs a window id in decimal, got \"\(text)\"")
      }
      return .focus(id)
    default:
      throw ParseError(
        description: "unknown message id \(messageId): 1 list, 2 focus <id>, 3 status, 4 rescan")
    }
  }

  public struct Window: Codable, Equatable {
    public var id: UInt32
    public var title: String
    public var appBundleId: String
    public var appName: String
    public var isMinimized: Bool
    public var isFullscreen: Bool
    /// The window with the focus, or the one a panel is up over: one of a
    /// list at most, its first, and none when no window has the focus.
    public var isCurrent: Bool

    public init(
      id: UInt32, title: String, appBundleId: String, appName: String, isMinimized: Bool,
      isFullscreen: Bool, isCurrent: Bool
    ) {
      self.id = id
      self.title = title
      self.appBundleId = appBundleId
      self.appName = appName
      self.isMinimized = isMinimized
      self.isFullscreen = isFullscreen
      self.isCurrent = isCurrent
    }
  }

  /// The daemon's state, as `status` gives it.
  public struct Status: Codable, Equatable {
    public var pid: Int32
    /// Whether the Accessibility permission is held; nothing works without.
    public var trusted: Bool
    /// The day's log file; nil when no log is kept.
    public var log: String?
    public var apps: Int
    /// The apps whose new windows and focus changes are announced.
    public var watched: Int
    public var windows: Int
    public var scansRunning: Int
    public var frontPid: Int32?
    public var dwellSeconds: Double
    public var currentId: UInt32?
    public var committed: [UInt32]

    public init(
      pid: Int32, trusted: Bool, log: String?, apps: Int, watched: Int, windows: Int,
      scansRunning: Int, frontPid: Int32?, dwellSeconds: Double, currentId: UInt32?,
      committed: [UInt32]
    ) {
      self.pid = pid
      self.trusted = trusted
      self.log = log
      self.apps = apps
      self.watched = watched
      self.windows = windows
      self.scansRunning = scansRunning
      self.frontPid = frontPid
      self.dwellSeconds = dwellSeconds
      self.currentId = currentId
      self.committed = committed
    }
  }

  public struct Reply: Codable, Equatable {
    public var ok: Bool
    public var error: String?
    public var windows: [Window]?
    /// With `windows`: how many apps are still being searched for theirs, so
    /// that above 0 the list may yet grow.
    public var searching: Int?
    public var status: Status?
  }

  private static func encode(_ reply: Reply) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    // Only what cannot be JSON fails here (a NaN), and nothing sent is one.
    return try! encoder.encode(reply)
  }

  public static func decode(_ data: Data) throws -> Reply {
    try JSONDecoder().decode(Reply.self, from: data)
  }

  public static func ok() -> Data {
    encode(Reply(ok: true))
  }

  public static func ok(windows: [Window], searching: Int) -> Data {
    encode(Reply(ok: true, windows: windows, searching: searching))
  }

  public static func ok(status: Status) -> Data {
    encode(Reply(ok: true, status: status))
  }

  public static func failure(_ message: String) -> Data {
    encode(Reply(ok: false, error: message))
  }
}
