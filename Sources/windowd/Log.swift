import Foundation
import WindowdCore

final class EventLog {
  private var directory: String?
  private var day = ""
  private var file: String?
  private var handle: FileHandle?
  private let lock = NSLock()
  private let stamp: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
  }()

  func keepFiles() {
    lock.lock()
    defer { lock.unlock() }
    directory = (LogFiles.directory as NSString).expandingTildeInPath
  }

  var path: String? {
    lock.lock()
    defer { lock.unlock() }
    return file
  }

  func callAsFunction(_ text: String) {
    write(text, isError: false)
  }

  func error(_ text: String) {
    write("ERROR \(text)", isError: true)
  }

  private func write(_ text: String, isError: Bool) {
    lock.lock()
    defer { lock.unlock() }
    guard directory != nil || isError else { return }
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

let log = EventLog()

func die(_ message: String) -> Never {
  log.error(message)
  exit(1)
}
