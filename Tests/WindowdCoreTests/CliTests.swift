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
    XCTAssertEqual(
      try Cli.parse(["serve"]), .serve(dwellSeconds: 0, log: false, verbose: false))
    XCTAssertEqual(
      try Cli.parse(["serve", "--log", "--dwell", "1.5"]),
      .serve(dwellSeconds: 1.5, log: true, verbose: false))
    XCTAssertEqual(
      try Cli.parse(["serve", "--verbose", "--log"]),
      .serve(dwellSeconds: 0, log: true, verbose: true))
    XCTAssertEqual(usageError(["serve", "--verbose"]), "--verbose adds to the log: it needs --log")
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
    XCTAssertEqual(try Cli.parse(["surfaces", "--json"]), .ask(.surfaces, json: true))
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
    XCTAssertEqual(Cli.table([Wire.Window]()), "ID  APP  STATE  TITLE")
  }

  func testTheSurfacesAsATable() {
    func surface(
      _ id: UInt32, _ width: Int, _ height: Int, _ verdict: String, _ title: String?
    ) -> Wire.SurfaceReport {
      Wire.SurfaceReport(
        id: id, appName: "Chrome", level: 0, width: width, height: height, title: title,
        verdict: verdict)
    }
    let table = Cli.table([
      surface(76, 1920, 992, "listed", "Inbox"),
      surface(88, 1920, 124, "not tracked", nil),
      surface(1290, 800, 600, "tracked: phantom", ""),
    ])
    XCTAssertEqual(
      table,
      """
        ID  APP     SIZE      LEVEL  VERDICT           TITLE
        76  Chrome  1920x992  0      listed            Inbox
        88  Chrome  1920x124  0      not tracked
      1290  Chrome  800x600   0      tracked: phantom
      """)
  }

  func testStatusAsLines() {
    let status = Wire.Status(
      pid: 7, trusted: false, log: "/tmp/events.log", apps: 12, windows: 26,
      searching: true, frontPid: 627, dwellSeconds: 2, currentId: nil, committed: [])
    XCTAssertEqual(
      Cli.lines(status),
      """
      pid: 7
      accessibility permission: MISSING
      dwell: 2.0 s
      apps: 12
      windows: 26
      still finding windows: yes
      app in front: pid 627
      current window: none
      order kept: none
      log: /tmp/events.log
      """)
  }

  func testStatusSaysWhenNoLogIsKept() throws {
    let status = Wire.Status(
      pid: 7, trusted: true, log: nil, apps: 1, windows: 1,
      searching: false, frontPid: nil, dwellSeconds: 0, currentId: nil, committed: [])
    XCTAssertTrue(Cli.lines(status).hasSuffix("\nlog: off"))
    XCTAssertNil(try Wire.decode(Wire.ok(status: status)).status?.log)
  }
}
