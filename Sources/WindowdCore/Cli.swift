import Foundation

/// The command line: what was asked for, and how a reply is printed.
public enum Cli {
  public static let usage = """
    usage: windowd <command>

      serve [--dwell <seconds>] [--log]
                         run the daemon; install.sh has launchd do it
      list [--json]      every window, the most recently used first
      focus <id>         bring a window forward, switching to its Space
      status [--json]    the daemon's state
      rescan             search every app's windows again

    list, focus, status and rescan ask the daemon that runs. --json prints
    its reply as it came.

    The daemon keeps no log unless told to: --log has it write each action
    to ~/Library/Logs/windowd/<UTC day>.log, 30 days of them kept. What goes
    wrong is written to stderr either way.
    """

  public enum Command: Equatable {
    case serve(dwellSeconds: Double, log: Bool)
    case ask(Wire.Request, json: Bool)
    case help
  }

  public struct UsageError: Error, Equatable, CustomStringConvertible {
    public let description: String
  }

  /// `arguments` without the program's name.
  public static func parse(_ arguments: [String]) throws -> Command {
    var rest = arguments[...]
    guard let command = rest.popFirst() else {
      throw UsageError(description: "no command")
    }
    switch command {
    case "help", "--help", "-h":
      return .help
    case "serve":
      var dwellSeconds = 0.0
      var log = false
      while let option = rest.popFirst() {
        switch option {
        case "--dwell":
          guard let value = rest.popFirst(), let seconds = Double(value), seconds >= 0,
            seconds.isFinite
          else { throw UsageError(description: "--dwell needs seconds, 0 or more") }
          dwellSeconds = seconds
        case "--log":
          log = true
        default:
          throw UsageError(description: "serve: unknown argument \"\(option)\"")
        }
      }
      return .serve(dwellSeconds: dwellSeconds, log: log)
    case "list", "status", "rescan", "focus":
      var json = false
      var operands: [String] = []
      for argument in rest {
        if argument == "--json" {
          json = true
        } else if argument.hasPrefix("-") {
          throw UsageError(description: "\(command): unknown argument \"\(argument)\"")
        } else {
          operands.append(argument)
        }
      }
      let request: Wire.Request
      if command == "focus" {
        guard operands.count == 1, let id = UInt32(operands[0]), id > 0 else {
          throw UsageError(description: "focus needs one window id, as list prints them")
        }
        request = .focus(id)
      } else {
        guard operands.isEmpty else {
          throw UsageError(description: "\(command) takes no \"\(operands[0])\"")
        }
        request = command == "list" ? .list : command == "status" ? .status : .rescan
      }
      return .ask(request, json: json)
    default:
      throw UsageError(description: "unknown command \"\(command)\"")
    }
  }

  /// The windows as a table, the most recently used first:
  ///
  ///      ID  APP      STATE  TITLE
  ///   37705  Chrome   full   Inbox
  ///   21300  Ghostty         ~/work
  ///     111  Mail     min    Drafts
  public static func table(_ windows: [Wire.Window]) -> String {
    func state(_ window: Wire.Window) -> String {
      window.isMinimized ? "min" : window.isFullscreen ? "full" : ""
    }
    let rows =
      [["ID", "APP", "STATE", "TITLE"]]
      + windows.map { [String($0.id), $0.appName, state($0), $0.title] }
    let widths = (0..<3).map { column in rows.map { $0[column].count }.max() ?? 0 }
    func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
      let space = String(repeating: " ", count: max(0, width - text.count))
      return left ? space + text : text + space
    }
    return rows.map { row in
      let line =
        pad(row[0], widths[0], left: true) + "  " + pad(row[1], widths[1]) + "  "
        + pad(row[2], widths[2]) + "  " + row[3]
      return line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
    }.joined(separator: "\n")
  }

  public static func lines(_ status: Wire.Status) -> String {
    func ids(_ list: [UInt32]) -> String {
      list.isEmpty ? "none" : list.map(String.init).joined(separator: " ")
    }
    return [
      "pid: \(status.pid)",
      "accessibility permission: \(status.trusted ? "held" : "MISSING")",
      "dwell: \(status.dwellSeconds) s",
      "apps: \(status.apps), \(status.watched) watched",
      "windows: \(status.windows)",
      "searches running: \(status.scansRunning)",
      "app in front: \(status.frontPid.map { "pid \($0)" } ?? "none")",
      "current window: \(status.currentId.map(String.init) ?? "none")",
      "order kept: \(ids(status.committed))",
      "log: \(status.log ?? "off")",
    ].joined(separator: "\n")
  }
}
