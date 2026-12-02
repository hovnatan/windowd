import Foundation

/// What `windowd serve` was started with (Cli.swift has the arguments). Set
/// by main.swift before anything logs.
struct ServeOptions {
  var dwellSeconds = 0.0
  var logRoot = NSHomeDirectory() + "/Library/Logs/windowd"

  static var given = ServeOptions()
}
