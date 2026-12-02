import Foundation

/// The daemon's event log: <log root>/<UTC start>_windowd/events.log, one
/// directory per run, a UTC-stamped line per action, written as it happens.
/// Window ids and bundle ids only, never a title.
final class EventLog {
  let path: String
  private let handle: FileHandle
  private let lock = NSLock()
  private let stamp: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  init(name: String, root: String) {
    let started = DateFormatter()
    started.dateFormat = "yyyyMMdd_HHmmss"
    started.timeZone = TimeZone(identifier: "UTC")
    started.locale = Locale(identifier: "en_US_POSIX")
    let directory = "\(root)/\(started.string(from: Date()))_\(name)"
    path = directory + "/events.log"
    do {
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      guard FileManager.default.createFile(atPath: path, contents: nil),
        let opened = FileHandle(forWritingAtPath: path)
      else {
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
      }
      handle = opened
    } catch {
      FileHandle.standardError.write(Data("\(name): no event log at \(path): \(error)\n".utf8))
      exit(1)
    }
  }

  func callAsFunction(_ message: String) {
    let line = Data("\(stamp.string(from: Date())) \(message)\n".utf8)
    lock.lock()
    handle.write(line)
    lock.unlock()
  }
}

let log = EventLog(name: "windowd", root: ServeOptions.given.logRoot)

/// What the daemon cannot go on from: logged, printed, and the exit status
/// launchd records.
func die(_ message: String) -> Never {
  log("ERROR \(message)")
  FileHandle.standardError.write(Data("windowd: \(message)\n".utf8))
  exit(1)
}
