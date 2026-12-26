import Foundation

/// Axis describes the direction of the drawn line. An X alignment draws vertically.
public enum CanvasSnapAxis: String, Codable, Equatable, Sendable {
  case horizontal, vertical
}

public enum CanvasSnapGuide: Equatable, Sendable {
  case alignment(axis: CanvasSnapAxis, coordinate: CGFloat, spanStart: CGFloat, spanEnd: CGFloat)
  case equalSpacing(axis: CanvasSnapAxis, start: CGFloat, end: CGFloat, crossCoordinate: CGFloat, gap: CGFloat)
}

public struct CanvasSnapResult: Equatable, Sendable {
  public let snappedOrigin: CGPoint
  public let adjustment: CGSize
  public let guides: [CanvasSnapGuide]
}

public struct CanvasResizeSnapResult: Equatable, Sendable {
  public let snappedSize: CGSize
  public let guides: [CanvasSnapGuide]
}

public enum CanvasSnapEngine {
  public static func snapResize(original: CGRect, rawSize: CGSize, minSize: CGSize,
    against candidates: [CGRect], zoom: CGFloat, screenThreshold: CGFloat = 6.0) -> CanvasResizeSnapResult {
    resizeFrame(original: original, rawSize: rawSize, minSize: minSize, against: candidates,
      zoom: zoom, screenThreshold: screenThreshold, x: .end, y: .end)
  }

  package enum MovingEdge { case start, end }

  // A nil edge leaves that axis fixed for single-edge handles and aspect-locked cards.
  package static func resizeFrame(original: CGRect, rawSize: CGSize, minSize: CGSize,
    against candidates: [CGRect], zoom: CGFloat, screenThreshold: CGFloat = 6,
    x: MovingEdge?, y: MovingEdge?,
    maxSize: CGSize = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)) -> CanvasResizeSnapResult {
    let rects = candidates.filter(valid)
    let threshold = zoom.isFinite && zoom > 0 && screenThreshold.isFinite ? screenThreshold / zoom : -1
    func dimension(_ axis: CanvasSnapAxis, _ edge: MovingEdge?, _ raw: CGFloat,
      _ minimum: CGFloat, _ maximum: CGFloat) -> CGFloat {
      let base = Projection(original, axis)
      let value = raw.isFinite ? raw : base.end - base.start
      var best = max(minimum, min(maximum, value))
      guard let edge, threshold >= 0, valid(original) else { return best }
      var distance = CGFloat.infinity
      var matchedEdge = false
      for rect in rects {
        let item = Projection(rect, axis)
        func consider(_ length: CGFloat, alignment: Bool) {
          let delta = abs(length - value)
          guard length >= minimum, length <= maximum, delta <= threshold,
            delta < distance || (delta == distance && alignment && !matchedEdge) else { return }
          best = length
          distance = delta
          matchedEdge = alignment
        }
        for position in [item.start, item.end] {
          consider(edge == .start ? base.end - position : position - base.start, alignment: true)
        }
        consider(item.end - item.start, alignment: false)
      }
      return best
    }
    let width = dimension(.horizontal, x, rawSize.width, minSize.width, maxSize.width)
    let height = dimension(.vertical, y, rawSize.height, minSize.height, maxSize.height)
    let final = CGRect(x: x == .start ? original.maxX - width : original.minX,
      y: y == .start ? original.maxY - height : original.minY, width: width, height: height)
    var guides = [CanvasSnapGuide]()
    func measure(_ axis: CanvasSnapAxis, _ edge: MovingEdge?, raw: CGFloat, length: CGFloat) {
      guard let edge, abs(raw - length) <= threshold, valid(final) else { return }
      let m = Projection(final, axis), position = edge == .start ? m.start : m.end
      var low = m.low, high = m.high, aligned = false
      var peer: Projection?
      for rect in rects {
        let item = Projection(rect, axis)
        if min(abs(item.start - position), abs(item.end - position)) < 1e-7 {
          aligned = true
          low = min(low, item.low)
          high = max(high, item.high)
        } else if abs(item.end - item.start - length) < 1e-7, peer == nil {
          peer = item
        }
      }
      if aligned {
        guides.append(.alignment(axis: axis == .horizontal ? .vertical : .horizontal,
          coordinate: position, spanStart: low, spanEnd: high))
      } else if let peer {
        for item in [m, peer] {
          guides.append(.equalSpacing(axis: axis, start: item.start, end: item.end,
            crossCoordinate: item.low, gap: length))
        }
      }
    }
    measure(.horizontal, x, raw: rawSize.width, length: width)
    measure(.vertical, y, raw: rawSize.height, length: height)
    return .init(snappedSize: final.size, guides: guides)
  }

  public static func snap(moving: CGRect, against candidates: [CGRect], zoom: CGFloat,
    screenThreshold: CGFloat = 6.0) -> CanvasSnapResult {
    let origin = CGPoint(x: moving.origin.x.isFinite ? moving.origin.x : 0,
                         y: moving.origin.y.isFinite ? moving.origin.y : 0)
    guard valid(moving), zoom.isFinite, screenThreshold.isFinite, !candidates.isEmpty else {
      return CanvasSnapResult(snappedOrigin: origin, adjustment: .zero, guides: [])
    }
    let threshold = min(24, max(2, screenThreshold / max(zoom, 0.25)))
    let rects = candidates.filter(valid)
    let horizontal = Neighbors(axis: .horizontal, rects: rects)
    let vertical = Neighbors(axis: .vertical, rects: rects)
    let x = horizontal.alignment(moving, threshold: threshold)
    let y = vertical.alignment(moving, threshold: threshold)
    // Test gaps in the row/column the object will actually land in.
    let aligned = moving.offsetBy(dx: x ?? 0, dy: y ?? 0)
    let row = x == nil ? horizontal.spacing(aligned, threshold: threshold) : nil
    let column = y == nil ? vertical.spacing(aligned, threshold: threshold) : nil
    let dx = x ?? row?.delta ?? 0
    let dy = y ?? column?.delta ?? 0
    let final = moving.offsetBy(dx: dx, dy: dy)
    var guides = [CanvasSnapGuide]()
    if x != nil { horizontal.addAlignments(final, to: &guides) }
    if y != nil { vertical.addAlignments(final, to: &guides) }
    if let row { guides += row.guides }
    if let column { guides += column.guides }
    return CanvasSnapResult(snappedOrigin: final.origin, adjustment: CGSize(width: dx, height: dy), guides: guides)
  }

  private static func valid(_ r: CGRect) -> Bool {
    r.size.width > 0 && r.size.height > 0 && !r.isInfinite && !r.isNull &&
      r.minX.isFinite && r.maxX.isFinite && r.minY.isFinite && r.maxY.isFinite
  }

  /// Project both drag directions into the same one-dimensional problem.
  private struct Projection {
    let start, middle, end, low, high: CGFloat

    init(_ r: CGRect, _ axis: CanvasSnapAxis) {
      if axis == .horizontal {
        (start, middle, end, low, high) = (r.minX, r.midX, r.maxX, r.minY, r.maxY)
      } else {
        (start, middle, end, low, high) = (r.minY, r.midY, r.maxY, r.minX, r.maxX)
      }
    }

    func closestDelta(to position: CGFloat) -> CGFloat {
      var nearest = start - position
      if abs(middle - position) < abs(nearest) { nearest = middle - position }
      if abs(end - position) < abs(nearest) { nearest = end - position }
      return nearest
    }
  }

  private struct Neighbors {
    let axis: CanvasSnapAxis
    let items: [Projection]

    init(axis: CanvasSnapAxis, rects: [CGRect]) {
      self.axis = axis
      items = rects.map { Projection($0, axis) }
    }

    func alignment(_ moving: CGRect, threshold: CGFloat) -> CGFloat? {
      let m = Projection(moving, axis)
      var best: CGFloat?
      for position in [m.start, m.middle, m.end] {
        for item in items {
          let delta = item.closestDelta(to: position)
          if delta == 0 { return 0 }
          if abs(delta) <= threshold && abs(delta) < abs(best ?? .infinity) { best = delta }
        }
      }
      return best
    }

    func addAlignments(_ final: CGRect, to guides: inout [CanvasSnapGuide]) {
      let m = Projection(final, axis)
      for position in [m.start, m.middle, m.end] {
        var low = m.low, high = m.high, matched = false
        for item in items where abs(item.closestDelta(to: position)) < 1e-7 {
          matched = true
          low = min(low, item.low)
          high = max(high, item.high)
        }
        if matched {
          guides.append(.alignment(axis: axis == .horizontal ? .vertical : .horizontal,
            coordinate: position, spanStart: low, spanEnd: high))
        }
      }
    }

    struct Spacing {
      let delta: CGFloat
      let guides: [CanvasSnapGuide]
    }

    func spacing(_ moving: CGRect, threshold: CGFloat) -> Spacing? {
      let m = Projection(moving, axis)
      // Only adjacent neighbors define a rhythm. Look once in each direction,
      // then one step beyond each neighbor, without sorting or enumerating pairs.
      func adjacent(to item: Projection, before: Bool) -> Projection? {
        var nearest: Projection?
        let low = max(item.low, m.low), high = min(item.high, m.high)
        for other in items where other.high > low && other.low < high {
          if before {
            if other.end <= item.start && other.end > (nearest?.end ?? -.infinity) { nearest = other }
          } else if other.start >= item.end && other.start < (nearest?.start ?? .infinity) {
            nearest = other
          }
        }
        return nearest
      }
      let left = adjacent(to: m, before: true)
      let right = adjacent(to: m, before: false)
      var best: Spacing?
      func consider(_ a: Projection, _ b: Projection, delta: CGFloat, gap: CGFloat,
        first: CGFloat, second: CGFloat) {
        let low = max(m.low, a.low, b.low), high = min(m.high, a.high, b.high)
        guard high > low, gap > 0, gap.isFinite, abs(delta) <= threshold,
          abs(delta) < abs(best?.delta ?? .infinity) else { return }
        let cross = low + (high - low) / 2
        best = Spacing(delta: delta, guides: [first, second].map {
          .equalSpacing(axis: axis, start: $0, end: $0 + gap, crossCoordinate: cross, gap: gap)
        })
      }
      if let left, let right {
        let gap = (right.start - left.end - (m.end - m.start)) / 2
        consider(left, right, delta: left.end + gap - m.start, gap: gap,
          first: left.end, second: right.start - gap)
      }
      if let left, let previous = adjacent(to: left, before: true) {
        let gap = left.start - previous.end
        consider(previous, left, delta: left.end + gap - m.start, gap: gap,
          first: previous.end, second: left.end)
      }
      if let right, let next = adjacent(to: right, before: false) {
        let gap = next.start - right.end
        consider(right, next, delta: right.start - gap - m.end, gap: gap,
          first: right.start - gap, second: right.end)
      }
      return best
    }
  }
}
