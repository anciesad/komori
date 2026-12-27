public enum InteractionPolicy {
  public static func keep(pinned: Bool, age: Double, lifetime: Double) -> Bool {
    pinned || age < lifetime
  }

  public static func privatePanel(manual: Bool, automatic: Bool, mirrored: Bool) -> Bool {
    manual || (automatic && mirrored)
  }

  public static func passingAcross(dx: Double, dy: Double, milliseconds: Double) -> Bool {
    abs(dx) > 1.6 * abs(dy) && abs(dx) / max(1, milliseconds) > 0.32
  }

  public static func volumeStep(delta: Double, precise: Bool) -> Double {
    max(-0.0625, min(0.0625, delta * (precise ? 0.002 : 0.03125)))
  }
}

import Foundation

public enum ShelfStorage {
  public static func canDiscard(_ file: URL, in folder: URL, referenced: Set<String>) -> Bool {
    let path = file.standardizedFileURL
    return file.isFileURL && path.deletingLastPathComponent().path == folder.standardizedFileURL.path
      && path.lastPathComponent != "shelf.json" && !referenced.contains(path.path)
  }
}

/// Lock a trackpad gesture to its first deliberate axis, including its tail.
public struct CoverScroll {
  public enum Axis { case pending, horizontal, vertical }
  public private(set) var axis = Axis.pending
  private var x = 0.0, y = 0.0
  public init() {}
  public mutating func add(dx: Double, dy: Double) -> Double {
    if axis == .vertical { return dy }
    guard axis == .pending else { return 0 }
    x += dx
    y += dy
    guard max(abs(x), abs(y)) >= 6 else { return 0 }
    axis = abs(y) > 1.4 * abs(x) ? .vertical : .horizontal
    return axis == .vertical ? y : 0
  }
}
