import ApplicationServices
import Foundation

/// The functions macOS has no public equivalent of. None has a header or a
/// promise to stay, so each is looked up by name and a missing one stops the
/// daemon at its start, naming it, instead of failing at the first switch.
///
///   _AXUIElementGetWindow              an accessibility window's WindowServer id
///   _AXUIElementCreateWithRemoteToken  an app's accessibility element by its
///                                      number, which reaches the windows on
///                                      other Spaces that AXWindows leaves out
///   GetProcessForPID                   the process serial number the next two take
///   _SLPSSetFrontProcessWithOptions    (SkyLight) bring a process forward on a
///                                      given window, switching to its Space
///   SLPSPostEventRecordTo              (SkyLight) make that window the key one
enum PrivateApi {
  typealias WindowIdOf = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
  typealias ElementForToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
  typealias ProcessForPid =
    @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
  typealias SetFrontProcess =
    @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
  typealias PostEventRecord =
    @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) ->
    CGError

  static let windowIdOf: WindowIdOf = symbol("_AXUIElementGetWindow")
  static let elementForToken: ElementForToken = symbol("_AXUIElementCreateWithRemoteToken")
  static let processForPid: ProcessForPid = symbol("GetProcessForPID")
  static let setFrontProcess: SetFrontProcess = symbol("_SLPSSetFrontProcessWithOptions")
  static let postEventRecord: PostEventRecord = symbol("SLPSPostEventRecordTo")

  static func requireAll() {
    _ = (windowIdOf, elementForToken, processForPid, setFrontProcess, postEventRecord)
  }

  private static func symbol<T>(_ name: String) -> T {
    // RTLD_DEFAULT: every image loaded, SkyLight among them through AppKit.
    guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
      die(
        "this macOS (\(ProcessInfo.processInfo.operatingSystemVersionString)) has no \(name), "
          + "which windowd is built on: see PrivateApi.swift for what it did and find its successor"
      )
    }
    return unsafeBitCast(address, to: T.self)
  }
}
