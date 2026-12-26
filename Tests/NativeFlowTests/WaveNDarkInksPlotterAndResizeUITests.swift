import AppKit
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveNDarkInksPlotterAndResizeUITests {
  private let harness = BoardOfficeTests()

  @Test func wcagAAOnPaperAndBothObsidianSurfaces() throws {
    // Independently calculated sRGB ratios, in paper, panel, desk order.
    let expected: [CanvasEdgeStyle.Ink: [Double]] = [
      .ink: [14.016263, 13.307843, 15.193987], .ocean: [8.255676, 6.630531, 7.570287],
      .brass: [6.223345, 7.993232, 9.126127], .red: [6.128562, 5.043941, 5.758828],
      .gray: [6.837970, 8.299417, 9.475708], .green: [6.448508, 7.063307, 8.064402]
    ]
    let backgrounds: [UInt32] = [0xFAF8F2, 0x20262C, 0x181A1D]
    for ink in CanvasEdgeStyle.Ink.allCases {
      let ratios = try #require(expected[ink])
      let plot = try BlackboardGuides.functionPlot(.init(formula: "x", ink: ink), origin: .zero)
      let curve = try #require(plot.marks.first { $0.kind == .freehand })
      let axis = try #require(plot.marks.first { $0.kind == .arrow })
      #expect(curve.inkOpacity == 1 && axis.inkOpacity == 1)
      for (i, background) in backgrounds.enumerated() {
        var environment = EnvironmentValues()
        environment.colorScheme = i == 0 ? .light : .dark
        func luminance(_ color: Color) -> Double {
          let rgb = color.resolve(in: environment)
          #expect(rgb.opacity == 1)
          return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
        }
        let a = luminance(ink.color), b = luminance(AtlasPalette.color(background))
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        #expect(ratio >= 4.5)
        #expect(luminance(CanvasSketchPathCache.displayInk(curve)) == a)
        #expect(luminance(CanvasSketchPathCache.displayInk(axis)) == luminance(CanvasEdgeStyle.Ink.ink.color))
        #expect(abs(ratio - ratios[i]) < 0.0001, "\(ink) on \(background): \(ratio)")
      }
    }
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var visited = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard visited.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    return find(window)
  }

  @Test func shortcutMultipleCurvesPiPreviewInsertAndUndo() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApplication.shared.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer {
      if let sheet = window.attachedSheet { window.endSheet(sheet) }
      window.orderOut(nil); window.contentView = nil; window.close()
    }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.startOneClickClass()
    try await harness.settle(window)
    try harness.key(window, "g", code: 5, mods: [.option, .command])
    try await harness.settle(window, 500)
    let sheet = try #require(window.attachedSheet)
    func press(_ suffix: String) async throws {
      let control = try #require(element("blackboard.plot." + suffix, in: sheet))
      try #require(control.accessibilityPerformPress?() == true)
      try await harness.settle(sheet, 220)
    }
    func preview() throws -> Data {
      let canvas = try #require(element("blackboard.plot.preview", in: sheet))
      let view = try #require(sheet.contentView)
      let bounds = try #require(canvas.accessibilityFrame?())
      let rect = view.convert(sheet.convertFromScreen(bounds), from: nil)
      let image = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
      view.cacheDisplay(in: rect, to: image)
      return try #require(image.representation(using: .png, properties: [:]))
    }
    let original = try preview()
    try await press("addCurve")
    let dual = try preview()
    #expect(dual != original)
    #expect(element("blackboard.plot.formula.2", in: sheet) != nil)
    try await press("addCurve")
    #expect(element("blackboard.plot.addCurve", in: sheet)?.isAccessibilityEnabled?() == false)
    try await press("removeCurve.3")
    try await press("range.2π")
    #expect(try preview() != dual)
    let insert = try #require(element("blackboard.plot.insert", in: sheet))
    try #require(insert.isAccessibilityEnabled?() == true)
    let formula = try #require(element("blackboard.plot.formula.2", in: sheet))
    formula.setAccessibilityFocused?(true)
    try await harness.settle(sheet, 100)
    let submit = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    if !sheet.performKeyEquivalent(with: submit) { sheet.sendEvent(submit) }
    try await harness.settle(window, 500)
    try #require(window.attachedSheet == nil)
    let marks = board.editableSketches
    let labels = marks.compactMap(\.text)
    #expect(labels.contains("y₂ = x - 1"))
    #expect(labels.contains("-6.28319"))
    #expect(Set(marks.compactMap(\.diagramID)).count == 1)
    board.replayClassroomEdit(redo: false, source: .bar)
    try await harness.settle(window)
    #expect(board.editableSketches.isEmpty)
    #expect(try f.store.canvasSketches().isEmpty)
  }

  @Test func liveResizeAndPersistedSizes() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let id = try store.quickCaptureCard(title: "A", body: "", at: .init(x: 210, y: 170)).id
    let peer = try store.quickCaptureCard(title: "B", body: "", at: .init(x: 740, y: 170))
    try store.resizeMapEntry(peer, width: 360, height: 240)
    let start = CGRect(x: 40, y: 380, width: 260, height: 180)
    let group = try store.createMapRegion(title: "C", frame: start)
    try store.createMapRegion(title: "D", frame: CGRect(x: 650, y: 380, width: 360, height: 240))
    try store.saveViewState(MapCamera(x: 0, y: 0, zoom: 1), key: "map.camera")
    let window = harness.nativeWindow(MapOverview(s: f.session, store: store).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(store))
    for bypass in [false, true] {
      let entry = try #require(try store.atlasMap().entries.first { $0.id == id })
      let rect = board.reserved(entry)
      let raw = CGSize(width: (363 - rect.width) * board.camera.zoom, height: (238 - rect.height) * board.camera.zoom)
      let expected = bypass ? CGSize(width: 363, height: 238) : CGSize(width: 360, height: 240)
      board.resizeCard(entry, raw: raw, finished: false, bypassSnap: bypass)
      #expect(board.resizeFeedback?.size == expected && board.snapGuides.isEmpty == bypass)
      board.resizeCard(entry, raw: raw, finished: true, bypassSnap: bypass)
      let saved = try #require(try store.atlasMap().entries.first { $0.id == id })
      #expect(saved.readingWidth == expected.width && saved.readingHeight == expected.height)
      let region = try #require(try store.canvasRegions().first { $0.id == group })
      let delta = CGSize(width: (363 - region.frame.width) * board.camera.zoom,
                         height: (238 - region.frame.height) * board.camera.zoom)
      board.resizeGroup(region, edges: [.right, .bottom], raw: delta, finished: false, bypassSnap: bypass)
      #expect(board.resizeFeedback?.size == expected && board.snapGuides.isEmpty == bypass)
      board.resizeGroup(region, edges: [.right, .bottom], raw: delta, finished: true, bypassSnap: bypass)
      #expect(try store.canvasRegions().first { $0.id == group }?.frame == CGRect(origin: start.origin, size: expected))
      #expect(board.resizeFeedback == nil && board.snapGuides.isEmpty && board.snapMonitor == nil)
    }
    let region = try #require(try store.canvasRegions().first { $0.id == group })
    board.resizeGroup(region, edges: .left, raw: .init(width: 5, height: 0), finished: false, bypassSnap: false)
    #expect(board.resizeRegion?.frame.maxX == region.frame.maxX)
    #expect(board.resizeRegion?.frame.height == region.frame.height)
    board.cancelSnap()
    board.resizeGroup(region, edges: .left, raw: .init(width: 5, height: 0), finished: true, bypassSnap: false)
    #expect(board.resizeFeedback == nil && board.snapGuides.isEmpty)
    #expect(try store.canvasRegions().first { $0.id == group }?.frame == region.frame)
  }

  @Test func offlineKeyboardSpeedAndTheme() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.store.setBlackboardSettings(.init(true))
    try f.store.appendCanvasSketches([10.0, 60.0].map { y in
      .init(kind: .line, points: [.init(x: 10, y: y), .init(x: 120, y: y)])
    })
    let url = f.root.appendingPathComponent("replay.html")
    _ = try f.store.exportHandout(to: url, options: .init(mode: .completeHandout))
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 900), configuration: config)
    web.loadHTMLString(try String(contentsOf: url, encoding: .utf8), baseURL: nil)
    for _ in 0..<100 where web.isLoading { try await Task.sleep(for: .milliseconds(50)) }
    let result = try await web.evaluateJavaScript("""
      (() => {
        const q = s => document.querySelector(s), output = [];
        function key(code) {
          const event = new KeyboardEvent('keydown',{code, key:code, cancelable:true});
          document.dispatchEvent(event);
          output.push(event.defaultPrevented, q('output').textContent);
        }
        key('ArrowLeft'); key('ArrowRight'); key('Space'); key('Space');
        q('input').focus(); key('ArrowRight');
        for(let i=0;i<4;i++){q('.speed').click();output.push(q('.speed').textContent)}
        const desk = () => getComputedStyle(document.body).backgroundColor;
        const first = desk(); q('.theme-toggle').click(); output.push(first !== desk());
        q('.theme-toggle').click(); output.push(first === desk(), !q('.toc-bar'));
        return output.join(',');
      })()
      """)
    #expect(result as? String == "true,1 / 2,true,2 / 2,true,0 / 2,true,0 / 2,false,0 / 2,2×,4×,0.5×,1×,true,true,true")
  }
}
