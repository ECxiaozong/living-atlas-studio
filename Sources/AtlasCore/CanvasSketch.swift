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
    case diamond
    case line
    case arrow
    case text
  }

  public enum StrokeStyleKind: String, Codable, CaseIterable, Sendable {
    case solid, dashed, dotted
  }

  public enum FillStyle: String, Codable, CaseIterable, Sendable {
    case none, solid, hachure
  }

  public var problemGroupID: String?
  public var sessionID: String?
  public var createdAt: Date?
  // One diagram can consist of many primitives. Prep guides are not teaching activity.
  public var diagramID: String?
  public var isPreparationGuide: Bool?
  public var id: String
  public var kind: Kind
  public var points: [CanvasSketchPoint]
  public var ink: CanvasEdgeStyle.Ink
  public var roughness: Double?
  public var isHighlighter: Bool?
  public var thinning: Double?
  public var pressureInkVersion: Int?
  // Optional for boards created before per-stroke colors and opacity.
  public var strokeHex: String?
  public var strokeOpacity: Double?

  public static func validColor(_ hex: String) -> Bool {
    hex.utf8.count == 7 && hex.first == "#" && hex.dropFirst().allSatisfy(\.isHexDigit)
  }

  public var inkOpacity: Double {
    if let strokeOpacity { return min(1, max(0, strokeOpacity)) }
    if isHighlighter == true { return 0.34 }
    if kind == .freehand { return lectureInk == nil ? 0.92 : 1 }
    return kind == .text ? 1 : 0.9
  }

  public var lectureInk: String? {
    if let strokeHex, Self.validColor(strokeHex) { return strokeHex.uppercased() }
    if isHighlighter == true { return "#FFC47C" }
    guard thinning != nil || roughness == 0 else { return nil }
    switch ink {
    case .ink: return BlackboardSettings.inks[0]
    case .red: return BlackboardSettings.inks[1]
    case .green: return BlackboardSettings.inks[3]
    case .ocean: return BlackboardSettings.inks[2]
    case .brass: return BlackboardSettings.inks[4]
    default: return nil
    }
  }
  public var strokeWidth: Double
  public var fillInk: CanvasEdgeStyle.Ink?
  private var storedStyle: StrokeStyleKind?
  public var strokeStyle: StrokeStyleKind? {
    get { storedStyle ?? .solid }
    set { storedStyle = newValue == .solid ? nil : newValue }
  }
  public var dash: [CGFloat] {
    switch strokeStyle ?? .solid {
    case .solid: []
    case .dashed: [strokeWidth * 4, strokeWidth * 2.8]
    case .dotted: [0.01, strokeWidth * 2.6]
    }
  }
  public var isConnector: Bool { kind == .line || kind == .arrow }
  public var isShape: Bool { kind == .rectangle || kind == .ellipse || kind == .diamond }
  private var legacyFilled: Bool
  private enum CodingKeys: String, CodingKey {
    case problemGroupID, sessionID, createdAt, diagramID, isPreparationGuide
    case roughness, isHighlighter, thinning, pressureInkVersion, strokeHex, strokeOpacity
    case id, kind, points, ink, strokeWidth, fillStyle, text, fontSize, seed, revision
    case legacyFilled = "filled"
    case storedStyle = "strokeStyle"
    case fillInk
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
    strokeStyle: StrokeStyleKind? = nil,
    fillInk: CanvasEdgeStyle.Ink? = nil,
    text: String? = nil,
    fontSize: Double? = nil,
    seed: UInt64 = UInt64.random(in: 1...UInt64.max),
    revision: Int = 1, roughness: Double? = nil, isHighlighter: Bool? = nil, thinning: Double? = nil,
    problemGroupID: String? = nil, sessionID: String? = nil, createdAt: Date? = nil
  ) {
    self.problemGroupID = problemGroupID
    self.sessionID = sessionID
    self.createdAt = createdAt
    self.roughness = roughness
    self.isHighlighter = isHighlighter
    self.thinning = thinning
    self.id = id
    self.kind = kind
    self.points = points
    self.ink = ink
    self.strokeWidth = strokeWidth
    self.legacyFilled = fillStyle.map { $0 != .none } ?? filled
    self.fillStyle = fillStyle
    self.storedStyle = strokeStyle == .solid ? nil : strokeStyle
    self.fillInk = fillInk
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
    let box = geometryBounds.insetBy(dx: -pad, dy: -pad)
    return hasLabel ? box.union(labelBounds.insetBy(dx: -7, dy: -4)) : box
  }

  public var isValid: Bool {
    guard strokeHex.map(Self.validColor) != false, (0...1).contains(strokeOpacity ?? 1),
      strokeWidth.isFinite, strokeWidth > 0, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
    // A diagram's ticks and point markers can shrink below the gesture threshold
    // together. Reject degenerate geometry while allowing the whole group to scale.
    let minimumLength = diagramID == nil ? 6.0 : 0.05
    switch kind {
    case .text:
      return points.count == 1 && !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .freehand:
      return !points.isEmpty
    case .arrow, .line:
      guard let a = points.first else { return false }
      return points.dropFirst().contains { hypot($0.x - a.x, $0.y - a.y) >= minimumLength }
    case .rectangle, .ellipse, .diamond:
      guard let a = points.first, let b = points.last else { return false }
      return hypot(b.x - a.x, b.y - a.y) >= minimumLength
    }
  }

  /// Fast AABB-pruned hit-test in world coordinates for the eraser tool.
  public func hitTest(worldPoint point: CGPoint, tolerance: CGFloat = 11) -> Bool {
    guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
    if hasLabel && labelBounds.insetBy(dx: -tolerance - 6, dy: -tolerance - 3).contains(point) { return true }
    let tol = kind == .freehand ? tolerance + CGFloat(strokeWidth) / 2 : max(tolerance, CGFloat(strokeWidth) * 2.2)
    switch kind {
    case .text:
      return geometryBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    case .freehand:
      if points.count == 1, let a = points.first { return hypot(a.x - point.x, a.y - point.y) <= tol }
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
    case .diamond:
      let v = handles
      if effectiveFill != .none && containsDiamond(point) { return true }
      return v.indices.contains { Self.distanceToSegment(point, v[$0], v[($0 + 1) % 4]) <= tol }
    case .line, .arrow:
      return CanvasSketchGeometry.compile(self).stroke
        .copy(strokingWithWidth: 2 * (tol + 2), lineCap: .round, lineJoin: .round, miterLimit: 2).contains(point)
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
  public static func penLineEnd(_ point: CGPoint, from start: CGPoint) -> CGPoint {
    let dx = point.x - start.x, dy = point.y - start.y
    let angle = atan2(dy, dx)
    let step = CGFloat.pi / 4
    let nearest = (angle / step).rounded()
    guard abs(angle - nearest * step) <= .pi / 30 else { return point }
    switch abs(Int(nearest)) {
    case 0, 4: return CGPoint(x: point.x, y: start.y)
    case 2: return CGPoint(x: start.x, y: point.y)
    default:
      let distance = (abs(dx) + abs(dy)) / 2
      return CGPoint(x: start.x + (dx < 0 ? -distance : distance), y: start.y + (dy < 0 ? -distance : distance))
    }
  }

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

  public static func turnCosine(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y, ex = c.x - b.x, ey = c.y - b.y
    let length = hypot(dx, dy) * hypot(ex, ey)
    return length > 1e-8 ? (dx * ex + dy * ey) / length : 1
  }

  public static func sampleStep(zoom: CGFloat, final: Bool) -> Double {
    let scale = max(zoom, 0.001)
    return final ? max(0.45, 1.45 / scale) : max(0.35, 1.15 / scale)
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
        turnCosine(prev.cgPoint, curr.cgPoint, raw[idx + 1].cgPoint) < 0.82 ||
        pressureChanged(from: prev, to: curr) || isPressureTurn(raw, at: idx, lastKept: prev) {
        out.append(curr)
      }
    }
    if let last = raw.last {
      let prev = out[out.count - 1]
      if last != prev {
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
    if element.roughness == 0 && (element.isConnector || element.isShape) {
      let path = CGMutablePath(), b = element.geometryBounds
      switch element.kind {
      case .ellipse: path.addEllipse(in: b)
      case .rectangle: path.addRect(b)
      case .diamond:
        path.addLines(between: [CGPoint(x: b.midX, y: b.minY), CGPoint(x: b.maxX, y: b.midY),
          CGPoint(x: b.midX, y: b.maxY), CGPoint(x: b.minX, y: b.midY)])
        path.closeSubpath()
      default:
        let points = element.points.map(\.cgPoint)
        path.addLines(between: points)
        if element.kind == .arrow, let end = points.last, let prev = points.dropLast().last {
          let theta = atan2(end.y - prev.y, end.x - prev.x)
          let length = min(16, hypot(end.x - prev.x, end.y - prev.y) / 3)
          for angle in [theta - 0.42, theta + 0.42] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - length * cos(angle), y: end.y - length * sin(angle)))
          }
        }
      }
      let shape = CompiledCG(stroke: path, fill: element.isShape && element.effectiveFill == .solid ? path : nil, isFilledRibbon: false)
      return element.isShape ? withHachure(shape, element) : shape
    }
    switch element.kind {
    case .freehand:
      if element.isHighlighter == true {
        let path = CGMutablePath()
        path.addLines(between: element.points.map(\.cgPoint))
        if let start = element.points.first, element.geometryBounds.width + element.geometryBounds.height == 0 {
          path.addLine(to: CGPoint(x: start.x + 1, y: start.y))
        }
        return .init(stroke: path.copy(strokingWithWidth: element.strokeWidth, lineCap: .butt,
          lineJoin: .round, miterLimit: 2), fill: nil, isFilledRibbon: true)
      }
      if element.pressureInkVersion == 1 {
        return .init(stroke: PressureInk.path(element), fill: nil, isFilledRibbon: true)
      }
      return compileFreehand(element)
    case .rectangle, .diamond:
      return withHachure(compileRectangle(element), element)
    case .ellipse:
      return withHachure(compileEllipse(element), element)
    case .arrow, .line:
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
        if element.kind == .diamond {
          // A diamond in normalized coordinates is |x+y| <= 1 and |x-y| <= 1.
          var lo = -CGFloat.infinity, hi = CGFloat.infinity
          for sign: CGFloat in [-1, 1] {
            let a = px / rx + sign * py / ry, b = dx / rx + sign * dy / ry
            if abs(b) < 1e-10 {
              if abs(a) > 1 { hi = -.infinity }
              continue
            }
            let u = (-1 - a) / b, v = (1 - a) / b
            lo = max(lo, min(u, v)); hi = min(hi, max(u, v))
          }
          low = lo; high = hi
        } else if element.kind == .ellipse {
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

  private struct Sample {
    var point: CGPoint
    var radius: CGFloat
    var distance: CGFloat
  }

  private static func compileFreehand(_ element: CanvasSketchElement) -> CompiledCG {
    let path = CGMutablePath()
    func result() -> CompiledCG { .init(stroke: path, fill: nil, isFilledRibbon: true) }
    guard let first = element.points.first else { return result() }
    let base = max(0.9, CGFloat(element.strokeWidth) * 0.68)
    var input = [first], length: CGFloat = 0
    for sample in element.points.dropFirst() {
      let last = input[input.count - 1]
      let step = hypot(sample.x - last.x, sample.y - last.y)
      if step > 0.0001 {
        length += step
        input.append(sample)
      } else if let p = sample.p, p > (last.p ?? 0) { input[input.count - 1].p = p }
    }
    guard length >= max(1.6, element.strokeWidth * 0.65) else {
      var random = SplitMix64(seed: element.seed)
      let pressure = input.compactMap(\.p).max()
      let r = element.thinning.map { element.strokeWidth * 0.5 * (1 + $0 * ((pressure ?? 0.5) - 0.5)) }
        ?? (base * (pressure.map { 0.7 + 0.8 * $0 } ?? 1.12))
      let ry = r * (1 + random.signed(0.065))
      path.addEllipse(in: CGRect(x: first.x - r, y: first.y - ry, width: 2 * r, height: 2 * ry))
      return result()
    }

    // Filter only the displacement from the local chord. Keep corners and endpoints exact.
    let initial = input.lazy.compactMap(\.p).first
    let strength: CGFloat = initial == nil ? 0.42 : 0.24
    var pressure = initial ?? 0.72
    var nodes = [Sample]()
    var corners = Set<Int>()
    for i in input.indices {
      let a = input[max(i - 1, 0)].cgPoint, b = input[i].cgPoint
      let c = input[min(i + 1, input.count - 1)].cgPoint
      let cosine = turnCosine(a, b, c)
      var point = b
      if i > 0 && i + 1 < input.count {
        if cosine < 0.82 { corners.insert(i) }
        else {
          let weight = strength * min(1, (cosine - 0.82) / 0.12)
          let before = hypot(b.x - a.x, b.y - a.y), after = hypot(c.x - b.x, c.y - b.y)
          let t = before / (before + after)
          point.x += (a.x + (c.x - a.x) * t - b.x) * weight
          point.y += (a.y + (c.y - a.y) * t - b.y) * weight
        }
      }
      let radius: CGFloat
      if initial != nil {
        pressure = min(1, max(0, input[i].p ?? pressure))
        radius = base * (0.22 + 1.46 * pow(pressure, 0.85))
      } else {
        let target = 1 - min(1, hypot(b.x - a.x, b.y - a.y) / max(12, base * 9))
        pressure = 0.62 * pressure + 0.38 * target
        radius = base * (0.55 + 0.73 * pressure)
      }
      let adjusted = element.thinning.map { element.strokeWidth * 0.5 * (1 + $0 * (pressure - 0.5)) }
      nodes.append(Sample(point: point, radius: adjusted ?? radius, distance: 0))
    }

    // Cubic Hermite form of Catmull-Rom, with local tangent limits on uneven samples.
    var samples = [nodes[0]]
    let interval = max(1.5, base * 0.9)
    for i in 1..<nodes.count {
      let a = nodes[i - 1], b = nodes[i]
      let dx = b.point.x - a.point.x, dy = b.point.y - a.point.y
      let span = hypot(dx, dy)
      func tangent(_ j: Int) -> CGPoint {
        if j == 0 || j == nodes.count - 1 || corners.contains(j) { return CGPoint(x: dx, y: dy) }
        let u = nodes[j - 1].point, v = nodes[j + 1].point
        let scale = min(0.5, span / max(0.0001, hypot(v.x - u.x, v.y - u.y)))
        return CGPoint(x: (v.x - u.x) * scale, y: (v.y - u.y) * scale)
      }
      let u = tangent(i - 1), v = tangent(i)
      let steps = max(1, Int(min(4096, ceil(span / interval))))
      for j in 1...steps {
        let t = CGFloat(j) / CGFloat(steps), s = 1 - t
        let h = t * t * (3 - 2 * t), l = t * s * s, r = t * t * s
        let x = a.point.x + h * dx + l * u.x - r * v.x
        let y = a.point.y + h * dy + l * u.y - r * v.y
        let prev = samples[samples.count - 1]
        let step = hypot(x - prev.point.x, y - prev.point.y)
        if step > 1e-6 {
          samples.append(.init(point: CGPoint(x: x, y: y), radius: a.radius + (b.radius - a.radius) * h,
            distance: prev.distance + step))
        }
      }
    }
    guard samples.count > 1, let total = samples.last?.distance else { return result() }
    let startEase = min(total * 0.35, base * 3.2), endEase = min(total * 0.45, base * 5)
    for i in samples.indices {
      let s = samples[i].distance
      let entry = min(1, 0.42 + s / startEase)
      let flick = min(1, 0.2 + (total - s) / endEase)
      samples[i].radius *= entry * flick
    }
    appendRibbon(samples, to: path)
    return result()
  }

  // End and restart the rails at a tight pivot. Both caps have the same winding,
  // so reversals and overlapping strokes form a union under the nonzero fill rule.
  private static func appendRibbon(_ samples: [Sample], to path: CGMutablePath) {
    var right = [CGPoint]()
    func rail(_ i: Int, angle: CGFloat, scale: CGFloat = 1, start: Bool = false) {
      let s = samples[i], radius = s.radius * scale
      let x = -sin(angle) * radius, y = cos(angle) * radius
      let left = CGPoint(x: s.point.x + x, y: s.point.y + y)
      if start { path.move(to: left) } else { path.addLine(to: left) }
      right.append(CGPoint(x: s.point.x - x, y: s.point.y - y))
    }
    var start = 0
    func angle(_ i: Int) -> CGFloat {
      let a = samples[i].point, b = samples[i + 1].point
      return atan2(b.y - a.y, b.x - a.x)
    }
    func close(_ i: Int, _ direction: CGFloat) {
      let end = samples[i], begin = samples[start]
      path.addArc(center: end.point, radius: end.radius, startAngle: direction + .pi / 2,
                  endAngle: direction - .pi / 2, clockwise: true)
      for point in right.dropLast().reversed() { path.addLine(to: point) }
      let initial = angle(start) - .pi / 2
      path.addArc(center: begin.point, radius: begin.radius, startAngle: initial, endAngle: initial - .pi, clockwise: true)
      path.closeSubpath()
      right.removeAll(keepingCapacity: true)
    }
    var direction = angle(0)
    rail(0, angle: direction, start: true)
    for i in 1..<(samples.count - 1) {
      let next = angle(i)
      let turn = atan2(sin(next - direction), cos(next - direction))
      let step = min(samples[i].distance - samples[i - 1].distance, samples[i + 1].distance - samples[i].distance)
      if cos(turn) < -0.15 || samples[i].radius * abs(tan(turn / 2)) >= step * 0.48 {
        rail(i, angle: direction)
        close(i, direction)
        start = i
        rail(i, angle: next, start: true)
      } else {
        rail(i, angle: direction + turn / 2, scale: 1 / cos(turn / 2))
      }
      direction = next
    }
    rail(samples.count - 1, angle: direction)
    close(samples.count - 1, direction)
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
    if element.effectiveFill == .solid && element.kind == .diamond {
      let fill = CGMutablePath()
      fill.addLines(between: element.handles)
      fill.closeSubpath()
      fillPath = fill
    } else if element.effectiveFill == .solid {
      let radius = min(10, minDim * 0.14)
      fillPath = CGPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)
    } else {
      fillPath = nil
    }

    let stroke = CGMutablePath()
    let corners = element.handles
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

  // Each pass runs continuously through the waypoints, including across dash boundaries.
  private static func compileArrow(_ element: CanvasSketchElement) -> CompiledCG {
    let stroke = CGMutablePath()
    let points = element.points.map(\.cgPoint)
    guard points.count > 1, let b = points.last, let a = points.last(where: { $0 != b }) else {
      return CompiledCG(stroke: stroke, fill: nil, isFilledRibbon: false)
    }
    var rng = SplitMix64(seed: element.seed)
    for pass in 0..<2 {
      stroke.move(to: points[0])
      for i in 1..<points.count {
        let u = points[i - 1], v = points[i]
        let dx = v.x - u.x, dy = v.y - u.y, span = hypot(dx, dy)
        guard span > 0 else { continue }
        let offset = rng.signed(min(span / 30, pass == 0 ? 0.75 : 1.7))
        func control(_ j: Int, sign: CGFloat) -> CGPoint {
          let p = points[j]
          let a = points[max(0, j - 1)], b = points[min(points.count - 1, j + 1)]
          let distance = min(span, hypot(p.x - a.x, p.y - a.y) + hypot(p.x - b.x, p.y - b.y))
          let amount = sign * distance * 0.19 / max(1, hypot(b.x - a.x, b.y - a.y))
          let wobble = j == points.count - 1 ? 0 : offset
          return CGPoint(x: p.x + (b.x - a.x) * amount - dy / span * wobble,
                         y: p.y + (b.y - a.y) * amount + dx / span * wobble)
        }
        stroke.addCurve(to: v, control1: control(i - 1, sign: 1), control2: control(i, sign: -1))
      }
    }
    if element.kind == .arrow {
      let direction = atan2(b.y - a.y, b.x - a.x)
      let headLen = min(22, max(9, hypot(b.x - a.x, b.y - a.y) * 0.16))
      for side: CGFloat in [-1, 1] {
        let angle = direction + .pi + side * 0.44
        let wing = CGPoint(x: b.x + cos(angle) * headLen, y: b.y + sin(angle) * headLen)
        addRoughSegment(to: stroke, from: b, to: wing, amp: 0.75, overshoot: 0.4, rng: &rng)
      }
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
  static var scopedSketchesKey: String { "canvas." + CanvasScope.id + ".sketches.v1" }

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
    try appendCanvasSketches([element])
  }

  public func appendCanvasSketches(_ elements: [CanvasSketchElement]) throws {
    guard !elements.isEmpty, elements.allSatisfy(\.isValid) else { return }
    try canvasDatabase.write { db in
      var current = try Self.canvasSketches(db)
      current.append(contentsOf: elements)
      let edits = try BoardSpatialLayout.setting(db, key: Self.scopedSketchesKey, value: writingJSON(current))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.sketch)
    }
  }

  /// Compare the captured gesture baseline inside the database transaction so
  /// independent edits survive and a removed or concurrently edited mark stays intact.
  public func replaceCanvasSketch(_ original: CanvasSketchElement, with replacement: CanvasSketchElement) throws {
    try replaceCanvasSketches([original], with: [replacement])
  }

  public func replaceCanvasSketches(_ originals: [CanvasSketchElement], with replacements: [CanvasSketchElement]) throws {
    try canvasDatabase.write { db in
      var elements = try Self.canvasSketches(db)
      guard CanvasSketchElement.replace(originals, with: replacements, in: &elements) else { return }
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
