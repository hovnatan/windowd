// windowd: every app's windows, on every Space, in the order they were last
// used, and any one of them brought forward. `windowd serve` is the daemon;
// the other commands ask it. README.md has the whole of it.
//
// Copyright (C) 2026 Hovnatan Karapetyan. GPL-3.0: see LICENSE.
import Foundation
import WindowdCore

do {
  switch try Cli.parse(Array(CommandLine.arguments.dropFirst())) {
  case .help:
    print(Cli.usage)
  case .ask(let request, let json):
    Client.run(request, json: json)
  case .serve(let dwellSeconds, let logRoot):
    ServeOptions.given.dwellSeconds = dwellSeconds
    if let logRoot {
      ServeOptions.given.logRoot = (logRoot as NSString).expandingTildeInPath
    }
    let daemon = Daemon()
    daemon.start()
    RunLoop.main.run()
  }
} catch let error as Cli.UsageError {
  FileHandle.standardError.write(Data("windowd: \(error)\n\(Cli.usage)\n".utf8))
  exit(64)
}
