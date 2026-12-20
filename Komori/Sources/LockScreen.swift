import AppKit

/// Остров на экране блокировки (подход подсмотрен у утилит нотча, реализация своя):
/// отдельное пространство WindowServer с максимальным уровнем — окна в нём видны поверх экрана блокировки.
/// Частный API: функций нет — тихо ничего не делаем. Включается в настройках, по умолчанию выключено.
final class LockScreenSpace {
  static let shared = LockScreenSpace()

  private typealias Conn = @convention(c) () -> UInt32
  private typealias Create = @convention(c) (UInt32, Int, CFDictionary?) -> UInt64
  private typealias SetLevel = @convention(c) (UInt32, UInt64, Int) -> Void
  private typealias Show = @convention(c) (UInt32, CFArray) -> Void
  private typealias Windows = @convention(c) (UInt32, CFArray, CFArray) -> Void

  private static func sym<T>(_ n: String, _ t: T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) else { return nil } // RTLD_DEFAULT
    return unsafeBitCast(p, to: T.self)
  }
  private let conn = sym("_CGSDefaultConnection", Conn.self)
  private let create = sym("CGSSpaceCreate", Create.self)
  private let setLevel = sym("CGSSpaceSetAbsoluteLevel", SetLevel.self)
  private let show = sym("CGSShowSpaces", Show.self)
  private let add = sym("CGSAddWindowsToSpaces", Windows.self)
  private let remove = sym("CGSRemoveWindowsFromSpaces", Windows.self)

  private var space: UInt64?
  private var inside: Set<Int> = []

  private func ensureSpace() -> UInt64? {
    if let space { return space }
    guard let conn, let create, let setLevel, let show else { komoriLog("экран блокировки: нет частного API"); return nil }
    let c = conn()
    // Флаг 1 обязателен: иначе Finder рисует в этом пространстве значки рабочего стола.
    let s = create(c, 1, nil)
    setLevel(c, s, Int(Int32.max))
    show(c, [NSNumber(value: s)] as CFArray)
    space = s
    return s
  }

  /// Поставить окна острова в пространство над экраном блокировки или убрать оттуда.
  func apply(_ windows: [NSWindow], on: Bool) {
    guard let conn, let add, let remove else { return }
    if on {
      guard let s = ensureSpace() else { return }
      let new = windows.map(\.windowNumber).filter { !inside.contains($0) }
      guard !new.isEmpty else { return }
      add(conn(), new.map { NSNumber(value: $0) } as CFArray, [NSNumber(value: s)] as CFArray)
      inside.formUnion(new)
      komoriLog("экран блокировки: остров виден (\(new.count))")
    } else if let s = space, !inside.isEmpty {
      remove(conn(), inside.map { NSNumber(value: $0) } as CFArray, [NSNumber(value: s)] as CFArray)
      inside.removeAll()
      komoriLog("экран блокировки: остров убран")
    }
  }
}
