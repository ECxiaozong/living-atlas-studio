import AppKit
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveKLecturePlotAndReplayUITests {
  private let harness = BoardOfficeTests()

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let found = find(child as AnyObject) { return found }
      }
      return nil
    }
    return find(window)
  }

  @Test func classroomPlotSheetAndUndo() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    // The attached sheet has its own accessibility host.
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApplication.shared.accessibilityAttributeValue(key) as? Bool ?? false
    NSApplication.shared.accessibilitySetValue(true, forAttribute: key)
    defer { NSApplication.shared.accessibilitySetValue(previous, forAttribute: key) }
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer {
      if let sheet = window.attachedSheet { window.endSheet(sheet) }
      window.orderOut(nil); window.contentView = nil; window.close()
    }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    let command = "cmd.blackboard-plot-function"
    #expect(!board.commandPaletteItems().contains { $0.id == command })
    board.classroomAction(.plotFunction)
    #expect(board.plotRequest == nil)
    board.startOneClickClass()
    try await harness.settle(window)
    let action = try #require(board.commandPaletteItems().first { $0.id == command })
    action.run()
    try await harness.settle(window, 500)
    let sheet = try #require(window.attachedSheet)
    try harness.capture(sheet, "function-plot", environment: "ATLAS_WAVE_K_SHOTS")
    let field = try #require(element("blackboard.plot.formula", in: sheet))
    let preview = try #require(element("blackboard.plot.preview", in: sheet))
    let insert = try #require(element("blackboard.plot.insert", in: sheet))
    // Compare the rendered Canvas itself, independently of the field's accessibility value.
    func previewImage() throws -> Data {
      let view = try #require(sheet.contentView)
      let frame = try #require(preview.accessibilityFrame?())
      let rect = view.convert(sheet.convertFromScreen(frame), from: nil)
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
      view.cacheDisplay(in: rect, to: bitmap)
      return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let original = try previewImage()
    field.setAccessibilityFocused?(true)
    try await harness.settle(sheet, 100)
    let editor = try #require(sheet.firstResponder as? NSTextView)
    func type(_ text: String) async throws {
      editor.selectAll(nil)
      editor.insertText(text, replacementRange: editor.selectedRange())
      try await harness.settle(sheet, 140)
    }
    try await type("sin(")
    #expect(insert.isAccessibilityEnabled?() == false)
    #expect(board.editableSketches.isEmpty)
    let empty = try previewImage()
    try await type("2/x")
    let changed = try previewImage()
    #expect(empty != original && changed != empty && changed != original)
    try #require(insert.isAccessibilityEnabled?() == true)
    try #require(insert.accessibilityPerformPress?() == true)
    try await harness.settle(window, 500)
    #expect(window.attachedSheet == nil)
    let marks = board.editableSketches
    #expect(marks.filter { $0.kind == .freehand }.count == 2)
    #expect(marks.contains { $0.text == "y = 2/x" })
    #expect(Set(marks.compactMap(\.diagramID)).count == 1)
    #expect(board.sketchController.selection.ids == Set(marks.map(\.id)))
    let frame = try #require(CanvasSketchGesture.outline(marks))
    let drag = CanvasSketchGesture(originals: marks, frame: frame, down: .zero, handle: nil)
    let moved = drag.preview(at: CGPoint(x: 20, y: 14), shift: false, centered: false)
    #expect(moved == marks.map { $0.translated(by: .init(width: 20, height: 14)) })
    let grip = frame.handles[2]
    let scale = CanvasSketchGesture(originals: marks, frame: frame, down: grip, handle: 2)
    let smaller = scale.preview(at: CGPoint(x: frame.geometryBounds.midX, y: frame.geometryBounds.midY),
      shift: true, centered: false)
    #expect(smaller.allSatisfy { $0.isValid })
    board.replayClassroomEdit(redo: false, source: .bar)
    try await harness.settle(window)
    #expect(board.editableSketches.isEmpty)
    #expect(try f.store.canvasSketches().isEmpty)
  }

  @Test func offlinePlayerControls() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.store.setBlackboardSettings(.init(true))
    var marks = try BlackboardGuides.functionPlot(.init(formula: "sin(x)"), origin: .zero).marks
    marks.append(.init(kind: .text, points: [.init(x: 20, y: 12)], text: "</text><script>bad()</script>"))
    try f.store.appendCanvasSketches(marks)
    let url = f.root.appendingPathComponent("notes.html")
    _ = try f.store.exportHandout(to: url, options: .init(mode: .completeHandout))
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 900), configuration: config)
    web.loadHTMLString(try String(contentsOf: url, encoding: .utf8), baseURL: nil)
    for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
    let result = try await web.evaluateJavaScript("""
      (() => {
        const q = s => document.querySelector(s), result = [];
        const state = () => result.push(q('output').textContent);
        const svg = q('svg').getBoundingClientRect(), img = q('img').getBoundingClientRect();
        if (svg.width !== img.width || svg.height !== img.height || svg.top !== img.top) return 'misaligned';
        if (document.scripts.length !== 1) return 'injection';
        state(); q('.back').click(); state();
        if (getComputedStyle(q('[data-step="2"]')).visibility !== 'hidden') return 'still visible';
        q('.next').click(); state();
        q('.speed').click(); result.push(q('.speed').textContent);
        q('.play').click(); state(); q('.play').click();
        q('input').value = 1; q('input').dispatchEvent(new Event('input')); state();
        return result.join(',');
      })()
      """)
    #expect(result as? String == "2 / 2,1 / 2,2 / 2,2×,0 / 2,1 / 2")
  }
}
