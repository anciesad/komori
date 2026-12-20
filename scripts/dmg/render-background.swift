// Renders the DMG window background: scripts/dmg/background.tiff (1x + 2x).
// swift scripts/dmg/render-background.swift   (run from the repository root)
// Layout matches scripts/dmg/settings.py: a 640×360 window, icons at (180, 156) and (460, 156).
// The app icon already carries the bat, so the window is just black, the arrow and one line of text.
import AppKit

let W: CGFloat = 640, H: CGFloat = 360
let iconY: CGFloat = 156          // icon centre, from the top
let appX: CGFloat = 180, appsX: CGFloat = 460

func render(scale: CGFloat) -> NSBitmapImageRep {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = NSSize(width: W, height: H)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let ctx = NSGraphicsContext.current!.cgContext
  // Flip so y goes down, like Finder's icon positions.
  ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)

  // The island: pure black.
  NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

  // The arrow between the two icons: a soft line with a chevron, white 35 %.
  let c = NSColor.white.withAlphaComponent(0.35)
  ctx.setStrokeColor(c.cgColor); ctx.setLineWidth(2); ctx.setLineCap(.round); ctx.setLineJoin(.round)
  let x0 = appX + 84, x1 = appsX - 84
  ctx.move(to: CGPoint(x: x0, y: iconY)); ctx.addLine(to: CGPoint(x: x1, y: iconY))
  ctx.move(to: CGPoint(x: x1 - 9, y: iconY - 9)); ctx.addLine(to: CGPoint(x: x1, y: iconY)); ctx.addLine(to: CGPoint(x: x1 - 9, y: iconY + 9))
  ctx.strokePath()

  // The hint at the bottom (13 Medium, white 50 %: DS.Typo.body, DS.Ink.secondary).
  let text = "Drag Komori to Applications" as NSString
  let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    .foregroundColor: NSColor.white.withAlphaComponent(0.5),
  ]
  let ts = text.size(withAttributes: attrs)
  ctx.saveGState(); ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)
  text.draw(at: NSPoint(x: (W - ts.width) / 2, y: 48), withAttributes: attrs)
  ctx.restoreGState()

  NSGraphicsContext.restoreGraphicsState()
  return rep
}

let out = "scripts/dmg"
for (s, name) in [(1.0, "bg.png"), (2.0, "bg@2x.png")] {
  let data = render(scale: CGFloat(s)).representation(using: .png, properties: [:])!
  try! data.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
}
print("rendered \(out)/bg.png and bg@2x.png")
