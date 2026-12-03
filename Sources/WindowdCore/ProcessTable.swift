import Darwin

/// The kernel's list of every process (sysctl kern.proc.all).
public enum ProcessTable {
  public struct Failure: Error, CustomStringConvertible {
    public let description: String
  }

  /// Room for this many processes more than the kernel counted.
  static let slack = 64

  /// The kernel is asked twice, for the size and then for the list, and
  /// fails the second with ENOMEM when more processes have started in
  /// between than there is room for: a login starts them by the hundred.
  /// Asked again then, with the size of that moment, `attempts` times at most.
  ///
  /// `betweenCalls` runs between the two calls of each attempt, with the
  /// attempt's number from 0: the tests start processes there.
  public static func all(attempts: Int = 8, betweenCalls: (Int) -> Void = { _ in }) throws
    -> [kinfo_proc]
  {
    var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
    let stride = MemoryLayout<kinfo_proc>.stride
    for attempt in 0..<attempts {
      var size = 0
      guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else {
        throw Failure(description: "sysctl kern.proc.all failed: \(String(cString: strerror(errno)))")
      }
      size += slack * stride
      var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
      betweenCalls(attempt)
      if sysctl(&name, 3, &processes, &size, nil, 0) == 0 {
        return Array(processes.prefix(size / stride))
      }
      guard errno == ENOMEM else {
        throw Failure(description: "sysctl kern.proc.all failed: \(String(cString: strerror(errno)))")
      }
    }
    throw Failure(
      description:
        "sysctl kern.proc.all failed: the process list outgrew its buffer \(attempts) times running")
  }

  /// When each process named `name` started, in seconds.
  public static func startTimes(named name: String) throws -> [Int] {
    try all().filter { process in
      withUnsafeBytes(of: process.kp_proc.p_comm) { bytes in
        String(cString: bytes.bindMemory(to: CChar.self).baseAddress!) == name
      }
    }.map { $0.kp_proc.p_starttime.tv_sec }
  }
}
