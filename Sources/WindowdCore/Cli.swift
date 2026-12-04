import Foundation

public enum Cli {
  public static let usage = """
    usage: windowd <command>

      serve [--dwell <seconds>] [--log [--verbose]]
                         run the daemon; install.sh has launchd do it
      list [--json]      every window, the most recently used first
      focus <id>         bring a window forward, switching to its Space
      status [--json]    the daemon's state
      rescan             look over every app's windows again
      surfaces [--json]  every surface that could be a window, and whether
                         it is in the list

    All but serve ask the daemon that runs. --json prints its reply as it
    came.

    The daemon keeps no log unless told to: --log has it write each action
    to ~/Library/Logs/windowd/<UTC day>.log, 30 days of them kept. What goes
    wrong is written to stderr either way. --verbose adds AltTab's own lines
    (windowd tracks windows with AltTab's code), which carry window titles.
    """

  public enum Command: Equatable {
    case serve(dwellSeconds: Double, log: Bool, verbose: Bool)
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
      var verbose = false
      while let option = rest.popFirst() {
        switch option {
        case "--dwell":
          guard let value = rest.popFirst(), let seconds = Double(value), seconds >= 0,
            seconds.isFinite
          else { throw UsageError(description: "--dwell needs seconds, 0 or more") }
          dwellSeconds = seconds
        case "--log":
          log = true
        case "--verbose":
          verbose = true
        default:
          throw UsageError(description: "serve: unknown argument \"\(option)\"")
        }
      }
      guard log || !verbose else {
        throw UsageError(description: "--verbose adds to the log: it needs --log")
      }
      return .serve(dwellSeconds: dwellSeconds, log: log, verbose: verbose)
    case "list", "status", "rescan", "surfaces", "focus":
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
        switch command {
        case "list": request = .list
        case "status": request = .status
        case "surfaces": request = .surfaces
        default: request = .rescan
        }
      }
      return .ask(request, json: json)
    default:
      throw UsageError(description: "unknown command \"\(command)\"")
    }
  }

  public static func table(_ windows: [Wire.Window]) -> String {
    func state(_ window: Wire.Window) -> String {
      window.isMinimized ? "min" : window.isFullscreen ? "full" : ""
    }
    return columns(
      [["ID", "APP", "STATE", "TITLE"]]
        + windows.map { [String($0.id), $0.appName, state($0), $0.title] })
  }

  public static func table(_ surfaces: [Wire.SurfaceReport]) -> String {
    columns(
      [["ID", "APP", "SIZE", "LEVEL", "VERDICT", "TITLE"]]
        + surfaces.map {
          [
            String($0.id), $0.appName, "\($0.width)x\($0.height)", String($0.level), $0.verdict,
            $0.title ?? "",
          ]
        })
  }

  private static func columns(_ rows: [[String]]) -> String {
    let last = rows[0].count - 1
    let widths = (0..<last).map { column in rows.map { $0[column].count }.max() ?? 0 }
    func pad(_ text: String, _ width: Int, alignRight: Bool = false) -> String {
      let space = String(repeating: " ", count: max(0, width - text.count))
      return alignRight ? space + text : text + space
    }
    return rows.map { row in
      let line =
        (0..<last).map { pad(row[$0], widths[$0], alignRight: $0 == 0) }.joined(separator: "  ") + "  "
        + row[last]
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
      "apps: \(status.apps)",
      "windows: \(status.windows)",
      "still finding windows: \(status.searching ? "yes" : "no")",
      "app in front: \(status.frontPid.map { "pid \($0)" } ?? "none")",
      "current window: \(status.currentId.map(String.init) ?? "none")",
      "order kept: \(ids(status.committed))",
      "log: \(status.log ?? "off")",
    ].joined(separator: "\n")
  }
}
