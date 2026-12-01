import SwiftUI

/// Geometry shared by editable cards and their cached navigation artwork.
enum BoardBranchGeometry {
  static func path(from a: CGRect, to b: CGRect, zoom: CGFloat, lane: Bool, figure: Bool) -> (Path, CGPoint) {
    var path = Path()
    let start: CGPoint
    let below = b.minY >= a.maxY
    let aligned = abs(a.minX - b.minX) <= 20 * zoom
    if below && aligned && !figure {
      let rail = min(a.minX, b.minX) - 8 * zoom
      start = CGPoint(x: a.minX, y: a.midY)
      path.move(to: start)
      path.addLine(to: CGPoint(x: rail, y: start.y))
      path.addLine(to: CGPoint(x: rail, y: b.midY))
      path.addLine(to: CGPoint(x: b.minX, y: b.midY))
    } else if below && (lane || aligned) {
      let end = CGPoint(x: b.midX, y: b.minY)
      let near = b.minY - a.maxY <= 32 * zoom
      start = near ? CGPoint(x: a.midX, y: a.maxY) : CGPoint(x: end.x, y: end.y - 10 * zoom)
      let midY = (start.y + end.y) / 2
      path.move(to: start)
      path.addLine(to: CGPoint(x: start.x, y: midY))
      path.addLine(to: CGPoint(x: end.x, y: midY))
      path.addLine(to: end)
    } else {
      let right = b.midX >= a.midX
      start = CGPoint(x: right ? a.maxX : a.minX, y: a.midY)
      let end = CGPoint(x: right ? b.minX : b.maxX, y: b.midY)
      let midX = (start.x + end.x) / 2
      path.move(to: start)
      path.addCurve(to: end, control1: CGPoint(x: midX, y: start.y),
        control2: CGPoint(x: midX, y: end.y))
    }
    return (path, start)
  }
}
