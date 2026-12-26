import Foundation
import PDFKit
import Testing
@testable import AtlasCore

struct WaveKFunctionPlotAndReplayTests {
  @Test func arithmeticAndDomains() throws {
    let examples: [(String, Double, Double)] = [
      ("y = 2x^2 - 8x + 5", 2, -3), ("2sin(x)", .pi / 2, 2), ("-x^2", 3, -9),
      ("2^3^2", 0, 512), ("2^-2", 0, 0.25), ("y＝２x＋１", 4, 9),
      ("（x＋1）（x－1）", 3, 8), (" F ( X ) = 3(X－1) × 2 ÷ 4", 3, 3),
      ("2pi + π + ln(e)", 0, 3 * .pi + 1), ("x sin(x)", .pi / 2, .pi / 2),
      ("floor(1.9)+ceil(.1)+log(100)+abs(-2)+exp(0)+cos(0)", 0, 8)
    ]
    for (formula, x, expected) in examples {
      let value = try #require(try MathExpression.parse(formula).evaluate(at: x))
      #expect(abs(value - expected) < 1e-10)
    }
    for formula in ["1/0", "sqrt(-1)", "tan(pi/2)", "ln(0)", "exp(800)", "1/(1/0)"] {
      #expect(try MathExpression.parse(formula).evaluate(at: 0) == nil)
    }
    for formula in ["", "y =", "sin(", "xx+", "x**2", "2.3.4", "x)", "x^", "2 3", "foo(0)",
                    String(repeating: "-", count: 64) + "x", String(repeating: "x^", count: 48) + "2"] {
      #expect(throws: AtlasStoreError.self) { try MathExpression.parse(formula) }
    }
  }

  @Test func featuresAndClipping() throws {
    func analyze(_ formula: String) throws -> [MathPlotFeature] {
      MathPlotFeature.analyze(try MathExpression.parse(formula), xRange: -5...5, yRange: -5...5)
    }
    let features = try analyze("y = x^2 - 2x - 3")
    let expected: [(MathPlotFeature.Kind, Double, Double, String)] = [
      (.yIntercept, 0, -3, "(0, -3)"), (.root, -1, 0, "(-1, 0)"),
      (.root, 3, 0, "(3, 0)"), (.localMin, 1, -4, "(1, -4)")
    ]
    #expect(features.count == expected.count)
    for (kind, x, y, label) in expected {
      #expect(features.contains { $0.kind == kind && abs($0.x - x) < 1e-6 && abs($0.y - y) < 1e-6 && $0.label == label })
    }
    #expect(try analyze("(x-1.123)^2").contains { $0.kind == .root && abs($0.x - 1.123) < 1e-6 })
    #expect(try analyze("1/(x-0.0123)").isEmpty)
    #expect(try analyze("sin(10x)").count == 8)
    #expect(throws: AtlasStoreError.self) { try BlackboardGuides.functionPlot(.init(formula: "x", xMin: 5), origin: .zero) }
    for formula in ["1/x", "tan(x)"] {
      let marks = try BlackboardGuides.functionPlot(.init(formula: formula), origin: .init(x: 10, y: 20)).marks
      #expect(marks.allSatisfy { $0.isValid && $0.bounds.width.isFinite && $0.bounds.height.isFinite && $0.diagramID != nil })
      #expect(Set(marks.compactMap(\.diagramID)).count == 1)
      let curves = marks.filter { $0.kind == .freehand }
      #expect(curves.count >= (formula == "1/x" ? 2 : 5))
      for curve in curves {
        #expect(curve.strokeWidth == 2.2 && curve.roughness == 0)
        #expect(curve.points.allSatisfy { (20...400).contains($0.y) })
        if formula == "1/x" { #expect(curve.geometryBounds.maxX < 200 || curve.geometryBounds.minX > 200) }
        for (a,b) in zip(curve.points, curve.points.dropFirst()) { #expect(abs(a.y - b.y) <= 152) }
      }
      let data = try JSONEncoder().encode(marks)
      #expect(try JSONDecoder().decode([CanvasSketchElement].self, from: data) == marks)
    }
  }

  @Test func edgeAxesAndStepDiscontinuities() throws {
    let spec = FunctionPlotSpec(formula: "floor(x)", xMin: 1, xMax: 6, yMin: 1, yMax: 7, showFeatures: false)
    let plot = try BlackboardGuides.functionPlot(spec, origin: .zero)
    #expect(plot.features.isEmpty)
    let axes = plot.marks.filter { $0.kind == .arrow }
    #expect(axes.count == 2 && axes[0].geometryBounds.minY == 380 && axes[1].geometryBounds.minX == 0)
    let pieces = plot.marks.filter { $0.kind == .freehand }
    #expect(pieces.count == 5 && pieces.allSatisfy { $0.geometryBounds.height == 0 })
    let tan = try BlackboardGuides.functionPlot(.init(formula: "tan(x)", yMin: -1e5, yMax: 1e5), origin: .zero)
    #expect(tan.marks.filter { $0.kind == .freehand }.count == 5)
  }

  @Test func chronologicalHandout() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    try store.setBlackboardSettings(.init(true))
    let lesson = ClassroomLessonSession()
    try store.saveLessonSession(lesson)
    var marks = try BlackboardGuides.functionPlot(.init(formula: "x^2 - 2x - 3"), origin: .zero).marks
    for i in marks.indices {
      marks[i].createdAt = lesson.startedAt.addingTimeInterval(3)
      marks[i].sessionID = lesson.id
    }
    for (index, time) in [4, 2, 1, 2].enumerated() {
      let y = Double(160 - index * 40)
      var stroke = CanvasSketchElement(kind: .freehand, points: [.init(x: 30, y: y), .init(x: 90, y: y)],
        isHighlighter: index == 2, sessionID: lesson.id, createdAt: lesson.startedAt.addingTimeInterval(Double(time)))
      stroke.strokeHex = ["#AA0004", "#AA0002", "#AA0001", "#AA0003"][index]
      marks.append(stroke)
    }
    try store.appendCanvasSketches(marks)
    let pdf = root.appendingPathComponent("lesson.pdf"), html = root.appendingPathComponent("lesson.html")
    let options = HandoutExportOptions(mode: .completeHandout, sessionID: lesson.id)
    let pages = try store.exportHandout(to: pdf, options: options)
    let doc = try #require(PDFDocument(url: pdf))
    #expect(doc.pageCount == 1 && pages.pageCount == 1)
    #expect(doc.outlineRoot?.numberOfChildren == 1)
    #expect(doc.string?.contains("x^2") == true)
    #expect(try store.exportHandout(to: html, options: options).pageCount == 1)
    let source = try String(contentsOf: html, encoding: .utf8)
    #expect(source.contains(#"<svg class="ink-layer" viewBox="0 0 1080.0 1527.0" preserveAspectRatio="xMidYMid meet">"#))
    let parts = source.components(separatedBy: "<g data-step=\"")
    try #require(parts.count == 6)
    for (i, token) in ["#AA0001", "#AA0002", "#AA0003", "x^2", "#AA0004"].enumerated() {
      #expect(parts[i + 1].hasPrefix("\(i + 1)\"") && parts[i + 1].contains(token))
    }
    #expect(parts[1].contains("opacity=\"0.34\"") && parts[4].contains("<polygon"))
    #expect(source.contains("class=\"replay-bar\"") && source.contains("type=\"range\""))
    #expect(source.contains("@media print") && source.contains("visibility: visible !important"))
    #expect(!source.contains("<script src="))
  }
}
