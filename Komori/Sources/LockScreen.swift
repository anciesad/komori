import AppKit

/// The island on the lock screen (approach seen in other notch utilities, own implementation):
/// a separate WindowServer space at the "notification centre on the screen lock" level: windows in it show above the lock screen.
/// Private SkyLight API: if the functions are missing, quietly do nothing. Enabled in settings, off by default.
///
/// The first version asked for level Int32.max, read the space id as 64 bits (SkyLight returns 32) and only added
/// the window to the space without taking it out of its own: on macOS 27 nothing showed on the lock screen.
final class LockScreenSpace {
  static let shared = LockScreenSpace()

  /// kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock: above the lock screen (300), below boot progress (500).
  private static let level: Int32 = 400

  private typealias Conn = @convention(c) () -> Int32
  private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
  private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
  private typealias Show = @convention(c) (Int32, CFArray) -> Int32
  private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

  private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
  private static func sym<T>(_ n: String, _ t: T.Type) -> T? {
    guard let lib, let p = dlsym(lib, n) else { return nil }
    return unsafeBitCast(p, to: T.self)
  }
  private let conn = sym("SLSMainConnectionID", Conn.self)
  private let create = sym("SLSSpaceCreate", Create.self)
  private let setLevel = sym("SLSSpaceSetAbsoluteLevel", SetLevel.self)
  private let show = sym("SLSShowSpaces", Show.self)
  private let move = sym("SLSSpaceAddWindowsAndRemoveFromSpaces", Move.self)

  private var space: Int32?
  private var inside: Set<Int> = []
  /// Some island window lives in the lock-screen space: taking it back out means recreating the window.
  var active: Bool { !inside.isEmpty }

  private func ensureSpace() -> Int32? {
    if let space { return space }
    guard let conn, let create, let setLevel, let show else { komoriLog("lock screen: no private API"); return nil }
    let c = conn()
    // Flag 1 is required: otherwise Finder draws desktop icons in this space.
    let s = create(c, 1, 0)
    guard s != 0 else { komoriLog("lock screen: space not created"); return nil }
    _ = setLevel(c, s, Self.level)
    _ = show(c, [NSNumber(value: s)] as CFArray)
    space = s
    return s
  }

  /// Move the island's windows into the space above the lock screen. Turning it off is done by
  /// recreating the windows (AppDelegate), because a window taken out of every space shows nowhere.
  func apply(_ windows: [NSWindow], on: Bool) {
    guard on else { inside.subtract(windows.map(\.windowNumber)); return }
    guard let move, let conn, let s = ensureSpace() else { return }
    let new = windows.map(\.windowNumber).filter { !inside.contains($0) }
    guard !new.isEmpty else { return }
    // 7: take the windows out of all their current spaces.
    let err = move(conn(), s, new.map { NSNumber(value: $0) } as CFArray, 7)
    inside.formUnion(new)
    komoriLog("lock screen: island in space \(s) (\(new.count) windows, error \(err))")
  }
}
