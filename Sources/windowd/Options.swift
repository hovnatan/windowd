import Foundation

/// windowd [--log-root <dir>]
///
///   --log-root <dir>   where each run's log directory goes; without it,
///                      ~/Library/Logs/windowd
enum Options {
  static let logRoot: String = {
    var root = NSHomeDirectory() + "/Library/Logs/windowd"
    var arguments = CommandLine.arguments.dropFirst()
    func usage(_ problem: String) -> Never {
      FileHandle.standardError.write(
        Data("windowd: \(problem)\nusage: windowd [--log-root <dir>]\n".utf8))
      exit(64)
    }
    while let argument = arguments.popFirst() {
      guard argument == "--log-root" else { usage("unknown argument \"\(argument)\"") }
      guard let value = arguments.popFirst(), !value.isEmpty else {
        usage("--log-root needs a directory")
      }
      root = (value as NSString).expandingTildeInPath
    }
    return root
  }()
}
