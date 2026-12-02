import ApplicationServices
import Foundation

/// A window as accessibility describes it.
struct WindowFacts {
  var subrole: String?
  var title: String
  var isMinimized: Bool
  var isFullscreen: Bool
}

struct FoundWindow {
  let id: UInt32
  let element: AXUIElement
  let facts: WindowFacts
}

enum AxRead<Value> {
  case value(Value)
  case failed(AXError)
}

enum Ax {
  /// How long one call waits on an app. A hung app answers none, and each
  /// call to it takes this long.
  static let messagingTimeout: Float = 1.0

  /// What counts as a window to switch to. An app's panels, popovers and
  /// the helper surfaces Chrome and Electron keep have other subroles.
  static let windowSubroles: Set<String> = ["AXStandardWindow", "AXDialog"]

  private static let factNames =
    [kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute, "AXFullScreen"] as CFArray

  /// One round trip to the app for all four. An attribute the window lacks
  /// (a dialog has no AXMinimized) comes back as an error value in its place.
  static func facts(_ element: AXUIElement) -> AxRead<WindowFacts> {
    var values: CFArray?
    let error = AXUIElementCopyMultipleAttributeValues(
      element, factNames, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
    guard error == .success, let list = values as? [AnyObject], list.count == 4 else {
      return .failed(error == .success ? .failure : error)
    }
    return .value(
      WindowFacts(
        subrole: list[0] as? String,
        title: list[1] as? String ?? "",
        isMinimized: list[2] as? Bool ?? false,
        isFullscreen: list[3] as? Bool ?? false))
  }

  static func windowId(_ element: AXUIElement) -> UInt32? {
    var id: CGWindowID = 0
    return PrivateApi.windowIdOf(element, &id) == .success && id != 0 ? id : nil
  }

  static func element(_ parent: AXUIElement, _ attribute: String) -> AxRead<AXUIElement?> {
    var value: AnyObject?
    let error = AXUIElementCopyAttributeValue(parent, attribute as CFString, &value)
    if error == .noValue || error == .attributeUnsupported {
      return .value(nil)
    }
    guard error == .success else { return .failed(error) }
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return .value(nil) }
    return .value((value as! AXUIElement))
  }

  static func elements(_ parent: AXUIElement, _ attribute: String) -> AxRead<[AXUIElement]> {
    var value: AnyObject?
    let error = AXUIElementCopyAttributeValue(parent, attribute as CFString, &value)
    guard error == .success else { return .failed(error) }
    return .value(value as? [AXUIElement] ?? [])
  }

  /// The element numbered `number` in the app `pid`. The token is what
  /// AppKit apps hand out for theirs: pid, 0, "coco", the number (checked
  /// against a window's own token on macOS 27.2).
  static func element(pid: pid_t, number: UInt64) -> AXUIElement? {
    var token = Data(count: 20)
    token.withUnsafeMutableBytes { bytes in
      bytes.storeBytes(of: pid, toByteOffset: 0, as: Int32.self)
      bytes.storeBytes(of: 0x636f_636f, toByteOffset: 8, as: Int32.self)
      bytes.storeBytes(of: number, toByteOffset: 12, as: UInt64.self)
    }
    return PrivateApi.elementForToken(token as CFData)?.takeRetainedValue()
  }

  /// `element` as a window to list, if it is one.
  static func window(_ element: AXUIElement) -> FoundWindow? {
    guard case .value(let facts) = facts(element), let subrole = facts.subrole,
      windowSubroles.contains(subrole), let id = windowId(element)
    else { return nil }
    return FoundWindow(id: id, element: element, facts: facts)
  }
}

/// Finding an app's windows. Both run off the main thread: each call waits
/// on the app.
enum Discovery {
  /// An app numbers its accessibility elements as it hands them out, so a
  /// long-running one has windows far up: Chrome's were at 42, 78, 37,422
  /// and 45,234 to 45,364 on 2026-12-02, with 388 live elements below 45,408.
  /// The search goes on until this many numbers in a row name nothing, which
  /// costs 1.3 s an app on its own. A window further than that past the last
  /// live element is missed, until its Space is visited.
  static let scanGap: UInt64 = 100_000
  /// And no further than this, whatever is found: 26 s of an app's time.
  static let scanCap: UInt64 = 2_000_000

  /// The windows the app lists: those on the Space in view.
  static func listed(pid: pid_t) -> AxRead<[FoundWindow]> {
    switch Ax.elements(AXUIElementCreateApplication(pid), kAXWindowsAttribute) {
    case .failed(let error): return .failed(error)
    case .value(let elements): return .value(elements.compactMap(Ax.window))
    }
  }

  struct Scan {
    var windows: [FoundWindow] = []
    var seconds = 0.0
    /// The last element number that named something, and the last that named
    /// a window: how far up this app's windows are.
    var highestLive: UInt64 = 0
    var highestWindow: UInt64 = 0
    /// The app stopped answering at this element number.
    var gaveUpAt: UInt64?
    var hitCap = false
  }

  /// The app's windows on every Space, found by trying its element numbers.
  static func scanned(pid: pid_t) -> Scan {
    let started = Date()
    var scan = search(pid: pid)
    scan.seconds = Date().timeIntervalSince(started)
    return scan
  }

  private static func search(pid: pid_t) -> Scan {
    var scan = Scan()
    var seen = Set<UInt32>()
    var number: UInt64 = 0
    while number - scan.highestLive <= scanGap {
      guard number < scanCap else {
        scan.hitCap = true
        break
      }
      defer { number += 1 }
      guard let element = Ax.element(pid: pid, number: number) else { continue }
      switch Ax.facts(element) {
      case .failed(.invalidUIElement):
        continue
      case .failed(.cannotComplete):
        scan.gaveUpAt = number
        return scan
      case .failed:
        scan.highestLive = number
      case .value(let facts):
        scan.highestLive = number
        guard let subrole = facts.subrole, Ax.windowSubroles.contains(subrole),
          let id = Ax.windowId(element), seen.insert(id).inserted
        else { continue }
        scan.highestWindow = number
        scan.windows.append(FoundWindow(id: id, element: element, facts: facts))
      }
    }
    return scan
  }
}

/// What has the keyboard in an app.
enum FocusReading {
  case window(FoundWindow)
  /// The app has no window focused.
  case none
  /// Something that is no window to list: a panel, or the app itself, which
  /// is what every app answers while the screen is locked.
  case other
  case failed(AXError)

  static func read(pid: pid_t) -> FocusReading {
    let app = AXUIElementCreateApplication(pid)
    var focused: AXUIElement?
    for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
      switch Ax.element(app, attribute) {
      case .failed(let error): return .failed(error)
      case .value(let element):
        if let element {
          focused = element
        }
      }
      if focused != nil { break }
    }
    guard let focused else { return .none }
    guard let window = Ax.window(focused) else { return .other }
    return .window(window)
  }
}
