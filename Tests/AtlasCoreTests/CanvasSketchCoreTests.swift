@testable import AtlasCore
import CoreGraphics
import Foundation
import GRDB
import Testing

@Suite struct CanvasSketchCoreTests {
  @Test func pressureControlsRibbonThicknessAlongBothAxes() {
    for vertical in [false, true] {
      func thickness(_ pressure: Double) -> CGFloat {
        let points = (0..<9).map { i in
          CanvasSketchPoint(x: vertical ? 0 : Double(i * 9), y: vertical ? Double(i * 9) : 0, p: pressure)
        }
        let mark = CanvasSketchElement(kind: .freehand, points: points, strokeWidth: 8)
        let bounds = CanvasSketchGeometry.compile(mark).stroke.boundingBoxOfPath
        #expect(mark.bounds.contains(bounds))
        return vertical ? bounds.width : bounds.height
      }
      #expect(thickness(0.96) > thickness(0.12) * 2.5)
    }
  }

  @Test func oldFreehandJSONRetainsVelocityTaper() throws {
    let json = """
      {"id":"old","kind":"freehand","points":[{"x":0,"y":0},{"x":6,"y":0},{"x":24,"y":0}],"ink":"red","strokeWidth":2.4,"filled":false,"revision":1,"seed":1}
      """
    let stroke = try JSONDecoder().decode(CanvasSketchElement.self, from: Data(json.utf8))
    #expect(stroke.points.allSatisfy { $0.p == nil })
    let d = CanvasSketchGeometry.svgPathData(from: CanvasSketchGeometry.compile(stroke).stroke)
    #expect(d == "M0.0 0.0 Q0.0 1.0 3.0 1.2 Q6.0 1.4 15.0 1.2 Q24.0 0.9 24.0 0.0 Q24.0 -0.9 15.0 -1.2 Q6.0 -1.4 3.0 -1.2 Q0.0 -1.0 0.0 0.0 Z")
  }

  @Test func decimatedPressureSurvivesDatabaseReopen() throws {
    let samples = [0.12, 0.13, 0.96, 0.14, 0.15, 0.72].enumerated().map { i, p in
      CanvasSketchPoint(x: Double(i) * 0.3, y: 0, p: p)
    }
    let points = CanvasSketchGeometry.simplifyFreehand(samples)
    #expect(points == [samples[0], samples[2], samples[3], samples[5]])
    let ramp = [0.12, 0.31, 0.39, 0.31, 0.10].enumerated().map { i, p in
      CanvasSketchPoint(x: Double(i) * 0.3, y: 0, p: p)
    }
    #expect(CanvasSketchGeometry.simplifyFreehand(ramp).contains(ramp[2]))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let stroke = CanvasSketchElement(kind: .freehand, points: points)
    try AtlasStore(directory: root).appendCanvasSketch(stroke)
    let reopened = try AtlasStore(directory: root)
    #expect(try reopened.canvasSketches() == [stroke])
    let version = try reopened.canvasDatabase.read { db in
      try Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta WHERE singleton=1")
    }
    #expect(version == 1)
  }

  @Test func geometryIsDeterministicAndProducesValidPathsAndSVG() {
    let rect = CanvasSketchElement(
      kind: .rectangle,
      points: [.init(x: 100, y: 80), .init(x: 340, y: 220)],
      ink: .red,
      strokeWidth: 2.2,
      filled: true,
      seed: 42
    )
    let first = CanvasSketchGeometry.compile(rect)
    let second = CanvasSketchGeometry.compile(rect)
    #expect(!first.stroke.isEmpty)
    #expect(first.fill != nil)
    #expect(!first.isFilledRibbon)
    #expect(CanvasSketchGeometry.svgPathData(from: first.stroke) == CanvasSketchGeometry.svgPathData(from: second.stroke))

    let ellipse = CanvasSketchElement(
      kind: .ellipse,
      points: [.init(x: 20, y: 20), .init(x: 180, y: 120)],
      ink: .brass,
      filled: true,
      seed: 99
    )
    let compiledEllipse = CanvasSketchGeometry.compile(ellipse)
    #expect(!compiledEllipse.stroke.isEmpty && compiledEllipse.fill != nil)

    let arrow = CanvasSketchElement(
      kind: .arrow,
      points: [.init(x: 10, y: 10), .init(x: 210, y: 150)],
      ink: .ocean,
      seed: 7
    )
    let compiledArrow = CanvasSketchGeometry.compile(arrow)
    #expect(!compiledArrow.stroke.isEmpty && compiledArrow.fill == nil)

    let rawPts = (0...16).map { i in
      CanvasSketchPoint(x: Double(i * 12), y: sin(Double(i) * 0.4) * 28 + 100)
    }
    let freehand = CanvasSketchElement(
      kind: .freehand,
      points: CanvasSketchGeometry.simplifyFreehand(rawPts),
      ink: .ink,
      strokeWidth: 2.6,
      seed: 13
    )
    let compiledFreehand = CanvasSketchGeometry.compile(freehand)
    #expect(compiledFreehand.isFilledRibbon)
    #expect(!compiledFreehand.stroke.isEmpty)
    #expect(CanvasSketchGeometry.svgPathData(from: compiledFreehand.stroke).contains("Z"))
  }

  @Test func hitTestsAllFourSketchKindsAccurately() {
    let rect = CanvasSketchElement(kind: .rectangle, points: [.init(x: 100, y: 100), .init(x: 300, y: 240)], filled: false)
    #expect(rect.hitTest(worldPoint: CGPoint(x: 100, y: 170)))
    #expect(!rect.hitTest(worldPoint: CGPoint(x: 200, y: 170)))
    #expect(!rect.hitTest(worldPoint: CGPoint(x: 500, y: 500)))

    let filledRect = CanvasSketchElement(kind: .rectangle, points: [.init(x: 100, y: 100), .init(x: 300, y: 240)], filled: true)
    #expect(filledRect.hitTest(worldPoint: CGPoint(x: 200, y: 170)))

    let ellipse = CanvasSketchElement(kind: .ellipse, points: [.init(x: 0, y: 0), .init(x: 200, y: 100)], filled: false)
    #expect(ellipse.hitTest(worldPoint: CGPoint(x: 200, y: 50)))
    #expect(!ellipse.hitTest(worldPoint: CGPoint(x: 100, y: 50)))

    let arrow = CanvasSketchElement(kind: .arrow, points: [.init(x: 0, y: 0), .init(x: 200, y: 0)])
    #expect(arrow.hitTest(worldPoint: CGPoint(x: 100, y: 4)))
    #expect(!arrow.hitTest(worldPoint: CGPoint(x: 100, y: 40)))

    let stroke = CanvasSketchElement(kind: .freehand, points: [.init(x: 10, y: 10), .init(x: 90, y: 10), .init(x: 160, y: 40)])
    #expect(stroke.hitTest(worldPoint: CGPoint(x: 50, y: 12)))
    #expect(!stroke.hitTest(worldPoint: CGPoint(x: 50, y: 80)))
  }

  @Test(arguments: [CanvasSketchElement.Kind.rectangle, .ellipse])
  func hachureIsSeededAndClipped(_ kind: CanvasSketchElement.Kind) throws {
    var mark = CanvasSketchElement(kind: kind, points: [.init(x: 243, y: 128), .init(x: -13, y: 7)],
                                 strokeWidth: 3.8, fillStyle: .hachure, seed: 187)
    let compiled = CanvasSketchGeometry.compile(mark)
    let path = try #require(compiled.hachure)
    #expect(compiled.fill == nil)
    let data = CanvasSketchGeometry.svgPathData(from: path)
    let repeatPath = try #require(CanvasSketchGeometry.compile(mark).hachure)
    #expect(data == CanvasSketchGeometry.svgPathData(from: repeatPath))
    mark.seed += 1
    let other = try #require(CanvasSketchGeometry.compile(mark).hachure)
    #expect(data != CanvasSketchGeometry.svgPathData(from: other))
    var start = CGPoint.zero
    var slopes = Set<Int>()
    var curves = 0
    let r = mark.geometryBounds
    path.applyWithBlock { item in
      let e = item.pointee
      let count = e.type == .addQuadCurveToPoint ? 2 : 1
      for i in 0..<count {
        let p = e.points[i]
        #expect(r.contains(p))
        if kind == .ellipse {
          #expect(hypot((p.x - r.midX) / (r.width / 2), (p.y - r.midY) / (r.height / 2)) < 1)
        }
      }
      if e.type == .moveToPoint { start = e.points[0] }
      if e.type == .addQuadCurveToPoint {
        curves += 1
        slopes.insert(Int((atan2(e.points[1].y - start.y, e.points[1].x - start.x) * 180 / .pi).rounded()))
      }
    }
    #expect(curves > 20)
    #expect(slopes == [-41, 49])
    mark.fillStyle = .solid
    #expect(CanvasSketchGeometry.compile(mark).hachure == nil)
    mark.fillStyle = CanvasSketchElement.FillStyle.none
    #expect(CanvasSketchGeometry.compile(mark).fill == nil)
  }

  @Test func shiftConstraintsCoverEveryQuadrantAndCompassDirection() {
    let start = CGPoint(x: 9, y: -17)
    for kind: CanvasSketchElement.Kind in [.rectangle, .ellipse] {
      for dx: CGFloat in [-30, 30] {
        for dy: CGFloat in [-12, 12] {
          let end = CGPoint(x: start.x + dx, y: start.y + dy)
          let p = CanvasSketchGeometry.constrained(end, from: start, kind: kind)
          #expect(p.x == end.x && p.y == start.y + (dy < 0 ? -30 : 30))
        }
      }
    }
    for i in 0..<8 {
      let angle = CGFloat(i) * .pi / 4
      let end = CGPoint(x: start.x + 52 * cos(angle + 0.16), y: start.y + 52 * sin(angle + 0.16))
      let p = CanvasSketchGeometry.constrained(end, from: start, kind: .arrow)
      #expect(abs(p.x - start.x - 52 * cos(angle)) < 0.0001)
      #expect(abs(p.y - start.y - 52 * sin(angle)) < 0.0001)
    }
    #expect(CanvasSketchGeometry.constrained(start, from: start, kind: .arrow) == start)
  }

  @Test func transformsKeepAnchorPressureAndIdentity() {
    let mark = CanvasSketchElement(kind: .freehand, points: [.init(x: 10, y: 10), .init(x: 15, y: 16, p: 0.4), .init(x: 30, y: 20)])
    let moved = mark.translated(by: CGSize(width: -12, height: 28))
    #expect(moved.points[1] == .init(x: 3, y: 44, p: 0.4))
    #expect(moved.id == mark.id && moved.seed == mark.seed)
    let free = mark.resized(handle: 2, to: CGPoint(x: 50, y: 40))
    #expect(free.points[1] == .init(x: 20, y: 28, p: 0.4))
    for handle in mark.handles.indices {
      let anchor = (handle + 2) % 4
      let fixed = mark.handles[anchor]
      let old = mark.handles[handle]
      let target = CGPoint(x: old.x + (old.x - fixed.x), y: old.y + (old.y - fixed.y) / 2)
      let scaled = mark.resized(handle: handle, to: target, proportional: true)
      #expect(scaled.handles[anchor] == fixed)
      #expect(abs(scaled.geometryBounds.width / scaled.geometryBounds.height - 2) < 0.000001)
    }
    let arrow = CanvasSketchElement(kind: .arrow, points: [.init(x: 10, y: 20), .init(x: 30, y: 40)])
    for index in 0..<2 {
      let edited = arrow.resized(handle: index, to: .zero)
      #expect(edited.handles[index] == .zero && edited.handles[1 - index] == arrow.handles[1 - index])
    }
  }

  @Test func textMetricsIncludeBlankLinesAndResizeAroundOppositeCorner() {
    var mark = CanvasSketchElement(kind: .text, points: [.init(x: -3, y: 21)], text: "Wide 水面\n\nA")
    let r = mark.geometryBounds
    #expect(mark.isValid && mark.textSize == 17)
    #expect(r.height == 3 * mark.textLayout.lineHeight)
    #expect(mark.hitTest(worldPoint: CGPoint(x: r.midX, y: r.midY), tolerance: 0))
    #expect(!mark.hitTest(worldPoint: CGPoint(x: r.maxX + 2, y: r.maxY), tolerance: 0))
    let scaled = mark.resized(handle: 0, to: CGPoint(x: r.minX - r.width, y: r.minY - r.height))
    #expect(scaled.textSize == 34 && scaled.handles[2] == mark.handles[2])
    mark.text = "i"
    #expect(mark.geometryBounds.width < r.width && mark.geometryBounds.height < r.height)
    mark.text = "  \n"
    #expect(!mark.isValid)
  }

  @Test(arguments: [false, true]) func legacyJSONRoundTrip(_ filled: Bool) throws {
    let json = """
      {"id":"old","kind":"ellipse","points":[{"x":0,"y":0},{"x":100,"y":40}],"ink":"red","strokeWidth":2,"filled":\(filled),"revision":1,"seed":7}
      """
    var old = try JSONDecoder().decode(CanvasSketchElement.self, from: Data(json.utf8))
    #expect(old.fillStyle == nil && old.text == nil && old.fontSize == nil)
    #expect(old.effectiveFill == (filled ? .solid : .none))
    for style in CanvasSketchElement.FillStyle.allCases {
      old.fillStyle = style
      let encoded = try JSONEncoder().encode(old)
      let fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
      #expect(fields["filled"] as? Bool == (style != .none))
      #expect(fields["fillStyle"] as? String == style.rawValue)
      #expect(try JSONDecoder().decode(CanvasSketchElement.self, from: encoded) == old)
    }
  }

  @Test func storePersistsAndUndoesSketchesCleanly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-core-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)

    let a = CanvasSketchElement(kind: .rectangle, points: [.init(x: 10, y: 20), .init(x: 180, y: 120)], ink: .red, filled: true, seed: 101)
    let b = CanvasSketchElement(kind: .arrow, points: [.init(x: 180, y: 70), .init(x: 300, y: 70)], ink: .ocean, seed: 202)
    try store.appendCanvasSketch(a)
    try store.appendCanvasSketch(b)
    #expect(try store.canvasSketches() == [a, b])

    // Undo second stroke
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == [a])

    // Redo second stroke
    #expect(try store.replayMapEdit(redo: true))
    #expect(try store.canvasSketches() == [a, b])

    // Erase first stroke & undo erase
    #expect(try store.removeCanvasSketch(id: a.id))
    #expect(try store.canvasSketches() == [b])
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == [a, b])

    let moved = a.translated(by: CGSize(width: 5, height: -7))
    try store.replaceCanvasSketch(a, with: moved)
    try store.replaceCanvasSketch(a, with: a.translated(by: CGSize(width: 9, height: 3)))
    let edited = try store.canvasSketches()
    #expect(edited.count == 2 && edited[0].points == moved.points && edited[1] == b)
    #expect(edited[0].revision == a.revision + 1)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == [a, b])

    // Clear & undo clear
    try store.clearCanvasSketches()
    #expect(try store.canvasSketches().isEmpty)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == [a, b])
  }
}
