import XCTest

@testable import WindowdCore

final class ProcessTableTests: XCTestCase {
  private var started: [Process] = []

  override func tearDown() {
    started.forEach { $0.terminate() }
    started.forEach { $0.waitUntilExit() }
    started = []
  }

  private func start(_ count: Int) throws {
    for _ in 0..<count {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/sleep")
      process.arguments = ["30"]
      try process.run()
      started.append(process)
    }
  }

  /// What a login does to a daemon launchd starts in the middle of it.
  private let outgrown = ProcessTable.slack + 40

  func testProcessesStartedBetweenTheCallsAreAskedForAgain() throws {
    var attempts: [Int] = []
    let processes = try ProcessTable.all { attempt in
      attempts.append(attempt)
      if attempt == 0 {
        try! self.start(self.outgrown)
      }
    }
    XCTAssertEqual(attempts, [0, 1], "the first list did not fit, the second did")
    let pids = Set(processes.map(\.kp_proc.p_pid))
    XCTAssertTrue(pids.contains(getpid()))
    XCTAssertTrue(started.allSatisfy { pids.contains($0.processIdentifier) })
  }

  func testAListThatNeverFitsFailsNamingIt() throws {
    XCTAssertThrowsError(
      try ProcessTable.all(attempts: 2) { _ in try! self.start(self.outgrown) }
    ) { error in
      XCTAssertEqual(
        "\(error)", "sysctl kern.proc.all failed: the process list outgrew its buffer 2 times running")
    }
  }

  func testStartTimesNamesTheProcess() throws {
    XCTAssertEqual(try ProcessTable.startTimes(named: "launchd").count, 1)
    XCTAssertEqual(try ProcessTable.startTimes(named: "no-such-process-name"), [])
  }
}
