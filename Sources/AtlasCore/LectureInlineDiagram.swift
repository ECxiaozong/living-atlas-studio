import Foundation

/// A closed arithmetic grammar. Parse once per branch, then evaluate only finite reals.
public struct MathExpr {
  private let root: Node

  public init?(_ source: String) {
    guard source.utf8.prefix(481).count <= 480, source.unicodeScalars.count <= 240 else { return nil }
    var parser = Parser(input: source[...])
    guard let node = parser.expression(), parser.peek == nil, node.depth <= 32 else { return nil }
    root = node
  }

  public func evaluate(x: Double) -> Double? { x.isFinite ? root.value(x) : nil }

  private enum Function: String, CaseIterable {
    case exp, ln, log10, log, sin, cos, tan, abs, sqrt, floor, ceil, sign

    func apply(_ x: Double) -> Double {
      switch self {
      case .exp: Foundation.exp(x)
      case .ln, .log: Foundation.log(x)
      case .log10: Foundation.log10(x)
      case .sin: Foundation.sin(x)
      case .cos: Foundation.cos(x)
      case .tan: Swift.abs(Foundation.cos(x)) < 1e-15 ? .nan : Foundation.tan(x)
      case .abs: Swift.abs(x)
      case .sqrt: Foundation.sqrt(x)
      case .floor: Foundation.floor(x)
      case .ceil: Foundation.ceil(x)
      case .sign: x == 0 ? 0 : (x < 0 ? -1 : 1)
      }
    }
  }

  private indirect enum Node {
    case literal(Double), x, negative(Node), call(Function, Node), binary(Character, Node, Node)

    var depth: Int {
      switch self {
      case .x, .literal: 1
      case .negative(let a), .call(_, let a): 1 + a.depth
      case .binary(_, let a, let b): 1 + max(a.depth, b.depth)
      }
    }

    func value(_ x: Double) -> Double? {
      let result: Double
      switch self {
      case .x: return x
      case .literal(let n): return n
      case .negative(let node): return node.value(x).map { -$0 }
      case .call(let function, let node):
        guard let a = node.value(x) else { return nil }
        result = function.apply(a)
      case .binary(let op, let lhs, let rhs):
        guard let a = lhs.value(x), let b = rhs.value(x) else { return nil }
        switch op {
        case "+": result = a + b
        case "-": result = a - b
        case "*": result = a * b
        case "/": result = a / b
        case "^": result = pow(a, b)
        default: return nil
        }
      }
      return result.isFinite ? result : nil
    }
  }

  private struct Parser {
    var input: Substring

    var peek: Character? {
      mutating get {
        while input.first?.isWhitespace == true { input.removeFirst() }
        return input.first
      }
    }

    mutating func take(_ token: String) -> Bool {
      guard input.hasPrefix(token) else { return false }
      input.removeFirst(token.count)
      return true
    }

    mutating func number() -> Node? {
      let start = input.startIndex
      while input.first?.isNumber == true { input.removeFirst() }
      if take(".") {
        while input.first?.isNumber == true { input.removeFirst() }
      }
      // Only consume an exponent with digits. In 2e^x the e is Euler's constant.
      let decimal = input
      if take("e") || take("E") {
        if !take("+") { _ = take("-") }
        if input.first?.isNumber == true {
          while input.first?.isNumber == true { input.removeFirst() }
        } else { input = decimal }
      }
      guard let n = Double(decimal.base[start..<input.startIndex]), n.isFinite else { return nil }
      return .literal(n)
    }

    // Recursive descent with precedence climbing. A bar closes only after an operand
    // in its own group. Power binds above unary minus and recurses at equal precedence.
    mutating func expression(_ minimum: Int = 0, depth: Int = 1, bars: Bool = false) -> Node? {
      guard depth <= 32, let first = peek else { return nil }
      var lhs: Node
      if take("-") || take("+") {
        guard let child = expression(3, depth: depth + 1, bars: bars) else { return nil }
        lhs = first == "-" ? .negative(child) : child
      } else if first.isNumber || first == "." {
        guard let n = number() else { return nil }
        lhs = n
      } else if take("x") { lhs = .x }
      else if take("pi") || take("π") { lhs = .literal(.pi) }
      else if !input.hasPrefix("exp"), take("e") { lhs = .literal(exp(1.0)) }
      else if take("|") {
        guard let child = expression(depth: depth + 1, bars: true), take("|") else { return nil }
        lhs = .call(.abs, child)
      } else {
        let function = Function.allCases.first { input.hasPrefix($0.rawValue) }
        if let function { input.removeFirst(function.rawValue.count) }
        guard peek == "(", take("("), let child = expression(depth: depth + 1), take(")") else { return nil }
        lhs = function.map { .call($0, child) } ?? child
      }

      while let c = peek {
        let precedence: Int
        var op = c
        switch c {
        case "+", "-": precedence = 1
        case "*", "/": precedence = 2
        case "^": precedence = 3
        default:
          guard c.isLetter || c == "(" || (c == "|" && !bars) else { return lhs }
          op = "*"
          precedence = 2
        }
        if precedence < minimum { break }
        if op == c { input.removeFirst() }
        guard let rhs = expression(precedence + (op == "^" ? 0 : 1), depth: depth + 1, bars: bars)
          else { return nil }
        lhs = .binary(op, lhs, rhs)
      }
      return lhs
    }
  }
}

public struct LectureInlineDiagram: Decodable {
  public struct ParsedBlock {
    public let id: Int
    public let marker: String
    public let diagram: LectureInlineDiagram
  }

  public struct Step: Decodable {
    public let label: String
    public let items: [Item]
  }

  public struct Piece: Decodable {
    public let expr: String
    public let domain: [Double]
    public let openLeft, openRight: Bool?
  }

  public struct Item: Decodable {
    public enum Kind: String, Decodable {
      case line, arrow, circle, polygon, region, dot, label, polynomial, curve, piecewise
    }
    public let kind: Kind
    public let points: [[Double]]?
    public let center, coefficients, domain: [Double]?
    public let radius, width, fillOpacity: Double?
    public let color: Color?
    public let dashed, fill, hollow: Bool?
    public let text, label, expr: String?
    public let samples: Int?
    public let pieces: [Piece]?
  }

  public enum Color: String, Decodable {
    case ink, blue, red, green, amber, purple, muted

    public var ink: CanvasEdgeStyle.Ink {
      switch self {
      case .ink, .purple: .ink
      case .blue: .ocean
      case .red: .red
      case .green: .green
      case .amber: .brass
      case .muted: .gray
      }
    }

    public func hex(dark: Bool) -> String {
      switch self {
      case .ink: dark ? "#FFFCE8" : "#1E1E1E"
      case .blue: dark ? "#79C5FF" : "#1971C2"
      case .red: dark ? "#FF9089" : "#E03131"
      case .green: dark ? "#88E4AA" : "#2F9E44"
      case .amber: dark ? "#FFCC70" : "#E67700"
      case .purple: dark ? "#CEAEFF" : "#7950C9"
      case .muted: dark ? "#B2BCCC" : "#75777B"
      }
    }
  }

  public let title, caption: String?
  public let xRange, yRange: [Double]?
  public let axes, equalAspect: Bool
  public let items: [Item]
  public let steps: [Step]?
  private let drawing: Drawing
  private static let maxBytes = 128 * 1024
  public static let previewSize = CGSize(width: 560, height: 340)

  public struct ValidationIssue: Codable, Equatable, Sendable, Error {
    public let severity, code, message: String
    public let itemIndex, stepIndex: Int?

    public init(_ code: String, _ message: String, severity: String = "error",
                itemIndex: Int? = nil, stepIndex: Int? = nil) {
      self.severity = severity
      self.code = code
      self.message = message
      self.itemIndex = itemIndex
      self.stepIndex = stepIndex
    }
  }

  public struct ValidationReport: Codable, Equatable, Sendable {
    public let index: Int
    public let title: String?
    public let valid: Bool
    public let stepCount, sketchCount, svgBytes: Int
    public let errors, warnings: [ValidationIssue]
  }

  fileprivate struct Source: Hashable {
    let item, step: Int?
    var piece: Int?

    func issue(_ code: String, _ message: String, warning: Bool = false) -> ValidationIssue {
      let prefix = piece.map { "pieces[\($0)]: " } ?? ""
      return ValidationIssue(code, prefix + message, severity: warning ? "warning" : "error",
                             itemIndex: item, stepIndex: step)
    }
  }

  /// Use this entry point for untrusted JSON, before allocating a decoder.
  public init(_ raw: String) throws {
    guard raw.utf8.count <= Self.maxBytes else { throw ValidationIssue("size_limit", "Diagram exceeds 128 KiB of UTF-8.") }
    self = try JSONDecoder().decode(Self.self, from: Data(raw.utf8))
  }

  private enum CodingKeys: CodingKey { case title, caption, xRange, yRange, axes, equalAspect, items, steps }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    caption = try c.decodeIfPresent(String.self, forKey: .caption)
    xRange = try c.decodeIfPresent([Double].self, forKey: .xRange)
    yRange = try c.decodeIfPresent([Double].self, forKey: .yRange)
    axes = try c.decodeIfPresent(Bool.self, forKey: .axes) ?? false
    equalAspect = try c.decodeIfPresent(Bool.self, forKey: .equalAspect) ?? true
    items = try c.decode([Item].self, forKey: .items)
    steps = try c.decodeIfPresent([Step].self, forKey: .steps)
    let layers = [items] + (steps ?? []).map(\.items)
    guard layers.count <= 121 else { throw ValidationIssue("layer_count", "At most 121 layers including the base.") }
    guard (1...120).contains(layers.reduce(0) { $0 + $1.count }) else {
      throw ValidationIssue("item_count", "Expected 1...120 items across all layers.")
    }
    drawing = try Drawing(layers: layers, xRange: xRange, yRange: yRange, axes: axes)
  }
}

// MARK: - Validate and sample in mathematical coordinates

private extension LectureInlineDiagram {
  struct Style {
    var color: Color = .ink
    var width: Double = 2
    var dashed = false
    var opacity: Double = 0
    var source = Source(item: nil, step: nil)
  }

  struct Primitive {
    enum Kind {
      case line, arrow, polygon, ellipse, dot(hollow: Bool), text(String), annotation(String), plot
    }
    var kind: Kind
    var points: [CGPoint]
    var style: Style

    init(_ kind: Kind, _ points: [CGPoint], _ style: Style) {
      self.kind = kind
      self.points = points
      self.style = style
    }
  }

  struct Drawing {
    // Layer 0 is the base. Fit all layers once to keep construction steps registered.
    var layers = [[Primitive]]()
    var x = [Double](), y = [Double]()
    var viewport = CGRect.zero
    let visibleX: ClosedRange<Double>?
    let sampleLimit: Int
    var issues = [ValidationIssue]()
    var checkVisibility = [Source]()

    init(layers: [[Item]], xRange: [Double]?, yRange: [Double]?, axes: Bool) throws {
      let items = layers.flatMap { $0 }
      let pieces = items.reduce(0) { $0 + ($1.pieces?.count ?? 0) }
      guard pieces <= 120 else { throw ValidationIssue("piece_count", "At most 120 pieces across all items.") }
      let plots = items.filter { $0.kind == .curve || $0.kind == .polynomial }.count + pieces
      sampleLimit = min(1024, 32768 / max(1, plots))
      visibleX = try xRange.map { try Self.range($0, name: "xRange") }
      if axes { include(.zero) }
      for (index, layer) in layers.enumerated() {
        let step = index == 0 ? nil : index - 1
        if step != nil && layer.isEmpty {
          issues.append(ValidationIssue("empty_step", "Step items must not be empty.", stepIndex: step))
        }
        var shapes = [Primitive]()
        for (i, item) in layer.enumerated() {
          let source = Source(item: i, step: step)
          do { try add(item, source: source, to: &shapes) }
          catch let issue as ValidationIssue {
            throw source.issue(issue.code, issue.message)
          }
        }
        self.layers.append(shapes)
      }
      let horizontal = try visibleX ?? Self.range(nil, fitting: x)
      let vertical = try Self.range(yRange, name: "yRange", fitting: y)
      viewport = CGRect(x: horizontal.lowerBound, y: vertical.lowerBound,
        width: horizontal.upperBound - horizontal.lowerBound, height: vertical.upperBound - vertical.lowerBound)
      x = []
      y = []
    }

    static func range(_ pair: [Double]?, name: String = "domain", fitting values: [Double] = []) throws -> ClosedRange<Double> {
      if let pair {
        guard pair.count == 2, pair.allSatisfy({ abs($0) <= 1e7 }),
              pair[1] - pair[0] >= 1e-9 else { throw ValidationIssue("invalid_geometry", "\(name) requires [min,max] within ±1e7 and span >= 1e-9.") }
        return pair[0]...pair[1]
      }
      let low = values.min() ?? 0, high = values.max() ?? 0
      let padding = high - low < 1e-9 ? 1 : (high - low) * 0.06
      return (low - padding)...(high + padding)
    }

    mutating func include(_ point: CGPoint) {
      x.append(point.x)
      y.append(point.y)
    }

    static func point(_ pair: [Double]) throws -> CGPoint {
      guard pair.count == 2, pair.allSatisfy({ abs($0) <= 1e7 }) else { throw ValidationIssue("invalid_geometry", "Expected an [x,y] point within ±1e7.") }
      return CGPoint(x: pair[0], y: pair[1])
    }

    mutating func add(_ item: Item, source: Source, to shapes: inout [Primitive]) throws {
      let points = try (item.points ?? []).map(Self.point)
      let color = item.color ?? .ink
      let width = item.width ?? (color == .ink ? 1.8 : 2.4)
      guard (0...1).contains(item.fillOpacity ?? 0), (0.1...24).contains(width),
            (item.label?.utf8.count ?? 0) <= 512 else { throw ValidationIssue("invalid_geometry", "Expected width 0.1...24, fillOpacity 0...1 and label <= 512 UTF-8 bytes.") }
      var style = Style(color: color, width: width, dashed: item.dashed == true, source: source)
      switch item.kind {
      case .line, .arrow:
        guard points.count >= 2 else { throw ValidationIssue("invalid_geometry", "A line or arrow needs at least two points.") }
        shapes.append(Primitive(item.kind == .line ? .line : .arrow, points, style))
      case .polygon, .region:
        guard points.count >= 3 else { throw ValidationIssue("invalid_geometry", "A polygon or region needs at least three points.") }
        style.opacity = item.fillOpacity ?? 0.18
        shapes.append(Primitive(.polygon, points, style))
      case .dot, .label:
        checkVisibility.append(source)
        guard points.count == 1 else { throw ValidationIssue("invalid_geometry", "A dot or label requires exactly one point.") }
        if item.kind == .dot {
          shapes.append(Primitive(.dot(hollow: item.hollow == true), points, style))
        }
        let text = item.kind == .dot ? item.label : item.text
        if item.kind == .label || text != nil {
          guard let text, text.utf8.count <= 512, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw ValidationIssue("invalid_geometry", "Expected nonblank text up to 512 UTF-8 bytes.") }
          shapes.append(Primitive(item.kind == .dot ? .annotation(text) : .text(text), points, style))
        }
      case .circle:
        let center: CGPoint, r: Double
        if item.center != nil || item.radius != nil {
          guard let pair = item.center, let radius = item.radius else {
            throw ValidationIssue("invalid_geometry", "Specify center and radius together.")
          }
          center = try Self.point(pair)
          r = radius
        } else {
          guard points.count == 2 else { throw ValidationIssue("invalid_geometry", "A circle needs center and radius or two points.") }
          center = points[0]
          r = hypot(points[1].x - center.x, points[1].y - center.y)
        }
        guard r > 0, r <= 1e7 else { throw ValidationIssue("invalid_geometry", "Radius must be positive and at most 1e7.") }
        let corners = [CGPoint(x: center.x - r, y: center.y - r), CGPoint(x: center.x + r, y: center.y + r)]
        style.opacity = item.fill == false ? 0 : item.fillOpacity ?? (item.fill == true ? 0.18 : 0)
        shapes.append(Primitive(.ellipse, corners, style))
        corners.forEach { include($0) }
        return
      case .polynomial, .curve, .piecewise:
        let samples = min(sampleLimit, max(2, item.samples ?? 256))
        if item.kind == .polynomial {
          guard points.count == 2, let c = item.coefficients, (1...7).contains(c.count),
                c.allSatisfy(\.isFinite) else { throw ValidationIssue("invalid_geometry", "Polynomial needs two points and 1...7 finite coefficients.") }
          try plot(domain: [points[0].x, points[1].x], samples: samples, style: style, shapes: &shapes) { x in
            c.reversed().reduce(0.0) { $0 * x + $1 }
          }
        } else if item.kind == .curve {
          guard let expr = item.expr.flatMap(MathExpr.init) else {
            throw ValidationIssue("invalid_expression", "Missing or invalid MathExpr in expr.")
          }
          guard let domain = item.domain else { throw ValidationIssue("invalid_geometry", "Missing curve domain.") }
          let start = shapes.count
          try plot(domain: domain, samples: samples, style: style, shapes: &shapes, evaluate: expr.evaluate)
          if let label = item.label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            shapes.append(Primitive(.annotation(label), shapes[start...].flatMap(\.points), style))
          }
        } else {
          guard let pieces = item.pieces, !pieces.isEmpty else { throw ValidationIssue("invalid_geometry", "Expected at least one piece.") }
          for (i, piece) in pieces.enumerated() {
            guard let expr = MathExpr(piece.expr) else {
              throw ValidationIssue("invalid_expression", "Invalid MathExpr in pieces[\(i)].expr.")
            }
            style.source.piece = i
            try plot(domain: piece.domain, samples: samples, style: style, piece: piece,
                     shapes: &shapes, evaluate: expr.evaluate)
          }
        }
        return
      }
      points.forEach { include($0) }
    }

    mutating func plot(domain: [Double], samples: Int, style: Style, piece: Piece? = nil,
                       shapes: inout [Primitive], evaluate: (Double) -> Double?) throws {
      let full = try Self.range(domain, name: style.source.piece.map { "pieces[\($0)].domain" } ?? "domain")
      checkVisibility.append(style.source)
      func value(_ x: Double) -> Double? {
        guard let y = evaluate(x), y.isFinite, abs(y) < 1e100 else { return nil }
        return y
      }

      // Refine only nonlinear intervals. A jump persists as the interval shrinks,
      // while even a steep continuous segment normally converges.
      func jumps(_ first: CGPoint, _ last: CGPoint) -> Bool {
        var a = first, b = last
        let initial = abs(a.y - b.y)
        for depth in 0..<10 {
          let mid = (a.x + b.x) / 2
          guard mid > a.x, mid < b.x else { return false }
          guard let y = value(mid) else { return true }
          let left = abs(y - a.y), right = abs(y - b.y)
          let balanced = max(left, right) <= 0.65 * abs(a.y - b.y)
          let scaleChange = max(abs(a.y), abs(b.y)) > 4 * min(abs(a.y), abs(b.y))
          if balanced && (depth > 0 || !scaleChange) { return false }
          if depth == 0 {
            // Even-order poles need not change sign. Search toward the largest
            // magnitude, including peaks close to either edge of the interval.
            var peak = abs(a.y) > abs(b.y) ? a : b
            if abs(y) > abs(peak.y) { peak = CGPoint(x: mid, y: y) }
            let baseline = abs(peak.y)
            var radius = (b.x - a.x) / 2
            for _ in 0..<10 {
              radius /= 2
              let center = peak.x
              for x in [center - radius, center + radius] where x > a.x && x < b.x {
                guard let probe = value(x) else { return true }
                if abs(probe) > 16 * baseline { return true }
                if abs(probe) > abs(peak.y) { peak = CGPoint(x: x, y: probe) }
              }
            }
          }
          guard initial > 1e-10 else { return false }
          if left > right { b = CGPoint(x: mid, y: y) } else { a = CGPoint(x: mid, y: y) }
        }
        return abs(a.y - b.y) >= initial * 0.5
      }

      // Inspect the declared domain even when its visible slice is empty. Only
      // the visible slice supplies plot primitives and automatic y bounds.
      var discontinuity = false
      func sample(_ limits: ClosedRange<Double>, draw: Bool) -> [Double] {
        var run = [CGPoint](), values = [Double]()
        func flush() {
          if draw && run.count >= 2 { shapes.append(Primitive(.plot, run, style)) }
          run = []
        }
        let span = limits.upperBound - limits.lowerBound
        for i in 0...samples {
          let u = i == samples ? limits.upperBound : limits.lowerBound + span * (Double(i) / Double(samples))
          guard let v = value(u) else { flush(); continue }
          let p = CGPoint(x: u, y: v)
          if let last = run.last, jumps(last, p) { discontinuity = true; flush() }
          if run.isEmpty && !values.isEmpty { discontinuity = true }
          run.append(p)
          values.append(v)
          if draw, let piece, (i == 0 && u == domain[0]) || (i == samples && u == domain[1]) {
            let open = i == 0 ? piece.openLeft : piece.openRight
            shapes.append(Primitive(.dot(hollow: open == true), [p], style))
          }
        }
        flush()
        return values
      }

      let limits = visibleX.map { full.clamped(to: $0) } ?? full
      let intersects = visibleX.map { full.overlaps($0) } ?? true
      var values = intersects ? sample(limits, draw: true) : []
      let total = limits == full ? values.count : sample(full, draw: false).count
      let missing = samples + 1 - total
      if total == 0 && values.isEmpty {
        issues.append(style.source.issue("no_finite_points", "No drawable finite samples in the domain."))
      }
      if missing * 2 > samples + 1 {
        issues.append(style.source.issue("non_finite_samples", "More than half the samples are undefined or out of numeric range.", warning: true))
      }
      if discontinuity || (missing == 1 && total > 0) {
        issues.append(style.source.issue("discontinuity", "Sampling found a gap, jump or possible pole. Inspect the split branches.", warning: true))
      }
      guard intersects else { return }
      x += domain
      // Winsorize isolated poles for fitting only. Never flatten out-of-view samples onto the frame.
      values.sort()
      guard let low = values.first, let high = values.last else { return }
      let trim = values.count / 40
      let a = values[trim], b = values[values.count - 1 - trim]
      let slack = max(1, b - a)
      y.append(max(-1e7, min(1e7, max(low, a - slack))))
      y.append(max(-1e7, min(1e7, min(high, b + slack))))
    }
  }
}

// MARK: - Shared viewport, clipping and screen geometry

private extension LectureInlineDiagram {
  struct Layout {
    let width, height: CGFloat
    var shapes = [Primitive]()

    init(_ diagram: LectureInlineDiagram, step: Int?, width: CGFloat, height: CGFloat) {
      let w = width.isFinite && width >= 1 ? min(width, 16384) : 560
      let h = height.isFinite && height >= 1 ? min(height, 16384) : 320
      self.width = w
      self.height = h
      let box = diagram.drawing.viewport
      let margin = min(28, min(w, h) * 0.12)
      var sx = (w - 2 * margin) / box.width, sy = (h - 2 * margin) / box.height
      if diagram.equalAspect { sx = min(sx, sy); sy = sx }
      func project(_ p: CGPoint) -> CGPoint {
        CGPoint(x: w / 2 + (p.x - box.midX) * sx, y: h / 2 - (p.y - box.midY) * sy)
      }
      func visible(_ p: CGPoint) -> Bool {
        p.x >= box.minX && p.x <= box.maxX && p.y >= box.minY && p.y <= box.maxY
      }
      var labels = [Primitive](), dots = [Primitive]()
      func label(_ text: String, at point: CGPoint, _ style: Style, offset: Bool = false) {
        let half = min(w / 2, max(6, CGFloat(text.count) * 4.6))
        let x = point.x + (offset ? (point.x + 2 * half + 9 < w ? half + 7 : -half - 7) : 0)
        let y = point.y + (offset ? (point.y < 24 ? 14 : -14) : 0)
        let center = CGPoint(x: max(half, min(w - half, x)), y: max(min(10, h / 2), min(h - 10, y)))
        labels.append(Primitive(.text(text), [center], style))
      }
      if diagram.axes {
        let axis = Style(color: .muted, width: 1.5)
        let origin = project(.zero)
        if box.minY <= 0 && box.maxY >= 0 {
          let end = project(CGPoint(x: box.maxX, y: 0))
          shapes.append(Primitive(.arrow, [project(CGPoint(x: box.minX, y: 0)), end], axis))
          label("x", at: CGPoint(x: end.x + 12, y: end.y - 10), axis)
        }
        if box.minX <= 0 && box.maxX >= 0 {
          let end = project(CGPoint(x: 0, y: box.maxY))
          shapes.append(Primitive(.arrow, [project(CGPoint(x: 0, y: box.minY)), end], axis))
          label("y", at: CGPoint(x: end.x + 13, y: end.y - 8), axis)
        }
        if visible(.zero) { label("O", at: CGPoint(x: origin.x - 12, y: origin.y + 13), axis) }
      }
      for (index, layer) in diagram.drawing.layers.enumerated() {
        if let step, index > 0 && index - 1 > step { break }
        for shape in layer {
          let p = shape.points, style = shape.style
          switch shape.kind {
          case .line, .arrow, .plot:
            let jump: CGFloat
            if case .plot = shape.kind { jump = 10 * box.height } else { jump = .infinity }
            for path in Self.clipPath(p, to: box, jump: jump) {
              var kind = Primitive.Kind.line
              if case .arrow = shape.kind, path.last == p.last { kind = .arrow }
              shapes.append(Primitive(kind, path.map(project), style))
            }
          case .polygon:
            let polygon = Self.clipPolygon(p, to: box)
            if polygon.count >= 3 { shapes.append(Primitive(.polygon, polygon.map(project), style)) }
          case .ellipse:
            if p.allSatisfy(visible) {
              shapes.append(Primitive(.ellipse, p.map(project), style))
            } else {
              // A cropped circle cannot be represented by a native ellipse.
              let r = (p[1].x - p[0].x) / 2
              let ring = (0..<256).map { i -> CGPoint in
                let angle = CGFloat(i) * .pi / 128
                return CGPoint(x: p[0].x + r * (1 + cos(angle)), y: p[0].y + r * (1 + sin(angle)))
              }
              if style.opacity > 0 {
                let polygon = Self.clipPolygon(ring, to: box)
                if polygon.count >= 3 { shapes.append(Primitive(.polygon, polygon.map(project), style)) }
              } else {
                for path in Self.clipPath(ring + [ring[0]], to: box, jump: .infinity) {
                  shapes.append(Primitive(.line, path.map(project), style))
                }
              }
            }
          case .dot:
            if visible(p[0]) { dots.append(Primitive(shape.kind, [project(p[0])], style)) }
          case .text(let text):
            if visible(p[0]) { label(text, at: project(p[0]), style) }
          case .annotation(let text):
            if let anchor = p.last(where: visible) { label(text, at: project(anchor), style, offset: true) }
          }
        }
      }
      // Endpoints cover their branches. A closed endpoint wins at a shared coordinate.
      shapes += dots.filter { if case .dot(true) = $0.kind { return true }; return false }
      shapes += dots.filter { if case .dot(false) = $0.kind { return true }; return false }
      shapes += labels
    }

    static func clipPath(_ points: [CGPoint], to box: CGRect, jump: CGFloat) -> [[CGPoint]] {
      var runs = [[CGPoint]](), run = [CGPoint]()
      func flush() {
        if run.count > 1 { runs.append(run) }
        run = []
      }
      for (a, b) in zip(points, points.dropFirst()) {
        let dx = b.x - a.x, dy = b.y - a.y
        if abs(dy) > jump { flush(); continue }
        // Intersect each segment's parameter interval with the viewport.
        var lo: CGFloat = 0, hi: CGFloat = 1
        func clip(_ origin: CGFloat, _ delta: CGFloat, _ minValue: CGFloat, _ maxValue: CGFloat) -> Bool {
          if delta == 0 { return origin >= minValue && origin <= maxValue }
          let u = (minValue - origin) / delta, v = (maxValue - origin) / delta
          lo = max(lo, min(u, v))
          hi = min(hi, max(u, v))
          return lo < hi
        }
        guard clip(a.x, dx, box.minX, box.maxX), clip(a.y, dy, box.minY, box.maxY) else { flush(); continue }
        let start = lo == 0 ? a : CGPoint(x: a.x + dx * lo, y: a.y + dy * lo)
        let end = hi == 1 ? b : CGPoint(x: a.x + dx * hi, y: a.y + dy * hi)
        if start == end { continue }
        if run.last != start { flush(); run.append(start) }
        run.append(end)
      }
      flush()
      return runs
    }

    static func clipPolygon(_ points: [CGPoint], to box: CGRect) -> [CGPoint] {
      var ring = points
      for edge in [\CGPoint.x, \CGPoint.y] {
        for lower in [true, false] {
          guard var a = ring.last else { return [] }
          let boundary = lower ? box.origin[keyPath: edge] : (edge == \CGPoint.x ? box.maxX : box.maxY)
          var output = [CGPoint]()
          for b in ring {
            let u = a[keyPath: edge] - boundary, v = b[keyPath: edge] - boundary
            let inside = lower ? v >= 0 : v <= 0
            if inside != (lower ? u >= 0 : u <= 0) {
              let t = u / (u - v)
              output.append(CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
            }
            if inside { output.append(b) }
            a = b
          }
          ring = output
        }
      }
      return ring
    }
  }
}

// MARK: - Preflight

extension LectureInlineDiagram {
  public static func validateJSON(_ raw: String, index: Int = 0) -> ValidationReport {
    do { return try Self(raw).report(index: index) }
    catch { return failure(error, index: index) }
  }

  private static func failure(_ error: Error, index: Int) -> ValidationReport {
    let issue: ValidationIssue
    if let validation = error as? ValidationIssue {
      issue = validation
    } else if let decoding = error as? DecodingError {
      let context: DecodingError.Context
      switch decoding {
      case .keyNotFound(_, let c), .valueNotFound(_, let c), .typeMismatch(_, let c), .dataCorrupted(let c):
        context = c
      @unknown default:
        context = .init(codingPath: [], debugDescription: String(describing: decoding))
      }
      let path = context.codingPath
      func position(_ name: String) -> Int? {
        guard let i = path.firstIndex(where: { $0.stringValue == name }), i + 1 < path.count else { return nil }
        return path[i + 1].intValue
      }
      let field = path.reduce("$") { $0 + ($1.intValue.map { "[\($0)]" } ?? "." + $1.stringValue) }
      let detail = context.underlyingError.map { error in
        let ns = error as NSError
        return " " + (ns.userInfo[NSDebugDescriptionErrorKey] as? String ?? ns.localizedDescription)
      } ?? ""
      issue = ValidationIssue("decoding_error", "\(field): \(context.debugDescription)\(detail)",
                              itemIndex: position("items"), stepIndex: position("steps"))
    } else {
      issue = ValidationIssue("invalid_json", String(describing: error))
    }
    return ValidationReport(index: index, title: nil, valid: false, stepCount: 0, sketchCount: 0,
                            svgBytes: 0, errors: [issue], warnings: [])
  }

  // Steps are cumulative and share one viewport. The final layout contains every
  // branch and every label that can appear together, including axis labels.
  private func report(index: Int) -> ValidationReport {
    var issues = drawing.issues
    let page = Layout(self, step: nil, width: Self.previewSize.width, height: Self.previewSize.height)
    let visible = Set(page.shapes.map(\.style.source))
    for source in drawing.checkVisibility where !visible.contains(source) {
      issues.append(source.issue("outside_viewport", "No visible geometry in the resolved viewport.", warning: true))
    }
    let frame = CGRect(origin: .zero, size: Self.previewSize)
    var boxes = [CGRect]()
    for shape in page.shapes {
      guard case .text(let text) = shape.kind else { continue }
      let anchor = shape.points[0]
      let width = text.reduce(CGFloat.zero) { $0 + ($1.isASCII ? 9.6 : 16) }
      let rect = CGRect(x: anchor.x - width / 2, y: anchor.y - 9, width: width, height: 18)
      if !frame.contains(rect) {
        issues.append(shape.style.source.issue("label_clipped", "Label may extend beyond the SVG frame.", warning: true))
      }
      if boxes.contains(where: { $0.intersection(rect).width > 1 && $0.intersection(rect).height > 1 }) {
        issues.append(shape.style.source.issue("label_overlap", "Label overlaps an earlier label.", warning: true))
      }
      boxes.append(rect)
    }
    let svg = Data(renderSVG(page: page, dark: true).utf8)
    let parser = XMLParser(data: svg)
    if page.shapes.isEmpty || !parser.parse() || parser.parserError != nil {
      issues.append(ValidationIssue("invalid_svg", "Preview has no visible shapes or is not well-formed SVG XML."))
    }
    let marks = sketchElements(step: nil, origin: .zero, width: 440)
    if marks.isEmpty || !marks.allSatisfy(\.isValid) {
      issues.append(ValidationIssue("invalid_sketch", "Conversion produced no marks or invalid board geometry."))
    }
    let errors = issues.filter { $0.severity == "error" }
    return ValidationReport(index: index, title: title, valid: errors.isEmpty, stepCount: steps?.count ?? 0,
                            sketchCount: marks.count, svgBytes: svg.count, errors: errors,
                            warnings: issues.filter { $0.severity == "warning" })
  }
}

// MARK: - Fenced Markdown

extension LectureInlineDiagram {
  private struct Fence {
    let range: Range<String.Index>
    let body: Substring
    let closed: Bool
    let newline: String

    func decode() throws -> LectureInlineDiagram {
      guard closed else { throw ValidationIssue("unclosed_fence", "Missing closing atlas-diagram fence.") }
      guard body.utf8.count <= maxBytes else { throw ValidationIssue("size_limit", "Diagram exceeds 128 KiB of UTF-8.") }
      return try LectureInlineDiagram(String(body))
    }
  }

  public static func validateMarkdown(_ markdown: String) -> [ValidationReport] {
    fences(in: markdown).enumerated().map { index, fence in
      do { return try fence.decode().report(index: index) }
      catch { return failure(error, index: index) }
    }
  }

  public static func extract(from markdown: String, invalidNotice: String = "@@ATLAS_INVALID_DIAGRAM@@")
    -> (markdown: String, diagrams: [ParsedBlock]) {
    var result = "", blocks = [ParsedBlock]()
    var copied = markdown.startIndex, nextID = 0
    let prefix = "@@ATLAS_DIAGRAM_"
    let occupied = Set(markdown.components(separatedBy: prefix).dropFirst().compactMap { part in
      Int(part.prefix(while: \.isNumber))
    })
    for fence in fences(in: markdown) {
      result += markdown[copied..<fence.range.lowerBound]
      if !result.isEmpty { result += fence.newline }
      if let diagram = try? fence.decode(), diagram.report(index: nextID).valid {
        while occupied.contains(nextID) { nextID += 1 }
        let marker = "\(prefix)\(nextID)@@"
        blocks.append(ParsedBlock(id: nextID, marker: marker, diagram: diagram))
        nextID += 1
        result += marker
      } else {
        result += "> " + invalidNotice
      }
      result += fence.newline + fence.newline
      copied = fence.range.upperBound
    }
    result += markdown[copied...]
    return (result, blocks)
  }

  private static func fences(in markdown: String) -> [Fence] {
    var result = [Fence]()
    var cursor = markdown.startIndex
    var fence: (symbol: Character, length: Int, start: String.Index, body: String.Index, diagram: Bool, newline: String)?
    while cursor < markdown.endIndex {
      let start = cursor
      let end = markdown[start...].firstIndex(where: \.isNewline) ?? markdown.endIndex
      cursor = end == markdown.endIndex ? end : markdown.index(after: end)
      let line = markdown[start..<end]
      let indent = line.prefix(while: { $0 == " " }).count
      let body = line.dropFirst(indent)
      guard indent <= 3, let symbol = body.first, symbol == "`" || symbol == "~" else { continue }
      let length = body.prefix(while: { $0 == symbol }).count
      guard length >= 3 else { continue }
      let info = body.dropFirst(length).trimmingCharacters(in: .whitespaces)
      if let open = fence {
        guard open.symbol == symbol, length >= open.length, info.isEmpty else { continue }
        fence = nil
        guard open.diagram else { continue }
        result.append(Fence(range: open.start..<cursor, body: markdown[open.body..<start], closed: true,
                            newline: end < cursor ? String(markdown[end..<cursor]) : open.newline))
      } else if symbol == "~" || !info.contains(symbol) {
        fence = (symbol, length, start, cursor, symbol == "`" && info == "atlas-diagram",
                 end < cursor ? String(markdown[end..<cursor]) : "\n")
      }
    }
    if let open = fence, open.diagram {
      result.append(Fence(range: open.start..<cursor, body: markdown[open.body...], closed: false, newline: open.newline))
    }
    return result
  }
}

// MARK: - SVG. Only fixed element names, palette colors and numeric attributes.

extension LectureInlineDiagram {
  public func renderSVG(step: Int? = nil, dark: Bool = true, width: CGFloat = 560, height: CGFloat = 320) -> String {
    renderSVG(page: Layout(self, step: step, width: width, height: height), dark: dark)
  }

  private func renderSVG(page: Layout, dark: Bool) -> String {
    func number(_ value: CGFloat) -> String {
      let rounded = (value * 1000).rounded() / 1000
      if let integer = Int(exactly: rounded) { return String(integer) }
      return String(Double(rounded))
    }
    func escape(_ text: String) -> String {
      var result = ""
      for scalar in text.unicodeScalars {
        switch scalar {
        case "&": result += "&amp;"
        case "<": result += "&lt;"
        case ">": result += "&gt;"
        case "\"": result += "&quot;"
        case "'": result += "&apos;"
        default:
          if scalar.value >= 32 && scalar.value != 0xFFFE && scalar.value != 0xFFFF {
            result.unicodeScalars.append(scalar)
          } else { result += " " }
        }
      }
      return result
    }
    // IDs share the containing document's namespace when several SVGs are embedded.
    let namespace = "atlas-" + UUID().uuidString
    var defs = "", body = "", arrows = Set<Color>()
    for shape in page.shapes {
      let style = shape.style, color = style.color.hex(dark: dark), p = shape.points
      var stroke = "stroke=\"\(color)\" stroke-width=\"\(number(style.width))\""
      if style.dashed {
        stroke += " stroke-dasharray=\"\(number(4 * style.width)) \(number(2.8 * style.width))\""
      }
      let fill = style.opacity > 0 ? "fill=\"\(color)\" fill-opacity=\"\(number(style.opacity))\"" : "fill=\"none\""
      switch shape.kind {
      case .line, .arrow, .polygon:
        let points = p.map { "\(number($0.x)),\(number($0.y))" }.joined(separator: " ")
        if case .arrow = shape.kind {
          let id = "\(namespace)-\(style.color.rawValue)"
          if arrows.insert(style.color).inserted {
            defs += """
              <marker id="\(id)" markerWidth="10" markerHeight="10" refX="9" refY="5" orient="auto" markerUnits="userSpaceOnUse" viewBox="0 0 10 10"><path d="M0 1L10 5L0 9L2 5Z" fill="\(color)"/></marker>
              """
          }
          stroke += " marker-end=\"url(#\(id))\""
        }
        let tag: String
        if case .polygon = shape.kind { tag = "polygon" } else { tag = "polyline" }
        body += "<\(tag) points=\"\(points)\" \(stroke) \(fill)/>"
      case .ellipse:
        let center = "cx=\"\(number((p[0].x + p[1].x) / 2))\" cy=\"\(number((p[0].y + p[1].y) / 2))\""
        let rx = number(abs(p[0].x - p[1].x) / 2), ry = number(abs(p[0].y - p[1].y) / 2)
        let tag = rx == ry ? "circle \(center) r=\"\(rx)\"" : "ellipse \(center) rx=\"\(rx)\" ry=\"\(ry)\""
        body += "<\(tag) \(stroke) \(fill)/>"
      case .dot(let hollow):
        let interior = hollow ? (dark ? "#191C1E" : "#FFFCE8") : color
        body += """
          <circle cx="\(number(p[0].x))" cy="\(number(p[0].y))" r="4" stroke="\(color)" stroke-width="2" fill="\(interior)"/>
          """
      case .text(let text):
        body += """
          <text x="\(number(p[0].x))" y="\(number(p[0].y))" fill="\(color)" text-anchor="middle" dominant-baseline="central">\(escape(text))</text>
          """
      case .plot, .annotation: break // Resolved by Layout.
      }
    }
    let metadata = (title.map { "<title>\(escape($0))</title>" } ?? "")
      + (caption.map { "<desc>\(escape($0))</desc>" } ?? "")
    return """
      <svg viewBox="0 0 \(number(page.width)) \(number(page.height))" xmlns="http://www.w3.org/2000/svg" width="100%" preserveAspectRatio="xMidYMid meet" role="img">
      \(metadata)<defs>\(defs)</defs><g stroke-linecap="round" stroke-linejoin="round" font-family="system-ui, sans-serif" font-size="16">\(body)</g></svg>
      """
  }
}

// MARK: - Editable board marks

extension LectureInlineDiagram {
  /// Position the padded board bounds at origin while preserving the board aspect ratio.
  public func sketchElements(step: Int? = nil, origin: CGPoint, width: CGFloat) -> [CanvasSketchElement] {
    let drawing = sketchElements(step: step, targetWidth: width, targetHeight: width * 280 / 440)
    let offset = CGSize(width: origin.x - drawing.bounds.minX, height: origin.y - drawing.bounds.minY)
    return drawing.marks.map { $0.translated(by: offset) }
  }

  public func sketchElements(step: Int? = nil, targetWidth: CGFloat = 440, targetHeight: CGFloat = 280)
    -> (marks: [CanvasSketchElement], bounds: CGRect) {
    let page = Layout(self, step: step, width: targetWidth, height: targetHeight)
    var marks = [CanvasSketchElement]()
    let holes = page.shapes.compactMap { shape -> CGPoint? in
      if case .dot(true) = shape.kind { return shape.points[0] }
      return nil
    }
    for shape in page.shapes {
      let style = shape.style, p = shape.points
      func add(_ kind: CanvasSketchElement.Kind, _ points: [CGPoint], width: Double? = nil,
               solid: Bool = false, text: String? = nil, opacity: Double = 1) {
        var mark = CanvasSketchElement(kind: kind, points: points.map { CanvasSketchPoint($0) },
          ink: style.color.ink, strokeWidth: width ?? style.width, fillStyle: solid ? .solid : nil,
          strokeStyle: style.dashed && width == nil ? .dashed : .solid, text: text,
          fontSize: text == nil ? nil : 16, roughness: 0)
        mark.strokeHex = style.color.hex(dark: false)
        mark.strokeOpacity = opacity
        if kind == .text {
          let size = mark.textLayout.size
          mark = mark.translated(by: CGSize(width: -size.width / 2, height: -size.height / 2))
        }
        // Native connectors have a six-point minimum. Preserve short runs as precise ink.
        if mark.isConnector && !mark.isValid { mark.kind = .freehand }
        if kind == .ellipse && !mark.isValid {
          let box = mark.geometryBounds
          mark.kind = .freehand
          mark.points = (0...32).map { i in
            let t = CGFloat(i) * .pi / 16
            return CanvasSketchPoint(x: box.midX + cos(t) * box.width / 2, y: box.midY + sin(t) * box.height / 2)
          }
        }
        if mark.kind == .freehand { mark.isHighlighter = true }
        if mark.isValid { marks.append(mark) }
      }
      switch shape.kind {
      case .line, .arrow:
        var path = p
        // Hollow ellipses are transparent on the board, so stop the graph at the rim.
        if holes.contains(p[0]) { path = Self.trimStart(path) }
        if let end = path.last, holes.contains(end) { path = Self.trimStart(path.reversed()).reversed() }
        if path.count >= 2 {
          if case .arrow = shape.kind { add(.arrow, path) } else { add(.line, path) }
        }
      case .polygon:
        if style.opacity > 0 {
          Self.shade(p) { path, thickness in
            add(.freehand, path, width: thickness, solid: true, opacity: style.opacity)
          }
        }
        add(.line, p + [p[0]], solid: style.opacity > 0)
      case .ellipse:
        add(.ellipse, p, solid: style.opacity > 0)
      case .dot(let hollow):
        // Native shape fills are translucent. A thick stroke closes the solid dot's center.
        let r: CGFloat = hollow ? 4 : 2.5
        add(.ellipse, [CGPoint(x: p[0].x - r, y: p[0].y - r), CGPoint(x: p[0].x + r, y: p[0].y + r)],
            width: hollow ? 2 : 5, solid: !hollow)
      case .text(let text):
        add(.text, p, text: text)
      case .plot, .annotation: break
      }
    }
    let bounds = marks.reduce(CGRect.null) { $0.union($1.geometryBounds.insetBy(dx: -$1.strokeWidth / 2, dy: -$1.strokeWidth / 2)) }
    return (marks, bounds.isNull ? .zero : bounds.insetBy(dx: -8, dy: -8))
  }

  private static func trimStart(_ points: [CGPoint]) -> [CGPoint] {
    let center = points[0]
    for i in points.indices.dropFirst() {
      let dx = points[i].x - center.x, dy = points[i].y - center.y
      let distance = hypot(dx, dy)
      if distance > 4 {
        let rim = CGPoint(x: center.x + 4 * dx / distance, y: center.y + 4 * dy / distance)
        return [rim] + points[i...]
      }
    }
    return []
  }

  /// CanvasSketchGeometry only fills native shapes. Sweep a solid translucent ink
  /// ribbon behind the editable outline. Split spans at gaps in concave polygons.
  private static func shade(_ points: [CGPoint], emit: ([CGPoint], Double) -> Void) {
    let ys = points.map(\.y)
    guard let low = ys.min(), let high = ys.max(), high > low else { return }
    // Bound scan conversion even for large, self-intersecting rings.
    let rows = max(1, min(8192 / points.count, Int(min(256, ceil(high - low)))))
    let dy = (high - low) / CGFloat(rows)
    var ribbon = [CGPoint]()
    func finish() {
      if !ribbon.isEmpty { emit(ribbon, dy * 1.04) }
      ribbon = []
    }
    for row in 0..<rows {
      let y = low + (CGFloat(row) + 0.5) * dy
      var cuts = [CGFloat]()
      var a = points[points.count - 1]
      for b in points {
        if (a.y > y) != (b.y > y) {
          cuts.append(a.x + (b.x - a.x) * ((y - a.y) / (b.y - a.y)))
        }
        a = b
      }
      cuts.sort()
      if cuts.count != 2 { finish() }
      for i in stride(from: 1, to: cuts.count, by: 2) {
        let left = CGPoint(x: cuts[i - 1], y: y), right = CGPoint(x: cuts[i], y: y)
        if row.isMultiple(of: 2) { ribbon += [left, right] } else { ribbon += [right, left] }
        if cuts.count != 2 { finish() }
      }
    }
    finish()
  }
}
