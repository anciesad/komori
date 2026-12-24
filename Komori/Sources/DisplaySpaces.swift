import AppKit
import KomoriCore

/// The type of the space a display shows now (desktop or full screen). Private SkyLight API, read only:
/// if the functions are missing, the answer is nil and full screen is judged by the menu bar alone.
enum DisplaySpaces {
  private typealias Conn = @convention(c) () -> Int32
  private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?

  private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
  private static func sym<T>(_ n: String, _ t: T.Type) -> T? {
    guard let lib, let p = dlsym(lib, n) else { return nil }
    return unsafeBitCast(p, to: T.self)
  }
  private static let conn = sym("SLSMainConnectionID", Conn.self)
  private static let copy = sym("SLSCopyManagedDisplaySpaces", Copy.self)

  static func currentType(on screen: NSScreen) -> Int? {
    guard let conn, let copy, let list = copy(conn())?.takeRetainedValue() as? [[String: Any]] else { return nil }
    var uuid: String?
    if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
       let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
      uuid = CFUUIDCreateString(nil, u) as String?
    }
    return FullScreenRule.spaceType(in: list, display: uuid)
  }
}

extension NSScreen {
  var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
}
