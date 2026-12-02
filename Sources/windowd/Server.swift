import Foundation
import WindowdCore

/// The message port clients ask on (Wire.swift has the messages). A request
/// is answered on the main thread, within the call.
final class Server {
  private let handler: (Wire.Request) -> Data
  private var port: CFMessagePort?

  init(handler: @escaping (Wire.Request) -> Data) {
    self.handler = handler
  }

  func start() {
    var context = CFMessagePortContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    let callback: CFMessagePortCallBack = { _, messageId, body, info in
      let server = Unmanaged<Server>.fromOpaque(info!).takeUnretainedValue()
      let reply = server.answer(messageId: messageId, body: (body as Data?) ?? Data())
      return Unmanaged.passRetained(reply as CFData)
    }
    guard
      let port = CFMessagePortCreateLocal(nil, Wire.portName as CFString, callback, &context, nil),
      let source = CFMessagePortCreateRunLoopSource(nil, port, 0)
    else {
      die(
        "the message port \(Wire.portName) is taken: another windowd runs "
          + "(launchctl print gui/\(getuid())/\(Wire.portName), or pgrep -fl windowd)")
    }
    self.port = port
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    log("listening on the message port \(Wire.portName)")
  }

  private func answer(messageId: Int32, body: Data) -> Data {
    do {
      return handler(try Wire.parse(messageId: messageId, body: body))
    } catch {
      log("ERROR bad request: \(error)")
      return Wire.failure("\(error)")
    }
  }
}
