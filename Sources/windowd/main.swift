// Copyright (C) 2026 Hovnatan Karapetyan. GPL-3.0: see LICENSE.
import AppKit
import WindowdCore

do {
  switch try Cli.parse(Array(CommandLine.arguments.dropFirst())) {
  case .help:
    print(Cli.usage)
  case .ask(let request, let json):
    Client.run(request, json: json)
  case .serve(let dwellSeconds, let logging, let verbose):
    if logging {
      log.keepFiles()
    }
    // AltTab's tracking is written for an app: its WindowServer events come
    // only to a process that runs NSApplication, and its code reads NSApp.
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let daemon = MainActor.assumeIsolated {
      let daemon = Daemon(dwellSeconds: dwellSeconds, verbose: verbose)
      daemon.start()
      return daemon
    }
    withExtendedLifetime(daemon) {
      application.run()
    }
  }
} catch let error as Cli.UsageError {
  FileHandle.standardError.write(Data("windowd: \(error)\n\(Cli.usage)\n".utf8))
  exit(64)
}
