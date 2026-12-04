import WindowdCore

/// AltTab's window tracking, started the way AltTab starts it: the calls of
/// `applicationDidFinishLaunching` and
/// `continueAppLaunchAfterPermissionsAreGranted` in AltTab/App.swift that are
/// about windows, in their order. Left out are its panels, menus, shortcuts,
/// input taps, licence and updater. When the submodule moves to a later
/// AltTab, compare the two again.
@MainActor
enum AltTabHost {
  private static var started = false

  static func start(verbose: Bool) {
    precondition(!started, "AltTab's tracking is started once")
    precondition(AXIsProcessTrusted(), "AltTab's tracking needs the Accessibility permission")
    started = true
    Logger.minLevel = verbose ? .debug : .warning
    Logger.setTap { level, line, _ in
      if level == .error {
        log.error("alttab \(line)")
      } else {
        log("alttab \(line)")
      }
    }
    BackgroundWork.preStart()
    WindowServerEvents.observe()
    AXUIElement.setGlobalTimeout()
    BackgroundWork.start()
    NSScreen.updatePreferred()
    Spaces.refresh()
    Screens.refresh()
    ScreensEvents.observe()
    ScreenLockEvents.observe()
    SleepWakeEvents.observe()
    NativeAppWindows.source.start()
    Applications.initialDiscovery()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      Applications.manuallyRefreshAllWindows()
    }
    WindowAttentionEvents.observe()
    AxObserverRegistry.shared.startRecoveryTicks()
  }
}
