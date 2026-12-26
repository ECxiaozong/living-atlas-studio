import AppKit
@testable import AtlasCore
import GRDB
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct CanvasSketchTests {
  private let harness = BoardOfficeTests()

  @Test func stylusPressureAndToolFollowProximity() {
    var stylus = CanvasStylusState()
    #expect(stylus.sample(1, tabletPoint: false) == nil)
    #expect(stylus.sample(0.37, tabletPoint: true) == 0.37)
    #expect(stylus.sample(0, tabletPoint: false) == nil)
    stylus.proximity(entering: true, device: .pen)
    #expect(stylus.inProximity && stylus.pointingDevice == .pen)
    #expect(stylus.sample(0, tabletPoint: false) == 0.05)
    #expect(stylus.sample(1.3, tabletPoint: true) == 1)
    #expect(stylus.lastPressure == 1)
    stylus.proximity(entering: true, device: .eraser)
    #expect(stylus.effectiveTool(selected: .pen) == .eraser)
    stylus.proximity(entering: true, device: .pen)
    #expect(stylus.effectiveTool(selected: .pen) == .pen)
    #expect(stylus.effectiveTool(selected: .arrow) == .arrow)
    stylus.proximity(entering: true, device: .eraser)
    stylus.proximity(entering: false, device: .eraser)
    #expect(!stylus.inProximity && stylus.lastPressure == nil)
    #expect(stylus.effectiveTool(selected: .pen) == .pen)
    #expect(stylus.sample(1, tabletPoint: false) == nil)
  }

  @Test func stylusSamplesUseWorldZoomAndTailEraseIsOneUndo() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let controller = CanvasSketchController()
    var marks: [CanvasSketchElement] = []
    let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .pen, style: .init(),
      sketches: [], cameraOrigin: .zero, cameraZoom: 2, worldPoint: { CGPoint(x: $0.x / 2, y: $0.y / 2) },
      eraseSweep: { CanvasSketchController.eraseHits(in: marks, from: $0, to: $1, zoom: 2) },
      append: { marks.append($0) }, replace: { _, _ in }, commitErased: { ids in
        do { _ = try store.removeCanvasSketches(ids: ids) } catch { Issue.record(error) }
      }, passScroll: { _ in }, passMagnify: { _ in })
    for y in [0, 100] {
      editor.down(CGPoint(x: 0, y: y), 1, pressure: 0.12)
      editor.drag(CGPoint(x: 1, y: y), false, pressure: 0.22)
      editor.drag(CGPoint(x: 3, y: y), false, pressure: 0.96)
      editor.drag(CGPoint(x: 6, y: y), false, pressure: 0.14)
      editor.up()
    }
    #expect(marks.count == 2)
    // At 2x the second sample travels one screen point. Preserve its
    // pressure and position on pen-up along with the peak and endpoint.
    #expect(marks.first?.points == [
      .init(x: 0, y: 0, p: 0.12), .init(x: 0.5, y: 0, p: 0.22),
      .init(x: 1.5, y: 0, p: 0.96), .init(x: 3, y: 0, p: 0.14)
    ])
    try store.saveCanvasSketches(marks, title: "Sketch")
    editor.down(.zero, 1, effectiveTool: .eraser)
    editor.drag(CGPoint(x: 0, y: 100), false)
    editor.up()
    #expect(editor.tool == .pen)
    #expect(try store.canvasSketches().isEmpty)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == marks)
  }

  @Test func appKitRoutesHoverPressureAndTemporaryEraser() throws {
    // Supply key status without stealing focus from the user's window.
    final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }
    let window = KeyWindow(contentRect: CGRect(x: 0, y: 0, width: 160, height: 120),
      styleMask: .borderless, backing: .buffered, defer: true)
    let view = CanvasSketchInputCapture.SketchInputView(frame: CGRect(x: 0, y: 0, width: 160, height: 120))
    window.contentView = view
    defer { window.contentView = nil }
    var hover: CanvasSketchTool?, downTool: CanvasSketchTool?, pressure: Double?
    view.onHover = { point, tool in hover = point == nil ? nil : tool }
    view.onDown = { _, _, p, tool, _ in pressure = p; downTool = tool }
    let point = CGPoint(x: 60, y: 60)
    let move = try mouseEvent(.mouseMoved, point, in: window)
    view.mouseMoved(with: move)
    #expect(hover == .pen)
    view.mouseExited(with: move)
    #expect(hover == nil)

    let proximity = try #require(CGEvent(source: nil))
    proximity.type = .tabletProximity
    proximity.setIntegerValueField(.tabletProximityEventPointerType, value: Int64(NSEvent.PointingDeviceType.eraser.rawValue))
    proximity.setIntegerValueField(.tabletProximityEventEnterProximity, value: 1)
    view.tabletProximity(with: try #require(NSEvent(cgEvent: proximity)))
    view.mouseMoved(with: move)
    #expect(hover == .eraser)
    let down = try mouseEvent(.leftMouseDown, point, in: window)
    let up = try mouseEvent(.leftMouseUp, point, in: window)
    view.mouseDown(with: down)
    #expect(downTool == .eraser && pressure == 1)
    view.mouseUp(with: up)
    proximity.setIntegerValueField(.tabletProximityEventEnterProximity, value: 0)
    view.tabletProximity(with: try #require(NSEvent(cgEvent: proximity)))
    #expect(hover == nil && view.tool == .pen)
    view.mouseDown(with: down)
    #expect(downTool == .pen && pressure == nil)
    view.mouseUp(with: up)

    let tagged = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
      mouseCursorPosition: point, mouseButton: .left))
    tagged.setIntegerValueField(.mouseEventSubtype, value: Int64(NSEvent.EventSubtype.tabletPoint.rawValue))
    tagged.setDoubleValueField(.mouseEventPressure, value: 0.82)
    view.mouseDown(with: try #require(NSEvent(cgEvent: tagged)))
    #expect(abs((pressure ?? 0) - 0.82) < 0.01)
    var dragPressure: Double?
    view.onDrag = { _, _, p in dragPressure = p }
    let packet = try #require(CGEvent(source: nil))
    packet.type = .tabletPointer
    packet.setDoubleValueField(.tabletEventPointPressure, value: 0.34)
    view.tabletPoint(with: try #require(NSEvent(cgEvent: packet)))
    #expect(abs((dragPressure ?? 0) - 0.34) < 0.01)
    view.mouseUp(with: up)
    for tool in [CanvasSketchTool.select, .text] {
      view.tool = tool
      view.mouseMoved(with: move)
      #expect(hover == nil)
    }
    view.tool = .pen
    view.suspended = true
    view.mouseMoved(with: move)
    #expect(hover == nil && view.hitTest(point) == nil)
  }

  private func seedBoard(_ store: AtlasStore, title: String, markdown: String) throws {
    let source = try store.canvasDatabase.write { db in
      try AtlasStore.createAgentBoardSource(markdown, title: title, db: db)
    }
    let structure = try BoardDocumentParser.parse(source, moduleHeadingLevel: 1)
    let plan = try store.planBoard(source: source, structure: structure)
    try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: .zero)
  }

  private func captureRetina(_ window: NSWindow, _ filename: String) async throws {
    guard let directory = ProcessInfo.processInfo.environment["ATLAS_V25_C_SHOTS"] else { return }
    if #available(macOS 14.4, *), let content = try? await SCShareableContent.currentProcess,
      let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
      let config = SCStreamConfiguration()
      config.ignoreShadowsSingleWindow = true
      config.showsCursor = false
      config.width = Int(window.frame.width * 2)
      config.height = Int(window.frame.height * 2)
      let filter = SCContentFilter(desktopIndependentWindow: target)
      if let frame = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
        let data = try #require(NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(filename + ".png"), options: .atomic)
        print("v25-C ScreenCaptureKit · " + filename)
        return
      }
    }
    try harness.capture(window, filename, environment: "ATLAS_V25_C_SHOTS")
    print("v25-C NSWindow · " + filename)
  }

  private func mouseEvent(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow, clicks: Int = 1) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type,
      location: point,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 1,
      clickCount: clicks,
      pressure: type == .leftMouseUp ? 0 : 1
    ))
  }

  private func findSketchSurface(in view: NSView) -> NSView? {
    if NSStringFromClass(type(of: view)).contains("SketchInputView") { return view }
    for sub in view.subviews {
      if let hit = findSketchSurface(in: sub) { return hit }
    }
    return nil
  }

  private func clickSurface(_ point: CGPoint, on surface: NSView, in window: NSWindow) throws {
    let winPt = surface.convert(point, to: nil)
    window.sendEvent(try mouseEvent(.leftMouseDown, winPt, in: window))
    window.sendEvent(try mouseEvent(.leftMouseUp, winPt, in: window))
  }

  private func drag(_ target: NSView, in window: NSWindow, points: [CGPoint]) throws {
    guard let first = points.first, let last = points.last else { return }
    target.mouseDown(with: try mouseEvent(.leftMouseDown, target.convert(first, to: nil), in: window))
    for p in points.dropFirst().dropLast() {
      target.mouseDragged(with: try mouseEvent(.leftMouseDragged, target.convert(p, to: nil), in: window))
    }
    target.mouseDragged(with: try mouseEvent(.leftMouseDragged, target.convert(last, to: nil), in: window))
    target.mouseUp(with: try mouseEvent(.leftMouseUp, target.convert(last, to: nil), in: window))
  }

  @Test func sketchToolsLaserSnapshotHTMLAndUndoReview() async throws {
    try #require(!NSScreen.screens.isEmpty, "AppKit window input and frame timing require a display.")
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let markdown = """
      # 核心定位与主角标尺

      ## 核心方向
      - 玩法定位：二维横版鲸鱼体内探索解谜，难度来自**观察与思考而非考手速**。
      - 设计总逻辑：首版能力收敛至 **手枪虾 + 河豚 + 章鱼**，让多解与知识锁自然涌现。

      ## 移动与标尺
      - 主角形象：极简可爱像素小河马（基准占格 `1x1`），三层高度标尺：**本体低台（~3 格）→ 虾反冲（~6 格）→ 河豚乘气流**。
      - 美术反差：**「可爱来自主角小河马，不安来自环境对它的反应」**。
      """
    try seedBoard(f.store, title: "鲸鱼体内探索", markdown: markdown)
    let boardID = try f.store.activeCanvasID()
    let boardStore = f.store.canvas(boardID)
    try f.session.switchCanvas(boardID)
    f.session.area = .overview

    let window = NSWindow(
      contentRect: CGRect(x: 24, y: 30, width: 1280, height: 820),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.contentView = NSHostingView(
      rootView: Workspace()
        .environmentObject(f.session)
        .defaultAppStorage(f.defaults)
        .preferredColorScheme(.light)
        .ignoresSafeArea(.container, edges: .top)
    )
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 650)

    let host = try #require(window.contentView)
    let surface = try #require(harness.native(MapSurface.self, in: host))
    #expect(window.makeFirstResponder(surface))

    #expect(findSketchSurface(in: host) == nil)

    // Shot 1: Collapsed zero-clutter default, then press 'R' to open floating parchment sketch toolbar
    try harness.key(window, "r", code: 15, mods: [])
    try await harness.settle(window, 260)
    try await captureRetina(window, "01-可折叠手绘草图胶囊与零干扰界面")

    let sketchView = try #require(findSketchSurface(in: host))

    // Draw a hand-drawn vermilion rectangle around a region area
    try drag(sketchView, in: window, points: [CGPoint(x: 165, y: 295), CGPoint(x: 472, y: 425)])
    try await harness.settle(window, 220)
    #expect(try boardStore.canvasSketches().count == 1)
    #expect(try boardStore.canvasSketches()[0].kind == .rectangle)

    // Switch to 'O' (ellipse) & draw an organic circle callout
    try harness.key(window, "o", code: 31, mods: [])
    try await harness.settle(window, 160)
    let sketchView2 = try #require(findSketchSurface(in: host))
    try drag(sketchView2, in: window, points: [CGPoint(x: 505, y: 295), CGPoint(x: 805, y: 410)])
    try await harness.settle(window, 220)
    #expect(try boardStore.canvasSketches().count == 2)

    // Switch to 'A' (arrow) & draw a hand-drawn connector arrow from left callout to right callout
    try harness.key(window, "a", code: 0, mods: [])
    try await harness.settle(window, 160)
    let sketchView3 = try #require(findSketchSurface(in: host))
    try drag(sketchView3, in: window, points: [CGPoint(x: 476, y: 365), CGPoint(x: 508, y: 355)])
    try await harness.settle(window, 220)

    // Also add a multi-color ocean arrow and brass/ink freehand pen annotation via pen tool
    try harness.key(window, "p", code: 35, mods: [])
    try await harness.settle(window, 160)
    let sketchView4 = try #require(findSketchSurface(in: host))
    let wave = (0...18).map { i in
      CGPoint(x: 185 + CGFloat(i) * 14, y: 555 + sin(CGFloat(i) * 0.55) * 14)
    }
    try drag(sketchView4, in: window, points: wave)
    try await harness.settle(window, 220)
    #expect(try boardStore.canvasSketches().count == 4)

    // Update inks to showcase all 4 mineral pigments harmoniously in review shot 2
    var styled = try boardStore.canvasSketches()
    #expect(styled[3].points.allSatisfy { $0.p == nil })
    styled[0].ink = .red; styled[0].fillStyle = .hachure
    styled[1].ink = .brass; styled[1].fillStyle = .solid
    styled[2].ink = .ocean
    styled[3].ink = .ink
    try boardStore.saveCanvasSketches(styled, title: "配色演示")
    NotificationCenter.default.post(name: .atlasAgentCommitted, object: boardStore)
    try await harness.settle(window, 260)
    try await captureRetina(window, "02-Excalidraw手绘框圆箭头与自由画笔")

    // Test eraser tool ('E') + Cmd+Z undo restore
    try harness.key(window, "e", code: 14, mods: [])
    try await harness.settle(window, 160)
    let eraserView = try #require(findSketchSurface(in: host))
    try drag(eraserView, in: window, points: [CGPoint(x: 220, y: 555), CGPoint(x: 320, y: 555)])
    try await harness.settle(window, 220)
    #expect(try boardStore.canvasSketches().count == 3)
    try harness.key(window, "z", code: 6, mods: .command)
    try await harness.settle(window, 220)
    #expect(try boardStore.canvasSketches().count == 4)

    // Test 2.5s ephemeral laser pointer ('K') — visible during drag, never persisted to DB
    try harness.key(window, "k", code: 40, mods: [])
    try await harness.settle(window, 160)
    let laserView = try #require(findSketchSurface(in: host))
    let arc = (0...16).map { i in
      let t = CGFloat(i) / 16.0
      return CGPoint(x: 280 + t * 440, y: 215 + sin(t * .pi * 1.4) * 52)
    }
    try drag(laserView, in: window, points: arc)
    try await harness.settle(window, 80)
    try await captureRetina(window, "03-激光笔演示轨迹与矢量导出")
    #expect(try boardStore.canvasSketches().count == 4) // laser is strictly ephemeral

    try harness.key(window, "v", code: 9)
    try await harness.settle(window, 150)
    let selectionView = try #require(findSketchSurface(in: host))
    let before = try #require(boardStore.canvasSketches().first)
    let start = CGPoint(x: 250, y: 330), end = CGPoint(x: 275, y: 350)
    selectionView.mouseDown(with: try mouseEvent(.leftMouseDown, selectionView.convert(start, to: nil), in: window))
    selectionView.mouseDragged(with: try mouseEvent(.leftMouseDragged, selectionView.convert(end, to: nil), in: window))
    #expect(try boardStore.canvasSketches().first == before)
    selectionView.mouseUp(with: try mouseEvent(.leftMouseUp, selectionView.convert(end, to: nil), in: window))
    try await harness.settle(window, 150)
    let moved = try #require(boardStore.canvasSketches().first)
    #expect(moved.revision == before.revision + 1 && moved.geometryBounds.origin != before.geometryBounds.origin)
    #expect(abs(moved.geometryBounds.width - before.geometryBounds.width) < 0.001)
    try drag(selectionView, in: window, points: [CGPoint(x: 497, y: 445), CGPoint(x: 535, y: 475)])
    try await harness.settle(window, 150)
    let resized = try #require(boardStore.canvasSketches().first)
    #expect(resized.geometryBounds.origin == moved.geometryBounds.origin && resized.geometryBounds.width > moved.geometryBounds.width)
    let barY = surface.bounds.maxY - 31
    // The 28 pt duplicate button and 4 pt spacing move the controls on its right by 16 pt.
    let styleOrigin = surface.bounds.midX + 16
    try clickSurface(CGPoint(x: styleOrigin + 35, y: barY), on: surface, in: window)
    try await harness.settle(window, 120)
    let recolored = try #require(boardStore.canvasSketches().first)
    #expect(recolored.ink == .ocean)
    try clickSurface(CGPoint(x: styleOrigin + 196, y: barY), on: surface, in: window)
    try await harness.settle(window, 120)
    let bold = try #require(boardStore.canvasSketches().first)
    #expect(bold.strokeWidth == 3.8)
    try await captureRetina(window, "04-交叉排线与四角缩放")
    try clickSurface(CGPoint(x: styleOrigin + 226, y: barY), on: surface, in: window)
    try await harness.settle(window, 120)
    let dashed = try #require(boardStore.canvasSketches().first)
    #expect(dashed.strokeStyle == .dashed)
    try clickSurface(CGPoint(x: styleOrigin + 258, y: barY), on: surface, in: window)
    try await harness.settle(window, 120)
    let unfilled = try #require(boardStore.canvasSketches().first)
    #expect(unfilled.effectiveFill == .none)
    try harness.key(window, "\u{7f}", code: 51)
    try await harness.settle(window, 150)
    #expect(try !boardStore.canvasSketches().contains { $0.id == before.id })
    for expected in [unfilled, dashed, bold, recolored, resized, moved, before] {
      try harness.key(window, "z", code: 6, mods: .command)
      try await harness.settle(window, 130)
      #expect(try boardStore.canvasSketches().first == expected)
    }

    try harness.key(window, "t", code: 17)
    try await harness.settle(window, 150)
    let textSurface = try #require(findSketchSurface(in: host))
    let anchor = CGPoint(x: 235, y: 492)
    try drag(textSurface, in: window, points: [anchor, anchor])
    try await harness.settle(window, 150)
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.insertText("航线 <A&B>\n观察水流", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await harness.settle(window, 120)
    try await captureRetina(window, "05-原位文字标注")
    let commit = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(editor.performKeyEquivalent(with: commit))
    try await harness.settle(window, 150)
    let annotation = try #require(boardStore.canvasSketches().last)
    #expect(annotation.kind == .text && annotation.text == "航线 <A&B>\n观察水流")
    try harness.key(window, "v", code: 9)
    try await harness.settle(window, 130)
    let reedit = try #require(findSketchSurface(in: host))
    let inside = reedit.convert(CGPoint(x: anchor.x + 12, y: anchor.y + 8), to: nil)
    reedit.mouseDown(with: try mouseEvent(.leftMouseDown, inside, in: window, clicks: 2))
    reedit.mouseUp(with: try mouseEvent(.leftMouseUp, inside, in: window))
    try await harness.settle(window, 130)
    let editing = try #require(window.firstResponder as? NSTextView)
    #expect(editing.string == annotation.text)
    editing.insertText("discard", replacementRange: NSRange(location: NSNotFound, length: 0))
    try harness.key(window, "\u{1b}", code: 53)
    try await harness.settle(window, 130)
    #expect(try boardStore.canvasSketches().last == annotation)
    try harness.key(window, "\u{1b}", code: 53)
    try await harness.settle(window, 250)
    #expect(findSketchSurface(in: host) == nil)

    // Verify offscreen PNG snapshot & HTML export preserve sketches
    let (pngData, height, _, _) = try await BoardSnapshotRenderer.render(boardStore, width: 1600)
    #expect(!pngData.isEmpty && height > 200)
    let exporter = try BoardShareExporter(boardStore)
    let htmlURL = f.root.appendingPathComponent("sketched.html")
    try await exporter.html(to: htmlURL, selected: Set(exporter.plan.sections.map(\.id)))
    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("<svg class=\"sketches\">"))

    #expect(html.contains("<path class=\"hachure\"") && html.contains("<text xml:space="))
    #expect(html.contains("航线 &lt;A&amp;B&gt;") && html.contains("观察水流"))

    // Verify SQLite integrity & schema_version=1 untouched
    let checks = try await boardStore.database.read { db in
      try (
        Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta"),
        String.fetchOne(db, sql: "PRAGMA integrity_check"),
        Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count
      )
    }
    #expect(checks.0 == 1 && checks.1 == "ok" && checks.2 == 0)
    print("v25-C SQLite schema_version=\(checks.0 ?? -1) integrity_check=\(checks.1 ?? "") foreign_key_check=\(checks.2)")
  }

  @Test func offscreenEditingAndVectorExports() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let rectangle = CanvasSketchElement(kind: .rectangle, points: [.init(x: 40, y: 38), .init(x: 230, y: 155)],
      ink: .brass, fillStyle: .hachure, seed: 41)
    let ellipse = CanvasSketchElement(kind: .ellipse, points: [.init(x: 410, y: 38), .init(x: 600, y: 155)],
      ink: .ocean, fillStyle: .hachure, seed: 67)
    let arrow = CanvasSketchElement(kind: .arrow, points: [.init(x: 255, y: 100), .init(x: 385, y: 90)],
      ink: .red, strokeWidth: 3.8, seed: 42)
    for element in [rectangle, ellipse, arrow] { try store.appendCanvasSketch(element) }
    let controller = CanvasSketchController()
    func editor(_ tool: CanvasSketchTool) throws -> CanvasSketchEditor {
      CanvasSketchEditor(controller: controller, selection: controller.selection, tool: tool, style: .init(),
        sketches: try store.canvasSketches(), cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 },
        eraseSweep: { _, _ in [] }, append: { element in
          do { try store.appendCanvasSketch(element) } catch { Issue.record(error) }
        }, replace: { original, edited in
          do { try store.replaceCanvasSketch(original, with: edited) } catch { Issue.record(error) }
        }, commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    }
    let select = try editor(.select)
    select.down(CGPoint(x: 120, y: 90), 1)
    select.drag(CGPoint(x: 130, y: 96), false)
    #expect(controller.selection.hiddenID == rectangle.id)
    #expect(try store.canvasSketches()[0] == rectangle)
    select.up()
    let moved = try store.canvasSketches()[0]
    #expect(moved.points[0] == .init(x: 50, y: 44))
    let resize = try editor(.select)
    resize.down(moved.handles[2], 1)
    resize.drag(CGPoint(x: 250, y: 175), false)
    resize.up()
    #expect(try store.canvasSketches()[0].handles[2] == CGPoint(x: 250, y: 175))
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches()[0] == moved)
    let pressureStroke = CanvasSketchElement(kind: .freehand, points: (0..<10).map { i in
      CanvasSketchPoint(x: Double(300 + 12 * i), y: 196, p: i < 5 ? 0.12 : 0.96)
    }, strokeWidth: 6)
    try store.appendCanvasSketch(pressureStroke)
    let write = try editor(.text)
    write.down(CGPoint(x: 50, y: 194), 1)
    controller.draft?.text = "潮汐观测  <A&B>\n沿海岸线记录水位"
    write.finishText(true)
    let marks = try store.canvasSketches()
    let note = try #require(marks.last)
    let inspect = try editor(.select)
    inspect.down(CGPoint(x: 56, y: 201), 2)
    #expect(controller.editingOriginal == note)
    controller.draft?.text = "cancel"
    inspect.finishText(false)
    #expect(try store.canvasSketches().last == note)

    let export = try BoardShareExporter(store)
    let htmlURL = root.appendingPathComponent("sketches.html")
    try await export.html(to: htmlURL, selected: [])
    let html = try String(contentsOf: htmlURL, encoding: .utf8)
    #expect(html.contains("<svg class=\"sketches\">") && html.contains("class=\"hachure\""))
    let extent = marks.reduce(CGRect.null) { $0.union($1.bounds) }
    let path = CanvasSketchGeometry.svgPathData(from: CanvasSketchGeometry.compile(pressureStroke).stroke,
      offset: CGPoint(x: 40 - extent.minX, y: 50 - extent.minY))
    #expect(html.contains("d=\"\(path)\""))
    let annotationSVG = try #require(html.components(separatedBy: "<text xml:space=").dropFirst().first?.components(separatedBy: "</text>").first)
    #expect(annotationSVG.contains("&lt;A&amp;B&gt;"))
    #expect(annotationSVG.contains("沿海岸线记录水位</tspan>"))
    let pdfURL = root.appendingPathComponent("sketches.pdf")
    try await export.pdf(to: pdfURL, selected: [])
    let pdf = try #require(CGPDFDocument(pdfURL as CFURL))
    #expect(pdf.numberOfPages == 1)
    let viewport = CGRect(x: 0, y: 0, width: 640, height: 275)
    let png = try await export.single(selected: [], viewport: viewport, zoom: 1)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    #expect(bitmap.pixelsWide == 1280 && bitmap.pixelsHigh == 550)
    // Compare the same fixed viewport without marks to verify that the renderer
    // paints both an interior hatch and the glyphs in the annotation's own bounds.
    try store.clearCanvasSketches()
    let empty = try await BoardShareExporter(store).single(selected: [], viewport: viewport, zoom: 1)
    let background = try #require(NSBitmapImageRep(data: empty))
    func inkHeight(at worldX: Int) -> Int {
      (370..<414).filter { y in bitmap.colorAt(x: worldX * 2, y: y) != background.colorAt(x: worldX * 2, y: y) }.count
    }
    #expect(inkHeight(at: 324) > 0)
    #expect(inkHeight(at: 384) > 2 * inkHeight(at: 324))
    for box in [CGRect(x: 70, y: 65, width: 100, height: 50), note.geometryBounds] {
      let changed = (Int(box.minY * 2)..<Int(box.maxY * 2)).contains { y in
        (Int(box.minX * 2)..<Int(box.maxX * 2)).contains { x in bitmap.colorAt(x: x, y: y) != background.colorAt(x: x, y: y) }
      }
      #expect(changed)
    }
    if let output = ProcessInfo.processInfo.environment["ATLAS_V25_C_SHOTS"] {
      let directory = URL(fileURLWithPath: output, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try png.write(to: directory.appendingPathComponent("06-排线与文字标注-2x导出.png"))
      let selection = CanvasSketchSelection()
      selection.id = moved.id
      let preview = ZStack(alignment: .bottom) {
        CanvasWorldGround(projection: .init(origin: .zero, zoom: 1), prominent: false)
        CanvasSketchStaticLayer(selection: selection, sketches: marks, cameraOrigin: .zero,
          cameraZoom: 1, worldCoverage: viewport)
        CanvasSketchSelectionChrome(mark: moved, cameraOrigin: .zero, cameraZoom: 1)
        CanvasSketchToolbar(tool: .constant(.select), style: .constant(.init()), selection: selection,
          sketches: marks, onReplace: { _, _ in }, onClear: {}, onCollapse: {}).padding(.bottom, 10)
      }.frame(width: 640, height: 310).environment(\.colorScheme, .light)
      let selectionPNG = try BoardSnapshotRenderer.png(preview, scale: 2)
      try selectionPNG.write(to: directory.appendingPathComponent("07-选框与样式工具栏-2x离屏.png"))
    }
  }

  /// Hard performance gate: 128 cards + 8 groups + 80 Excalidraw sketches pan/zoom must stay < 8 ms P95 with 0 hover & 0 scene evals.
  @Test func denseBoardWith80SketchesPanZoomBenchmark() async throws {
    try #require(!NSScreen.screens.isEmpty, "AppKit window input and frame timing require a display.")
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let groups = ["潮汐观测", "航向选择", "船员协作", "靠港补给", "风暴预报", "珊瑚测绘", "灯塔接力", "归航记录"]
    let markdown = groups.map { group in
      (["# " + group] + (1...3).flatMap { lane in
        ["## \(group) · 方案\(lane)"] + (1...4).map { item in
          "- \(group)记录\(lane)-\(item)：对照前一轮**观测值**，共同确认下一步行动。"
        }
      }).joined(separator: "\n")
    }.joined(separator: "\n\n")
    try seedBoard(f.store, title: "远航推演草图压测", markdown: markdown)
    let boardID = try f.store.activeCanvasID()
    let boardStore = f.store.canvas(boardID)
    try f.session.switchCanvas(boardID)
    let entries = try boardStore.atlasMap().entries
    let regions = try boardStore.canvasRegions()
    try #require(entries.count >= 120 && regions.count == 8)

    // Seed 80 mixed sketches, including hachure and text, across the board
    var seeded: [CanvasSketchElement] = []
    let inks = CanvasEdgeStyle.Ink.allCases
    for i in 0..<80 {
      let region = regions[i % regions.count]
      let ox = region.frame.minX + Double((i * 73) % max(120, Int(region.frame.width - 140)))
      let oy = region.frame.minY + Double((i * 59) % max(120, Int(region.frame.height - 100)))
      let ink = inks[i % inks.count]
      switch i % 5 {
      case 0:
        let pts = (0...10).map { k in CanvasSketchPoint(x: ox + Double(k * 14), y: oy + sin(Double(k) * 0.6) * 18) }
        seeded.append(CanvasSketchElement(kind: .freehand, points: pts, ink: ink, seed: UInt64(i + 1)))
      case 1:
        seeded.append(CanvasSketchElement(kind: .rectangle, points: [.init(x: ox, y: oy), .init(x: ox + 160, y: oy + 86)], ink: ink, fillStyle: .hachure, seed: UInt64(i + 1)))
      case 2:
        seeded.append(CanvasSketchElement(kind: .ellipse, points: [.init(x: ox, y: oy), .init(x: ox + 130, y: oy + 78)], ink: ink, filled: true, seed: UInt64(i + 1)))
      case 3:
        seeded.append(CanvasSketchElement(kind: .text, points: [.init(x: ox, y: oy)], ink: ink, text: "观测", seed: UInt64(i + 1)))
      default:
        seeded.append(CanvasSketchElement(kind: .arrow, points: [.init(x: ox, y: oy), .init(x: ox + 140, y: oy + 52)], ink: ink, seed: UInt64(i + 1)))
      }
    }
    try boardStore.saveCanvasSketches(seeded, title: "压测草图")
    try #require(try boardStore.canvasSketches().count == 80)

    struct Pose: Codable { let x, y, zoom: Double; var overview = false }
    let first = try #require(regions.first)
    let zoom = 0.68
    try boardStore.saveViewState(Pose(x: 32 - first.frame.minX * zoom, y: 45 - first.frame.minY * zoom, zoom: zoom), key: "map.camera")
    f.session.area = .overview

    let window = harness.nativeWindow(
      Workspace().environmentObject(f.session).defaultAppStorage(f.defaults)
        .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top),
      size: CGSize(width: 1440, height: 900)
    )
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 900)
    let host = try #require(window.contentView)
    let surface = try #require(harness.native(MapSurface.self, in: host))

    #if DEBUG
    var scenes = 0, hovers = 0
    surface.sceneEvaluated = { scenes += 1 }
    surface.hoverChanged = { hovers += 1 }
    #endif

    var ms = [Double]()
    for tick in 0..<96 {
      let before = CACurrentMediaTime()
      surface.pan?(tick % 32 < 16 ? -5 : 5, 0.7)
      surface.magnify?(tick < 48 ? 1.001 : 1 / 1.001, CGPoint(x: 410, y: 260))
      #if DEBUG
      surface.replayHover?(entries[tick % entries.count].id, true)
      #endif
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      CATransaction.flush()
      ms.append((CACurrentMediaTime() - before) * 1000)
      try await Task.sleep(for: .milliseconds(tick % 16 == 15 ? 145 : 8))
    }

    let sorted = ms.sorted()
    let p50 = sorted[47], p95 = sorted[91], maxMs = sorted[95]
    print("V25-C dense \(entries.count) cards, \(regions.count) groups, 80 sketches; main tick ms p50=\(p50) p95=\(p95) max=\(maxMs)")
    #expect(p95 < 8.0)
    #if DEBUG
    print("V25-C scene evaluations=\(scenes) hover updates=\(hovers)")
    #expect(hovers == 0 && scenes == 0)
    #endif
  }
}
