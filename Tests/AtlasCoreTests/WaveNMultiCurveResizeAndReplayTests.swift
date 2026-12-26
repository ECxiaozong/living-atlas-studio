import AppKit
import Testing
@testable import AtlasCore

struct WaveNMultiCurveResizeAndReplayTests {
  @Test func pairedIntersectionsLegendsAndSharedDiagram() throws {
    var spec = FunctionPlotSpec(formula: "x^2 - 2x - 3")
    spec.curves.append(.init(formula: "x - 1", ink: .red))
    let plot = try BlackboardGuides.functionPlot(spec, origin: .zero)
    let hits = plot.features.filter { $0.kind == .intersection }
    try #require(hits.count == 2)
    for (hit, x) in zip(hits, [(3 - sqrt(17.0)) / 2, (3 + sqrt(17.0)) / 2]) {
      #expect(abs(hit.x - x) < 1e-6 && abs(hit.y - (x - 1)) < 1e-6)
      #expect(plot.marks.contains { $0.text == hit.label && $0.ink == .brass })
    }
    let first = try #require(plot.marks.first { $0.text == "y₁ = x^2 - 2x - 3" })
    let second = try #require(plot.marks.first { $0.text == "y₂ = x - 1" })
    #expect(first.geometryBounds.maxY < second.geometryBounds.minY)
    #expect(first.ink == .ocean && second.ink == .red)
    #expect(Set(plot.marks.filter { $0.kind == .freehand }.map(\.ink)) == [.ocean, .red])
    #expect(Set(plot.marks.map(\.diagramID)).count == 1 && first.diagramID != nil)
    spec.curves[1].formula = "x - 3"
    spec.curves.append(.init(formula: "2x - 3", ink: .green))
    let triple = try BlackboardGuides.functionPlot(spec, origin: .zero)
    #expect(triple.features.filter { $0.label == "(0, -3)" }.count == 1)
    #expect(triple.features.contains { $0.kind == .intersection && $0.label == "(3, 0)" })
    #expect(triple.marks.contains { $0.text == "y₃ = 2x - 3" && $0.ink == .green })
    spec.showFeatures = false
    #expect(try BlackboardGuides.functionPlot(spec, origin: .zero).features.isEmpty)
  }

  @Test func tangenciesPolesAndBounds() throws {
    func hits(_ f: String, _ g: String, y: ClosedRange<Double> = -5...5) throws -> [MathPlotFeature] {
      MathPlotFeature.intersections(try .parse(f), try .parse(g), xRange: -5...5, yRange: y)
    }
    #expect(try hits("1/x", "x").map(\.label) == ["(-1, -1)", "(1, 1)"])
    #expect(try hits("1/(x-0.0123)", "0").isEmpty)
    #expect(try hits("floor(x)","0.5").isEmpty)
    #expect(try hits("x", "1x").isEmpty)
    #expect(try hits("x^2","4", y: -2...2).isEmpty)
    let touch = try hits("(x-0.12345)^2 + x", "x")
    try #require(touch.count == 1)
    #expect(abs(touch[0].x - 0.12345) < 1e-6)
  }

  @Test func resizeAlignmentDimensionsAndMinimum() {
    let base = CGRect(x: 30, y: 60, width: 240, height: 160)
    let minimum = CGSize(width: 150, height: 80)
    func snap(_ raw: CGSize, _ neighbor: CGRect, zoom: CGFloat = 1) -> CanvasResizeSnapResult {
      CanvasSnapEngine.snapResize(original: base, rawSize: raw, minSize: minimum, against: [neighbor], zoom: zoom)
    }
    let raw = CGSize(width: 363, height: 236)
    let edge = CGRect(x: 390, y: 300, width: 210, height: 110)
    let result = snap(raw, edge)
    #expect(result.snappedSize == CGSize(width: 360, height: 240))
    #expect(result.guides == [
      .alignment(axis: .vertical, coordinate: 390, spanStart: 60, spanEnd: 410),
      .alignment(axis: .horizontal, coordinate: 300, spanStart: 30, spanEnd: 600)
    ])
    #expect(snap(raw, edge, zoom: 3).guides.isEmpty)
    let peer = CGRect(x: 700, y: 500, width: 360, height: 240)
    let match = snap(raw, peer)
    #expect(match.snappedSize == result.snappedSize)
    #expect(match.guides.count == 4)
    #expect(match.guides.contains(.equalSpacing(axis: .horizontal, start: 700, end: 1060, crossCoordinate: 500, gap: 360)))
    #expect(match.guides.contains(.equalSpacing(axis: .vertical, start: 60, end: 300, crossCoordinate: 30, gap: 240)))
    let small = snap(CGSize(width: 147, height: 76), CGRect(x: 178, y: 139, width: 147, height: 76))
    #expect(small.snappedSize == minimum && small.guides.isEmpty)
  }

  @Test func offlineHandoutNavigationReplayAndPrint() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    try store.setBlackboardSettings(.init(true))
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 80,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0))
    let image = try BoardImage.decode(#require(bitmap.representation(using: .png, properties: [:])))
    for i in 0...1 {
      let y = Double(i * 3000)
      _ = try store.addBoardImage(image, caption: "Q\(i + 1) & <x>", at: CGPoint(x: 0, y: y), exact: true)
      try store.appendCanvasSketches([.init(kind: .line, points: [.init(x: 50, y: y + 210), .init(x: 125, y: y + 240)])])
    }
    let url = root.appendingPathComponent("lesson.html")
    let result = try store.exportHandout(to: url, options: .init(mode: .completeHandout))
    #expect(result.problems.count == 2)
    let source = try String(contentsOf: url, encoding: .utf8)
    for token in ["class=\"toc-bar\"", "href=\"#problem-1\"", "href=\"#problem-2\"", "id=\"problem-1\"",
                  "id=\"problem-2\"", "&amp; &lt;x&gt;", "addEventListener('keydown'", "Space", "ArrowLeft",
                  "ArrowRight", "[0.5, 1, 2, 4]", "[900, 450, 225, 112]", "@media (prefers-color-scheme: dark)",
                  "class=\"theme-toggle\"", "@media print", ".toc-bar,.theme-toggle,.replay-bar",
                  "[data-step] { opacity: 1 !important; visibility: visible !important; }"] {
      #expect(source.contains(token), "\(token)")
    }
  }
}
