// What AltTab's window tracking needs of the rest of AltTab, stood in for:
// its app object, the switcher's session and views, its settings, its
// thumbnails. The tracking files are built unchanged from the submodule
// (Package.swift lists them), so each name and signature here is the one
// they call. No switcher is ever up in a daemon, so the code these types
// serve compiles and does not run.
//
// AltTab's extensions reach windowd's own files in this module too: its
// String(_: FourCharCode) makes String(someWindowId) a four-letter code,
// so an id is written "\(id)".
//
// Copyright (C) 2026 Hovnatan Karapetyan. GPL-3.0: see LICENSE.
@_exported import Cocoa
@_exported import ObjCExceptionCatcher

enum ProPromptHost { static func cancelTransientPrompts() {} }
enum RefreshCausedBy { case refreshOnlyThumbnailsAfterShowUi, refreshUiAfterExternalEvent }
/// AltTab's app object. Its two calls out of the tracking code, "the open
/// switcher needs a redraw" and "the focus moved", are how the daemon learns
/// that something changed (Daemon.swift).
class App {
    static let name = "windowd"
    static let shared = NSApplication.shared
    static var changed: () -> Void = {}

    static func resetPreferencesDependentComponents() {}
    static func refreshOpenUiAfterExternalEvent(_ windows: [Window], windowRemoved: Bool = false, immediately: Bool = false) {
        changed()
    }
    static func requestPresentation(_ work: Repaint, for session: SwitcherSession, urgent: Bool = false) {}
    static func checkIfShortcutsShouldBeDisabled(_ activeWindow: Window?, _ activeApp: Application?) {
        changed()
    }
}
enum TrackpadEvents { static func reEnableTapIfNeeded() {} }
enum ScrollwheelEvents { static func reEnableTapIfNeeded() {} }
enum KeyboardEvents { static func reEnableTapIfNeeded() {} }
enum CursorEvents { static func reEnableTapIfNeeded() {} }

final class SwitcherSession {
    static var current: SwitcherSession? { nil }
    static var isActive: Bool { false }
    var shortcutIndex = 0
    var searchQuery = ""
    var gridIsPresented = false
    var panelBecameVisibleAt: TimeInterval?
    var selectedIndex = 0
    var selectedTarget: String?
    var hoveredIndex: Int?
    var hoveredTarget: String?
    var userPickedSelection = false
    var visibleWindowCountAtSummon: Int?
    var windowIdsAtSummon: Set<String>?
    var representativeByPid = [pid_t: String]()
    var cursorAtSummon: CGPoint?
    var pidUnderCursorAtSummon: pid_t??
    var removalFallback: SelectionRemovalFallback?
    var navigation = Navigation()
    struct Navigation {
        var rows = [[String]]()
        func neighbour(of id: String, row: Int, step: Int, allowWrap: Bool) -> String? { nil }
    }
    enum SelectionSource: Equatable { case keyboard, pointer(selects: Bool), catalogue }
    @discardableResult func select(index: Int, id: String, from source: SelectionSource) -> Bool { false }
    func clearHover() {}
    func performUserSelection(_ body: () -> Void) { body() }
    func hasPreviewFrame(_ wid: CGWindowID) -> Bool { false }
}

class TilesPanel {
    static var shared: NSPanel? { nil }
    static var windowIdSnapshot: CGWindowID? { nil }
    static let maxPossibleAppIconSize = NSSize(width: 128, height: 128)
}
enum TilesView {
    static var recycledViews: [TileView] { [] }
    static func growPoolToCoverWindows() {}
    static func tileDisplaying(_ window: Window) -> TileView? { nil }
}
final class TileView {
    var window_: Window?
    let thumbnail = Image()
    let appIcon = Image()
    final class Image {
        var isHidden = true
        var frame = CGRect.zero
        func releaseImage() {}
        func updateContents(_ contents: CALayerContents, _ size: NSSize) {}
    }
    let dockLabelIcon = Image()
    func updateDockLabelIcon(_ label: String?) {}
    static func thumbnailSize(_ imageSize: NSSize?, _ isWindowlessApp: Bool) -> NSSize { .zero }
}
enum Repaint { case selection, layout }
enum PreviewPanel {
    static var windowId: CGWindowID? { nil }
    static func clearIfShowing(_ wid: CGWindowID?) {}
    static func updateIfShowing(_ wid: CGWindowID?, _ contents: CALayerContents, _ area: CGRect?) {}
}
enum Search {
    static func normalizedQuery(_ query: String) -> String { query }
    static func matches(_ window: Window, query: String) -> Bool { true }
    static func relevance(for window: Window, query: String) -> Double { 0 }
}
enum ATShortcut { static var lastEventIsARepeat: Bool { false } }
enum KeyRepeatTimer { static var timerIsSuspended: Bool { true } }
enum MainThreadStall { static func step() {} }
enum StartupRecovery {
    static func shouldFail(_ control: Any) -> Bool { false }
    static func failed(_ control: Any) {}
}

enum ShowHowPreference { case show, hide, showAtTheEnd }
enum WindowOrderPreference { case recentlyFocused, recentlyCreated, alphabetical, space }
enum AppsToShowPreference { case all, active, nonActive, underCursor, appUnderCursor }
enum SpacesToShowPreference { case all, visible, nonVisible }
enum ScreensToShowPreference { case all, showingAltTab }
enum GroupTabsPreference { case singleWindow, separateWindows }
enum ShowOnScreenPreference { case active, includingMouse, includingMenubar }

enum Preferences {
    static let windowOrder: [WindowOrderPreference] = [.recentlyFocused]
    static func windowOrder(_ i: Int) -> WindowOrderPreference { .recentlyFocused }
    static let appsToShow: [AppsToShowPreference] = [.all]
    static let spacesToShow: [SpacesToShowPreference] = [.all]
    static let screensToShow: [ScreensToShowPreference] = [.all]
    static let showHiddenWindows: [ShowHowPreference] = [.show]
    static func showHiddenWindows(_ i: Int) -> ShowHowPreference { .show }
    static let showMinimizedWindows: [ShowHowPreference] = [.show]
    static func showMinimizedWindows(_ i: Int) -> ShowHowPreference { .show }
    static let showFullscreenWindows: [ShowHowPreference] = [.show]
    static let showWindowlessApps: [ShowHowPreference] = [.hide]
    static func showWindowlessApps(_ i: Int) -> ShowHowPreference { .hide }
    static func groupTabs(_ i: Int) -> GroupTabsPreference { .singleWindow }
    static func showsOneWindowPerApp(_ i: Int = 0) -> Bool { false }
    static let showOnScreen = ShowOnScreenPreference.active
    static let mouseHoverEnabled = false
    static let exceptions = [
        ExceptionEntry(bundleIdentifier: "com.apple.finder", hide: .whenNoOpenWindow, ignore: .none),
        ExceptionEntry(bundleIdentifier: "com.McAfee.McAfeeSafariHost", hide: .always, ignore: .none),
    ]
    static var finderShowsQuitMenuItem: Bool {
        UserDefaults(suiteName: "com.apple.Finder")?.bool(forKey: "QuitMenuItem") ?? false
    }
}
enum AppearanceThemePreference { case light, dark, system }
enum Symbols: String { case none = "" }
enum CALayerContents { case cgImage(CGImage?), pixelBuffer(CVPixelBuffer?) }
enum WindowThumbnails {
    static func previewSelectedIfNeeded() {}
    static func captureFocusedInBackground(_ window: Window) {}
    static func deferCaptureUntilRestoreEnds(_ window: Window) {}
    static func acceptCapture(_ window: Window, _ contents: CALayerContents) -> Bool { false }
}
enum WindowCaptureScreenshots {
    struct NoWindows { func withLock(_ body: (inout [SCWindowStandIn]) -> Void) {} }
    struct SCWindowStandIn { let windowID: CGWindowID }
    static let cachedSCWindows = NoWindows()
}
extension NSWindow { func centerInVisibleFrame(_ visible: CGRect) {} }
