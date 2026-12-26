import AppKit

extension CanvasSketchElement {
  /// Use the registered reading face for native and SVG line advances. Each
  /// annotation has a top-left anchor and explicit newlines, with no wrap width.
  public struct TextLayout {
    public let lines: [String]
    public let size: CGSize
    public let ascent: CGFloat
    public let lineHeight: CGFloat
  }

  public var textLayout: TextLayout {
    let font = NSFont(name: "LXGWWenKaiLite-Regular", size: textSize) ?? NSFont.systemFont(ofSize: textSize)
    let lines = (text ?? "").components(separatedBy: "\n")
    let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
    let height = ceil(font.ascender - font.descender + font.leading)
    return TextLayout(lines: lines, size: CGSize(width: ceil(width), height: height * CGFloat(lines.count)),
                      ascent: font.ascender, lineHeight: height)
  }

  public var hasLabel: Bool { (isConnector || isShape) && !(text ?? "").isEmpty }

  public var labelCenter: CGPoint {
    if isConnector, points.count > 1 {
      let pairs = zip(points, points.dropFirst())
      let distances = pairs.map { hypot($1.x - $0.x, $1.y - $0.y) }
      var remaining = distances.reduce(0, +) / 2
      for (i, length) in distances.enumerated() where length > 0 {
        if remaining <= length {
          let a = points[i], b = points[i+1]
          return CGPoint(x: a.x + (b.x - a.x) * remaining / length, y: a.y + (b.y - a.y) * remaining / length)
        }
        remaining -= length
      }
    }
    let box = geometryBounds
    return CGPoint(x: box.midX, y: box.midY)
  }

  public var labelBounds: CGRect {
    let center = labelCenter, size = textLayout.size
    return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
  }

  public func containsDiamond(_ point: CGPoint) -> Bool {
    let r = geometryBounds
    guard r.width > 0, r.height > 0 else { return false }
    return abs(point.x - r.midX) / r.width + abs(point.y - r.midY) / r.height <= 0.5
  }

  public var handles: [CGPoint] {
    if isConnector { return points.map(\.cgPoint) }
    let r = geometryBounds
    guard !r.isNull else { return [] }
    if kind == .diamond {
      return [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
              CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }
    return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
  }

  /// Apply the entire gesture or none of it if another writer changed the selection.
  @discardableResult
  public static func replace(_ originals: [Self], with replacements: [Self], in elements: inout [Self]) -> Bool {
    guard !originals.isEmpty, originals != replacements, replacements.allSatisfy(\.isValid),
      originals.map(\.id) == replacements.map(\.id) else { return false }
    let ids = Set(originals.map(\.id))
    let indices = elements.indices.filter { ids.contains(elements[$0].id) }
    guard indices.count == originals.count, indices.map({ elements[$0] }) == originals else { return false }
    for (i, mark) in zip(indices, replacements) where elements[i] != mark {
      var updated = mark
      updated.revision = elements[i].revision + 1
      elements[i] = updated
    }
    return true
  }

  public func translated(by delta: CGSize) -> Self {
    var copy = self
    copy.points = points.map { .init(x: $0.x + delta.width, y: $0.y + delta.height, p: $0.p) }
    return copy
  }

  public func resized(handle: Int, to target: CGPoint, proportional: Bool = false) -> Self {
    let corners = handles
    guard corners.indices.contains(handle) else { return self }
    var copy = self
    if isConnector {
      copy.points[handle] = .init(target, p: points[handle].p)
      return copy
    }
    let anchor = corners[(handle + 2) % 4]
    let dx = corners[handle].x - anchor.x, dy = corners[handle].y - anchor.y
    var sx = dx == 0 ? 1 : (target.x - anchor.x) / dx
    var sy = dy == 0 ? 1 : (target.y - anchor.y) / dy
    if proportional || kind == .text {
      // Project onto the original diagonal, keeping the opposite corner fixed.
      let scale = ((target.x - anchor.x) * dx + (target.y - anchor.y) * dy) / max(1, dx * dx + dy * dy)
      sx = max(0.01, scale)
      sy = sx
    }
    if kind == .text {
      copy.fontSize = max(1, textSize * sx)
      let size = copy.textLayout.size
      copy.points = [.init(x: anchor.x - (handle == 0 || handle == 3 ? size.width : 0),
                           y: anchor.y - (handle < 2 ? size.height : 0))]
    } else {
      copy.points = points.map { .init(x: anchor.x + ($0.x - anchor.x) * sx,
                                      y: anchor.y + ($0.y - anchor.y) * sy, p: $0.p) }
    }
    return copy
  }
}

extension CanvasSketchGeometry {
  public static func constrained(_ end: CGPoint, from start: CGPoint, kind: CanvasSketchElement.Kind) -> CGPoint {
    let dx = end.x - start.x, dy = end.y - start.y
    switch kind {
    case .rectangle, .ellipse, .diamond:
      let side = max(abs(dx), abs(dy))
      return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
    case .arrow, .line:
      let step = CGFloat.pi / 4
      let angle = (atan2(dy, dx) / step).rounded() * step
      return CGPoint(x: start.x + hypot(dx, dy) * cos(angle), y: start.y + hypot(dx, dy) * sin(angle))
    default:
      return end
    }
  }
}
