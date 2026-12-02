import XCTest

@testable import WindowdCore

final class LogFilesTests: XCTestCase {
  func testADayFileIsExpiredPastTheDaysKept() {
    let names = [
      "2026-12-02.log", "2026-11-02.log", "2026-11-01.log", "2025-12-31.log", "2027-01-01.log",
    ]
    XCTAssertEqual(
      LogFiles.expired(among: names, today: "2026-12-02"), ["2026-11-01.log", "2025-12-31.log"])
  }

  func testWhatIsNotADayFileIsLeft() {
    let names = [
      "notes.log", "2026-01-01.txt", "2026-01-01", "2026-13-01.log", "20260101.log", ".log",
    ]
    XCTAssertEqual(LogFiles.expired(among: names, today: "2026-12-02"), [])
  }

  func testTheNameOfADay() {
    XCTAssertEqual(LogFiles.name(day: "2026-12-02"), "2026-12-02.log")
  }
}
