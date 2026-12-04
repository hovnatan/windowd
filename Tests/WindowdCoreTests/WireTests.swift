import XCTest

@testable import WindowdCore

final class WireTests: XCTestCase {
  private func json(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

  func testParsesEachRequest() throws {
    XCTAssertEqual(try Wire.parse(messageId: 1, body: Data()), .list)
    XCTAssertEqual(try Wire.parse(messageId: 2, body: Data("19321".utf8)), .focus(19321))
    XCTAssertEqual(try Wire.parse(messageId: 3, body: Data()), .status)
    XCTAssertEqual(try Wire.parse(messageId: 4, body: Data()), .rescan)
    XCTAssertEqual(try Wire.parse(messageId: 5, body: Data()), .surfaces)
  }

  func testASurfacesReplyDecodesToWhatWasSent() throws {
    let surfaces = [
      Wire.SurfaceReport(
        id: 88, appName: "Chrome", level: 0, width: 1920, height: 124, title: nil,
        verdict: "not tracked")
    ]
    XCTAssertEqual(try Wire.decode(Wire.ok(surfaces: surfaces)).surfaces, surfaces)
  }

  func testRejectsWhatIsNoRequest() {
    for body in ["", "0", "-4", "19321.0", "abc"] {
      XCTAssertThrowsError(try Wire.parse(messageId: 2, body: Data(body.utf8)), body)
    }
    XCTAssertThrowsError(try Wire.parse(messageId: 9, body: Data())) { error in
      XCTAssertTrue("\(error)".contains("unknown message id 9"), "\(error)")
    }
  }

  func testRepliesAreJson() {
    XCTAssertEqual(json(Wire.ok()), #"{"ok":true}"#)
    XCTAssertEqual(json(Wire.failure("no window 7")), #"{"error":"no window 7","ok":false}"#)
    let window = Wire.Window(
      id: 7, title: "a \"b\"", appBundleId: "com.example.app", appName: "App", isMinimized: false,
      isFullscreen: true, isCurrent: true)
    XCTAssertEqual(
      json(Wire.ok(windows: [window], searching: true)),
      #"{"ok":true,"searching":true,"windows":[{"appBundleId":"com.example.app","appName":"App","#
        + #""id":7,"isCurrent":true,"isFullscreen":true,"isMinimized":false,"#
        + #""title":"a \"b\""}]}"#)
  }

  func testAReplyDecodesToWhatWasSent() throws {
    let status = Wire.Status(
      pid: 7, trusted: true, log: "/tmp/events.log", apps: 2, windows: 3,
      searching: false, frontPid: nil, dwellSeconds: 2, currentId: 9, committed: [9, 4])
    XCTAssertEqual(try Wire.decode(Wire.ok(status: status)).status, status)
    let window = Wire.Window(
      id: 7, title: "t", appBundleId: "com.example.app", appName: "App", isMinimized: true,
      isFullscreen: false, isCurrent: false)
    let listed = try Wire.decode(Wire.ok(windows: [window], searching: false))
    XCTAssertEqual(listed.windows, [window])
    XCTAssertEqual(listed.searching, false)
    let refused = try Wire.decode(Wire.failure("no window 7"))
    XCTAssertFalse(refused.ok)
    XCTAssertEqual(refused.error, "no window 7")
    XCTAssertThrowsError(try Wire.decode(Data("not json".utf8)))
  }

  func testARequestIsItsIdAndBody() throws {
    for request in [Wire.Request.list, .focus(19321), .status, .rescan] {
      XCTAssertEqual(try Wire.parse(messageId: request.messageId, body: request.body), request)
    }
  }
}
