import Foundation
import WindowdCore

/// The daemon's event log, kept only when asked for (`serve --log`):
/// ~/Library/Logs/windowd/<UTC day>.log, a UTC-stamped line per action,
/// written as it happens; window ids and bundle ids only, never a title. A
/// new day starts a new file and removes those past LogFiles.keepDays.
///
/// A line that begins "ERROR" also goes to stderr, log or no log, which
/// under launchd is ~/Library/Logs/windowd.stderr.log.
final class EventLog {
  private let directory: String?
  private var day = ""
  private var file: String?
  private var handle: FileHandle?
  private let lock = NSLock()
  private let stamp: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  init(enabled: Bool) {
    directory = enabled ? (LogFiles.directory as NSString).expandingTildeInPath : nil
  }

  /// Today's file; nil when no log is kept.
  var path: String? {
    lock.lock()
    defer { lock.unlock() }
    return file
  }

  func callAsFunction(_ text: String) {
    let isError = text.hasPrefix("ERROR")
    guard directory != nil || isError else { return }
    lock.lock()
    defer { lock.unlock() }
    let now = stamp.string(from: Date())
    let line = Data("\(now) \(text)\n".utf8)
    if isError {
      FileHandle.standardError.write(line)
    }
    guard let directory else { return }
    let today = String(now.prefix(10))
    if today != day {
      start(day: today, in: directory)
    }
    handle?.write(line)
  }

  private func start(day today: String, in directory: String) {
    let path = "\(directory)/\(LogFiles.name(day: today))"
    let files = FileManager.default
    do {
      try files.createDirectory(atPath: directory, withIntermediateDirectories: true)
      guard files.fileExists(atPath: path) || files.createFile(atPath: path, contents: nil),
        let opened = FileHandle(forWritingAtPath: path)
      else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
      }
      try opened.seekToEnd()
      try handle?.close()
      for name in LogFiles.expired(
        among: try files.contentsOfDirectory(atPath: directory), today: today)
      {
        try files.removeItem(atPath: "\(directory)/\(name)")
      }
      handle = opened
      file = path
      day = today
    } catch {
      FileHandle.standardError.write(
        Data("windowd: ERROR no event log at \(path): \(error)\n".utf8))
      exit(1)
    }
  }
}

let log = EventLog(enabled: ServeOptions.given.log)

/// What the daemon cannot go on from: logged, on stderr, and the exit status
/// launchd records.
func die(_ message: String) -> Never {
  log("ERROR \(message)")
  exit(1)
}
