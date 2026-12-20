import SwiftUI

/// Island shape: a straight top against the screen edge, concave "shoulders"
/// on both sides at the top and superellipse bottom corners (smoothing as in Figma, 60%).
/// The shape's rectangle is the island body; the shoulders are drawn outside it.
struct IslandShape: Shape {
  var radius: CGFloat
  var shoulder: CGFloat
  var smoothing: CGFloat = 0.6

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(radius, shoulder) }
    set {
      radius = newValue.first
      shoulder = newValue.second
    }
  }

  func path(in rect: CGRect) -> Path {
    let w = rect.width, h = rect.height
    let s = max(0, min(shoulder, h / 2))
    let budget = max(0, min(h - s, w / 2))
    let r = max(0, min(radius, budget))
    var p = Path()
    p.move(to: CGPoint(x: rect.minX - s, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX + s, y: rect.minY))
    if s > 0 {
      p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + s), control: CGPoint(x: rect.maxX, y: rect.minY))
    }
    squircleCorner(&p, vertex: CGPoint(x: rect.maxX, y: rect.maxY), u: CGVector(dx: 0, dy: 1), v: CGVector(dx: -1, dy: 0), radius: r, smoothing: smoothing, budget: budget, isFirst: false)
    squircleCorner(&p, vertex: CGPoint(x: rect.minX, y: rect.maxY), u: CGVector(dx: -1, dy: 0), v: CGVector(dx: 0, dy: -1), radius: r, smoothing: smoothing, budget: budget, isFirst: false)
    p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + s))
    if s > 0 {
      p.addQuadCurve(to: CGPoint(x: rect.minX - s, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
    }
    p.closeSubpath()
    return p
  }
}

/// One superellipse corner using Figma's algorithm (figma-squircle).
/// vertex is the corner point, u the direction of the incoming edge, v the outgoing one.
func squircleCorner(_ path: inout Path, vertex V: CGPoint, u: CGVector, v: CGVector, radius R: CGFloat, smoothing s0: CGFloat, budget: CGFloat, isFirst: Bool) {
  func world(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: V.x + x * u.dx + y * v.dx, y: V.y + x * u.dy + y * v.dy)
  }
  guard R > 0.01 else {
    if isFirst { path.move(to: V) } else { path.addLine(to: V) }
    return
  }
  var s = s0
  var p = (1 + s) * R
  if p > budget {
    s = max(0, min(s, budget / R - 1))
    p = min(p, budget)
  }
  let rad = { (deg: CGFloat) in deg * .pi / 180 }
  let arcMeasure = 90 * (1 - s)
  let arcLen = sin(rad(arcMeasure / 2)) * R * sqrt(2)
  let alpha = (90 - arcMeasure) / 2
  let p3p4 = R * tan(rad(alpha / 2))
  let beta = 45 * s
  let c = p3p4 * cos(rad(beta))
  let d = c * tan(rad(beta))
  let b = max(0, (p - arcLen - c - d) / 3)
  let a = 2 * b

  let start = world(-p, 0)
  if isFirst { path.move(to: start) } else { path.addLine(to: start) }
  let e1 = world(-p + a + b + c, d)
  path.addCurve(to: e1, control1: world(-p + a, 0), control2: world(-p + a + b, 0))
  let center = world(-R, R)
  let e2 = world(-d, p - a - b - c)
  let a1 = atan2(e1.y - center.y, e1.x - center.x)
  let a2 = atan2(e2.y - center.y, e2.x - center.x)
  var delta = a2 - a1
  while delta > .pi { delta -= 2 * .pi }
  while delta < -.pi { delta += 2 * .pi }
  path.addRelativeArc(center: center, radius: R, startAngle: Angle(radians: a1), delta: Angle(radians: delta))
  path.addCurve(to: world(0, p), control1: world(0, p - a - b), control2: world(0, p - a))
}
