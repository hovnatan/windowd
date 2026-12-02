import Foundation

/// What goes over the message port between a client (home/.hammerspoon/
/// windowd.lua) and the daemon. A request is a message id and, for `focus`,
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

    public init(
      id: UInt32, title: String, appBundleId: String, appName: String, isMinimized: Bool,
      isFullscreen: Bool
    ) {
      self.id = id
      self.title = title
      self.appBundleId = appBundleId
      self.appName = appName
      self.isMinimized = isMinimized
      self.isFullscreen = isFullscreen
    }
  }

  private struct Reply<Payload: Encodable>: Encodable {
    var ok: Bool
    var error: String?
    var windows: [Window]?
    var status: Payload?
  }

  private struct None: Encodable {}

  private static func encode<T: Encodable>(_ reply: T) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    // Only what cannot be JSON fails here (a NaN), and nothing sent is one.
    return try! encoder.encode(reply)
  }

  public static func ok() -> Data {
    encode(Reply<None>(ok: true))
  }

  public static func ok(windows: [Window]) -> Data {
    encode(Reply<None>(ok: true, windows: windows))
  }

  public static func ok<Status: Encodable>(status: Status) -> Data {
    encode(Reply(ok: true, status: status))
  }

  public static func failure(_ message: String) -> Data {
    encode(Reply<None>(ok: false, error: message))
  }
}
