import XCTest

@testable import WindowdCore

final class MruStateTests: XCTestCase {
  func testGlanceDoesNotDisplaceThePreviousWindow() {
    var s = MruState(committed: [101, 102, 103], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(101, now: 10), .stop, "101 leads already")

    XCTAssertEqual(s.onFocus(104, now: 11.0), .start)
    XCTAssertEqual(
      s.order([104, 101, 102, 103]), [104, 101, 102, 103],
      "while glancing at 104 a flick goes back to 101")

    XCTAssertEqual(s.onFocus(103, now: 11.5), .start)
    XCTAssertFalse(s.commitDwell(104, now: 13.0), "104's timer is stale")
    XCTAssertEqual(s.order([101, 102, 103, 104]), [103, 101, 102, 104], "104 stays behind")

    XCTAssertTrue(s.commitDwell(103, now: 13.5))
    XCTAssertEqual(s.committed, [103, 101, 102])
    XCTAssertEqual(s.order([101, 102, 103, 104]), [103, 101, 102, 104])
  }

  func testGlanceAndReturnLeavesThePreviousWindow() {
    var s = MruState(committed: [101, 102, 103], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(101, now: 10), .stop)
    XCTAssertEqual(s.onFocus(103, now: 11.0), .start)
    XCTAssertEqual(s.onFocus(101, now: 11.8), .stop, "back before 103 dwelled")
    XCTAssertEqual(s.order([101, 102, 103]), [101, 102, 103], "102 is still second")
    XCTAssertFalse(s.commitDwell(103, now: 13.0))
  }

  func testCommitNeedsTheFullDwell() {
    var s = MruState(committed: [1], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(2, now: 100), .start)
    XCTAssertFalse(s.commitDwell(2, now: 101.9))
    XCTAssertTrue(s.commitDwell(2, now: 102.0))
    XCTAssertFalse(s.commitDwell(2, now: 103.0), "it leads already")
    XCTAssertEqual(s.committed, [2, 1])
  }

  func testRepeatedFocusOfTheTimedWindowIsANoop() {
    var s = MruState(committed: [1], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(2, now: 100), .start)
    XCTAssertEqual(s.onFocus(2, now: 101), .noop)
    XCTAssertTrue(s.commitDwell(2, now: 102), "timed from the first focus")
  }

  func testPauseKeepsTheWindowCurrentAndRestartsItsDwell() {
    var s = MruState(committed: [1], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(2, now: 100), .start)
    s.pauseDwell()
    XCTAssertEqual(s.order([1, 2]), [2, 1], "still the current window under a panel")
    XCTAssertFalse(s.commitDwell(2, now: 103), "paused: its timer is void")
    XCTAssertEqual(s.onFocus(2, now: 104), .start, "the dwell starts over")
    XCTAssertFalse(s.commitDwell(2, now: 105))
    XCTAssertTrue(s.commitDwell(2, now: 106))
  }

  func testNoFocusClearsTheCurrentWindow() {
    var s = MruState(committed: [1, 2], dwellSeconds: 2)
    XCTAssertEqual(s.onFocus(3, now: 100), .start)
    XCTAssertEqual(s.onFocus(nil, now: 101), .stop)
    XCTAssertNil(s.currentId)
    XCTAssertFalse(s.commitDwell(3, now: 103))
    XCTAssertEqual(s.order([1, 2, 3]), [1, 2, 3], "3 was glanced at only")
  }

  func testGlancedWindowsFollowTheCommittedOnesLastGlanceFirst() {
    var s = MruState(committed: [1], dwellSeconds: 2)
    _ = s.onFocus(5, now: 100)
    _ = s.onFocus(6, now: 100.5)
    _ = s.onFocus(1, now: 101)
    XCTAssertEqual(s.order([9, 5, 6, 1]), [1, 6, 5, 9], "current, glanced 6 then 5, never seen 9")
  }

  func testARowRanksAsItsMostRecentlyUsedWindow() {
    var state = MruState(committed: [59, 800, 137, 99], dwellSeconds: 2)
    _ = state.onFocus(1317, now: 0)
    _ = state.onFocus(137, now: 0.8)
    XCTAssertEqual(
      state.order([1317, 59, 137, 99]), [137, 59, 99, 1317], "the tab by itself is last")
    XCTAssertEqual(state.order(rows: [[1317, 800], [59], [137], [99]]), [137, 59, 1317, 99])
  }

  func testARowWithTheCurrentWindowBehindItIsFirst() {
    var state = MruState(committed: [59, 800], dwellSeconds: 2)
    _ = state.onFocus(1317, now: 0)
    XCTAssertEqual(state.order(rows: [[59], [800, 1317]]), [800, 59])
  }

  func testWindowsThatAreGoneAreLeftOut() {
    var s = MruState(committed: [1, 2, 3], dwellSeconds: 2)
    _ = s.onFocus(2, now: 100)
    XCTAssertEqual(s.order([3, 1]), [1, 3], "2 closed: no row for it, though it is current")
  }

  func testSavedIdsAreDeduplicatedAndCapped() {
    let s = MruState(committed: [4, 4, 5, 6, 5], dwellSeconds: 2, maxEntries: 2)
    XCTAssertEqual(s.committed, [4, 5])
  }

  func testCommittedIsCapped() {
    var s = MruState(committed: [1, 2], dwellSeconds: 2, maxEntries: 2)
    _ = s.onFocus(3, now: 0)
    XCTAssertTrue(s.commitDwell(3, now: 2))
    XCTAssertEqual(s.committed, [3, 1])
  }

  func testWithNoDwellEveryFocusCountsAtOnce() {
    var s = MruState(committed: [101, 102, 103], dwellSeconds: 0)
    XCTAssertEqual(s.onFocus(101, now: 10), .stop, "101 leads already")
    XCTAssertEqual(s.onFocus(104, now: 11.0), .committed)
    XCTAssertEqual(s.onFocus(103, now: 11.1), .committed)
    XCTAssertEqual(s.committed, [103, 104, 101, 102], "the glance at 104 counted")
    XCTAssertEqual(s.onFocus(103, now: 11.2), .noop)
    XCTAssertFalse(s.commitDwell(103, now: 20), "nothing left to commit")
  }

  func testWithNoDwellAPauseChangesNothing() {
    var s = MruState(committed: [1], dwellSeconds: 0)
    XCTAssertEqual(s.onFocus(2, now: 100), .committed)
    s.pauseDwell()
    XCTAssertEqual(s.onFocus(2, now: 101), .stop, "back on it: it leads already")
    XCTAssertEqual(s.committed, [2, 1])
  }
}
