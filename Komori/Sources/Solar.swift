import AppKit
import SwiftUI

/// Иконки Solar (iconify, MIT/CC BY 4.0) из SVG в Resources/Icons.
/// Правило дизайнера: неактивные — Linear, активные — Bold, в плеере — Bold Duotone.
enum SolarCache {
  private static var cache: [String: NSImage] = [:]

  static func image(_ name: String) -> NSImage {
    if let i = cache[name] { return i }
    let img: NSImage
    if let url = Res.url("Icons/\(name).svg"), let i = NSImage(contentsOf: url) {
      img = i
    } else {
      NSLog("Komori: нет иконки \(name)")
      img = NSImage(size: NSSize(width: 24, height: 24))
    }
    img.isTemplate = true
    cache[name] = img
    return img
  }
}

struct Solar: View {
  let name: String
  var size: CGFloat = 20
  var color: Color = .white

  init(_ name: String, size: CGFloat = 20, color: Color = .white) {
    self.name = name
    self.size = size
    self.color = color
  }

  var body: some View {
    Image(nsImage: SolarCache.image(name))
      .renderingMode(.template)
      .resizable()
      .interpolation(.high)
      .foregroundStyle(color)
      .frame(width: size, height: size)
  }
}
