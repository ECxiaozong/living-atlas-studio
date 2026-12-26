import Foundation

/// Parse once into a small postfix program. Evaluation never recurses or executes user code.
public struct MathExpression: Sendable {
  private enum Function: String, Sendable {
    case sin, cos, tan, abs, sqrt, ln, log, exp, floor, ceil

    func apply(_ a: Double) -> Double {
      switch self {
      case .sin: Foundation.sin(a)
      case .cos: Foundation.cos(a)
      case .tan: Swift.abs(Foundation.cos(a)) < 1e-14 ? .nan : Foundation.tan(a)
      case .abs: Swift.abs(a)
      case .sqrt: Foundation.sqrt(a)
      case .ln: Foundation.log(a)
      case .log: Foundation.log10(a)
      case .exp: Foundation.exp(a)
      case .floor: Foundation.floor(a)
      case .ceil: Foundation.ceil(a)
      }
    }
  }
  private enum Op: Sendable {
    case value(Double), x, negate, function(Function), binary(Character)
  }
  private let program: [Op]
  fileprivate let formula: String

  public func evaluate(at x: Double) -> Double? {
    guard x.isFinite else { return nil }
    var stack = [Double]()
    for op in program {
      let result: Double
      switch op {
      case .value(let n): result = n
      case .x: result = x
      case .negate: result = -stack.removeLast()
      case .function(let f): result = f.apply(stack.removeLast())
      case .binary(let symbol):
        let b = stack.removeLast(), a = stack.removeLast()
        switch symbol {
        case "+": result = a + b
        case "-": result = a - b
        case "*": result = a * b
        case "/": result = a / b
        default: result = pow(a, b)
        }
      }
      guard result.isFinite else { return nil }
      stack.append(result)
    }
    return stack.last
  }

  public static func parse(_ raw: String) throws -> MathExpression {
    guard raw.utf8.count <= 1024 else { throw AtlasStoreError.invalid(CoreL10n.Plot.complex) }
    let source = raw.folding(options: .widthInsensitive, locale: nil).lowercased()
      .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
      .replacingOccurrences(of: "−", with: "-")
      .replacing(#/^\s*(?:y|f\s*\(\s*x\s*\))\s*=\s*/#, with: "")
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !source.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Plot.empty) }
    guard source.count <= 256 else { throw AtlasStoreError.invalid(CoreL10n.Plot.complex) }
    var parser = Parser(input: Array(source))
    try parser.sum(0)
    guard parser.next == nil else { throw parser.syntax }
    return MathExpression(program: parser.code, formula: source)
  }

  private struct Parser {
    let input: [Character]
    var i = 0
    var code = [Op]()
    let syntax = AtlasStoreError.invalid(CoreL10n.Plot.syntax)
    var next: Character? { i < input.count ? input[i] : nil }

    mutating func spaces() { while next == " " { i += 1 } }
    mutating func take(_ symbol: Character) -> Bool {
      spaces()
      guard next == symbol else { return false }
      i += 1
      return true
    }

    mutating func sum(_ depth: Int) throws {
      try product(depth)
      while let c = next, c == "+" || c == "-" {
        i += 1
        try product(depth)
        code.append(.binary(c))
      }
    }

    mutating func product(_ depth: Int) throws {
      try unary(depth)
      while let c = next {
        let explicit = c == "*" || c == "/"
        guard explicit || c == "(" || c.isLetter else { return }
        if explicit { i += 1 }
        try unary(depth)
        code.append(.binary(explicit ? c : "*"))
      }
    }

    mutating func unary(_ depth: Int) throws {
      guard depth <= 32 else { throw AtlasStoreError.invalid(CoreL10n.Plot.complex) }
      if take("-") {
        try unary(depth + 1)
        code.append(.negate)
      } else if take("+") {
        try unary(depth + 1)
      } else {
        try atom(depth)
        if take("^") {
          try unary(depth + 1)
          code.append(.binary("^"))
        }
      }
      spaces()
    }

    mutating func atom(_ depth: Int) throws {
      guard let c = next else { throw syntax }
      if c.isNumber || c == "." {
        let start = i
        while next?.isNumber == true { i += 1 }
        if next == "." {
          i += 1
          while next?.isNumber == true { i += 1 }
        }
        guard let n = Double(String(input[start..<i])), n.isFinite else { throw syntax }
        code.append(.value(n))
      } else if take("(") {
        try sum(depth + 1)
        guard take(")") else { throw syntax }
      } else if c.isLetter {
        let start = i
        while next?.isLetter == true { i += 1 }
        let name = String(input[start..<i])
        switch name {
        case "x": code.append(.x)
        case "π", "pi": code.append(.value(.pi))
        case "e": code.append(.value(exp(1)))
        default:
          guard let f = Function(rawValue: name) else { throw AtlasStoreError.invalid(CoreL10n.Plot.function) }
          guard take("(") else { throw syntax }
          try sum(depth + 1)
          guard take(")") else { throw syntax }
          code.append(.function(f))
        }
      } else { throw syntax }
    }
  }
}

private func plotNumber(_ n: Double) -> String {
  if abs(n) < 1e-9 { return "0" }
  return String(format: "%.6g", locale: Locale(identifier: "en_US_POSIX"), n)
}

public struct MathPlotFeature: Equatable, Sendable {
  public enum Kind: Sendable { case yIntercept, root, localMax, localMin, intersection }
  public let kind: Kind
  public let x, y: Double
  public var label: String { "(\(plotNumber(x)), \(plotNumber(y)))" }

  public static func intersections(_ f: MathExpression, _ g: MathExpression,
    xRange: ClosedRange<Double>, yRange: ClosedRange<Double>) -> [Self] {
    let span = xRange.upperBound - xRange.lowerBound
    guard span.isFinite, span > 0, f.formula != g.formula else { return [] }
    func difference(_ x: Double) -> Double? {
      guard let a = f.evaluate(at: x), let b = g.evaluate(at: x), (a - b).isFinite else { return nil }
      return a - b
    }
    let count = 300
    let xs = (0...count).map { $0 == count ? xRange.upperBound : xRange.lowerBound + span * (Double($0) / Double(count)) }
    let ds = xs.map(difference)
    var hits = [Self]()
    func record(_ x: Double) {
      // A bracket can converge on a jump or a pole. Require actual agreement,
      // and reject isolated samples between two wildly different branches.
      guard let a = f.evaluate(at: x), let b = g.evaluate(at: x),
        abs(a - b) < 1e-9, yRange.contains(a),
        !hits.contains(where: { abs($0.x - x) < 1e-7 }) else { return }
      let probe = max(span * 1e-10, x.ulp * 4)
      for t in [x - probe, x + probe] where xRange.contains(t) {
        if let u = f.evaluate(at: t), let v = g.evaluate(at: t),
           max(abs(u - a), abs(v - b)) > max(1, abs(a)) { return }
      }
      hits.append(Self(kind: .intersection, x: x, y: a))
    }
    for i in xs.indices {
      guard let d = ds[i] else { continue }
      if d == 0 {
        // An interval of coincident curves has no isolated intersection.
        if (i == 0 || ds[i - 1] != 0) && (i == count || ds[i + 1] != 0) { record(xs[i]) }
        continue
      }
      guard i > 0, let left = ds[i - 1], left != 0 else { continue }
      var lo = xs[i - 1], hi = xs[i]
      if left.sign != d.sign {
        for _ in 0..<56 {
          let mid = lo + (hi - lo) / 2
          guard let value = difference(mid) else { break }
          if value == 0 { lo = mid; hi = mid; break }
          if value.sign == left.sign { lo = mid } else { hi = mid }
        }
        record(lo + (hi - lo) / 2)
      } else if i < count, let right = ds[i + 1], right.sign == d.sign,
                abs(left) > abs(d), abs(d) <= abs(right) {
        // Tangencies do not change sign. Bisect around the minimum of |f-g|.
        hi = xs[i + 1]
        for _ in 0..<48 {
          let mid = lo + (hi - lo) / 2, quarter = (hi - lo) / 4
          guard let a = difference(mid - quarter), let b = difference(mid + quarter) else { break }
          if abs(a) < abs(b) { hi = mid } else { lo = mid }
        }
        record(lo + (hi - lo) / 2)
      }
    }
    return hits
  }

  public static func analyze(_ expr: MathExpression, xRange: ClosedRange<Double>,
                             yRange: ClosedRange<Double>) -> [Self] {
    let span = xRange.upperBound - xRange.lowerBound
    let height = yRange.upperBound - yRange.lowerBound
    guard span.isFinite, height.isFinite, span > 0, height > 0 else { return [] }
    var features = [Self]()
    func add(_ kind: Kind, _ x: Double, _ y: Double) {
      guard features.count < 8, xRange.contains(x), yRange.contains(y),
        !features.contains(where: { abs($0.x - x) < span * 1e-5 && abs($0.y - y) < height * 1e-5 })
      else { return }
      features.append(Self(kind: kind, x: x, y: y))
    }
    if xRange.contains(0), let y = expr.evaluate(at: 0) { add(.yIntercept, 0, y) }
    let count = 480
    let xs = (0...count).map { $0 == count ? xRange.upperBound : xRange.lowerBound + span * (Double($0) / Double(count)) }
    let ys = xs.map(expr.evaluate)
    let tolerance = min(1e-7, height * 1e-8)
    for i in xs.indices {
      guard features.count < 8, let y = ys[i] else { continue }
      if y == 0 {
        let left = i > 0 ? ys[i - 1] : nil
        let right = i < count ? ys[i + 1] : nil
        if left != 0 && right != 0 { add(.root, xs[i], 0) }
      }
      guard i > 0, let prev = ys[i - 1] else { continue }
      if y.sign != prev.sign, y != 0, prev != 0 {
        var a = xs[i - 1], b = xs[i]
        for _ in 0..<52 {
          let mid = a + (b - a) / 2
          guard let v = expr.evaluate(at: mid) else { break }
          if v == 0 { a = mid; b = mid; break }
          if v.sign == prev.sign { a = mid } else { b = mid }
        }
        // A sign change at a pole is not a root.
        let root = a + (b - a) / 2
        if let value = expr.evaluate(at: root), abs(value) <= tolerance { add(.root, root, 0) }
      }
      guard i < count, let next = ys[i + 1] else { continue }
      let minimum = prev > y && y <= next
      guard minimum || (prev < y && y >= next), y != next || (i + 2 <= count && ys[i + 2] != y) else { continue }
      var a = xs[i - 1], b = xs[i + 1]
      for _ in 0..<48 {
        let step = (b - a) * 0.3819660112501051
        guard let l = expr.evaluate(at: a + step), let r = expr.evaluate(at: b - step) else { break }
        if (l < r) == minimum { b -= step } else { a += step }
      }
      let x = a + (b - a) / 2
      guard let v = expr.evaluate(at: x) else { continue }
      if abs(v) <= tolerance { add(.root, x, 0) }
      add(minimum ? .localMin : .localMax, x, v)
    }
    return features
  }
}

public struct FunctionCurveSpec: Equatable, Identifiable, Sendable {
  public var id: UUID
  public var formula: String
  public var ink: CanvasEdgeStyle.Ink

  public init(id: UUID = UUID(), formula: String, ink: CanvasEdgeStyle.Ink = .ocean) {
    self.id = id
    self.formula = formula
    self.ink = ink
  }
}

public struct FunctionPlotSpec: Equatable, Sendable {
  public var curves: [FunctionCurveSpec]
  public var xMin, xMax, yMin, yMax, size: Double
  public var showFeatures: Bool

  public var formula: String {
    get { curves.first?.formula ?? "" }
    set {
      if curves.isEmpty { curves.append(.init(formula: newValue)) }
      else { curves[0].formula = newValue }
    }
  }
  public var ink: CanvasEdgeStyle.Ink {
    get { curves.first?.ink ?? .ocean }
    set {
      if curves.isEmpty { curves.append(.init(formula: "", ink: newValue)) }
      else { curves[0].ink = newValue }
    }
  }

  public init(formula: String, xMin: Double = -5, xMax: Double = 5, yMin: Double = -5, yMax: Double = 5,
              size: Double = 380, showFeatures: Bool = true, ink: CanvasEdgeStyle.Ink = .ocean) {
    self.init(curves: [.init(formula: formula, ink: ink)], xMin: xMin, xMax: xMax, yMin: yMin,
              yMax: yMax, size: size, showFeatures: showFeatures)
  }

  public init(curves: [FunctionCurveSpec], xMin: Double = -5, xMax: Double = 5, yMin: Double = -5,
              yMax: Double = 5, size: Double = 380, showFeatures: Bool = true) {
    self.curves = curves
    self.xMin = xMin
    self.xMax = xMax
    self.yMin = yMin
    self.yMax = yMax
    self.size = size
    self.showFeatures = showFeatures
  }
}

extension BlackboardGuides {
  public static func functionPlot(_ spec: FunctionPlotSpec, origin: CGPoint) throws
    -> (marks: [CanvasSketchElement], features: [MathPlotFeature]) {
    let curves = try spec.curves.lazy.filter { !$0.formula.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      .prefix(3).map { (expr: try MathExpression.parse($0.formula), ink: $0.ink) }
    guard !curves.isEmpty else { throw AtlasStoreError.invalid(CoreL10n.Plot.empty) }
    let w = spec.xMax - spec.xMin, h = spec.yMax - spec.yMin, size = spec.size
    guard w > 0, h > 0, w.isFinite, h.isFinite, (60...6000).contains(size),
          origin.x.isFinite, origin.y.isFinite else { throw AtlasStoreError.invalid(CoreL10n.Plot.range) }
    let xr = spec.xMin...spec.xMax, yr = spec.yMin...spec.yMax
    let id = UUID().uuidString
    var marks = [CanvasSketchElement]()
    func point(_ x: Double, _ y: Double) -> CGPoint {
      CGPoint(x: origin.x + (x - spec.xMin) / w * size, y: origin.y + (spec.yMax - y) / h * size)
    }
    func line(_ a: CGPoint, _ b: CGPoint, arrow: Bool = false) {
      marks.append(.init(kind: arrow ? .arrow : .line, points: [.init(a), .init(b)],
        strokeWidth: arrow ? 1.4 : 1, roughness: 0))
    }
    var occupied = [CGRect]()
    var obstacles = [CGRect]()
    func label(_ text: String, at p: CGPoint, font: Double = 13, ink: CanvasEdgeStyle.Ink = .ink,
               offsets: [CGPoint] = [.zero]) {
      var mark = CanvasSketchElement(kind: .text, points: [.init(p)], ink: ink, text: text, fontSize: font, roughness: 0)
      let box = mark.geometryBounds
      var candidate: CGRect?
      for offset in offsets {
        let x = p.x + offset.x - (offset.x < 0 ? box.width : 0)
        let y = p.y + offset.y - (offset.y < 0 ? box.height : 0)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: box.size)
        if occupied.contains(where: { $0.intersects(frame) }) { continue }
        if candidate == nil { candidate = frame }
        if !obstacles.contains(where: { $0.intersects(frame) }) {
          candidate = frame
          break
        }
      }
      guard let frame = candidate else { return }
      occupied.append(frame.insetBy(dx: -3, dy: -2))
      mark.points = [.init(frame.origin)]
      marks.append(mark)
    }
    let zero = point(max(spec.xMin, min(0, spec.xMax)), max(spec.yMin, min(0, spec.yMax)))
    let right = origin.x + size, bottom = origin.y + size
    line(.init(x: origin.x, y: zero.y), .init(x: right, y: zero.y), arrow: true)
    line(.init(x: zero.x, y: bottom), .init(x: zero.x, y: origin.y), arrow: true)
    var legendY = origin.y - 16
    for i in curves.indices.reversed() {
      let prefix = curves.count == 1 ? "y" : ["y₁", "y₂", "y₃"][i]
      label(prefix + " = " + curves[i].expr.formula, at: .init(x: right, y: legendY), font: 17,
        ink: curves[i].ink, offsets: [.init(x: -1, y: -1)])
      if let frame = occupied.last { legendY = frame.minY - 4 }
    }
    label("x", at: .init(x: right + 8, y: zero.y - 9), font: 15)
    label("y", at: .init(x: zero.x + 8, y: origin.y), font: 15)
    if xr.contains(0), yr.contains(0) {
      label("O", at: zero, offsets: [.init(x: -6, y: 5), .init(x: 6, y: -5)])
    }
    for i in 0...10 {
      let t = Double(i) / 10
      let x = origin.x + size * t, y = bottom - size * t
      if abs(x - zero.x) > 4 {
        line(.init(x: x, y: zero.y - 4), .init(x: x, y: zero.y + 4))
        if i == 0 || i == 10 || i == 5 {
          label(plotNumber(spec.xMin + w * t), at: .init(x: x - 4, y: zero.y + 7))
        }
      }
      if abs(y - zero.y) > 4 {
        line(.init(x: zero.x - 4, y: y), .init(x: zero.x + 4, y: y))
        if i == 0 || i == 10 || i == 5 {
          label(plotNumber(spec.yMin + h * t), at: .init(x: zero.x, y: y - 8), offsets: [.init(x: -8, y: 0)])
        }
      }
    }

    for (expr, ink) in curves {
      // Clip each edge independently so leaving and re-entering the viewport never joins two branches.
      var path = [CanvasSketchPoint]()
      func finish() {
        if path.count > 1 {
          marks.append(.init(kind: .freehand, points: path, ink: ink, strokeWidth: 2.2, roughness: 0, thinning: 0))
        }
        path = []
      }
      var previous: (Double, Double)?
      for i in 0...240 {
        let x = i == 240 ? spec.xMax : spec.xMin + w * (Double(i) / 240)
        guard let y = expr.evaluate(at: x) else { finish(); previous = nil; continue }
        defer { previous = (x, y) }
        guard let (a, b) = previous else { continue }
        guard abs(y - b) <= h * 0.4, min(y, b) <= spec.yMax, max(y, b) >= spec.yMin,
              let mid = expr.evaluate(at: a + (x - a) / 2),
              abs(mid - b) <= h * 0.4, abs(mid - y) <= h * 0.4 else { finish(); continue }
        // A step can be small relative to a tall viewport. Across a pole the
        // midpoint falls outside the two samples even when the jump fits on screen.
        if y != b && (mid == y || mid == b ||
            (y.sign != b.sign && (mid < min(b, y) || mid > max(b, y)))) {
          finish()
          continue
        }
        func clipped(_ value: Double, _ at: Double) -> CanvasSketchPoint {
          if yr.contains(value) { return .init(point(at, value)) }
          let edge = value < spec.yMin ? spec.yMin : spec.yMax
          return .init(point(a + (x - a) * ((edge - b) / (y - b)), edge))
        }
        if path.isEmpty { path.append(clipped(b, a)) }
        let end = clipped(y, x)
        if path.last != end { path.append(end) }
        if !yr.contains(y) { finish() }
      }
      finish()
    }

    var annotations = [(feature: MathPlotFeature, ink: CanvasEdgeStyle.Ink)]()
    func annotate(_ feature: MathPlotFeature, _ ink: CanvasEdgeStyle.Ink) {
      guard !annotations.contains(where: {
        abs($0.feature.x - feature.x) < 1e-7 && abs($0.feature.y - feature.y) < 1e-7
      }) else { return }
      annotations.append((feature, ink))
    }
    if spec.showFeatures {
      // Give crossings priority when an intercept or another pair shares the point.
      for i in curves.indices {
        for j in curves.indices where j > i {
          for hit in MathPlotFeature.intersections(curves[i].expr, curves[j].expr, xRange: xr, yRange: yr) {
            annotate(hit, .brass)
          }
        }
      }
      for (expr, ink) in curves {
        for feature in MathPlotFeature.analyze(expr, xRange: xr, yRange: yr) { annotate(feature, ink) }
      }
    }
    // Prefer a clear quadrant around each dot, even when a branch bends back
    // toward its label. In dense plots prioritize keeping text mutually legible.
    for mark in marks where !annotations.isEmpty && mark.kind != .text {
      for (a, b) in zip(mark.points, mark.points.dropFirst()) {
        let segment = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        obstacles.append(segment.insetBy(dx: -3, dy: -3))
      }
    }
    for (feature, ink) in annotations {
      let p = point(feature.x, feature.y)
      occupied.append(CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
      let ring = feature.kind == .intersection
      let r: CGFloat = ring ? 5 : 3
      marks.append(.init(kind: .ellipse, points: [.init(x: p.x - r, y: p.y - r), .init(x: p.x + r, y: p.y + r)],
        ink: ink, strokeWidth: ring ? 2 : 3, filled: !ring, roughness: 0))
    }
    for (feature, ink) in annotations {
      let offsets = [9.0, 29, 49, 69, 89].flatMap { d in
        [CGPoint(x: 9, y: -d), CGPoint(x: -9, y: -d), CGPoint(x: 9, y: d), CGPoint(x: -9, y: d)]
      }
      label(feature.label, at: point(feature.x, feature.y), ink: ink, offsets: offsets)
    }
    for i in marks.indices {
      marks[i].diagramID = id
      marks[i].strokeOpacity = 1
    }
    guard marks.allSatisfy(\.isValid) else { throw AtlasStoreError.invalid(CoreL10n.Plot.range) }
    return (marks, annotations.map(\.feature))
  }
}
