import CoreGraphics
import Foundation

// Swift adaptation of perfect-freehand 1.2.0, Copyright (c) 2021 Stephen Ruiz Ltd.
// MIT license in LivingAtlas/Resources/perfect-freehand-LICENSE.txt.
// Version the brush separately from the saved points. Reopening an older board
// must not reinterpret all its handwriting with a different pressure curve.
enum PressureInk {
  private typealias V = SIMD2<Double>
  private struct Sample {
    var position: V
    var direction: V
    var pressure: Double
    var distance: Double
    var length: Double
  }

  private static func samples(_ raw: [CanvasSketchPoint], size: Double) -> [Sample] {
    guard let start = raw.first else { return [] }
    let origin = V(start.x, start.y)
    var result = [Sample(position: origin, direction: .zero, pressure: start.p ?? 0.25, distance: 0, length: 0)]
    result.reserveCapacity(raw.count)
    var length = 0.0
    // The two-point case still needs enough samples to produce a round stroke.
    let count = raw.count == 2 ? 5 : raw.count
    for i in 1..<count {
      let input = raw[min(i, raw.count - 1)]
      let previous = result[result.count - 1].position
      let target = V(input.x, input.y)
      let point = raw.count == 2 ? origin + (target - origin) * (Double(i) / 4) : target
      // streamline = 0.5. Pin the live endpoint to the actual pen position.
      let position = i == count - 1 ? point : previous + (point - previous) * 0.575
      let delta = previous - position
      let distance = hypot(delta.x, delta.y)
      if distance == 0 { continue }
      length += distance
      if result.count == 1 && i < count - 1 && length < size { continue }
      result.append(Sample(position: position, direction: delta / distance,
        pressure: raw.count == 2 ? 0.5 : (input.p ?? 0.5), distance: distance, length: length))
    }
    if result.count > 1 { result[0].direction = result[1].direction }
    return result
  }

  static func path(_ mark: CanvasSketchElement) -> CGPath {
    let path = CGMutablePath()
    let size = mark.strokeWidth * 4.25
    let nodes = samples(mark.points, size: size)
    guard let first = nodes.first, let last = nodes.last, size > 0 else { return path }
    let thinning = min(1, max(0, mark.thinning ?? 0.6))
    let simulate = !mark.points.contains { $0.p != nil }
    func pressure(_ node: Sample, after previous: Double) -> Double {
      guard simulate else { return min(1, max(0, node.pressure)) }
      let speed = min(1, node.distance / size)
      return previous + (1 - speed - previous) * (speed * 0.275)
    }
    func radius(_ p: Double) -> Double {
      if thinning == 0 { return size / 2 }
      return max(0.01, size * sin((0.5 + thinning * (p - 0.5)) * .pi / 2))
    }
    func normal(_ v: V) -> V { V(v.y, -v.x) }
    func dot(_ a: V, _ b: V) -> Double { a.x * b.x + a.y * b.y }
    func cg(_ p: V) -> CGPoint { CGPoint(x: p.x, y: p.y) }
    func rotate(_ v: V, _ halfTurns: Double) -> V {
      let a = halfTurns * (.pi + 0.0001)
      return v * cos(a) - normal(v) * sin(a)
    }
    var previous = nodes.prefix(10).reduce(first.pressure) { ($0 + pressure($1, after: $0)) / 2 }
    if nodes.count == 1 {
      let r = radius(pressure(first, after: previous))
      path.addEllipse(in: CGRect(x: first.position.x - r, y: first.position.y - r, width: r * 2, height: r * 2))
      return path
    }
    var left: [V] = [], right: [V] = []
    var priorDirection = first.direction
    var corner = false, r = 0.0
    let spacingSquared = size * size * 0.25
    for (i, node) in nodes.enumerated() {
      let end = i == nodes.count - 1
      if !end && last.length - node.length < 3 { continue }
      let p = pressure(node, after: previous)
      r = radius(p)
      let next = end ? node.direction : nodes[i+1].direction
      let alignment = end ? 1 : dot(node.direction, next)
      // Wind around a reversal instead of joining the two edges across the bend.
      if (!corner && dot(node.direction, priorDirection) < 0) || alignment < 0 {
        let offset = normal(priorDirection) * r
        for j in 0...13 {
          left.append(node.position - rotate(offset, Double(j) / 13))
          right.append(node.position + rotate(offset, -Double(j) / 13))
        }
        corner = alignment < 0
        continue
      }
      corner = false
      let offset = normal(next + (node.direction - next) * alignment) * r
      let a = node.position - offset, b = node.position + offset
      let da = a - (left.last ?? first.position), db = b - (right.last ?? first.position)
      if end || i <= 1 || dot(da, da) > spacingSquared { left.append(a) }
      if end || i <= 1 || dot(db, db) > spacingSquared { right.append(b) }
      previous = p
      priorDirection = node.direction
    }
    guard let startRight = right.first else { return path }
    let endOffset = -normal(last.direction) * r
    for j in 1...29 { left.append(last.position + rotate(endOffset, 3 * Double(j) / 29)) }
    left.append(contentsOf: right.reversed())
    for j in 1...13 { left.append(first.position + rotate(startRight - first.position, Double(j) / 13)) }
    // Smooth the same closed outline for the live canvas and the vector exports.
    path.move(to: cg(left[0]))
    for i in left.indices {
      let next = left[(i + 1) % left.count]
      path.addQuadCurve(to: cg((left[i] + next) / 2), control: cg(left[i]))
    }
    path.closeSubpath()
    return path
  }
}
