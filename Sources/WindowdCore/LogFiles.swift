import Foundation

/// The event log's files: one a UTC day, `2026-12-02.log`, the last
/// `keepDays` of them kept.
public enum LogFiles {
  public static let directory = "~/Library/Logs/windowd"
  public static let keepDays = 30

  public static func name(day: String) -> String { day + ".log" }

  /// Those of `names` that are day files from more than `keepDays` before
  /// `today` (`2026-12-02`). Any other name is not the log's and is left.
  public static func expired(among names: [String], today: String) -> [String] {
    let days = ISO8601DateFormatter()
    days.formatOptions = [.withFullDate]
    guard let now = days.date(from: today) else {
      preconditionFailure("not a day: \(today)")
    }
    let oldestKept = days.string(from: now.addingTimeInterval(-Double(keepDays) * 86_400))
    return names.filter { name in
      guard name.hasSuffix(".log") else { return false }
      let day = String(name.dropLast(4))
      guard let date = days.date(from: day), days.string(from: date) == day else { return false }
      return day < oldestKept
    }
  }
}
