import AppKit
import ApplicationServices

struct FocusFailure: Error {
  let message: String
  /// The window is gone and should leave the index.
  var closed = false
}

/// Bringing one window forward, wherever it is: on this Space, on another,
/// fullscreen on a Space of its own, minimized, or in a hidden app.
enum Focuser {
  /// kCPSUserGenerated: as if the user had picked the window.
  private static let userGenerated: UInt32 = 0x200

  static func bringForward(_ entry: WindowIndex.Entry) throws {
    let id = entry.id
    let facts: WindowFacts
    switch Ax.facts(entry.element) {
    case .value(let read):
      facts = read
    case .failed(.invalidUIElement):
      throw FocusFailure(message: "window \(id) has closed", closed: true)
    case .failed(let error):
      throw FocusFailure(
        message:
          "window \(id): its app (pid \(entry.pid)) does not answer (AXError \(error.rawValue))")
    }

    if let app = NSRunningApplication(processIdentifier: entry.pid), app.isHidden {
      app.unhide()
    }
    if facts.isMinimized {
      let error = AXUIElementSetAttributeValue(
        entry.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
      guard error == .success else {
        throw FocusFailure(
          message: "window \(id) would not leave the Dock (AXError \(error.rawValue))")
      }
    }

    var psn = ProcessSerialNumber()
    let status = PrivateApi.processForPid(entry.pid, &psn)
    guard status == noErr else {
      throw FocusFailure(
        message: "no process serial number for pid \(entry.pid) (OSStatus \(status))")
    }
    // The process forward on this window, which is what switches Space.
    let front = PrivateApi.setFrontProcess(&psn, id, userGenerated)
    guard front == .success else {
      throw FocusFailure(
        message: "_SLPSSetFrontProcessWithOptions refused window \(id) (CGError \(front.rawValue))")
    }
    try makeKey(&psn, id)

    // Above the app's other windows. An app that says no to this has still
    // come forward on the window, so it is noted and not raised.
    let raised = AXUIElementPerformAction(entry.element, kAXRaiseAction as CFString)
    if raised != .success {
      log("focus \(id): AXRaise returned \(raised.rawValue)")
    }
  }

  /// The pair of event records the WindowServer takes as "this window is the
  /// key one": the record's length at 0x04, the window at 0x3c, 0x01 then
  /// 0x02 at 0x08. The layout is as yabai and Hammerspoon send it.
  private static func makeKey(_ psn: inout ProcessSerialNumber, _ id: UInt32) throws {
    var record = [UInt8](repeating: 0, count: 0xf8)
    record[0x04] = 0xf8
    record[0x3a] = 0x10
    withUnsafeBytes(of: id) { bytes in
      record.replaceSubrange(0x3c..<0x40, with: bytes)
    }
    record.replaceSubrange(0x20..<0x30, with: [UInt8](repeating: 0xff, count: 0x10))
    for phase: UInt8 in [0x01, 0x02] {
      record[0x08] = phase
      let error = PrivateApi.postEventRecord(&psn, &record)
      guard error == .success else {
        throw FocusFailure(
          message: "SLPSPostEventRecordTo refused window \(id) (CGError \(error.rawValue))")
      }
    }
  }
}
