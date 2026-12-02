import CoreGraphics
import Foundation
import GRDB

public struct CanvasSketchPoint: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var p: Double?

  public init(x: Double, y: Double, p: Double? = nil) {
    self.x = x
    self.y = y
    self.p = p
  }

  public init(_ point: CGPoint, p: Double? = nil) {
    self.x = Double(point.x)
    self.y = Double(point.y)
    self.p = p
  }

  public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public struct CanvasSketchElement: Codable, Equatable, Identifiable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case freehand
    case rectangle
    case ellipse
    case arrow
    case text
  }

  public enum FillStyle: String, Codable, CaseIterable, Sendable {
    case none, solid, hachure
  }

  public var id: String
  public var kind: Kind
  public var points: [CanvasSketchPoint]
  public var ink: CanvasEdgeStyle.Ink
  public var strokeWidth: Double
  private var legacyFilled: Bool
  private enum CodingKeys: String, CodingKey {
    case id, kind, points, ink, strokeWidth, fillStyle, text, fontSize, seed, revision
    case legacyFilled = "filled"
  }
  public var filled: Bool {
    get { effectiveFill != .none }
    set { legacyFilled = newValue; fillStyle = nil }
  }
  public var fillStyle: FillStyle? {
    didSet { if let fillStyle { legacyFilled = fillStyle != .none } }
  }
  public var text: String?
  public var fontSize: Double?
  public var effectiveFill: FillStyle { fillStyle ?? (legacyFilled ? .solid : .none) }
  public var textSize: Double { max(1, fontSize ?? 17) }
  public var hatchWidth: Double { max(0.75, strokeWidth * 0.52) }
  public var seed: UInt64
  public var revision: Int

  public init(
    id: String = UUID().uuidString,
    kind: Kind,
    points: [CanvasSketchPoint],
    ink: CanvasEdgeStyle.Ink = .ink,
    strokeWidth: Double = 2.4,
    filled: Bool = false,
    fillStyle: FillStyle? = nil,
    text: String? = nil,
    fontSize: Double? = nil,
    seed: UInt64 = UInt64.random(in: 1...UInt64.max),
    revision: Int = 1
  ) {
    self.id = id
    self.kind = kind
    self.points = points
    self.ink = ink
    self.strokeWidth = strokeWidth
    self.legacyFilled = fillStyle.map { $0 != .none } ?? filled
    self.fillStyle = fillStyle
    self.fontSize = fontSize
    self.text = text
    self.seed = seed
    self.revision = revision
  }

  /// World coordinates for editing, excluding the rough outline and its stroke.
  public var geometryBounds: CGRect {
    guard let first = points.first else { return .null }
    if kind == .text { return CGRect(origin: first.cgPoint, size: textLayout.size) }
    var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
    for pt in points.dropFirst() {
      if pt.x < minX { minX = pt.x }
      if pt.x > maxX { maxX = pt.x }
      if pt.y < minY { minY = pt.y }
      if pt.y > maxY { maxY = pt.y }
    }
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }

  public var bounds: CGRect {
    if kind == .text { return geometryBounds }
    let pad = max(14.0, strokeWidth * 3.5 + (kind == .arrow ? 18.0 : 6.0))
    return geometryBounds.insetBy(dx: -pad, dy: -pad)
  }

  public var isValid: Bool {
    switch kind {
    case .text:
      return points.count == 1 && !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .freehand:
      return points.count >= 2
    case .rectangle, .ellipse, .arrow:
      guard let a = points.first, let b = points.last else { return false }
      return hypot(b.x - a.x, b.y - a.y) >= 6
    }
  }

  /// Fast AABB-pruned hit-test in world coordinates for the eraser tool.
  public func hitTest(worldPoint point: CGPoint, tolerance: CGFloat = 11) -> Bool {
    guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
    let tol = max(tolerance, CGFloat(strokeWidth) * 2.2)
    switch kind {
    case .text:
      return geometryBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    case .freehand:
      guard points.count >= 2 else { return false }
      for idx in 1..<points.count {
        if Self.distanceToSegment(point, points[idx - 1].cgPoint, points[idx].cgPoint) <= tol {
          return true
        }
      }
      return false
    case .rectangle:
      guard let a = points.first?.cgPoint, let b = points.last?.cgPoint else { return false }
      let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
      if effectiveFill != .none && rect.insetBy(dx: -tol, dy: -tol).contains(point) { return true }
      let outer = rect.insetBy(dx: -tol, dy: -tol)
      let inner = rect.insetBy(dx: tol, dy: tol)
      return outer.contains(point) && (inner.isNull || inner.width <= 0 || inner.height <= 0 || !inner.contains(point))
    case .ellipse:
      guard let a = points.first?.cgPoint, let b = points.last?.cgPoint else { return false }
      let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
      let rx = max(1, rect.width / 2), ry = max(1, rect.height / 2)
      let nx = (point.x - rect.midX) / rx
      let ny = (point.y - rect.midY) / ry
      let norm = hypot(nx, ny)
      if effectiveFill != .none && norm <= 1.0 + Double(tol) / Double(min(rx, ry)) { return true }
      let margin = Double(tol) / Double(max(8, min(rx, ry)))
      return abs(norm - 1.0) <= max(0.14, margin)
    case .arrow:
      guard let a = points.first?.cgPoint, let b = points.last?.cgPoint else { return false }
      return Self.distanceToSegment(point, a, b) <= tol + 4
    }
  }

  private static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let lenSq = dx * dx + dy * dy
    if lenSq < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
    let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    return hypot(p.x - proj.x, p.y - proj.y)
  }
}

/// Deterministic, Excalidraw/rough.js & perfect-freehand inspired vector geometry generator.
public enum CanvasSketchGeometry {
  public struct CompiledCG {
    public let stroke: CGPath
    public let fill: CGPath?
    public var hachure: CGPath? = nil
    public let isFilledRibbon: Bool
  }

  private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
      state &+= 0x9E3779B97F4A7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
      z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
      return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat {
      CGFloat(Double(next() >> 11) / Double(1 << 53))
    }
    mutating func signed(_ amplitude: CGFloat) -> CGFloat {
      (unit() * 2 - 1) * amplitude
    }
  }

  /// Light distance-based decimation to keep persisted strokes compact and smooth.
  public static func simplifyFreehand(_ raw: [CanvasSketchPoint], minStep: Double = 2.6) -> [CanvasSketchPoint] {
    guard raw.count > 2 else { return raw }
    var out: [CanvasSketchPoint] = [raw[0]]
    out.reserveCapacity(raw.count)
    for idx in 1..<(raw.count - 1) {
      let prev = out[out.count - 1]
      let curr = raw[idx]
      if hypot(curr.x - prev.x, curr.y - prev.y) >= minStep ||
        pressureChanged(from: prev, to: curr) || isPressureTurn(raw, at: idx, lastKept: prev) {
        out.append(curr)
      }
    }
    if let last = raw.last {
      let prev = out[out.count - 1]
      if hypot(last.x - prev.x, last.y - prev.y) >= 0.5 || pressureChanged(from: prev, to: last) {
        out.append(last)
      }
    }
    return out
  }

  private static func pressureChanged(from a: CanvasSketchPoint, to b: CanvasSketchPoint) -> Bool {
    guard let p = a.p, let q = b.p else { return a.p != b.p }
    return abs(p - q) >= 0.10
  }

  private static func isPressureTurn(_ points: [CanvasSketchPoint], at i: Int, lastKept: CanvasSketchPoint) -> Bool {
    guard let p = points[i].p, let last = lastKept.p, abs(p - last) >= 0.04,
          let before = points[i - 1].p, let after = points[i + 1].p else { return false }
    return (p - before) * (after - p) < 0
  }

  public static func compile(_ element: CanvasSketchElement) -> CompiledCG {
    switch element.kind {
    case .freehand:
      return compileFreehand(element)
    case .rectangle:
      return withHachure(compileRectangle(element), element)
    case .ellipse:
      return withHachure(compileEllipse(element), element)
    case .arrow:
      return compileArrow(element)
    case .text:
      return CompiledCG(stroke: CGMutablePath(), fill: nil, isFilledRibbon: false)
    }
  }

  /// Intersect each scanline with the ideal shape. Both endpoints and the bowed
  /// control point lie in the convex interior, including room for the round cap.
  private static func withHachure(_ outline: CompiledCG, _ element: CanvasSketchElement) -> CompiledCG {
    guard element.effectiveFill == .hachure else { return outline }
    let inset = element.hatchWidth / 2 + 1
    let box = element.geometryBounds.insetBy(dx: inset, dy: inset)
    guard !box.isEmpty else { return outline }
    let rx = box.width / 2, ry = box.height / 2
    let path = CGMutablePath()
    var rng = SplitMix64(seed: element.seed)
    for degrees: CGFloat in [-41, 49] {
      let radians = degrees * .pi / 180
      let dx = cos(radians), dy = sin(radians)
      let nx = -dy, ny = dx
      let span = abs(nx) * rx + abs(ny) * ry
      var offset = -span + rng.unit() * 8.5
      while offset < span {
        let px = nx * offset, py = ny * offset
        offset += 8.5 + rng.signed(0.45)
        let low, high: CGFloat
        if element.kind == .ellipse {
          // Substitute p + t*d in the unit ellipse equation.
          let a = pow(dx / rx, 2) + pow(dy / ry, 2)
          let b = px * dx / (rx * rx) + py * dy / (ry * ry)
          let c = pow(px / rx, 2) + pow(py / ry, 2) - 1
          let disc = b * b - a * c
          guard disc > 0 else { continue }
          low = (-b - sqrt(disc)) / a
          high = (-b + sqrt(disc)) / a
        } else {
          let x1 = (-rx - px) / dx, x2 = (rx - px) / dx
          let y1 = (-ry - py) / dy, y2 = (ry - py) / dy
          low = max(min(x1, x2), min(y1, y2))
          high = min(max(x1, x2), max(y1, y2))
        }
        guard high > low else { continue }
        let mid = (low + high) / 2
        let pull = 1 - rng.unit() * min(0.08, 1.5 / max(1, hypot(px + mid * dx, py + mid * dy)))
        path.move(to: CGPoint(x: box.midX + px + low * dx, y: box.midY + py + low * dy))
        path.addQuadCurve(to: CGPoint(x: box.midX + px + high * dx, y: box.midY + py + high * dy),
          control: CGPoint(x: box.midX + (px + mid * dx) * pull, y: box.midY + (py + mid * dy) * pull))
      }
    }
    var result = outline
    result.hachure = path
    return result
  }

  // MARK: - Freehand ribbon

  private static func compileFreehand(_ element: CanvasSketchElement) -> CompiledCG {
    let pts = element.points.map(\.cgPoint)
    guard pts.count >= 2 else {
      return CompiledCG(stroke: CGMutablePath(), fill: nil, isFilledRibbon: true)
    }
    let baseRadius = max(0.9, CGFloat(element.strokeWidth) * 0.68)
    let count = pts.count
    // Some drivers omit individual samples. Extend the nearest preceding
    // reading across a gap and use the first reading for a missing onset.
    let pressures: [Double]?
    if var last = element.points.lazy.compactMap(\.p).first {
      pressures = element.points.map { point in
        last = min(1, max(0.05, point.p ?? last))
        return last
      }
    } else {
      pressures = nil
    }
    var smoothed = pts
    // Gentle 1-pass Laplacian smoothing for silky curves while preserving endpoints
    if count >= 4 {
      for i in 1..<(count - 1) {
        smoothed[i] = CGPoint(
          x: pts[i - 1].x * 0.2 + pts[i].x * 0.6 + pts[i + 1].x * 0.2,
          y: pts[i - 1].y * 0.2 + pts[i].y * 0.6 + pts[i + 1].y * 0.2
        )
      }
    }

    var leftSide: [CGPoint] = []
    var rightSide: [CGPoint] = []
    leftSide.reserveCapacity(count)
    rightSide.reserveCapacity(count)

    var prevRadius = baseRadius * 0.68
    for i in 0..<count {
      let prev = smoothed[max(0, i - 1)]
      let curr = smoothed[i]
      let next = smoothed[min(count - 1, i + 1)]

      var tx = next.x - prev.x
      var ty = next.y - prev.y
      let tLen = hypot(tx, ty)
      if tLen > 0.0001 {
        tx /= tLen; ty /= tLen
      } else {
        tx = 1; ty = 0
      }
      let nx = -ty, ny = tx

      var taper: CGFloat = 1.0
      if i == 0 { taper = 0.48 }
      else if i == 1 && count > 4 { taper = 0.78 }
      else if i == count - 1 { taper = 0.36 }
      else if i == count - 2 && count > 4 { taper = 0.72 }

      let r: CGFloat
      if let pressures {
        let p = 0.2 * pressures[max(0, i - 1)] + 0.6 * pressures[i] + 0.2 * pressures[min(count - 1, i + 1)]
        r = baseRadius * (0.26 + 1.42 * pow(p, 0.72)) * (0.75 + 0.25 * taper)
      } else {
        let stepDist = i == 0 ? 4.0 : hypot(curr.x - prev.x, curr.y - prev.y)
        let velocityFactor = max(0.56, min(1.22, 1.24 - CGFloat(stepDist) / 42.0))
        let targetRadius = baseRadius * velocityFactor * taper
        r = prevRadius * 0.45 + targetRadius * 0.55
        prevRadius = r
      }

      leftSide.append(CGPoint(x: curr.x + nx * r, y: curr.y + ny * r))
      rightSide.append(CGPoint(x: curr.x - nx * r, y: curr.y - ny * r))
    }

    let outline = leftSide + rightSide.reversed()
    let path = CGMutablePath()
    if let first = outline.first, outline.count >= 3 {
      let mid0 = CGPoint(x: (outline.last!.x + first.x) * 0.5, y: (outline.last!.y + first.y) * 0.5)
      path.move(to: mid0)
      for i in 0..<outline.count {
        let p0 = outline[i]
        let p1 = outline[(i + 1) % outline.count]
        let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
        path.addQuadCurve(to: mid, control: p0)
      }
      path.closeSubpath()
    }
    return CompiledCG(stroke: path, fill: nil, isFilledRibbon: true)
  }

  // MARK: - Rough double-stroke hand-drawn rectangle

  private static func compileRectangle(_ element: CanvasSketchElement) -> CompiledCG {
    guard let a = element.points.first?.cgPoint, let b = element.points.last?.cgPoint else {
      return CompiledCG(stroke: CGMutablePath(), fill: nil, isFilledRibbon: false)
    }
    let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    var rng = SplitMix64(seed: element.seed)
    let minDim = min(rect.width, rect.height)
    let roughness = min(2.8, max(0.8, minDim * 0.016))

    let fillPath: CGPath?
    if element.effectiveFill == .solid {
      let radius = min(10, minDim * 0.14)
      fillPath = CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)
    } else {
      fillPath = nil
    }

    let stroke = CGMutablePath()
    let corners = [
      CGPoint(x: rect.minX, y: rect.minY),
      CGPoint(x: rect.maxX, y: rect.minY),
      CGPoint(x: rect.maxX, y: rect.maxY),
      CGPoint(x: rect.minX, y: rect.maxY),
    ]
    for pass in 0..<2 {
      let amp = pass == 0 ? roughness : roughness * 0.82
      for i in 0..<4 {
        let p0 = corners[i]
        let p1 = corners[(i + 1) % 4]
        addRoughSegment(to: stroke, from: p0, to: p1, amp: amp, overshoot: pass == 0 ? 1.8 : 1.0, rng: &rng)
      }
    }
    return CompiledCG(stroke: stroke, fill: fillPath, isFilledRibbon: false)
  }

  // MARK: - Rough double-pass hand-drawn ellipse

  private static func compileEllipse(_ element: CanvasSketchElement) -> CompiledCG {
    guard let a = element.points.first?.cgPoint, let b = element.points.last?.cgPoint else {
      return CompiledCG(stroke: CGMutablePath(), fill: nil, isFilledRibbon: false)
    }
    let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    var rng = SplitMix64(seed: element.seed)
    let cx = rect.midX, cy = rect.midY
    let rx = max(2, rect.width * 0.5), ry = max(2, rect.height * 0.5)
    let roughness = min(3.0, max(0.9, min(rx, ry) * 0.032))

    let fillPath: CGPath? = element.effectiveFill == .solid ? CGPath(ellipseIn: rect.insetBy(dx: 1, dy: 1), transform: nil) : nil

    let stroke = CGMutablePath()
    let steps = 28
    for pass in 0..<2 {
      let startAngle = rng.signed(0.25)
      let overlap: CGFloat = pass == 0 ? 0.14 : 0.08
      let rxOff = rx + rng.signed(roughness * 0.65)
      let ryOff = ry + rng.signed(roughness * 0.65)
      let cxOff = cx + rng.signed(roughness * 0.5)
      let cyOff = cy + rng.signed(roughness * 0.5)

      var ring: [CGPoint] = []
      ring.reserveCapacity(steps + 2)
      for s in 0...steps {
        let frac = CGFloat(s) / CGFloat(steps)
        let theta = startAngle + frac * (CGFloat.pi * 2 + overlap)
        let wobble = 1.0 + rng.signed(0.018)
        let px = cxOff + cos(theta) * rxOff * wobble
        let py = cyOff + sin(theta) * ryOff * wobble
        ring.append(CGPoint(x: px, y: py))
      }
      if let first = ring.first {
        stroke.move(to: first)
        for i in 1..<ring.count {
          let prev = ring[i - 1], curr = ring[i]
          let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
          stroke.addQuadCurve(to: mid, control: prev)
        }
        if let last = ring.last { stroke.addLine(to: last) }
      }
    }
    return CompiledCG(stroke: stroke, fill: fillPath, isFilledRibbon: false)
  }

  // MARK: - Hand-drawn bow-arc arrow

  private static func compileArrow(_ element: CanvasSketchElement) -> CompiledCG {
    guard let a = element.points.first?.cgPoint, let b = element.points.last?.cgPoint else {
      return CompiledCG(stroke: CGMutablePath(), fill: nil, isFilledRibbon: false)
    }
    var rng = SplitMix64(seed: element.seed)
    let dx = b.x - a.x, dy = b.y - a.y
    let len = max(1, hypot(dx, dy))
    let nx = -dy / len, ny = dx / len
    let bow = min(22, len * 0.065) * (rng.unit() > 0.5 ? 1 : -1)
    let mid = CGPoint(x: (a.x + b.x) * 0.5 + nx * bow, y: (a.y + b.y) * 0.5 + ny * bow)

    let stroke = CGMutablePath()
    // Primary shaft + subtle second ink pass
    for pass in 0..<2 {
      let jitter: CGFloat = pass == 0 ? 0.6 : 1.35
      let p0 = CGPoint(x: a.x + rng.signed(jitter), y: a.y + rng.signed(jitter))
      let p1 = CGPoint(x: b.x + rng.signed(jitter), y: b.y + rng.signed(jitter))
      let ctrl = CGPoint(x: mid.x + rng.signed(jitter * 1.4), y: mid.y + rng.signed(jitter * 1.4))
      stroke.move(to: p0)
      stroke.addQuadCurve(to: p1, control: ctrl)
    }

    // Tangent at arrow tip from quadratic curve control point -> endpoint
    let tanAngle = atan2(b.y - mid.y, b.x - mid.x)
    let headLen = min(22, max(11, len * 0.16))
    let spread: CGFloat = 0.44
    for side: CGFloat in [-1, 1] {
      let wingAngle = tanAngle + CGFloat.pi + side * spread + rng.signed(0.04)
      let wing = CGPoint(x: b.x + cos(wingAngle) * headLen, y: b.y + sin(wingAngle) * headLen)
      addRoughSegment(to: stroke, from: b, to: wing, amp: 0.75, overshoot: 0.4, rng: &rng)
    }
    return CompiledCG(stroke: stroke, fill: nil, isFilledRibbon: false)
  }

  private static func addRoughSegment(
    to path: CGMutablePath,
    from a: CGPoint,
    to b: CGPoint,
    amp: CGFloat,
    overshoot: CGFloat,
    rng: inout SplitMix64
  ) {
    let dx = b.x - a.x, dy = b.y - a.y
    let len = max(1, hypot(dx, dy))
    let ux = dx / len, uy = dy / len
    let nx = -uy, ny = ux
    let start = CGPoint(x: a.x - ux * overshoot + rng.signed(amp * 0.55), y: a.y - uy * overshoot + rng.signed(amp * 0.55))
    let end = CGPoint(x: b.x + ux * overshoot + rng.signed(amp * 0.55), y: b.y + uy * overshoot + rng.signed(amp * 0.55))
    let bow = rng.signed(min(3.5, amp * 1.15))
    let ctrl = CGPoint(
      x: (start.x + end.x) * 0.5 + nx * bow + rng.signed(amp * 0.4),
      y: (start.y + end.y) * 0.5 + ny * bow + rng.signed(amp * 0.4)
    )
    path.move(to: start)
    path.addQuadCurve(to: end, control: ctrl)
  }

  /// Converts a CGPath into a compact SVG `d` path string shifted by `offset`.
  public static func svgPathData(from cgPath: CGPath, offset: CGPoint = .zero) -> String {
    var commands: [String] = []
    func fmt(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
    cgPath.applyWithBlock { ptr in
      let el = ptr.pointee
      switch el.type {
      case .moveToPoint:
        let p = el.points[0]
        commands.append("M\(fmt(p.x + offset.x)) \(fmt(p.y + offset.y))")
      case .addLineToPoint:
        let p = el.points[0]
        commands.append("L\(fmt(p.x + offset.x)) \(fmt(p.y + offset.y))")
      case .addQuadCurveToPoint:
        let c = el.points[0], p = el.points[1]
        commands.append("Q\(fmt(c.x + offset.x)) \(fmt(c.y + offset.y)) \(fmt(p.x + offset.x)) \(fmt(p.y + offset.y))")
      case .addCurveToPoint:
        let c1 = el.points[0], c2 = el.points[1], p = el.points[2]
        commands.append("C\(fmt(c1.x + offset.x)) \(fmt(c1.y + offset.y)) \(fmt(c2.x + offset.x)) \(fmt(c2.y + offset.y)) \(fmt(p.x + offset.x)) \(fmt(p.y + offset.y))")
      case .closeSubpath:
        commands.append("Z")
      @unknown default:
        break
      }
    }
    return commands.joined(separator: " ")
  }
}

// MARK: - AtlasStore Persistence & Native Undo Integration

extension AtlasStore {
  public static let sketchesSettingsKey = "canvas.sketches.v1"
  private static var scopedSketchesKey: String { "canvas." + CanvasScope.id + ".sketches.v1" }

  public func canvasSketches() throws -> [CanvasSketchElement] {
    try canvasDatabase.read(Self.canvasSketches)
  }

  // Older projects displayed one shared sketch layer on every tab. Keep those
  // drawings visible until the user edits that tab, then copy on write.
  static func canvasSketches(_ db: Database) throws -> [CanvasSketchElement] {
    guard let raw = try String.fetchOne(db, sql: """
      SELECT value_json FROM workspace_settings WHERE key IN (?,?) ORDER BY key=? DESC LIMIT 1
      """, arguments: [scopedSketchesKey, sketchesSettingsKey, scopedSketchesKey]) else { return [] }
    return try JSONDecoder().decode([CanvasSketchElement].self, from: Data(raw.utf8))
  }

  public func saveCanvasSketches(_ sketches: [CanvasSketchElement], title: String) throws {
    try canvasDatabase.write { db in
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(sketches))
      try saveRegionBatch(db, edits, title: title)
    }
  }

  public func appendCanvasSketch(_ element: CanvasSketchElement) throws {
    guard element.isValid else { return }
    try canvasDatabase.write { db in
      var current = try Self.canvasSketches(db)
      current.append(element)
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(current))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.sketch)
    }
  }

  /// Compare the captured gesture baseline inside the database transaction so
  /// independent edits survive and a removed or concurrently edited mark stays intact.
  public func replaceCanvasSketch(_ original: CanvasSketchElement, with replacement: CanvasSketchElement) throws {
    guard original.id == replacement.id, replacement.isValid, original != replacement else { return }
    try canvasDatabase.write { db in
      var elements = try Self.canvasSketches(db)
      guard let index = elements.firstIndex(of: original) else { return }
      elements[index] = replacement
      elements[index].revision = original.revision + 1
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(elements))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.sketch)
    }
  }

  @discardableResult
  public func removeCanvasSketch(id: String) throws -> Bool {
    try removeCanvasSketches(ids: [id])
  }

  @discardableResult
  public func removeCanvasSketches(ids: Set<String>) throws -> Bool {
    try canvasDatabase.write { db in
      var current = try Self.canvasSketches(db)
      let before = current.count
      current.removeAll { ids.contains($0.id) }
      guard current.count != before else { return false }
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(current))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.eraseSketch)
      return true
    }
  }

  public func clearCanvasSketches() throws {
    try canvasDatabase.write { db in
      guard try !Self.canvasSketches(db).isEmpty else { return }
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON([CanvasSketchElement]()))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.clearSketch)
    }
  }
}
