import Foundation
import Testing
import AtlasCore

struct CanvasSnapGuidesTests {
  private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 80) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
  }

  @Test func combinedEdgesAndCompleteSpans() {
    let result = CanvasSnapEngine.snap(moving: box(104, 75), against: [
      box(0, -120), box(100, 300), box(500, 0), box(107, 900)
    ], zoom: 1)
    #expect(result.snappedOrigin == CGPoint(x: 107, y: 80))
    #expect(result.adjustment == CGSize(width: 3, height: 5))
    let aligned = CanvasSnapEngine.snap(moving: box(104, 75), against: [
      box(0, -120), box(100, 300), box(500, 0)
    ], zoom: 1)
    #expect(aligned.guides.contains(.alignment(axis: .vertical, coordinate: 100, spanStart: -120, spanEnd: 380)))
    #expect(aligned.guides.contains(.alignment(axis: .horizontal, coordinate: 80, spanStart: 100, spanEnd: 600)))
  }

  @Test func centerToCenterAndEdgeToCenter() {
    let result = CanvasSnapEngine.snap(moving: box(19, 12, 70, 50), against: [box(0, 0)], zoom: 1)
    #expect(result.snappedOrigin == CGPoint(x: 15, y: 15))
    #expect(result.guides.count == 2)
    let edge = CanvasSnapEngine.snap(moving: box(51, 36), against: [box(0, 0)], zoom: 1)
    #expect(edge.snappedOrigin == CGPoint(x: 50, y: 40))
  }

  @Test func screenThresholdScalesAndClamps() {
    for (zoom, limit): (CGFloat, CGFloat) in [(0.1, 24), (0.5, 12), (1, 6), (2, 3), (8, 2)] {
      for offset in [limit, limit + 0.25] {
        let result = CanvasSnapEngine.snap(moving: box(100 + offset, 80 + offset), against: [box(0, 0)], zoom: zoom)
        #expect(result.adjustment == (offset == limit ? CGSize(width: -limit, height: -limit) : .zero))
      }
    }
  }

  @Test func equalGapsInBothDirections() {
    for x in [-133, 125, 260] as [CGFloat] {
      let others = x == 125 ? [box(256, 0), box(0, 0)] : [box(128, 0), box(0, 0), box(112, 180)]
      let result = CanvasSnapEngine.snap(moving: box(x, 3), against: others, zoom: 1)
      let expected: CGFloat = x < 0 ? -128 : x == 125 ? 128 : 256
      #expect(result.snappedOrigin == CGPoint(x: expected, y: 0))
      let first: CGFloat = x < 0 ? -28 : 100
      for start in [first, first + 128] {
        #expect(result.guides.contains(.equalSpacing(axis: .horizontal, start: start,
          end: start + 28, crossCoordinate: 40, gap: 28)))
      }
    }
  }

  @Test func verticalRhythmAndDisjointRows() {
    let pair = [box(0, 0), box(10, 110)]
    for y in [-107, 217] as [CGFloat] {
      let result = CanvasSnapEngine.snap(moving: box(0, y), against: pair, zoom: 1)
      #expect(result.snappedOrigin.y == (y < 0 ? -110 : 220))
      #expect(result.guides.filter { if case .equalSpacing(.vertical, _, _, _, 30) = $0 { true } else { false } }.count == 2)
    }
    let remote = CanvasSnapEngine.snap(moving: box(300, 217), against: pair, zoom: 1)
    #expect(remote.guides.isEmpty)
  }

  @Test func unequalSizesAndEdgePrecedence() {
    let pair = [box(5, 12, 80, 60), box(201, 20, 160, 130)]
    let moving = box(110, 10, 60, 60)
    let result = CanvasSnapEngine.snap(moving: moving, against: pair, zoom: 1)
    #expect(result.snappedOrigin == CGPoint(x: 113, y: 12))
    #expect(result.guides.contains(.equalSpacing(axis: .horizontal, start: 85, end: 113, crossCoordinate: 46, gap: 28)))
    #expect(result.guides.contains(.equalSpacing(axis: .horizontal, start: 173, end: 201, crossCoordinate: 46, gap: 28)))
    let edge = CanvasSnapEngine.snap(moving: moving, against: pair + [box(105, 400)], zoom: 1)
    #expect(edge.snappedOrigin.x == 105)
    #expect(edge.guides.allSatisfy { if case .alignment = $0 { true } else { false } })
  }

  @Test func invalidOrMissingGeometry() {
    let moving = box(4, 3)
    for candidates: [CGRect] in [[], [.zero, .null, .infinite, box(.nan, 0), box(0, 0, -1)]] {
      let result = CanvasSnapEngine.snap(moving: moving, against: candidates, zoom: 1)
      #expect(result.snappedOrigin == moving.origin)
      #expect(result.guides.isEmpty)
    }
    for invalid in [CGRect.zero, .null, .infinite, box(0, .nan)] {
      let result = CanvasSnapEngine.snap(moving: invalid, against: [moving], zoom: 1)
      #expect(result.adjustment == .zero && result.guides.isEmpty)
      #expect(result.snappedOrigin.x.isFinite && result.snappedOrigin.y.isFinite)
    }
    #expect(CanvasSnapEngine.snap(moving: moving, against: [box(0, 0)], zoom: .nan).guides.isEmpty)
  }
}
