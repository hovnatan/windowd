import Foundation
import WindowdCore

/// The command line's side of the message port: one request to the daemon
/// that runs, its reply printed. Exit 0, or 1 with the reason on stderr.
enum Client {
  /// Seconds the daemon gets. A list waits 0.15 s on the apps at most, a
  /// focus up to 1 s on a hung one.
  private static let timeout = 2.0

  static func run(_ request: Wire.Request, json: Bool) -> Never {
    guard let port = CFMessagePortCreateRemote(nil, Wire.portName as CFString) else {
      fail(
        "the daemon is not running (no message port \(Wire.portName)). Start it: "
          + "launchctl kickstart gui/\(getuid())/\(Wire.portName)")
    }
    var answer: Unmanaged<CFData>?
    let sent = CFMessagePortSendRequest(
      port, request.messageId, request.body as CFData, timeout, timeout,
      CFRunLoopMode.defaultMode.rawValue, &answer)
    guard sent == kCFMessagePortSuccess, let data = answer?.takeRetainedValue() as Data? else {
      fail("the daemon did not answer within \(timeout) s (CFMessagePort error \(sent))")
    }
    guard let reply = try? Wire.decode(data) else {
      fail(
        "the daemon's reply is not as expected: \(String(decoding: data.prefix(200), as: UTF8.self))"
      )
    }
    if json {
      print(String(decoding: data, as: UTF8.self))
    }
    guard reply.ok else {
      fail(reply.error ?? "the daemon refused, and did not say why")
    }
    if !json {
      switch request {
      case .list:
        guard let windows = reply.windows else { fail("the daemon's reply has no windows") }
        print(Cli.table(windows))
      case .status:
        guard let status = reply.status else { fail("the daemon's reply has no status") }
        print(Cli.lines(status))
      case .focus, .rescan:
        break
      }
    }
    exit(0)
  }

  private static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("windowd: \(message)\n".utf8))
    exit(1)
  }
}
