import XCTest

@testable import WindowdCore

final class WireTests: XCTestCase {
  private func json(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

  func testParsesEachRequest() throws {
    XCTAssertEqual(try Wire.parse(messageId: 1, body: Data()), .list)
    XCTAssertEqual(try Wire.parse(messageId: 2, body: Data("19321".utf8)), .focus(19321))
    XCTAssertEqual(try Wire.parse(messageId: 3, body: Data()), .status)
    XCTAssertEqual(try Wire.parse(messageId: 4, body: Data()), .rescan)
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
      isFullscreen: true)
    XCTAssertEqual(
      json(Wire.ok(windows: [window])),
      #"{"ok":true,"windows":[{"appBundleId":"com.example.app","appName":"App","#
        + #""id":7,"isFullscreen":true,"isMinimized":false,"title":"a \"b\""}]}"#)
    XCTAssertEqual(
      json(Wire.ok(status: ["trusted": true])), #"{"ok":true,"status":{"trusted":true}}"#)
  }
}
