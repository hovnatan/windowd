import XCTest

@testable import WindowdCore

final class CliTests: XCTestCase {
  private func usageError(_ arguments: [String]) -> String? {
    do {
      _ = try Cli.parse(arguments)
      return nil
    } catch {
      return "\(error)"
    }
  }

  func testServeTakesItsOptions() throws {
    XCTAssertEqual(try Cli.parse(["serve"]), .serve(dwellSeconds: 0, log: false))
    XCTAssertEqual(
      try Cli.parse(["serve", "--log", "--dwell", "1.5"]), .serve(dwellSeconds: 1.5, log: true))
  }

  func testServeRejectsWhatIsNoOption() {
    XCTAssertEqual(usageError(["serve", "--dwell"]), "--dwell needs seconds, 0 or more")
    XCTAssertEqual(usageError(["serve", "--dwell", "-1"]), "--dwell needs seconds, 0 or more")
    XCTAssertEqual(usageError(["serve", "--dwell", "soon"]), "--dwell needs seconds, 0 or more")
    XCTAssertEqual(
      usageError(["serve", "--log-root", "/tmp"]), "serve: unknown argument \"--log-root\"")
    XCTAssertEqual(usageError(["serve", "--json"]), "serve: unknown argument \"--json\"")
  }

  func testTheCommandsThatAskTheDaemon() throws {
    XCTAssertEqual(try Cli.parse(["list"]), .ask(.list, json: false))
    XCTAssertEqual(try Cli.parse(["list", "--json"]), .ask(.list, json: true))
    XCTAssertEqual(try Cli.parse(["status"]), .ask(.status, json: false))
    XCTAssertEqual(try Cli.parse(["rescan"]), .ask(.rescan, json: false))
    XCTAssertEqual(try Cli.parse(["focus", "19321"]), .ask(.focus(19321), json: false))
    XCTAssertEqual(try Cli.parse(["focus", "--json", "19321"]), .ask(.focus(19321), json: true))
  }

  func testWhatIsNoCommandIsAUsageError() {
    XCTAssertEqual(usageError([]), "no command")
    XCTAssertEqual(usageError(["--dwell", "2"]), "unknown command \"--dwell\"")
    XCTAssertEqual(usageError(["focus"]), "focus needs one window id, as list prints them")
    XCTAssertEqual(usageError(["focus", "0"]), "focus needs one window id, as list prints them")
    XCTAssertEqual(
      usageError(["focus", "1", "2"]), "focus needs one window id, as list prints them")
    XCTAssertEqual(usageError(["list", "7"]), "list takes no \"7\"")
    XCTAssertEqual(usageError(["status", "--verbose"]), "status: unknown argument \"--verbose\"")
  }

  func testHelp() throws {
    for word in ["help", "--help", "-h"] {
      XCTAssertEqual(try Cli.parse([word]), .help)
    }
  }

  func testTheTableLinesUpAndLeavesNoTrailingSpace() {
    func window(_ id: UInt32, _ app: String, _ title: String, min: Bool = false, full: Bool = false)
      -> Wire.Window
    {
      Wire.Window(
        id: id, title: title, appBundleId: "com.example", appName: app, isMinimized: min,
        isFullscreen: full, isCurrent: false)
    }
    let table = Cli.table([
      window(37705, "Chrome", "Inbox", full: true),
      window(21300, "Ghostty", ""),
      window(111, "Mail", "Drafts", min: true),
    ])
    XCTAssertEqual(
      table,
      """
         ID  APP      STATE  TITLE
      37705  Chrome   full   Inbox
      21300  Ghostty
        111  Mail     min    Drafts
      """)
  }

  func testAnEmptyTableIsItsHeader() {
    XCTAssertEqual(Cli.table([]), "ID  APP  STATE  TITLE")
  }

  func testStatusAsLines() {
    let status = Wire.Status(
      pid: 7, trusted: false, log: "/tmp/events.log", apps: 12, watched: 11, windows: 26,
      scansRunning: 1, frontPid: 627, dwellSeconds: 2, currentId: nil, committed: [])
    XCTAssertEqual(
      Cli.lines(status),
      """
      pid: 7
      accessibility permission: MISSING
      dwell: 2.0 s
      apps: 12, 11 watched
      windows: 26
      searches running: 1
      app in front: pid 627
      current window: none
      order kept: none
      log: /tmp/events.log
      """)
  }

  func testStatusSaysWhenNoLogIsKept() throws {
    let status = Wire.Status(
      pid: 7, trusted: true, log: nil, apps: 1, watched: 1, windows: 1,
      scansRunning: 0, frontPid: nil, dwellSeconds: 0, currentId: nil, committed: [])
    XCTAssertTrue(Cli.lines(status).hasSuffix("\nlog: off"))
    XCTAssertNil(try Wire.decode(Wire.ok(status: status)).status?.log)
  }
}
