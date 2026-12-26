import AppKit
@testable import AtlasIPC
import PDFKit
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BlackboardLectureTests {
  typealias Fixture = Wave1CLITests.Fixture

  private func sheet(_ f: Fixture) throws -> String {
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 360, pixelsHigh: 120,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(image.bitmapData)
    memset(data, 208, image.bytesPerRow * 120)
    let url = f.root.appendingPathComponent("test.png")
    try #require(image.representation(using: .png, properties: [:])).write(to: url)
    return """
      {"problems":[{"image":"\(url.path)","title":"One","problemText":"parabola","axes":true,
        "speakerNote":"PRIVATE derivation","curtainSummary":"hidden value"},
        {"image":"\(url.path)","title":"Two","problemText":"roots","tags":["方程"],"table":{"columns":3,"rows":2}}]}
      """
  }

  @Test func questionCatalogKeepsQuestionNumbersAndFiltersTeacherCues() {
    let stop = BoardTourStop(title: "第 20 题 · **Roots** · 有余时只讲思路", speakerNote: "PRIVATE",
      targetKind: .card(id: "root"))
    #expect(stop.questionLabel(2) == AtlasL10n.Classroom.question(20))
    #expect(stop.catalogTitle == "Roots")
    let fallback = BoardTourStop(title: "选讲", targetKind: .card(id: "extra"))
    #expect(fallback.questionLabel(2) == AtlasL10n.Classroom.question(3))
    #expect(fallback.catalogTitle.isEmpty)
  }

  @Test func settingsAndWritingScale() throws {
    let f = try Fixture()
    try f.create()
    let response = try f.call(["canvas","create","--title","Practice","--mode","blackboard"])
    let id = try #require(response["id"]?.text)
    func store() throws -> AtlasStore { try AtlasStore(directory: f.project) }
    #expect(try !store().blackboardSettings().enabled)
    #expect(try store().canvas(id).blackboardSettings() == BlackboardSettings(true))
    #expect(BlackboardSettings.paper == "#FAF8F2" && BlackboardSettings.darkPaper == "#181A1D")
    #expect(BlackboardSettings.inks == ["#1C2127", "#C93B32", "#1F5FA8", "#247A4B", "#C96A14"])
    #expect(BlackboardPaper.isCharcoal("#1C2127") && BlackboardPaper.isCharcoal("#1e1e1e"))
    #expect(!BlackboardPaper.isCharcoal("#1F5FA8"))
    #expect(BlackboardSettings.grid == 20)
    let card = try f.call(["card","create","--title","Formula","--body","$x^2$","--presentation","blackboard_text",
      "--ink","#1F5FA8","--font-size","32","--canvas",id,"--apply"])
    let placement = try #require(card["id"]?.text)
    let get = try f.call(["card","get","--id",placement,"--canvas",id])
    #expect(get["presentation"] == .string("blackboard_text"))
    #expect(get["font_size"] == .number(32) && get["ink"] == .string("#1F5FA8"))
    try f.call(["canvas","mode","--id",id,"--mode","standard"])
    #expect(try store().canvas(id).blackboardSettings() == BlackboardSettings(false))
    try f.call(["canvas","mode","--id",id,"--mode","blackboard"])
    #expect(try store().canvasViews().first(where: { $0.id == id })?.blackboardMode == true)
    let surface = MapSurface()
    #expect(!BlackboardSettings(true).zoomLocked)
    #expect(try store().canvasViews().first(where: { $0.id == id })?.zoomLocked == false)
    #expect(surface.acceptsPinch([]))
    surface.zoomLocked = BlackboardSettings(true, zoomLocked: true).zoomLocked
    #expect(!surface.acceptsPinch([]))
    #expect(surface.acceptsPinch(.command))
    typealias Motion = CanvasWheelRouting.Motion
    if case .pan = Motion(dx: 0,dy: -5,precise: false,flags: .control) { Issue.record("Default zoom blocked") }
    #expect(Motion(dx: 1,dy: -5,precise: true,flags: [],zoomLocked: true) == .pan(1,-5))
    #expect(Motion(dx: 0,dy: -5,precise: false,flags: .control,zoomLocked: true) == .pan(0,-60))
    if case .pan = Motion(dx: 0,dy: -5,precise: false,flags: .command,zoomLocked: true) { Issue.record("Command zoom blocked") }
  }

  @Test func canvasRecoversFirstStrokeAndTransientWindowShortcuts() throws {
    final class MainWindow: NSWindow {
      override var isMainWindow: Bool { true }
      override var isKeyWindow: Bool { false }
    }
    final class TestPopoverWindow: NSWindow {}
    final class FocusButton: NSButton { override var acceptsFirstResponder: Bool { true } }
    let window = MainWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
      styleMask: .titled, backing: .buffered, defer: false)
    let popover = TestPopoverWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
    let presenter = PresenterTeleprompterPanel()
    window.isReleasedWhenClosed = false
    popover.isReleasedWhenClosed = false
    defer { presenter.close(); popover.close(); window.contentView = nil; window.close() }
    func routes(_ key: NSWindow?, _ target: NSWindow?, active: Bool = true) -> Bool {
      MapSurface.acceptsShortcut(in: window, key: key, eventWindow: target, active: active)
    }
    #expect(routes(nil, nil))
    #expect(routes(nil, window))
    #expect(!routes(nil, window, active: false))
    for panel in [presenter, NSColorPanel.shared, popover] as [NSWindow] {
      #expect(routes(panel, panel))
      #expect(routes(panel, window))
    }
    let field = NSTextView(frame: popover.frame)
    popover.contentView = field
    try #require(popover.makeFirstResponder(field))
    #expect(!routes(popover, window))
    #expect(!routes(nil, popover))

    let root = try #require(window.contentView)
    let surface = MapSurface(frame: root.bounds)
    let input = CanvasSketchInputCapture.SketchInputView(frame: root.bounds)
    let editor = NSTextView(frame: root.bounds)
    let button = FocusButton()
    for view in [surface, input, editor, button] as [NSView] { root.addSubview(view) }
    try #require(window.makeFirstResponder(button))
    #expect(!MapSurface.blocksSpace(in: window))
    try #require(window.makeFirstResponder(editor))
    editor.setMarkedText("test", selectedRange: NSRange(location: 0, length: 4),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    try #require(editor.hasMarkedText())
    #expect(MapSurface.blocksSpace(in: window))
    #expect(input.acceptsFirstMouse(for: nil))
    var strokes = 0
    input.onDown = { _, _, _, _, _ in strokes += 1 }
    func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
      let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
      return try #require(event)
    }
    input.mouseDown(with: try mouse(.leftMouseDown))
    input.mouseUp(with: try mouse(.leftMouseUp))
    #expect(!editor.hasMarkedText() && editor.string == "test")
    #expect(window.firstResponder === surface && strokes == 1)
  }

  @Test func penPopoverTracksBothDirectionsAndRestoresFocus() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.store.setBlackboardSettings(.init(true))
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .frame(width: 1200, height: 696).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.choosePen(2)
    board.selectClassroomTool(.eraser, source: .bar)
    board.quickInk(BlackboardSettings.inks[2])
    #expect(board.activePenPreset == 2 && board.penPresets[1].strokeHex == "#1F5FA8")
    let surface = try #require(board.coordinates.surface)
    let anchor = NSView(frame: CGRect(x: 100, y: 100, width: 70, height: 24))
    surface.addSubview(anchor)
    var showing = true
    let coordinator = PenPopover.Coordinator()
    defer { PenPopover.dismantleNSView(anchor, coordinator: coordinator) }
    func refresh() {
      PenPopover(showing: Binding(get: { showing }, set: { showing = $0 }), style: board.penBinding,
        presets: board.penPresets, selectSlot: board.choosePen, onClose: board.focusLayout)
        .update(anchor, coordinator: coordinator)
    }
    refresh()
    let model = coordinator.model
    let host = try #require(coordinator.popover.contentViewController as? NSHostingController<SketchPenInspector>)
    // AppKit cannot present a popover without a screen. Mount its real inspector
    // in a panel there and deliver the close notification directly.
    let headless = NSScreen.screens.isEmpty
    let panel = headless ? NSPanel(contentRect: CGRect(origin: .zero, size: host.view.fittingSize),
      styleMask: .borderless, backing: .buffered, defer: false) : nil
    if let panel {
      panel.isReleasedWhenClosed = false
      panel.contentView = host.view
      panel.orderFront(nil)
    } else { try #require(coordinator.popover.isShown) }
    defer { panel?.contentView = nil; panel?.close() }
    #expect(host.rootView.model === model && host.view.window != nil)
    #expect(!CanvasHistoryRoute.isEditingText(in: host.view.window))
    var next = model.style
    next.width = 4
    next.strokeHex = "#247A4B"
    model.change(next)
    #expect(board.sketchStyle == next && board.penPresets[1] == next && model.presets[1] == next)
    board.penBinding.wrappedValue.adjustWidth(true)
    refresh()
    #expect(model.style.width == 4.5 && model.presets[1] == model.style)
    model.onReset()
    #expect(model.style == .pen(2) && board.penPresets[1] == .pen(2))
    model.onSelectSlot(3)
    refresh()
    #expect(model.style == .pen(3) && board.activePenPreset == 3)
    #expect(coordinator.popover.contentViewController === host)
    model.editingHex = true
    window.makeFirstResponder(nil)
    if headless {
      coordinator.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: coordinator.popover))
    } else {
      #expect(coordinator.popover.isShown)
      coordinator.popover.close()
    }
    try await harness.settle(window, 100)
    #expect(!showing && !model.editingHex && window.firstResponder === surface)
  }

  @Test func eraserTapHoldStrokeAndCancellation() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.store.setBlackboardSettings(.init(true))
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .frame(width: 1200, height: 696).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    let surface = try #require(board.coordinates.surface)
    func key(_ type: NSEvent.EventType, _ code: UInt16 = 14, repeating: Bool = false) throws {
      let char = code == 14 ? "e" : "0"
      let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: char, charactersIgnoringModifiers: char, isARepeat: repeating, keyCode: code))
      if type == .keyDown { surface.keyDown(with: event) } else { surface.keyUp(with: event) }
    }
    board.choosePen(2)
    board.penBinding.wrappedValue.width = 8
    try key(.keyDown)
    try key(.keyUp)
    #expect(board.sketchTool == .eraser && board.sketchController.eraserHold == nil)
    #expect(board.showingEraserTip && board.eraserTipShown && window.firstResponder === surface)
    board.showingEraserTip = false
    try key(.keyDown)
    try key(.keyUp)
    #expect(board.activePenPreset == 2)
    try key(.keyDown, 29)
    try key(.keyDown, 29, repeating: true)
    #expect(surface.eraserKeyUp?(14) == false)
    let hold = try #require(board.sketchController.eraserHold)
    #expect(!hold.shouldRestore(at: hold.startedAt + 0.24))
    #expect(hold.shouldRestore(at: hold.startedAt + 0.25))
    board.sketchController.eraserHold?.startedAt -= 1
    try key(.keyUp, 29)
    #expect(board.activePenPreset == 2 && board.sketchStyle.width == 8)
    try key(.keyDown)
    try await harness.settle(window, 60)
    let root = try #require(window.contentView)
    let input = try #require(harness.native(CanvasSketchInputCapture.SketchInputView.self, in: root))
    func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    input.mouseDown(with: try mouse(.leftMouseDown))
    let used = try #require(board.sketchController.eraserHold)
    #expect(used.usedDuringHold && used.shouldRestore(at: used.startedAt))
    try key(.keyUp)
    input.mouseUp(with: try mouse(.leftMouseUp))
    #expect(board.activePenPreset == 2 && board.sketchController.contactTool == nil)
    try key(.keyDown)
    board.selectPen(3, source: .bar)
    try key(.keyUp)
    #expect(board.activePenPreset == 3)
    try key(.keyDown)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    #expect(board.activePenPreset == 3 && board.sketchController.eraserHold == nil)
    try key(.keyDown)
    try key(.keyUp)
    #expect(!board.showingEraserTip)
  }

  @Test func presenterQuickActionsOnlyWhenRequested() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let ai = LectureAI(session: f.session, store: f.store)
    ai.move(to: BoardTourStop(title: "Q1", targetKind: .card(id: "one")))
    #expect(!ai.showsQuickActions)
    ai.prepExpanded = true
    #expect(ai.showsQuickActions)
    ai.prepExpanded = false
    ai.toggleCircle()
    #expect(ai.showsQuickActions && ai.circling)
    ai.showScript()
    ai.choose(.calculate)
    #expect(ai.showsQuickActions && ai.action == .calculate)
    ai.showScript()
    #expect(!ai.showsQuickActions)
  }

  @Test func pensAndCleanGeometry() throws {
    let controller = CanvasSketchController()
    for index in 1...5 {
      let style = CanvasSketchStyle.pen(index)
      controller.beginStroke(tool: .pen, worldPoint: .zero, ink: style.ink, fill: .none, width: style.width,
        roughness: style.roughness, thinning: style.thinning, highlight: style.highlighter)
      var stroke = try #require(controller.activeStroke)
      #expect(stroke.lectureInk == ["#1C2127","#C93B32","#1F5FA8","#247A4B","#FFC47C"][index-1])
      #expect(stroke.strokeWidth == [1.0,1.2,1.0,1.4,14.0][index-1])
      #expect(stroke.thinning == (index == 5 ? 0 : 0.6))
      stroke.points = [.init(x: 0,y: 10,p: 0),.init(x: 150,y: 10,p: 1)]
      #expect(style.highlighter == (index == 5))
      if index == 5 {
        let outline = CanvasSketchGeometry.compile(stroke).stroke.boundingBoxOfPath
        #expect(outline == CGRect(x: 0,y: 3,width: 150,height: 14))
      }
    }
    for kind: CanvasSketchElement.Kind in [.rectangle,.ellipse,.diamond,.arrow,.line] {
      var mark = CanvasSketchElement(kind: kind, points: [.init(.zero), .init(x: 300,y: 200)], roughness: 0)
      let a = CanvasSketchGeometry.compile(mark)
      mark.seed = 23
      let b = CanvasSketchGeometry.compile(mark)
      #expect(a.stroke == b.stroke)
      #expect(a.fill == nil)
      #expect(a.stroke.boundingBoxOfPath == mark.geometryBounds)
    }
  }

  @Test func customPensSurviveDrawingAndReload() throws {
    let fixture = try Fixture()
    try fixture.create()
    let scratchpad = LectureScratchpad(store: try AtlasStore(directory: fixture.project))
    for slot in 1...5 {
      var style = CanvasSketchStyle.pen(slot)
      style.strokeHex = "#7E48D0"
      style.strokeOpacity = 0.53
      style.width = 5.8
      if slot != 5 { style.thinning = 0.2 }
      style.savePen(defaults: fixture.defaults)
      let saved = CanvasSketchStyle.savedPen(slot, defaults: fixture.defaults)
      #expect(saved == style)
      let controller = CanvasSketchController()
      var marks: [CanvasSketchElement] = []
      let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .pen,
        style: saved, sketches: [], cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 },
        eraseSweep: { _,_ in [] }, append: { marks.append($0) }, replace: { _,_ in }, commitErased: { _ in },
        passScroll: { _ in }, passMagnify: { _ in })
      editor.down(.zero, 1, pressure: 0.2)
      editor.drag(CGPoint(x: 160, y: 0), false, pressure: 0.8)
      editor.up()
      let mark = try #require(marks.first)
      #expect(mark.lectureInk == "#7E48D0" && mark.inkOpacity == 0.53 && mark.strokeWidth == 5.8)
      #expect(mark.thinning == style.thinning)
      try scratchpad.edit { $0.append(mark) }
      #expect(try scratchpad.load().last == mark)
      #expect(CanvasSketchStyle(mark).colorHex == saved.colorHex)
      if slot == 5 {
        #expect(abs(CanvasSketchGeometry.compile(mark).stroke.boundingBoxOfPath.height - 5.8) < 0.01)
      }
    }
  }

  @Test func layoutAndHandouts() throws {
    let f = try Fixture()
    try f.create()
    let input = try sheet(f)
    let args = ["blackboard","layout-problems","--json","-"]
    let preview = try f.call(args, input: input)
    #expect(preview["status"] == .string("preview"))
    func store() throws -> AtlasStore { try AtlasStore(directory: f.project) }
    #expect(try store().atlasMap().entries.isEmpty)
    let applied = try f.call(args + ["--apply"], input: input)
    let entries = try store().atlasMap().entries.sorted { $0.y < $1.y }
    try #require(entries.count == 2)
    #expect(CanvasFootprint.displayed(entries[0]) == CGRect(x: 0,y: 0,width: 360,height: 120))
    #expect(entries[1].board?.tags.first?.name == "方程")
    #expect(try BlackboardTopics.resolve(nil, text: "导数与切线，判断函数单调性").map(\.name) == ["导数","切线","单调性"])
    #expect(try BlackboardTopics.resolve(.list([]), text: "导数").isEmpty)
    #expect(entries[1].y == 2720 && entries[1].x == 0)
    #expect(entries.allSatisfy { $0.board?.presentation == .blackboardImage })
    #expect(try store().boardCards()[entries[0].target]?.body == "parabola")
    let stops = try #require(store().boardTourRoute()?.stops)
    #expect(stops.map(\.fixedZoom) == [1,1])
    #expect(stops.first?.curtainSummary == "hidden value")
    #expect(try store().canvasSketches().allSatisfy { $0.roughness == 0 })
    #expect(try store().canvasSketches().count == 12)
    let work = ##"{"elements":[{"kind":"line","strokeHex":"#123456","strokeOpacity":0.7,"points":[{"x":0,"y":570},{"x":420,"y":570}],"roughness":0}]}"##
    let sketch = try f.call(["board","sketch","draw","--json","-","--apply"], input: work)
    #expect(try store().canvasSketches().last?.roughness == 0)
    #expect(try store().canvasSketches().last?.lectureInk == "#123456")
    try LectureScratchpad(store: store()).edit { $0.append(.init(kind: .freehand, points: [.init(x: 0,y: 3100),.init(x: 220,y: 3100)])) }
    for ext in ["pdf","html"] {
      let url = f.root.appendingPathComponent("work." + ext)
      let out = try f.call(["blackboard","export-handout","--output",url.path])
      #expect(out["pages"] == .number(2))
      if ext == "pdf" {
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount == 2)
        let first = try #require(pdf.page(at: 0)?.bounds(for: .mediaBox))
        let second = try #require(pdf.page(at: 1)?.bounds(for: .mediaBox))
        #expect(first.height > 570 && first.height < 710)
        #expect(second.height > 380 && second.height < 510)
        #expect(pdf.string?.contains("PRIVATE") != true)
      } else {
        let html = try String(contentsOf: url, encoding: .utf8)
        #expect(html.components(separatedBy: "data:image/png;base64,").count == 3)
        #expect(!html.contains("PRIVATE") && !html.contains("hidden value"))
      }
    }
    try f.rollback(sketch)
    try f.rollback(applied)
    #expect(try store().atlasMap().entries.isEmpty)
    #expect(try !store().blackboardSettings().enabled)
    #expect(try store().boardTourRoute() == nil)
  }

  @Test func individualImagesAndMCP() throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let file = f.root.appendingPathComponent("test.png")
    let call = #"{"jsonrpc":"2.0","method":"tools/call","id":1,"params":{"name":"layout_blackboard_problems","arguments":{"project_dir":"\#(f.project.path)","problems":[{"image":"\#(file.path)","workspaceHeight":3000}]}}}"#
    let rpc = try JSONDecoder().decode(AgentValue.self, from: f.run(["mcp"], input: call + "\n"))
    #expect(rpc.fields?["result"]?.fields?["isError"] == .bool(false))
    #expect(try AtlasStore(directory: f.project).atlasMap().entries.isEmpty)
    try f.call(["card","create","--title","Problem","--body","Problem text","--image",file.path,"--presentation","blackboard_image","--apply"])
    try f.call(["blackboard","place-image","--image",file.path,"--y","900","--apply"])
    let store = try AtlasStore(directory: f.project)
    let images = try store.atlasMap().entries.sorted { $0.y < $1.y }
    try #require(images.count == 2)
    #expect(images.allSatisfy { $0.board?.presentation == .blackboardImage })
    try store.resizeMapEntry(images[0], width: 600, height: 200)
    let resized = try store.atlasMap().entries.first { $0.id == images[0].id }
    #expect(resized?.readingHeight == 200)
    try store.setBlackboardSettings(.init(true))
    let pasted = try store.addBoardImage(BoardImage.decode(Data(contentsOf: file)), at: .init(x: 0,y: 1500), exact: true)
    #expect(pasted.board?.presentation == .blackboardImage && pasted.readingHeight == 120)
    let label = try store.addBoardNote(at: .init(x: 0, y: 1800), body: "$x$", exact: true)
    try store.restyleLectureText(label, size: 42, ink: "#247A4B")
    let styled = try store.atlasMap().entries.first { $0.id == label.id }
    #expect(styled?.board?.lectureSize == 42 && styled?.board?.inkHex == "#247A4B")
  }

  @Test func queuedTwentyProblemsAndRollback() throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let url = f.root.appendingPathComponent("test.png")
    let list = (1...20).reversed().map { n in
      #"{"image":"\#(url.path)","title":"B8 第 \#(n) 题"\#(n == 19 ? ",\"tags\":[]" : "")}"#
    }
    let input = "[" + list.joined(separator: ",") + "]"
    let args = ["blackboard","layout-problems","--json","-"]
    let preview = try f.call(args, input: input)
    #expect(preview["ocr_count"] == .number(20))
    #expect(try AtlasStore(directory: f.project).ocrBatch() == nil)
    let start = CACurrentMediaTime()
    let applied = try f.call(args + ["--apply","--request-id","sheet-20"], input: input)
    print("IMPORT-20 queued ms \((CACurrentMediaTime() - start) * 1000)")
    let key = try #require(applied["batch_id"]?.text)
    let replay = try f.call(args + ["--apply","--request-id","sheet-20"], input: input)
    #expect(applied["placement_ids"] == replay["placement_ids"])
    let status = try f.call(["blackboard","ocr-status","--batch",key])
    #expect(status["remaining"] == .number(20))
    do {
      let store = try AtlasStore(directory: f.project)
      let stops = try #require(store.boardTourRoute()?.stops)
      #expect(stops.enumerated().map { $0.element.railNumber($0.offset) } == (1...20).reversed().map(String.init))
      #expect(try store.atlasMap().entries.count == 20)
      var calls = 0
      var batch = try #require(try store.ocrBatch())
      for _ in 0..<2 {
        batch = try store.performOCRStep(batch) { _ in
          calls += 1
          return "导数与切线"
        }
      }
      #expect(calls == 1)
      let aiRequest = try LectureAction.concepts.prepare(stops[0], in: store, profile: ProviderProfile(codexModel: "fixture"))
      #expect(aiRequest.materials.first?.text.contains("导数与切线") == true)
      #expect(aiRequest.materials.first?.text.contains("OCR") == true)
      let entries = try store.atlasMap().entries.sorted { $0.y < $1.y }
      #expect(entries.first?.board?.tags.map(\.name) == ["导数","切线"])
      #expect(entries[1].board?.tags.isEmpty == true)
    }
    let next = try f.call(["blackboard","ocr-next","--batch",key])
    #expect(next["completed"] == .number(3))
    try f.rollback(applied)
    let deleted = try AtlasStore(directory: f.project)
    let pending = try #require(try deleted.ocrBatch(key))
    let skipped = try deleted.performOCRStep(pending) { _ in Issue.record("Removed problem reached OCR"); return "" }
    #expect(skipped.skipped == 1 && skipped.completed == 4)
    #expect(try deleted.atlasMap().entries.isEmpty)
  }

  @Test func mathLabelsAndReviewNotes() throws {
    let f = try Fixture()
    try f.create()
    try f.call(["blackboard","layout-problems","--json","-","--apply"], input: sheet(f))
    let store = try AtlasStore(directory: f.project)
    let labels = ["A", "B′","P₂","x₁","α","检查点 A 的坐标"]
    for (i, text) in labels.enumerated() {
      try store.appendCanvasSketch(.init(kind: .text, points: [.init(x: Double(46*i), y: 150)], text: text))
    }
    let entry = try #require(try store.atlasMap().entries.first)
    _ = try store.addBoardReviewMark(targetID: entry.id, note: "X")
    let report = try BoardDoctor.inspect(store)
    #expect(report.sketchAnnotations.map(\.text) == ["检查点 A 的坐标"])
    #expect(report.unresolvedMarks.map(\.note) == ["X"])
    #expect(try store.canvasSketches().filter { $0.kind == .text }.count == labels.count + 3)
  }

  nonisolated static func canBindSocket() throws -> Bool {
    let fixture = try Fixture()
    let path = fixture.root.appendingPathComponent("probe").path
    let fd = try SocketIO.make()
    defer { close(fd) }
    let error = try SocketIO.address(path) { bind(fd, $0, $1) == 0 ? 0 : errno }
    switch error {
    case 0: return true
    case EPERM, EACCES: return false
    default: throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
    }
  }

  @Test(.enabled(if: try Self.canBindSocket(), "Requires permission to bind a local Unix socket"))
  func liveImportAndRemoveActiveCanvas() async throws {
    let f = try Fixture()
    try f.create()
    let created = try f.call(["canvas","create","--title","Exam","--mode","blackboard"])
    let canvas = try #require(created["id"]?.text)
    try f.call(["canvas","switch","--id",canvas])
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let session = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    try session.open(f.project)
    defer { service.attach(store: nil) }
    session.area = .overview
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(Workspace().environmentObject(session).defaultAppStorage(session.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    @discardableResult func call(_ args: [String], input: String = "") async throws -> [String:AgentValue] {
      try await Task.detached { try f.call(args, input: input) }.value
    }
    var items = [String]()
    for number in (1...20).reversed() {
      let url = f.root.appendingPathComponent("q\(number).png")
      let image = NSImage(size: NSSize(width: 650, height: 95))
      image.lockFocus()
      NSColor.white.setFill()
      NSRect(origin: .zero, size: image.size).fill()
      ("第 \(number) 题   已知函数 f(x) = x² + \(number)x" as NSString).draw(at: CGPoint(x: 16, y: 50),
        withAttributes: [.font: NSFont.systemFont(ofSize: 24, weight: .medium), .foregroundColor: NSColor.black])
      ("求函数的导数，并判断单调性。" as NSString).draw(at: CGPoint(x: 16, y: 14),
        withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
      image.unlockFocus()
      let tiff = try #require(image.tiffRepresentation)
      let rep = try #require(NSBitmapImageRep(data: tiff))
      try #require(rep.representation(using: .png, properties: [:])).write(to: url)
      items.append(#"{"image":"\#(url.path)","title":"B8 第 \#(number) 题 · 函数"}"#)
    }
    let start = CACurrentMediaTime()
    let importResult = try await call(["blackboard","layout-problems","--json","-","--apply"],
      input: "[" + items.joined(separator: ",") + "]")
    let imported = CACurrentMediaTime()
    let batch = try #require(importResult["batch_id"]?.text)
    #expect(importResult["ocr"]?.fields?["remaining"] == .number(20))
    try await harness.settle(window, 250)
    let state = try await call(["ui","tour","--action","start"])
    #expect(state["question_numbers"] == .list((1...20).reversed().map { .string(String($0)) }))
    try await harness.settle(window, 500)
    try await call(["ui","camera","--x","56","--y","-800","--zoom","1"])
    try await harness.settle(window, 320)
    try harness.capture(window, "exam", environment: "ATLAS_PIN_SHOTS")
    let first = try await call(["blackboard","ocr-status","--batch",batch])
    #expect(first["total"] == .number(20))
    print("LIVE-20 import ms \((imported-start)*1000) progress \(first["completed"]?.integer ?? -1)/20")
    for _ in 0..<450 {
      if session.problemRecognition.progress?.done == true { break }
      try await Task.sleep(for: .milliseconds(200))
    }
    let status = try await call(["blackboard","ocr-status","--batch",batch])
    print("LIVE-20 end seconds \(CACurrentMediaTime()-start), failed \(status["failed"]?.integer ?? -1)")
    #expect(status["remaining"] == .number(0))
    #expect(status["failed"] == .number(0))
    #expect(session.error == "")
    try await call(["canvas","delete","--id",canvas,"--apply"])
    try await harness.settle(window, 650)
    #expect(session.store?.canvasID == "atlas")
    #expect(!session.boardTourActive)
    #expect(session.error == "")
    let after = try await call(["ui","state"])
    #expect(after["canvas_id"] == .string("atlas"))
  }

  @Test(.enabled(if: try Self.canBindSocket(), "Requires permission to bind a local Unix socket"))
  func liveProblemTour() async throws {
    let f = try Fixture()
    try f.create()
    try f.call(["blackboard","layout-problems","--json","-","--apply"], input: sheet(f))
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let s = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    try s.open(f.project)
    defer { service.attach(store: nil) }
    s.area = .overview
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(Workspace().environmentObject(s).defaultAppStorage(s.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    @discardableResult func ui(_ args: [String]) async throws -> [String:AgentValue] {
      try await Task.detached { try f.call(["ui"] + args) }.value
    }
    let unlocked = try await ui(["camera","--lock-zoom","false"])
    #expect(unlocked["camera"]?.fields?["zoom_locked"] == .bool(false))
    let classroom = try await ui(["blackboard","--mode","blackboard"])
    #expect(classroom["camera"]?.fields?["zoom_locked"] == .bool(false))
    try await ui(["camera","--lock-zoom","true"])
    let state = try await ui(["tour","--action","start"])
    #expect(state["blackboard_mode"] == .bool(true))
    #expect(state["camera"]?.fields?["zoom"] == .number(1))
    #expect(state["camera"]?.fields?["zoom_locked"] == .bool(true))
    try await harness.settle(window, 480)
    // The isolated test host does not run NSApplication's accessibility event
    // loop. Check the classroom controls in the standalone signed application.
    try harness.capture(window, "zoom-locked", environment: "ATLAS_PIN_SHOTS")
    try harness.key(window, "=", code: 24, mods: .command)
    try await harness.settle(window, 360)
    let zoomed = try await ui(["state"])
    #expect(zoomed["camera"]?.fields?["zoom"] == .number(1.25))
    #expect(zoomed["camera"]?.fields?["zoom_locked"] == .bool(true))
    try harness.key(window, "-", code: 27, mods: .command)
    try await harness.settle(window, 360)
    let reset = try await ui(["state"])
    #expect(reset["camera"]?.fields?["zoom"] == .number(1))
    let first = try #require(state["tour"]?.fields?["stop_id"]?.text)
    let atOrigin = try await ui(["state"])
    #expect(atOrigin["pinned_stop_id"] == .null)
    try await ui(["blackboard","--pin","true"])
    try await ui(["tour","--action","reveal"])
    try await ui(["camera","--x","56","--y","-630","--zoom","1"])
    try await harness.settle(window)
    let shown = try await ui(["state"])
    #expect(shown["pinned_stop_id"] == .string(first))
    #expect(shown["question_numbers"] == .list([.string("01"),.string("02")]))
    try harness.capture(window, "pinned", environment: "ATLAS_PIN_SHOTS")
    try await ui(["blackboard","--pin","false"])
    let off = try await ui(["state"])
    #expect(off["pinned_stop_id"] == .null)
    try await ui(["blackboard","--pin","true"])
    let second = try await ui(["tour","--action","next"])
    #expect(second["camera"]?.fields?["zoom"] == .number(1))
    #expect(second["camera"]?.fields?["y"] == .number(76 - 2720))
    try await harness.settle(window, 500)
    let nextOrigin = try await ui(["state"])
    #expect(nextOrigin["pinned_stop_id"] == .null)
    try await ui(["camera","--x","56","--y","-3100","--zoom","1"])
    try await harness.settle(window)
    let nextPinned = try await ui(["state"])
    #expect(nextPinned["pinned_stop_id"] == second["tour"]?.fields?["stop_id"])
    try await ui(["tour","--action","stop"])
  }

  static func canRunWebKit() async throws -> Bool {
    // Seatbelt can prevent the content process from starting at all. Probe
    // a standalone page, independent of the app renderer, with a bounded wait.
    guard ProcessInfo.processInfo.environment["CODEX_SANDBOX"] == "seatbelt" else { return true }
    let web = WKWebView()
    web.loadHTMLString("<title>probe</title>", baseURL: nil)
    for _ in 0..<30 {
      try await Task.sleep(for: .milliseconds(100))
      if web.title == "probe" { return true }
    }
    return false
  }

  @Test(.enabled("Requires a working WebKit content process") { try await Self.canRunWebKit() })
  func presenterMathProgressAndPrivacy() async throws {
    let f = try Fixture()
    let journal = StudentJournal(defaults: f.defaults, workspace: "test", canvas: "practice")
    let stop = BoardTourStop(title: "One", speakerNote: #"""
      【标准得数】 **1**

      $$f'(x) = \frac{2x^2 - bx - 1}{x}$$

      - [ ] (I) $b=1$
      """#, targetKind: .card(id: "c1"))
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.becomesKeyOnlyIfNeeded)
    #expect(!panel.canBecomeKey && !panel.canBecomeMain && panel.sharingType == .none)
    panel.controls.autoDim = true
    panel.dim(hover: false)
    #expect(panel.alphaValue == 1 && panel.controls.backdropOpacity < panel.controls.opacity)
    panel.dim(hover: true)
    #expect(panel.alphaValue == 1 && panel.controls.backdropOpacity == 0.68 && !panel.isOpaque)
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {}, journal: journal)
    panel.display(.init(route: .init(stops: [stop])), remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 400)
    let host = try #require(panel.contentView)
    let web = try #require(helper.native(WKWebView.self, in: host))
    for _ in 0..<35 {
      if (try? await web.evaluateJavaScript("document.querySelectorAll('math').length") as? Int) == 2 { break }
      try await helper.settle(panel, 100)
    }
    let ink = try await web.evaluateJavaScript("getComputedStyle(document.querySelector('#answer p')).color")
    #expect(ink as? String == "rgb(237, 241, 245)")
    let styled = try await web.evaluateJavaScript("""
      (() => {
        const check = getComputedStyle(document.querySelector('input[type=checkbox]'));
        const card = getComputedStyle(document.querySelector('.callout-tip'));
        return getComputedStyle(document.querySelector('#answer')).textShadow === 'none'
          && check.width === '16px' && check.height === '16px' && check.borderRadius === '50%'
          && card.borderLeftWidth === '1px' && card.borderRightWidth === '1px';
      })()
      """)
    #expect(styled as? Bool == true)
    let rendered = try await web.evaluateJavaScript("document.querySelectorAll('math, .callout-tip, strong').length")
    #expect(rendered as? Int == 4)
    _ = try await web.evaluateJavaScript("document.querySelector('input[type=checkbox]').click()")
    try await helper.settle(panel, 100)
    #expect(panel.controls.progress[stop.id]?["0"] == true)
    let tick = try await web.evaluateJavaScript("getComputedStyle(document.querySelector('input:checked + svg.lecture-tick')).visibility")
    #expect(tick as? String == "visible")
    #expect(!panel.canBecomeKey)
  }

  @Test(.enabled("Requires a working WebKit content process") { try await Self.canRunWebKit() })
  func presenterSolutionFitsZoomsAndPlacesSelectedDiagramStep() async throws {
    let filler = String(repeating: "Context\n\n", count: 24)
    let note = #"""
      # 讲授
      - [ ] 第一问
      - [ ] 第二问

      \#(filler)
      # 解析
      ## 第一问
      - [x] Details

      | $x$ | $(-\infty,-1)$ | $-1$ | $(-1,2)$ | $2$ | $(2,+\infty)$ |
      | --- | --- | --- | --- | --- | --- |
      | $f'(x)$ | $+$ | $0$ | $-$ | $0$ | $+$ |

      \#(filler)
      **第二问**

      Before

      $$\boxed{x=2}$$

      After

      ```atlas-diagram
      {"title":"<img src=x>","caption":"<script>bad()</script>","items":[{"kind":"line","points":[[0,0],[2,0]]}],
       "steps":[{"label":"A","items":[{"kind":"line","points":[[0,0],[1,1]]}]},
       {"label":"B","items":[{"kind":"line","points":[[1,1],[2,0]]}]}]}
      ```

      \#(filler)
      """#
    let stop = BoardTourStop(title: "Q20", speakerNote: note, targetKind: .card(id: "question"))
    let pages = LectureMath.Pages(note)
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    var placed: [Int] = []
    panel.placeDiagram = { diagram, step, current in
      guard current == stop, diagram.sketchElements(step: step).marks.count == 3 else { return false }
      placed.append(step)
      return true
    }
    panel.display(.init(route: .init(stops: [stop])), remote: LectureRemote(step: { _ in }, select: { _ in },
      reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {}))
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel)
    let host = try #require(panel.contentView)
    let web = try #require(helper.native(WKWebView.self, in: host))
    func waitFor(_ condition: String) async throws {
      for _ in 0..<40 {
        if (try? await web.evaluateJavaScript(condition) as? Bool) == true { return }
        try await helper.settle(panel, 100)
      }
      Issue.record("Timed out waiting for \(condition)")
    }
    try await waitFor("document.querySelectorAll('[data-section-id]').length === 2")
    panel.controls.showSolution(false, stop: stop.id, pages: pages)
    try await waitFor("document.querySelectorAll('input[type=checkbox]').length === 2")
    _ = try await web.evaluateJavaScript("document.querySelector('input').click(); window.scrollTo(0,123)")
    try await helper.settle(panel, 200)
    #expect(panel.controls.progress[stop.id]?["0"] == true)
    panel.controls.showSolution(true, stop: stop.id, pages: pages)
    try await waitFor("document.querySelectorAll('[data-section-id]').length === 2 && window.scrollY > 300")
    try await waitFor("!document.querySelector('input, #answer img, #answer script') && document.querySelector('li').textContent === 'Details'")
    for width in [380, 440, 650] {
      panel.setContentSize(CGSize(width: width, height: 520))
      try await helper.settle(panel, 150)
      let fits = try await web.evaluateJavaScript("""
        (() => {
          const wrap = document.querySelector('.table-wrap');
          return wrap.querySelectorAll('th').length === 6 && wrap.scrollWidth <= wrap.clientWidth &&
            [...wrap.querySelectorAll('math')].every(m => m.scrollWidth <= m.clientWidth + 1);
        })()
        """)
      #expect(fits as? Bool == true, "Sign table overflow at \(width) pt")
    }
    let before = try await web.evaluateJavaScript("window.scrollY") as? Double
    _ = try await web.evaluateJavaScript("document.querySelector('.math-block').click()")
    try await waitFor("!!document.querySelector('#lecture-zoom-overlay .lecture-focus math')")
    _ = try await web.evaluateJavaScript("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))")
    let after = try await web.evaluateJavaScript("window.scrollY") as? Double
    #expect(before == after)
    _ = try await web.evaluateJavaScript("document.querySelectorAll('.lecture-step')[1].click(); document.querySelector('.lecture-plot').click()")
    try await waitFor("document.querySelectorAll('#lecture-zoom-overlay svg polyline').length === 3")
    _ = try await web.evaluateJavaScript("document.querySelector('#lecture-zoom-overlay button').click(); document.querySelector('.lecture-place').click()")
    try await helper.settle(panel, 150)
    #expect(placed == [1])
    panel.controls.jump(to: "sec-0", stop: stop.id)
    try await waitFor("window.scrollY < 180")
    panel.controls.showSolution(false, stop: stop.id, pages: pages)
    try await waitFor("document.querySelector('input')?.checked && Math.abs(window.scrollY - 123) < 2")
  }

  @Test func presenterLinksOriginalTasksOnceAndLeavesSolutionExamplesAlone() throws {
    let pages = LectureMath.Pages("""
      # 讲授
      - [ ] 第一问
      # 解析
      **第一问**
      - [x] First
      【第二问】
      1. [ ] Next
      ```text
      - [ ] Example
      ```
      # 讲授
      - [ ] 第二问
      """)
    let solution = try #require(pages.solution)
    #expect(pages.lesson.ids == [0, 3])
    #expect(pages.sections.map(\.shortLabel) == ["第一问", "第二问"])
    let text = LectureMath.solutionText(solution.text, sections: pages.sections)
    #expect(text.contains("## **第一问**\n- First\n## 【第二问】\n1. Next"))
    #expect(text.contains("- [ ] Example"))
    let controls = PresenterControls()
    #expect(controls.showsSolution(stop: "one", pages: pages))
    #expect(!controls.showsSolution(stop: "plain", pages: LectureMath.Pages("Notes only")))
    controls.showSolution(false, stop: "one", pages: pages)
    #expect(controls.showsSolution(stop: "two", pages: pages))
    #expect(!controls.showsSolution(stop: "one", pages: pages))
    controls.offsets.values["one.lesson"] = 137
    controls.showSolution(true, stop: "one", pages: pages)
    #expect(controls.scrollTarget?.id == "sec-0")
    controls.showSolution(false, stop: "one", pages: pages)
    controls.progress["one"] = ["0": true]
    controls.showSolution(true, stop: "one", pages: pages)
    #expect(controls.scrollTarget?.id == "sec-1")
    let initial = controls.scrollTarget?.nonce
    controls.jump(to: "sec-1", stop: "one")
    #expect(controls.scrollTarget?.nonce != initial)
    controls.showSolution(false, stop: "one", pages: pages)
    controls.showSolution(true, stop: "one", pages: pages)
    #expect(controls.scrollTarget == nil)
    #expect(controls.offsets.values["one.lesson"] == 137)
    #expect(controls.progress["one"] == ["0": true])
  }

  @Test func manualSectionSurvivesReloadUntilLessonProgressChanges() throws {
    let note = "- [ ] 第一问\n- [ ] 第二问\n# 解析\n## 第一问\n### 第一步\n### 第二步\n## 第二问"
    let original = LectureMath.Pages(note)
    let updated = LectureMath.Pages(note.replacingOccurrences(of: "## 第一问", with: "## 前言\n## 第一问"))
    let controls = PresenterControls()
    controls.jump(to: "sec-2", stop: "a")
    controls.offsets.values["a.solution"] = 215
    controls.offsets.values["a.lesson"] = 56
    controls.showSolution(false, stop: "a", pages: original)
    controls.showSolution(true, stop: "a", pages: updated)
    #expect(controls.scrollTarget == nil)
    controls.didScroll(to: "sec-1", stop: "b")
    controls.showSolution(false, stop: "b", pages: original)
    controls.showSolution(true, stop: "b", pages: original)
    #expect(controls.scrollTarget == nil)
    controls.showSolution(false, stop: "a", pages: updated)
    controls.progress["a"] = ["0": true]
    controls.showSolution(true, stop: "a", pages: updated)
    #expect(controls.scrollTarget?.id == "sec-4")
    #expect(controls.offsets.values == ["a.lesson": 56, "a.solution": 215])
    #expect(controls.currentSection["b"] == "sec-1" && controls.progress["b"] == nil)
    let single = LectureMath.Pages("- [ ] Next\n# 解析\n## Only")
    controls.showSolution(false, stop: "c", pages: single)
    controls.showSolution(true, stop: "c", pages: single)
    #expect(controls.scrollTarget == nil)
  }

  @Test(.enabled("Requires a working WebKit content process") { try await Self.canRunWebKit() })
  func narrowMathBreaksSafelyAndZoomRestoresScroll() async throws {
    let note = #"""
      - [ ] 第三问 <!-- sec:q3 -->
      ## 解析
      Background
      ---

      ## 第三问 <!-- sec:q3 -->
      由 $C+t(P-B)$ 求第二交点 $M(v,-u)$。若 $a^2=2b^2$，则继续。

      $$f'(x)=\frac{1}{x}-a=\frac{1-ax}{x},\quad x>0,\ a>0$$

      $$h'(x)=\frac{1}{x}-\frac{4}{(x+1)^2}=\frac{(x-1)^2}{x(x+1)^2}$$

      $$x=1$$

      **第一步：比较** {#chain}

      $$a=b=c=d=e=f=g=h=i=j=k=l=m=n=o=p=q=r=s=t=u=v=w=x=y=z=\frac{x+1}{x-1}+(a+b+c)-[d+e]$$

      $$\begin{aligned}a&=a+b+c+d+e+f+g+h+i+j+k+l+m+n+o+p+q+r+s+t+u+v+w+x+y+z\\b&=1\end{aligned}$$

      ### 第二步：符号表
      | $x$ | $(-\infty,-1)$ | $-1$ | $(-1,2)$ | $2$ | $(2,+\infty)$ |
      | --- | --- | --- | --- | --- | --- |
      | $f'(x)$ | $+$ | $0$ | $-$ | $0$ | $+$ |

      ```atlas-diagram
      {"items":[{"kind":"line","points":[[0,0],[2,0]]}],
       "steps":[{"label":"A","items":[{"kind":"line","points":[[0,0],[1,1]]}]},
       {"label":"B","items":[{"kind":"line","points":[[1,1],[2,0]]}]}]}
      ```

      \#(String(repeating: "Context\n\n", count: 24))
      """#
    let stop = BoardTourStop(title: "Q3", speakerNote: note, targetKind: .card(id: "q3"))
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    panel.setContentSize(.init(width: 650, height: 520))
    panel.display(.init(route: .init(stops: [stop])), remote: LectureRemote(step: { _ in }, select: { _ in },
      reveal: {}, spotlight: {}, tool: { _ in }, clear: {}, save: {}))
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 300)
    let host = try #require(panel.contentView)
    let web = try #require(helper.native(WKWebView.self, in: host))
    for _ in 0..<50 {
      if (try? await web.evaluateJavaScript("document.querySelectorAll('.lecture-step').length === 2") as? Bool) == true { break }
      try await helper.settle(panel, 100)
    }
    let headings = try await web.evaluateJavaScript("""
      [...document.querySelectorAll('#answer [data-section-id]')].map(h => h.tagName + ':' + h.dataset.sectionId + ':' + h.textContent)
      """) as? [String]
    #expect(headings == ["H2:sec-0:第三问", "H3:sec-1:第一步：比较", "H3:sec-2:第二步：符号表"])
    // Calibrate two real MathML expressions for the host math font without changing the body or mocking geometry.
    let measured = try await web.evaluateJavaScript("""
      [353,348].map((target,i) => {
        const block = document.querySelectorAll('#answer .math-block')[i], math = block.querySelector('math');
        for (let n=0; n<5; n++) {
          block.style.fontSize = parseFloat(getComputedStyle(block).fontSize) * target / math.getBoundingClientRect().width + 'px';
        }
        return math.getBoundingClientRect().width;
      })
      """) as? [Double] ?? []
    try #require(measured.count == 2 && abs(measured[0]-353) < 4 && abs(measured[1]-348) < 4)
    for width in [380, 440, 650, 380] {
      panel.setContentSize(.init(width: width, height: 520))
      try await helper.settle(panel, 250)
      #expect(abs(host.bounds.width - CGFloat(width)) < 1 && !panel.canBecomeKey)
      let result = try await web.evaluateJavaScript("""
        (() => {
          const pairs = [...document.querySelectorAll('#answer .lecture-math-end')];
          const blocks = [...document.querySelectorAll('#answer .math-block')];
          const small = \(width) === 380;
          return [
            parseFloat(getComputedStyle(document.querySelector('#answer p')).fontSize) === 16.5,
            pairs.length === 2 && pairs.map(p => p.lastChild.textContent).join('') === '。，' &&
              pairs.every(p => {
                const end = document.createRange();
                end.selectNodeContents(p.lastChild);
                const box = p.querySelector('math').getBoundingClientRect();
                const mark = end.getBoundingClientRect();
                return mark.top < box.bottom && mark.bottom > box.top && mark.left >= box.right - 1 &&
                  p.scrollWidth <= p.clientWidth + 1;
              }),
            blocks.length === 5 && (!small || Math.abs(blocks[0].clientWidth - 341) <= 5),
            blocks.slice(0,2).every(b => {
              const m = b.querySelector('math');
              return m.scrollWidth <= b.clientWidth && m.getBoundingClientRect().width <= b.clientWidth &&
                b.scrollWidth <= b.clientWidth && !!m.style.fontSize === small && !b.querySelector('mtable');
            }),
            !blocks[2].querySelector('math').style.fontSize,
            !small || (blocks[3].querySelectorAll('.math-lines mtr').length > 1 &&
              blocks[3].scrollWidth <= blocks[3].clientWidth &&
              blocks[3].querySelectorAll('mfrac').length === 1 &&
              blocks[3].querySelectorAll('mfrac mo').length === 2 &&
              [...blocks[3].querySelectorAll('mtr')].some(r => r.textContent.includes('(a+b+c)'))),
            !small || (blocks[4].matches('.math-scrollable') && !blocks[4].querySelector('.math-lines')),
            document.querySelectorAll('.table-wrap th').length === 6
          ];
        })()
        """) as? [Bool]
      #expect(result == Array(repeating: true, count: 8), "Width \(width): \(String(describing: result))")
    }
    _ = try await web.evaluateJavaScript("window.scrollTo(0,213); document.querySelectorAll('.lecture-step')[1].click()")
    for (selector, check, close) in [
      (".math-block", "!focus.querySelector('math').style.fontSize", "document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))"),
      (".table-wrap", "focus.querySelector('table').style.zoom === '1' && focus.querySelectorAll('th').length === 6", "overlay.click()"),
      (".lecture-plot", "focus.querySelectorAll('svg polyline').length === 3", "overlay.querySelector('button').click()")
    ] {
      let ok = try await web.evaluateJavaScript("""
        (() => {
          const y = window.scrollY;
          document.querySelector('#answer \(selector)').click();
          const overlay = document.getElementById('lecture-zoom-overlay');
          const focus = overlay?.querySelector('.lecture-focus');
          if (!focus || !(\(check))) return false;
          \(close);
          return y === 213 && window.scrollY === y && !overlay.isConnected;
        })()
        """)
      #expect(ok as? Bool == true, "Zoom failed for \(selector)")
      #expect(host.bounds.width == 380 && !panel.canBecomeKey)
    }
  }

  @Test func presenterRemembersManualSizesByMode() throws {
    let f = try Fixture()
    let memory = LectureNavigationEngine.windowSizeMemory(defaults: f.defaults)
    let panel = PresenterTeleprompterPanel(defaults: f.defaults)
    defer { panel.close() }
    panel.dockTopRight(near: nil)
    panel.orderFront(nil)
    let area = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
    let resize = Notification(name: NSWindow.didEndLiveResizeNotification, object: panel)
    panel.controls.opacity = 0.51
    panel.controls.autoDim = true
    panel.setFrame(LectureNavigationEngine.anchoredFrame(current: panel.frame,
      targetSize: CGSize(width: 456, height: 508), in: area), display: false)
    let narrow = panel.frame
    panel.windowDidEndLiveResize(resize)
    panel.toggleWideSolution()
    let wide = LectureNavigationEngine.anchoredFrame(current: narrow, targetSize: memory.size(for: .solution), in: area)
    #expect(panel.frame == wide)
    panel.setFrame(wide.insetBy(dx: 12, dy: 16), display: false)
    panel.windowDidEndLiveResize(resize)
    let resized = panel.frame.size
    panel.setCompact(true)
    panel.windowDidEndLiveResize(resize)
    panel.setCompact(false)
    panel.toggleWideSolution()
    #expect(panel.frame.size == narrow.size)
    #expect(memory.size(for: .solution) == resized && memory.size(for: .lesson) == narrow.size)
    #expect(panel.controls.opacity == 0.51 && panel.controls.autoDim && !panel.canBecomeKey)
  }

  @Test func presenterIgnoresHoverUnlessDimming() {
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    let controls = panel.controls
    var changes = 0
    let observation = controls.objectWillChange.sink { changes += 1 }
    defer { observation.cancel() }
    panel.dim(hover: true)
    panel.dim(hover: false)
    #expect(changes == 0)
    controls.autoDim = true
    panel.dim(hover: true)
    #expect(controls.hovering)
    controls.autoDim = false
    #expect(!controls.hovering)
    let before = changes
    panel.dim(hover: true)
    #expect(changes == before && !controls.hovering)
  }

  @Test func lectureMathOnlyUpdatesChangedContent() {
    var math = LectureMath(markdown: "- [ ] x", size: 16, toggle: { _, _ in }, stepIDs: [1], page: "lesson")
    let coordinator = math.makeCoordinator()
    #expect(coordinator.takeUpdate() == nil)
    coordinator.ready = true
    #expect(coordinator.takeUpdate() == .document)
    math.offsets = LectureMath.Offsets()
    math.toggle = { _, _ in }
    coordinator.content = math
    #expect(coordinator.takeUpdate() == nil)
    coordinator.content.checked["1"] = true
    #expect(coordinator.takeUpdate() == .checks)
    #expect(coordinator.takeUpdate() == nil)
    coordinator.content.stepIDs = [2]
    #expect(coordinator.takeUpdate() == .document)
    coordinator.content.toggle = nil
    #expect(coordinator.takeUpdate() == .document)
    coordinator.content.page = "solution"
    #expect(coordinator.takeUpdate() == .document)
    #expect(coordinator.takeUpdate() == nil)
  }

  @Test func presenterHeaderButtonsKeepDrawingFocus() async throws {
    let stops = (1...3).map { BoardTourStop(title: String($0), targetKind: .card(id: String($0))) }
    var playback = BoardTourPlayback(route: .init(stops: stops))
    playback.step(.next)
    var steps: [BoardTourPlayback.Direction] = []
    let remote = LectureRemote(step: { steps.append($0) }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in },
      clear: {}, save: {})
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 200)
    let host = try #require(panel.contentView)
    func button(_ label: String, in view: NSView) -> NSButton? {
      if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
      return view.subviews.lazy.compactMap { button(label, in: $0) }.first
    }
    func click(_ label: String) throws {
      let control = try #require(button(label, in: host))
      #expect(control.acceptsFirstMouse(for: nil) && !control.mouseDownCanMoveWindow)
      let center = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
      try helper.click(panel, x: center.x, y: host.bounds.height - center.y)
      #expect(!panel.canBecomeKey && !panel.isKeyWindow)
    }
    try click(AtlasL10n.Tour.previous)
    try click(AtlasL10n.Tour.next)
    #expect(steps == [.previous, .next])
    #expect(button(AtlasL10n.Lecture.wide, in: host)?.accessibilityIdentifier() == "presenter.wide")
    #expect(button(AtlasL10n.Blackboard.presenterTools, in: host)?.accessibilityIdentifier() == "presenter.tools")
    try click(AtlasL10n.Blackboard.presenterTools)
    #expect(panel.controls.tools)
    try click(AtlasL10n.Blackboard.peek)
    #expect(panel.controls.compact)
    try await helper.settle(panel, 120)
    try click(AtlasL10n.Blackboard.expand)
    #expect(!panel.controls.compact)
    try await helper.settle(panel, 160)
    try click(AtlasL10n.Lecture.wide)
    #expect(panel.controls.wideSolution)
    try await helper.settle(panel, 160)
    let narrow = try #require(button(AtlasL10n.Lecture.narrow, in: host))
    #expect(narrow.sendAction(narrow.action, to: narrow.target))
    #expect(!panel.controls.wideSolution && !panel.canBecomeKey)
  }

  @Test func presenterCloseOnFirstPenClick() async throws {
    let drawing = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 400, height: 300),
      styleMask: .titled, backing: .buffered, defer: false)
    drawing.isReleasedWhenClosed = false
    drawing.makeKeyAndOrderFront(nil)
    defer { drawing.close() }
    let stop = BoardTourStop(title: "One", speakerNote: "- [ ] $x^2$", targetKind: .card(id: "c1"))
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in },
      clear: {}, save: {})
    for compact in [false, true] {
      let panel = PresenterTeleprompterPanel()
      defer { if panel.isVisible { panel.close() } }
      panel.display(.init(route: .init(stops: [stop])), remote: remote)
      panel.setCompact(compact)
      panel.orderFront(nil)
      try await BoardOfficeTests().settle(panel, 200)
      try #require(panel.isVisible)
      let frame = panel.frame
      #expect(!panel.isMovableByWindowBackground && !panel.canBecomeKey)
      #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.sharingType == .none)
      let host = try #require(panel.contentView)
      let point = CGPoint(x: frame.width - 28, y: frame.height - 27)
      let button = try #require(host.hitTest(host.superview?.convert(point, from: nil) ?? point) as? NSButton)
      #expect(button.accessibilityLabel() == AtlasL10n.Canvas.关闭)
      let hit = button.convert(button.bounds, to: nil)
      #expect(hit.width >= 28 && hit.height >= 28)
      #expect(frame.width - hit.maxX >= 10 && frame.height - hit.maxY >= 8)
      #expect(button.acceptsFirstMouse(for: nil) && !button.mouseDownCanMoveWindow)
      #expect(!button.acceptsFirstResponder && !button.needsPanelToBecomeKey)
      func event(_ type: NSEvent.EventType, dx: CGFloat) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x + dx, y: point.y),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
      }
      var dismissed = 0
      var visibleAtDismissal = true
      var dismissedAt: TimeInterval = 0
      panel.dismissed = {
        dismissedAt = ProcessInfo.processInfo.systemUptime
        dismissed += 1
        visibleAtDismissal = panel.isVisible
      }
      let keyWindow = NSApp.keyWindow
      let drawingResponder = drawing.firstResponder
      let down = try event(.leftMouseDown, dx: 0)
      let drag = try event(.leftMouseDragged, dx: 2)
      let up = try event(.leftMouseUp, dx: 2)
      panel.sendEvent(down)
      #expect(button.isHighlighted && !panel.isKeyWindow)
      panel.sendEvent(drag)
      #expect(button.isHighlighted && panel.isVisible)
      let start = ProcessInfo.processInfo.systemUptime
      panel.sendEvent(up)
      let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
      print("Presenter compact=\(compact) mouseUp to dismissal \((dismissedAt - start) * 1000) ms, return \(ms) ms")
      #expect(NSApp.keyWindow === keyWindow && drawing.firstResponder === drawingResponder)
      #expect(!panel.isVisible && !visibleAtDismissal && dismissed == 1)
      #expect(!panel.canBecomeKey && !panel.isKeyWindow && panel.sharingType == .none)
      #expect(panel.frame == frame)
    }
  }

  @Test func presenterPrivateJournalAndCompactMode() async throws {
    let f = try Fixture()
    let journal = StudentJournal(defaults: f.defaults, workspace: "test", canvas: "practice")
    let stop = BoardTourStop(title: "One", targetKind: .card(id: "c1"))
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    #expect(panel.sharingType == .none && !panel.canBecomeKey && !panel.canBecomeMain)
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in },
      clear: {}, save: {}, journal: journal)
    panel.display(.init(route: .init(stops: [stop])), remote: remote)
    panel.orderFront(nil)
    let helper = BoardOfficeTests()
    try await helper.settle(panel, 400)
    let host = try #require(panel.contentView)
    panel.setCompact(true)
    #expect(panel.controls.compact && panel.frame.height < 110)
    panel.setCompact(false)
    panel.controls.tools = true
    try await helper.settle(panel, 180)
    #expect(helper.native(ObservationField.Field.self, in: host) == nil)
    let glass = try #require(helper.native(NSVisualEffectView.self, in: host))
    #expect(glass.material == .hudWindow && glass.blendingMode == .behindWindow && glass.state == .active)
    #expect(!glass.isEmphasized && glass.hitTest(CGPoint(x: glass.frame.midX, y: glass.frame.midY)) == nil)
    panel.beginTyping()
    #expect(panel.canBecomeKey)
    panel.resumeDrawing()
    #expect(!panel.canBecomeKey)
    try journal.record("   ", at: stop)
    try journal.record("  Sign error  ", at: stop)
    let saved = StudentJournal(defaults: f.defaults, workspace: "test", canvas: "practice").entries(stop)
    #expect(saved.count == 1 && saved.first?.stop == stop.id)
    #expect(StudentJournal(defaults: f.defaults, workspace: "test", canvas: "other").entries(stop).isEmpty)
    let observation = try #require(saved.first)
    #expect(observation.placement == "c1" && observation.text == "Sign error")
    #expect(abs(observation.date.timeIntervalSinceNow) < 5)
  }
}

extension BlackboardLectureTests {
  private func worksheet(_ f: Fixture, blank: Bool = false) throws -> URL {
    let url = f.root.appendingPathComponent(blank ? "blank.pdf" : "worksheet.pdf")
    var box = CGRect(x: 0, y: 0, width: 360, height: 240)
    let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for width in [360, 900] {
      box.size.width = CGFloat(width)
      context.beginPage(mediaBox: &box)
      if !blank {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 180, width: width / 2, height: 20))
      }
      context.endPage()
    }
    context.closePDF()
    return url
  }

  @Test func guiImageAndPDFImportAppendsAndUndoes() throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let first = f.root.appendingPathComponent("test.png")
    let second = f.root.appendingPathComponent("second.png")
    try FileManager.default.copyItem(at: first, to: second)
    let root = try AtlasStore(directory: f.project)
    let store = root.canvas(try root.createCanvasView(title: "Lesson").id)
    let imported = try store.importBlackboardProblems(urls: [first, second, worksheet(f)],
      workspaceHeight: 90, includeAxes: true, includeTable: true)
    #expect(imported.count == 4)
    #expect(try store.blackboardSettings() == BlackboardSettings(true))
    #expect(try !root.blackboardSettings().enabled)
    #expect(try root.atlasMap().entries.isEmpty)
    let entries = try store.atlasMap().entries.sorted { $0.y < $1.y }
    try #require(entries.count == 4)
    let frames = entries.map { CanvasFootprint.displayed($0) }
    #expect(imported.firstFrame == CGRect(x: 0, y: 0, width: 360, height: 120))
    #expect(frames[0] == imported.firstFrame)
    #expect(frames.map(\.width) == [360, 360, 720, 1440])
    #expect(entries.allSatisfy { $0.board?.presentation == .blackboardImage })
    #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxY < $1.minY })
    let route = try #require(try store.boardTourRoute())
    #expect(route.stops.map(\.targetKind) == entries.map { .card(id: $0.id) })
    #expect(route.stops.allSatisfy { $0.fixedZoom == 1 })
    #expect(route.stops.first?.id == imported.firstStopID)
    #expect(route.stops[0].title == "01 · test")
    #expect(route.stops[2].title.hasSuffix(CoreL10n.Status.第页("1")))
    #expect(route.stops[3].title.hasSuffix(CoreL10n.Status.第页("2")))
    let job = try #require(try root.ocrBatch(imported.ocrBatchID))
    #expect(job.canvas == store.canvasID && job.total == 4 && job.completed == 0)
    #expect(try root.ocrBatch()?.id == imported.ocrBatchID)
    let marks = try store.canvasSketches()
    #expect(marks.count == 4 * (5 + 9))
    #expect(marks.allSatisfy { $0.isValid && $0.roughness == 0 })
    let previous = try #require(frames.last)
    let ink = CanvasSketchElement(kind: .line, points: [.init(x: 0, y: previous.maxY + 500),
      .init(x: 100, y: previous.maxY + 500)])
    try LectureScratchpad(store: store).edit { $0.append(ink) }
    let settings = BlackboardSettings(true, zoomLocked: true)
    try store.setBlackboardSettings(settings)
    let more = try store.importBlackboardProblems(urls: [worksheet(f, blank: true), second])
    #expect(more.count == 1 && more.firstFrame.minY > ink.bounds.maxY)
    #expect(try store.blackboardSettings() == settings)
    let appended = try #require(try store.boardTourRoute())
    #expect(Array(appended.stops.dropLast()) == route.stops)
    #expect(appended.stops.last?.id == more.firstStopID)
    #expect(appended.stops.last?.title == "05 · second")
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: more.batchID))
    #expect(try store.boardTourRoute() == route)
    #expect(try store.atlasMap().entries.count == 4)
    #expect(try store.canvasSketches() == marks)
  }

  @Test func importFailureAndSingleBatchRollback() throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let url = f.root.appendingPathComponent("test.png")
    let store = try AtlasStore(directory: f.project)
    #expect(throws: (any Error).self) {
      try store.importBlackboardProblems(urls: [url, f.root.appendingPathComponent("missing.jpg")])
    }
    #expect(try store.ocrBatch() == nil)
    #expect(try store.atlasMap().entries.isEmpty)
    #expect(try !store.blackboardSettings().enabled)
    let imported = try store.importBlackboardProblems(.init(urls: [url], includeAxes: true, appendBelowExisting: false))
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: imported.batchID))
    #expect(try store.boardTourRoute() == nil)
    #expect(try store.canvasSketches().isEmpty)
    #expect(try store.atlasMap().entries.isEmpty)
    #expect(try !store.blackboardSettings().enabled)
    let job = try #require(try store.ocrBatch())
    let skipped = try store.performOCRStep(job) { _ in Issue.record("Undone import reached OCR"); return "" }
    #expect(skipped.skipped == 1)
  }

  @Test func quickGuideGeometry() {
    let origin = CGPoint(x: -12, y: 38)
    let axes = BlackboardGuides.axes(origin: origin)
    let table = BlackboardGuides.table(origin: origin, rows: 2, columns: 5)
    let line = BlackboardGuides.numberLine(origin: origin)
    #expect(axes.allSatisfy { $0.geometryBounds.minY >= origin.y })
    #expect(axes.filter { $0.kind == .arrow }.count == 2)
    #expect(axes.compactMap(\.text) == ["x", "y", "O"])
    #expect(table.count == 9)
    #expect(table.reduce(CGRect.null) { $0.union($1.geometryBounds) } ==
      CGRect(origin: origin, size: CGSize(width: 400, height: 80)))
    #expect(line.first?.kind == .arrow && line.first?.geometryBounds.width == 420)
    #expect(line.filter { $0.kind == .line }.count == 9)
    #expect(line.last?.text == "0")
    #expect((axes + table + line).allSatisfy { $0.isValid && $0.roughness == 0 })
  }

  private func horizontal(_ y: CGFloat) -> CanvasSketchElement {
    .init(kind: .freehand, points: [.init(x: 10, y: y, p: 0.2), .init(x: 200, y: y, p: 0.8)])
  }

  @Test func spaceMovesOneCanvasWithViewportInOneUndo() throws {
    let f = try Fixture()
    try f.create()
    let root = try AtlasStore(directory: f.project)
    let store = root.canvas(try root.createCanvasView(title: "Lesson", blackboardMode: true).id)
    let other = try root.addBoardNote(at: .init(x: 0, y: 600), body: "Other", exact: true)
    let upper = try store.addBoardNote(at: .zero, body: "Upper", exact: true)
    let lower = try store.addBoardNote(at: .init(x: 0, y: 600), body: "Lower", exact: true)
    let marks = [horizontal(599.5), horizontal(600)]
    try store.appendCanvasSketches(marks)
    var view = BoardTourStop(title: "Second", speakerNote: "private",
      targetKind: .viewport(x: 10, y: 600, width: 500, height: 200), curtain: true)
    view.fixedZoom = 1
    view.curtainSummary = "hidden"
    let route = BoardTourRoute(stops: [
      BoardTourStop(title: "Above", targetKind: .viewport(x: 0, y: 100, width: 400, height: 600)),
      BoardTourStop(title: "Card", targetKind: .card(id: lower.id)), view
    ], spotlight: true)
    try store.saveBoardTourRoute(route)
    let before = try store.atlasMap().entries
    var scratch = marks
    let moved = BlackboardSpace.shiftScratchpad(&scratch, belowY: 600, delta: 600)
    #expect(moved == 1 && scratch[0] == marks[0])
    #expect(scratch[1].geometryBounds.minY == 1200 && scratch[1].points.last?.p == 0.8)
    let pad = LectureScratchpad(store: store)
    let ink = [horizontal(599), horizontal(600)]
    let original = try pad.updating(nil) { strokes, _ in strokes = ink }.snapshot
    let shifted = [ink[0], ink[1].translated(by: CGSize(width: 0, height: 600))]
    let priorBatch = try #require(try store.latestCanvasEditID())
    // A failed batch must roll back even the checkpoint and its pending edits.
    #expect(throws: (any Error).self) { try store.insertBlackboardSpace(belowY: 600, batchID: priorBatch) }
    #expect(try pad.load() == ink)
    #expect(try store.atlasMap().entries == before)
    #expect(try store.canvasSketches() == marks)
    #expect(try store.boardTourRoute() == route)
    #expect(try store.insertBlackboardSpace(belowY: 600) == 3)
    let reloaded = try pad.updating(original) { _, _ in }
    #expect(reloaded.rebased && reloaded.snapshot.strokes == shifted)
    let after = try store.atlasMap().entries
    #expect(after.first { $0.id == upper.id }?.y == 0)
    #expect(after.first { $0.id == lower.id }?.y == 1200)
    #expect(try root.atlasMap().entries.first?.y == other.y)
    #expect(try store.canvasSketches() == scratch)
    let changed = try #require(try store.boardTourRoute())
    #expect(changed.spotlight && changed.stops.prefix(2) == route.stops.prefix(2))
    let last = try #require(changed.stops.last)
    #expect(last.targetKind == .viewport(x: 10, y: 1200, width: 500, height: 200))
    #expect(last.id == view.id && last.curtain && last.speakerNote == view.speakerNote)
    #expect(last.fixedZoom == 1 && last.curtainSummary == view.curtainSummary)
    #expect(try store.insertBlackboardSpace(belowY: 5000) == 0)
    #expect(throws: (any Error).self) { try store.insertBlackboardSpace(belowY: 0, delta: 0) }
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().entries == before)
    #expect(try store.canvasSketches() == marks)
    #expect(try store.boardTourRoute() == route)
    #expect(try pad.load() == ink)
    #expect(try store.replayMapEdit(redo: true))
    #expect(try pad.load() == shifted)
    #expect(try store.atlasMap().entries == after)
    #expect(try store.boardTourRoute() == changed)
  }

  @Test func spaceOnlyMovesOriginalScratchIDsOnReplay() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let pad = LectureScratchpad(store: store)
    let original = horizontal(650)
    try pad.edit { $0.append(original) }
    #expect(try store.insertBlackboardSpace(belowY: 600) == 1)
    #expect(try pad.load().first?.geometryBounds.minY == 1250)
    let newer = horizontal(1500)
    try pad.edit { $0.append(newer) }
    #expect(try store.replayMapEdit(redo: false))
    #expect(try pad.load() == [original, newer])
    try pad.clear()
    #expect(try store.replayMapEdit(redo: true))
    #expect(try pad.load().isEmpty)
  }

  @Test func scopedClearRejectsSideBySideAndOverlappingProblems() {
    let current = MapEntry(id: "left", kind: "content", target: "a", x: 0, y: 500, expanded: false)
    let stops = ["left", "right"].map { BoardTourStop(title: "Q", targetKind: .card(id: $0)) }
    for y in [500.0, 500.5, 550, 440] {
      let other = MapEntry(id: "right", kind: "content", target: "b", x: 700, y: y, expanded: false)
      for stop in stops {
        #expect(BlackboardScope.verticalRange(for: stop, in: stops, entries: [current, other]) == nil)
      }
    }
  }

  @Test func problemScopeUsesWorldOrderAndExclusiveEnd() throws {
    let entries = [0.0, 500.25, 900.5].map { MapEntry(id: String($0), kind: "content", target: "q", x: 0, y: $0, expanded: false) }
    let stops = entries.map { BoardTourStop(title: "Q", targetKind: .card(id: $0.id)) }
    let range = try #require(BlackboardScope.verticalRange(for: stops[1], in: stops.reversed(), entries: entries))
    #expect(range.lowerBound == 500.25 && range.upperBound == CGFloat(900.5).nextDown)
    let strokes = [horizontal(500), horizontal(500.25), horizontal(900.49), horizontal(900.5)]
    #expect(BlackboardScope.removingStrokes(in: range, from: strokes) == [strokes[0], strokes[3]])
    let last = BlackboardScope.verticalRange(for: stops[2], in: stops, entries: entries)
    #expect(last?.upperBound == CGFloat.greatestFiniteMagnitude)
    #expect(BlackboardScope.verticalRange(for: stops[0], in: stops, entries: []) == nil)
  }
}

extension BlackboardLectureTests {
  @Test func pureHandoutWrapsAndOverwritesOnlyWhenRequested() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let pdf = f.root.appendingPathComponent("writing.pdf")
    let html = f.root.appendingPathComponent("writing.html")
    #expect(throws: (any Error).self) { try store.exportHandout(to: pdf) }
    let body = "**Start** $x^2 + 1$ " + String(repeating: "explanation ", count: 16) + "Finish"
    let note = try store.addBoardNote(at: .init(x: -80, y: -120), body: body, exact: true)
    try store.resizeMapEntry(note, width: 300, height: 160)
    let stop = BoardTourStop(title: "Title", speakerNote: "PRIVATE", targetKind: .card(id: note.id))
    try store.saveBoardTourRoute(.init(stops: [stop]))
    #expect(try store.exportHandout(to: pdf) == 1)
    let doc = try #require(PDFDocument(url: pdf))
    let text = try #require(doc.string)
    #expect(text.contains("Start") && text.contains("Finish"))
    #expect(!text.contains("**") && !text.contains("$") && !text.contains("PRIVATE"))
    let bounds = try #require(doc.page(at: 0)?.bounds(for: .mediaBox))
    #expect(bounds.width == 348 && bounds.height > 208)
    try store.appendCanvasSketch(horizontal(600))
    try LectureScratchpad(store: store).edit { $0.append(horizontal(3500)) }
    for url in [pdf, html] {
      let original = Data("keep".utf8)
      try original.write(to: url)
      #expect(throws: (any Error).self) { try store.exportHandout(to: url) }
      #expect(try Data(contentsOf: url) == original)
      #expect(try store.exportHandout(to: url, overwrite: true) == 2)
    }
    let pages = try #require(PDFDocument(url: pdf))
    #expect(pages.pageCount == 2)
    #expect(pages.string?.contains("Finish") == true)
    let source = try String(contentsOf: html, encoding: .utf8)
    #expect(source.components(separatedBy: "data:image/png;base64,").count == 3)
    #expect(!source.contains("PRIVATE") && !source.contains("$x^2"))
  }

  @Test func pureHandoutIgnoresEmptyCardHeightAndDistantColumns() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let note = try store.addBoardNote(at: .zero, body: "Short", exact: true)
    try store.resizeMapEntry(note, width: 300, height: 5600)
    let entry = try #require(try store.atlasMap().entries.first)
    #expect(CanvasFootprint.displayed(entry).height > 4304)
    let url = f.root.appendingPathComponent("columns.pdf")
    #expect(try store.exportHandout(to: url) == 1)
    let short = try #require(PDFDocument(url: url)?.page(at: 0))
    #expect(short.string?.contains("Short") == true)
    #expect(short.bounds(for: .mediaBox).height < 100)
    let far = horizontal(6500).translated(by: CGSize(width: 120_000, height: 0))
    try store.appendCanvasSketch(far)
    #expect(try store.exportHandout(to: url, overwrite: true) == 2)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).width == 348)
    #expect(pdf.page(at: 1)?.bounds(for: .mediaBox).width == far.bounds.integral.width + 48)
  }

  @Test func tallTextHandoutKeepsWholeLinesAcrossPages() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try store.setBlackboardSettings(.init(true))
    let lines = (1...100).map { String(format: "Line%03d", $0) }
    try store.addBoardNote(at: .zero, body: lines.joined(separator: "\n"), exact: true)
    let url = f.root.appendingPathComponent("long-text.pdf")
    #expect(try store.exportHandout(to: url) == 2)
    let pdf = try #require(PDFDocument(url: url))
    let text = try #require(pdf.string)
    for line in lines { #expect(text.components(separatedBy: line).count == 2) }
  }

  @Test func strokeOnlyHandoutSlicesTallInk() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    try LectureScratchpad(store: store).edit {
      $0.append(.init(kind: .line, points: [.init(x: 0, y: 0), .init(x: 100, y: 4900)], roughness: 0))
    }
    let url = f.root.appendingPathComponent("ink.pdf")
    #expect(try store.exportHandout(to: url) == 3)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pdf.pageCount == 3)
    for index in 0..<pdf.pageCount {
      let page = try #require(pdf.page(at: index))
      #expect(page.bounds(for: .mediaBox).height <= 2200)
    }
  }
}

extension BlackboardLectureTests {
  @Test func practiceKeepsOnlyTheStudentQuestion() {
    let question = "已知 $x^2 + 2x = 3$，\n求 $x$ 的所有实数解。"
    for marker in ["## 答案 42", "## **答案**", "【标准得数】", "【答案】", "【参考答案】", "【答案解析】", "【简解】", "【解析】",
      "解：1", "答：1", "答案是 1", "正确选项为 A", "## 答案是1", "## 正确选项为A", "【标准答案】", "## 【标准答案】", "**标准答案**", "## Solution",
      "**标准得数**", "**【答案解析】**", "## 答案", "答案：", "解析：", "Answer:", "**Answer:**"] {
      let text = "  \n" + question + "\n\n" + marker + "\nPRIVATE\n解题步骤"
      #expect(LecturePracticeExtractor.studentPrompt(from: text) == question)
      #expect(LecturePracticeExtractor.studentPrompt(from: marker + "\nPRIVATE").isEmpty)
    }
    #expect(LecturePracticeExtractor.studentPrompt(from: question + "答案：1") == question)
    #expect(LecturePracticeExtractor.studentPrompt(from: "  " + question + "\n").isEmpty)
    #expect(LecturePracticeExtractor.studentPrompt(from: question + "\n$x=1$").isEmpty)
    for text in ["求方程的解", "请回答", "题目\n## 解方程", "请选择正确选项"] {
      #expect(LecturePracticeExtractor.studentPrompt(from: text).isEmpty)
    }
    #expect(LecturePracticeExtractor.studentPrompt(from: " \n ").isEmpty)
  }

  @Test func practiceNeverSendsPrivateSpeakerNotes() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let entry = try store.addBoardNote(at: .zero, body: "Solve x+1=3", exact: true)
    let stop = BoardTourStop(title: "Q", speakerNote: "PRIVATE", targetKind: .card(id: entry.id))
    let request = try LectureAction.practice.prepare(stop, in: store, profile: ProviderProfile(codexModel: "fixture"))
    #expect(request.materials.contains { $0.text.contains("Solve x+1=3") })
    #expect(!request.materials.contains { $0.text.contains(stop.speakerNote) })
  }

  @Test func classroomCompletionsRequireOriginalWorkspaceAndCanvas() throws {
    let f = try Fixture(), g = try Fixture()
    try f.create()
    try g.create()
    let store = try AtlasStore(directory: f.project)
    let origin = BlackboardClassroom.Origin(store)
    #expect(origin.isActive(in: store))
    #expect(!origin.isActive(in: store.canvas("other")))
    let other = try AtlasStore(directory: g.project)
    #expect(!origin.isActive(in: other))
    #expect(!origin.isActive(in: nil))
  }

  @Test func curtainControlsStayInViewportForWideProblems() {
    let size = CGSize(width: 1100, height: 660)
    let narrow = CGRect(x: 56, y: 72, width: 360, height: 120)
    let right = LectureCurtain.cardFrame(for: narrow, in: size)
    #expect(right.minX == narrow.maxX + 28 && right.minY == narrow.minY)
    let wide = CGRect(x: 56, y: 72, width: 1440, height: 210)
    let below = LectureCurtain.cardFrame(for: wide, in: size)
    #expect(below.minY > wide.maxY && below.maxX <= size.width - 72)
    let tall = CGRect(x: -100, y: -150, width: 1440, height: 1500)
    let clamped = LectureCurtain.cardFrame(for: tall, in: CGSize(width: 430, height: 480))
    #expect(clamped.minX >= 16 && clamped.maxX <= 430 - 72 && clamped.minY >= 16 && clamped.maxY <= 464)
  }

  @Test func classroomCountdownTransitions() {
    let clock = BlackboardCountdown()
    let now = Date.now
    #expect(!clock.active && !clock.running)
    clock.start(minutes: 3, now: now)
    #expect(clock.active && clock.running && clock.total == 180)
    clock.tick(now: now.addingTimeInterval(1))
    #expect(clock.remaining == 179)
    clock.pause()
    clock.tick(now: now.addingTimeInterval(20))
    #expect(clock.remaining == 179 && !clock.running)
    clock.addMinute()
    #expect(clock.remaining == 239 && clock.total == 240)
    clock.resume(now: now)
    clock.tick(now: now.addingTimeInterval(35))
    #expect(clock.remaining == 204)
    clock.reset()
    #expect(clock.remaining == 180 && !clock.running)
    clock.start(minutes: 1, now: now)
    clock.addMinute()
    clock.tick(now: now.addingTimeInterval(119))
    #expect(clock.remaining == 1)
    clock.tick(now: now.addingTimeInterval(125))
    #expect(clock.remaining == 0 && !clock.running && clock.active)
    clock.close()
    #expect(!clock.active && clock.total == 0)
  }

  @Test func welcomeRequiresAnUndismissedEmptyBlackboard() {
    func visible(_ enabled: Bool = true, dismissed: Bool = false, entries: [MapEntry] = [],
                 sketches: [CanvasSketchElement] = [], scratch: [CanvasSketchElement] = []) -> Bool {
      BlackboardClassroom.showsWelcome(enabled: enabled, dismissed: dismissed, entries: entries,
        sketches: sketches, scratch: scratch)
    }
    #expect(visible())
    #expect(!visible(false))
    #expect(!visible(dismissed: true))
    #expect(!visible(entries: [.init(id: "q", kind: "content", target: "q", x: 0, y: 0, expanded: false)]))
    #expect(!visible(sketches: [horizontal(0)]))
    #expect(!visible(scratch: [horizontal(0)]))
  }

  @Test func curtainEditorRoundTripsAndClearsWhitespace() throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    var stop = BoardTourStop(title: "Q", targetKind: .card(id: "question"))
    stop.fixedZoom = 1
    let edited = BoardTourStopEditor.edited(stop, title: " Q ", note: "Private", curtain: true, summary: "  42 \n")
    try store.saveBoardTourRoute(.init(stops: [edited]))
    let restored = try #require(store.boardTourRoute()?.stops.first)
    #expect(restored.curtainSummary == "42" && restored.curtain && restored.fixedZoom == 1)
    #expect(restored.speakerNote == "Private" && restored.id == stop.id)
    let hidden = BoardTourStopEditor.edited(restored, title: " New ", note: "", curtain: false,
      summary: " 43 ", hideSpeakerNote: true)
    #expect(hidden.title == "New" && hidden.curtainSummary == "43" && !hidden.curtain)
    #expect(hidden.speakerNote == restored.speakerNote)
    let blank = BoardTourStopEditor.edited(restored, title: "Q", note: "", curtain: true, summary: " \n ")
    try store.saveBoardTourRoute(.init(stops: [blank]))
    #expect(try store.boardTourRoute()?.stops.first?.curtainSummary == nil)
  }

  @Test func presenterReloadsNotesWithoutReplacingInkOrPanel() async throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    let image = f.root.appendingPathComponent("test.png")
    _ = try store.importBlackboardProblems(urls: [image, image])
    var route = try #require(try store.boardTourRoute())
    route.stops[0].speakerNote = "- [ ] First\n# 解析\n## First\n## Next"
    try store.saveBoardTourRoute(route)
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: session, store: store)
      .frame(width: 1100, height: 660).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let view = try #require(session.mountedCanvas(store))
    view.startBoardTour(byRegion: false)
    try await harness.settle(window, 450)
    view.togglePresenter()
    let panel = try #require(view.presenter)
    defer { view.presenter?.close(); view.finishBoardTour() }
    let first = route.stops[0]
    let diagram = try LectureInlineDiagram(#"""
      {"items":[{"kind":"line","points":[[0,0],[4,0]]}],"steps":[
        {"label":"A","items":[{"kind":"line","points":[[0,0],[2,2]]}]},
        {"label":"B","items":[{"kind":"line","points":[[2,2],[4,0]]}]}]}
      """#)
    #expect(panel.placeDiagram?(diagram, 0, route.stops[1]) == false)
    try #require(view.playback.current?.id == first.id && view.lecturing)
    let drawing = diagram.sketchElements(step: 0)
    let placement = view.classroomPlacement(stop: first, size: drawing.bounds.size)
    try #require(placement != nil, "No space for \(drawing.bounds) in \(view.canvasSize)")
    try #require(panel.placeDiagram?(diagram, 0, first) == true, "Placement failed: \(session.error), \(view.scratch.count) marks")
    let marks = view.scratch
    try #require(marks.count == 2)
    let problem = try #require(view.tourBounds(for: first.targetKind))
    #expect(marks.allSatisfy { $0.geometryBounds.minY > problem.maxY })
    try #require(panel.placeDiagram?(diagram, 1, first) == true)
    #expect(view.scratch.count == 5)
    view.replayScratch(redo: false)
    #expect(view.scratch == marks)
    panel.controls.progress[first.id] = ["0": true]
    panel.controls.offsets.values[first.id + ".lesson"] = 91
    panel.toggleWideSolution()
    let frame = panel.frame
    route.stops[0].speakerNote += "\n## Updated"
    try store.saveBoardTourRoute(route)
    NotificationCenter.default.post(name: .atlasAgentCommitted, object: store, userInfo: ["method": "board.tour.set"])
    #expect(view.boardTour?.current == route.stops[0])
    try await harness.settle(panel, 180)
    func displayedHeadings() -> [String]? {
      guard let host = panel.contentView, let web = harness.native(WKWebView.self, in: host),
        let coordinator = web.navigationDelegate as? LectureMath.Coordinator else { return nil }
      return coordinator.content.sections.map(\.heading)
    }
    #expect(displayedHeadings()?.last == "Updated")
    route.stops[0].speakerNote += "\n## Polled"
    try store.saveBoardTourRoute(route)
    for _ in 0..<30 where view.boardTour?.current != route.stops[0] { try await harness.settle(window, 100) }
    try await harness.settle(panel, 120)
    #expect(view.boardTour?.current == route.stops[0])
    #expect(displayedHeadings()?.last == "Polled")
    #expect(view.presenter === panel && panel.frame == frame)
    #expect(panel.controls.progress[first.id] == ["0": true])
    #expect(panel.controls.showsSolution(stop: first.id, pages: LectureMath.Pages(route.stops[0].speakerNote)) && panel.controls.offsets.values[first.id + ".lesson"] == 91)
    #expect(view.scratch == marks && view.scratchUndo.count == 1 && view.scratchRedo.count == 1)
    view.replayScratch(redo: true)
    #expect(view.scratch.count == 5)
    panel.close()
    #expect(view.presenter == nil)
    route.stops[0].speakerNote = "After dismissal"
    try store.saveBoardTourRoute(route)
    view.tourHotWatcher.hotReloadTourFromStore()
    #expect(view.boardTour?.current != route.stops[0])
  }

  @Test func mountedClassroomScopesUndoAndPlacesPractice() async throws {
    let f = try Fixture()
    try f.create()
    _ = try sheet(f)
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    let image = f.root.appendingPathComponent("test.png")
    _ = try store.importBlackboardProblems(urls: [image, image])
    let first = try #require(store.boardTourRoute()?.stops.first)
    let bottom = try #require(store.atlasMap().entries.map(\.y).max())
    let strokes = [horizontal(160), horizontal(bottom)]
    let pad = LectureScratchpad(store: store)
    try pad.edit { $0 = strokes }
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: session, store: store)
      .frame(width: 1100, height: 660).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let view = try #require(session.mountedCanvas(store))
    let commands = Set(view.commandPaletteItems().map(\.id))
    for id in ["import", "space", "pdf", "html", "guide"] { #expect(commands.contains("cmd.blackboard." + id)) }
    view.startBoardTour(byRegion: false)
    view.classroomAction(.timer(3))
    try await harness.settle(window, 450)
    try captureClassroom(window, "classroom-timer")
    #expect(view.canClearCurrentStop)
    view.clearCurrentStopScratch()
    #expect(try pad.load() == [strokes[1]])
    #expect(!view.canClearCurrentStop)
    view.replayScratch(redo: false)
    #expect(try pad.load() == strokes)
    view.classroomAction(.axes)
    let guideCount = try pad.load().count
    try #require(guideCount == strokes.count + 5)
    view.replayScratch(redo: false)
    #expect(try pad.load() == strokes)
    let prompt = LecturePracticeExtractor.studentPrompt(from: "$x+1=2$\n【答案】PRIVATE")
    let placed = view.insertLecturePractice(prompt, stop: first)
    try #require(placed, "Practice placement failed, \(session.error)")
    let item = try #require(store.atlasMap().entries.first { $0.board?.presentation == .blackboardText })
    #expect(item.board?.inkHex == "#1F5FA8" && item.board?.lectureSize == 24)
    let box = CanvasFootprint.displayed(item)
    #expect(box.minY > 160 && box.maxY < bottom && box.width == 620)
    #expect(try store.boardCards()[item.target]?.body == "$x+1=2$")
    let marks = BlackboardGuides.axes(origin: CGPoint(x: 600, y: bottom))
    try store.appendCanvasSketches(marks)
    let before = try store.atlasMap().entries
    view.classroomAction(.space)
    #expect(try store.canvasSketches() == marks.map { $0.translated(by: CGSize(width: 0, height: 600)) })
    #expect(try pad.load().last?.geometryBounds.minY == bottom + 600)
    #expect(try store.atlasMap().entries.map(\.y).max() == bottom + 600)
    let shifted = try pad.load()
    #expect(view.scratch == shifted)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try store.atlasMap().entries == before)
    #expect(try store.canvasSketches() == marks)
    #expect(try pad.load() == strokes)
    #expect(view.scratch == strokes)
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    #expect(try pad.load() == shifted)
    #expect(try store.atlasMap().entries.map(\.y).max() == bottom + 600)
    view.clearScratch()
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == shifted)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == strokes)
    #expect(try store.atlasMap().entries == before)
    #expect(session.error.isEmpty)
    view.finishBoardTour()
  }
}

extension BlackboardLectureTests {
  private func captureClassroom(_ window: NSWindow, _ name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["ATLAS_CLASSROOM_SHOTS"] else { return }
    let directory = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let host = try #require(window.contentView)
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    #expect(bitmap.pixelsWide == Int(host.bounds.width * window.backingScaleFactor))
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: directory.appendingPathComponent(name + ".png"))
  }

  @Test func mountedWelcomeStartsPenAndSavesPreparationGuides() async throws {
    let f = try Fixture()
    try f.create()
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    try store.setBlackboardSettings(.init(true))
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: session, store: store)
      .frame(width: 840, height: 600).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let view = try #require(session.mountedCanvas(store))
    try captureClassroom(window, "welcome-narrow")
    view.classroomAction(.guide)
    try await harness.settle(window, 650)
    let guideRequested = view.showClassroomGuide
    #expect(guideRequested)
    if let sheet = window.attachedSheet {
      try captureClassroom(sheet, "guide")
      view.pendingClassroomAction = .write
      view.showClassroomGuide = false
      try await harness.settle(window, 650)
    } else {
      // A headless NSHostingView can deliver the binding without attaching an AppKit sheet.
      let guide = BlackboardGuideSheet { view.pendingClassroomAction = $0 }
      let host = harness.nativeWindow(guide)
      defer { host.orderOut(nil); host.contentView = nil; host.close() }
      try await harness.settle(host)
      try captureClassroom(host, "guide")
      guide.perform(.write)
      view.showClassroomGuide = false
      view.finishClassroomGuide()
    }
    let writing = view.dismissedBlackboardWelcome && view.activePenPreset == 1
    #expect(writing)
    view.classroomAction(.numberLine)
    let line = try store.canvasSketches()
    #expect(line.count == 11)
    view.classroomAction(.table)
    #expect(try store.canvasSketches().count == 20)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == line)
    #expect(try LectureScratchpad(store: store).load().isEmpty)
  }
}

extension BlackboardLectureTests {
  @Test func studentCameraFitsWholeViewportWithoutClampingZoom() {
    let teacher = CGSize(width: 1440, height: 900)
    let source = MapCamera(x: -739.5, y: 296, zoom: 1.75)
    for size in [CGSize(width: 1280, height: 720), CGSize(width: 800, height: 600),
                 CGSize(width: 400, height: 1000), CGSize(width: 3200, height: 1200),
                 CGSize(width: 60, height: 40)] {
      let camera = StudentStageCamera.mirror(pose: source, teacherSize: teacher, studentSize: size)
      let scale = camera.zoom / source.zoom
      let left = camera.x - source.x * scale, top = camera.y - source.y * scale
      #expect(abs(left * 2 + teacher.width * scale - size.width) < 1e-8)
      #expect(abs(top * 2 + teacher.height * scale - size.height) < 1e-8)
      #expect(left >= -1e-8 && top >= -1e-8)
      #expect(min(abs(left), abs(top)) < 1e-8)
    }
    for invalid in [CGSize.zero, CGSize(width: CGFloat.infinity, height: 100)] {
      for (from, to) in [(invalid, teacher), (teacher, invalid)] {
        let fallback = StudentStageCamera.mirror(pose: source, teacherSize: from, studentSize: to)
        #expect(fallback.x.isFinite && fallback.y.isFinite && fallback.zoom == source.zoom)
      }
    }
  }

  @Test func studentStageFreezesCameraInkLaserAndTimeAndReleasesOnClose() throws {
    let f = try Fixture()
    try f.create()
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    let host = session.studentStage
    let controller = CanvasSketchController(), flight = CanvasGestureCamera()
    let timer = BlackboardCountdown(), images = BoardImageCache()
    defer { host.close(); timer.close(); controller.stopLaser() }
    host.open(near: nil)
    let window = try #require(host.window)
    #expect(host.isOpen && !host.isFrozen && window.sharingType == .readOnly)
    #expect(window.title == AtlasL10n.Classroom.stageTitle)
    #expect(window.collectionBehavior.contains(.fullScreenPrimary) && window.styleMask.contains(.resizable))
    #expect(!window.isReleasedWhenClosed && !window.canBecomeKey)
    var board = StudentStageSnapshot(canvasID: store.canvasID, teacherSize: CGSize(width: 800, height: 600),
      camera: StudentStageCamera(MapCamera()))
    func sync() {
      host.sync(board, gestureCamera: flight, sketchController: controller,
        countdown: timer, boardImages: images, store: store)
    }
    sync()
    let stroke = horizontal(165)
    controller.activeStroke = stroke
    controller.injectLaserSample(worldPoint: CGPoint(x: 55, y: 60))
    controller.injectLaserSample(worldPoint: CGPoint(x: 95, y: 80))
    flight.target = MapCamera(x: 33, y: -52, zoom: 1.1)
    timer.start(minutes: 3)
    host.setFrozen(true)
    board.sketches = [stroke]
    flight.target = nil
    controller.activeStroke = nil
    controller.stopLaser()
    timer.addMinute()
    sync()
    #expect(host.isFrozen && host.snapshot?.sketches.isEmpty == true)
    #expect(host.frame?.live == nil)
    #expect(host.frame?.pose.y == -52 && host.frame?.pose.zoom == 1.1)
    #expect(host.frame?.frozenInk?.stroke == stroke)
    #expect(host.frame?.frozenInk?.laser.count == 2)
    #expect(host.frame?.frozenTime?.remaining == 180)
    host.setFrozen(false)
    sync()
    #expect(host.snapshot == board)
    #expect(host.frame?.live?.countdown.remaining == 240)
    host.setFrozen(true)
    window.performClose(nil)
    #expect(!host.isOpen && !host.isFrozen && host.window == nil && host.frame == nil)
    #expect(window.contentView == nil)
    host.open(near: nil)
    sync()
    session.store = nil
    #expect(!host.isOpen && host.window == nil && host.frame == nil)
  }

  @Test func mountedStudentViewIsPrivateAndSurvivesCanvasSwitch() async throws {
    let f = try Fixture()
    try f.create()
    let layout = try sheet(f)
    try drawSampleQuestion(f)
    try f.call(["blackboard","layout-problems","--json","-","--apply"], input: layout)
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    session.area = .overview
    let store = try #require(session.store)
    let next = try store.createCanvasView(title: "Next")
    let stop = try #require(store.boardTourRoute()?.stops.first)
    #expect(stop.speakerNote.contains("PRIVATE"))
    let journal = StudentJournal(defaults: f.defaults, workspace: store.workspaceID, canvas: store.canvasID)
    try journal.record("PRIVATE observation", at: stop)
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(Workspace().frame(width: 1200, height: 696)
      .environmentObject(session).defaultAppStorage(f.defaults))
    let stage = session.studentStage
    defer { stage.close(); window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let teacher = try #require(session.mountedCanvas(store))
    teacher.startBoardTour(byRegion: false)
    teacher.classroomAction(.timer(3))
    let open = try #require(teacher.commandPaletteItems().first { $0.id == "cmd.blackboard.studentStage" })
    open.run()
    try await harness.settle(window, 550)
    let audience = try #require(stage.window)
    let content = try #require(audience.contentView)
    #expect(harness.native(MapSurface.self, in: content) == nil)
    #expect(harness.native(NSButton.self, in: content) == nil)
    #expect(!audience.isKeyWindow && audience.isVisible)
    try #require(content.bounds.width > 0 && content.bounds.height > 0)
    let board = try #require(stage.snapshot)
    #expect(board.teacherSize.width > 800 && board.teacherSize.height > 500)
    #expect(board.blackboard.enabled && board.lecturing && board.covered && !board.veil)
    #expect(board.curtainSummary == nil)
    #expect(board.questions.isEmpty)
    #expect(board.items.contains { if case .image = $0.content { return true }; return false })
    #expect(board.pinned(at: MapCamera(x: 0, y: -700, zoom: 1)) == nil)
    let projected = String(reflecting: board)
    #expect(!projected.contains("PRIVATE") && !projected.contains("hidden value"))
    #expect(!projected.contains("speakerNote") && !projected.contains("StudentJournal"))
    #expect(stage.frame?.live?.countdown === teacher.countdown)
    #expect(stage.frame?.live?.countdown.total == 180)
    #expect(stage.frame?.live?.controller === teacher.sketchController)
    #expect(stage.frame?.live?.flight === teacher.gestureCamera)
    let mark = horizontal(240)
    teacher.editScratch { $0.append(mark) }
    try await harness.settle(window)
    #expect(stage.snapshot?.scratch == [mark])
    // An image entry alone is insufficient. Its async loader must be mounted
    // before the first bitmap arrives, even when there is no placeholder UI.
    let bounds = try #require(board.targetBounds)
    let teacherPose = try #require(stage.frame?.pose)
    let mirrored = StudentStageCamera.mirror(pose: teacherPose, teacherSize: board.teacherSize,
      studentSize: content.bounds.size)
    let rect = bounds.applying(CGAffineTransform(translationX: mirrored.x, y: mirrored.y)
      .scaledBy(x: mirrored.zoom, y: mirrored.zoom))
    let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: bitmap)
    let scale = audience.backingScaleFactor
    let textArea = rect.intersection(content.bounds)
    try #require(!textArea.isEmpty)
    let hasText = (Int(textArea.minY * scale)..<Int(textArea.maxY * scale)).contains { y in
      (Int(textArea.minX * scale)..<Int(textArea.maxX * scale)).contains { x in
        (bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.redComponent ?? 1) < 0.4
      }
    }
    #expect(hasText)
    try captureClassroom(audience, "student")
    try captureClassroom(window, "teacher-with-stage")
    teacher.boardTour?.reveal()
    try await harness.settle(window)
    #expect(stage.snapshot?.covered == false && stage.snapshot?.curtainSummary == "hidden value")
    var veiled = board
    veiled.setCurtain(covered: true, summary: nil)
    #expect(veiled.veil && veiled.pinned(at: MapCamera(x: 0, y: -700, zoom: 1)) == nil)
    let freeze = try #require(teacher.commandPaletteItems().first { $0.id == "cmd.blackboard.freezeStage" })
    freeze.run()
    let held = stage.snapshot
    try session.switchCanvas(next.id)
    try await harness.settle(window)
    #expect(stage.window === audience && stage.snapshot == held && stage.isFrozen)
    let secondStore = try #require(session.store)
    let second = try #require(session.mountedCanvas(secondStore))
    second.classroomAction(.toggleFreeze)
    try await harness.settle(window)
    #expect(stage.window === audience && stage.snapshot?.canvasID == next.id)
    #expect(stage.snapshot?.scratch.isEmpty == true && stage.snapshot?.curtainSummary == nil)
    #expect(stage.frame?.live?.controller === second.sketchController)
    try session.switchCanvas(store.canvasID)
    try await harness.settle(window)
    #expect(stage.window === audience && stage.snapshot?.canvasID == store.canvasID)
    #expect(stage.snapshot?.blackboard.enabled == true)
  }
}

extension BlackboardLectureTests {
  @Test func mountedStudentInkPixelsIgnoreTeacherPreviewsAndFreezeMidStroke() async throws {
    let f = try Fixture()
    try f.create()
    let store = try AtlasStore(directory: f.project)
    let host = StudentStageHost(), controller = CanvasSketchController(), flight = CanvasGestureCamera()
    let size = CGSize(width: 400, height: 240)
    let camera = MapCamera(x: 0, y: 0, zoom: 1)
    let harness = BoardOfficeTests()
    host.open(near: nil)
    defer { host.close() }
    let window = try #require(host.window)
    window.setContentSize(size)
    window.appearance = NSAppearance(named: .aqua)
    let content = try #require(window.contentView)
    func line(_ y: CGFloat) -> CanvasSketchElement {
      CanvasSketchElement(kind: .line, points: [.init(x: 50, y: y), .init(x: 350, y: y)],
        strokeWidth: 10, roughness: 0)
    }
    let permanent = line(30)
    controller.selection.hiddenID = permanent.id
    controller.selectionPreview = [line(90)]
    let board = StudentStageSnapshot(canvasID: store.canvasID, teacherSize: size,
      camera: StudentStageCamera(camera), sketches: [permanent], scratch: [line(150)], lecturing: true)
    host.sync(board, gestureCamera: flight, sketchController: controller,
      countdown: BlackboardCountdown(), boardImages: BoardImageCache(), store: store)
    func inkRows() async throws -> [Bool] {
      try await harness.settle(window, 120)
      try #require(content.bounds.size == size)
      let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
      content.cacheDisplay(in: content.bounds, to: bitmap)
      return try [30, 90, 150, 210].map { y in
        let pixel = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y * bitmap.pixelsHigh / 240))
        return try #require(pixel.usingColorSpace(.deviceRGB)).redComponent < 0.5
      }
    }
    let initial = try await inkRows()
    #expect(initial == [true, false, true, false])
    controller.activeStroke = line(210)
    let writing = try await inkRows()
    #expect(writing == [true, false, true, true])
    flight.target = MapCamera(x: 0, y: -60, zoom: 1)
    let panned = try await inkRows()
    #expect(panned == [false, true, true, false])
    host.setFrozen(true)
    flight.target = nil
    controller.activeStroke = nil
    let frozen = try await inkRows()
    #expect(frozen == panned)
  }

  @Test func studentStageReviewRegressions() throws {
    // 1. Editing curtain summary invalidates prior reveal; title-only edit keeps reveal.
    var stop = BoardTourStop(id: "s1", title: "Q1", targetKind: .card(id: "c1"), curtain: true)
    var tour = BoardTourPlayback(route: .init(stops: [stop]))
    #expect(tour.covered)
    tour.reveal()
    #expect(!tour.covered)
    stop.title = "Q1 renamed"
    tour.replaceRoute(.init(stops: [stop]))
    #expect(!tour.covered)
    stop.curtainSummary = "$x=2$"
    tour.replaceRoute(.init(stops: [stop]))
    #expect(tour.covered)

    // 2. Closing workspace window via saveRecoveryPointsOnClose closes student stage.
    let f = try Fixture()
    f.defaults.set(f.root.appendingPathComponent("recovery").path, forKey: RecoveryPolicy.rootKey)
    try f.create()
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    session.studentStage.open(near: nil)
    #expect(session.studentStage.isOpen && session.studentStage.window != nil)
    session.saveRecoveryPointsOnClose()
    #expect(!session.studentStage.isOpen && session.studentStage.window == nil)

    // 3. Pinned question follows teacher camera & pinTop regardless of student aspect ratio.
    var snapshot = StudentStageSnapshot(canvasID: "c", teacherSize: CGSize(width: 1200, height: 720),
      camera: StudentStageCamera(MapCamera(x: 0, y: -2920, zoom: 1)))
    snapshot.blackboard = BlackboardSettings(true)
    snapshot.pinQuestion = true
    snapshot.pinTop = 44
    snapshot.questions = [
      .init(title: "Q1", hash: "h1", bounds: CGRect(x: 0, y: 100, width: 500, height: 100)),
      .init(title: "Q2", hash: "h2", bounds: CGRect(x: 0, y: 2800, width: 500, height: 100))
    ]
    #expect(snapshot.pinned(at: snapshot.camera.pose)?.title == "Q2")
  }
}

extension BlackboardLectureTests {
  private func logFile(_ logger: ClassroomTelemetry) throws -> URL {
    logger.flush()
    let folder = try #require(logger.directory)
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    try #require(files.count == 1)
    let file = try #require(files.first)
    #expect(file.lastPathComponent.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl/#) != nil)
    return file
  }

  @Test func classroomTelemetryWritesPrivacySafeJSONLAndSummarizes() throws {
    let f = try Fixture()
    #expect(ClassroomTelemetry.shared.directory == nil)
    #expect(ClassroomTelemetry().directory == nil)
    let logger = ClassroomTelemetry(directory: f.root.appendingPathComponent("logs"))
    let stats = ClassroomTelemetry.Context(logger: logger, blackboard: true, lecturing: true)
    stats.record(.enter, .topbar)
    stats.record(.tool, .bar, .pen(2))
    logger.flush()
    stats.record(.tool, .shortcut, .pen(2))
    stats.record(.imported, .menu, .count(4))
    stats.record(.ai, .teleprompter, .ai(.circle))
    let journal = StudentJournal(defaults: f.defaults, workspace: "PRIVATE", canvas: "PRIVATE", telemetry: stats)
    try journal.record("PRIVATE observation", at: .init(title: "PRIVATE", speakerNote: "PRIVATE",
      targetKind: .card(id: "PRIVATE")))
    let url = try logFile(logger)
    let bytes = try Data(contentsOf: url)
    #expect(bytes.last == 10)
    #expect(!String(decoding: bytes, as: UTF8.self).contains("PRIVATE"))
    let lines = bytes.split(separator: 10)
    try #require(lines.count == 6)
    var sessions = Set<String>()
    for line in lines {
      let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
      #expect(Set(object.keys) == ["ts", "sid", "event", "source", "detail", "blackboard", "lecturing"])
      let row = try JSONDecoder().decode(ClassroomTelemetry.Event.self, from: line)
      #expect(row.ts.wholeMatch(of: #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/#) != nil)
      #expect(row.sid.count == 8)
      sessions.insert(row.sid)
      #expect(row.blackboard && row.lecturing)
    }
    #expect(sessions.count == 1)
    let summary = try ClassroomTelemetry.summarize(file: url)
    #expect(summary == ["class.enter": 1, "tool.select:pen.2": 2, "problem.import:count:4": 1,
                        "ai.action:circle": 1, "prompter.journal_add": 1])
  }

  // SwiftUI exposes no AX children in a headless test process. Hit-test the
  // mounted window instead: unobstructed paper must route directly to the pen.
  private func checkClassroomSurface(_ window: NSWindow, empty: Bool) throws {
    let host = try #require(window.contentView)
    let input = try #require(BoardOfficeTests().native(CanvasSketchInputCapture.SketchInputView.self, in: host))
    let area = input.bounds
    func writable(_ x: CGFloat, _ y: CGFloat) -> Bool {
      host.hitTest(input.convert(CGPoint(x: x, y: y), to: host.superview)) === input
    }
    #expect(abs(input.convert(area, to: host).minY - host.bounds.minY) < 1)
    #expect(writable(64, area.midY))
    // Sample both groups, not the gap between two adjacent buttons.
    let tools = stride(from: area.midX - 260, through: area.midX - 50, by: 12)
    let teaching = stride(from: area.midX + 90, through: area.midX + 260, by: 12)
    #expect(tools.filter { !writable($0, 26) }.count >= 5)
    #expect(teaching.filter { !writable($0, 26) }.count >= 5)
    #expect(writable(area.maxX - 30, area.midY))
    #expect(writable(48, area.maxY - 30)) // actual size, no reset pill
    #expect(writable(area.midX + 120, area.maxY - 30)) // no secondary HUD buttons
    #expect(writable(area.midX - 120, area.maxY - 30))
    #expect(writable(area.maxX - 26, area.maxY - 24)) // no duplicate bottom-right navigation pill
    #expect(writable(area.midX, area.maxY - 30) == empty) // tour bar only when touring problems
    if empty {
      #expect(!writable(area.midX - 160, area.midY + 115)) // welcome actions
    }
  }

  @Test func oneClickClassEntersCleanSingleBarAndHidesEmptyRail() async throws {
    let f = try Fixture()
    try f.create()
    let logger = ClassroomTelemetry(directory: f.root.appendingPathComponent("logs"))
    let session = Session(defaults: f.defaults, telemetry: logger) { _ in nil }
    try session.open(f.project)
    session.area = .history
    let store = try #require(session.store)
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(Workspace().frame(width: 1200, height: 696)
      .environmentObject(session).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    session.toggleOneClickClass()
    try await harness.settle(window, 550)
    let view = try #require(session.mountedCanvas(store))
    #expect(session.area == .overview && session.blackboardActive)
    #expect(view.blackboard.enabled && view.activePenPreset == 1)
    #expect(!view.lecturing && view.problems.isEmpty && !session.studentStage.isOpen)
    #expect(!view.commandPaletteItems().contains { $0.id == "cmd.blackboard.oneClickClass" })
    try captureClassroom(window, "welcome")
    try checkClassroomSurface(window, empty: true)
    session.toggleOneClickClass()
    try await harness.settle(window)
    #expect(!session.blackboardActive && !view.blackboard.enabled && !view.lecturing)
    #expect(try !store.blackboardSettings().enabled)
    #expect(!view.sketchBarOpen && view.presenter == nil && !session.studentStage.isOpen)
    let lines = try Data(contentsOf: logFile(logger)).split(separator: 10)
    let rows = try lines.map { try JSONDecoder().decode(ClassroomTelemetry.Event.self, from: $0) }
    #expect(rows.map(\.event) == ["class.enter", "class.exit"])
    #expect(rows.map(\.source) == ["topbar", "topbar"])
    #expect(rows.map(\.blackboard) == [true, false])
  }
}

extension BlackboardLectureTests {
  private func drawSampleQuestion(_ f: Fixture) throws {
    let problem = NSImage(size: NSSize(width: 540, height: 112))
    problem.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: problem.size).fill()
    ("1.   Find the roots of   x² − 5x + 6 = 0." as NSString).draw(at: CGPoint(x: 12, y: 54),
      withAttributes: [.font: NSFont.systemFont(ofSize: 24, weight: .medium), .foregroundColor: NSColor.black])
    problem.unlockFocus()
    let tiff = try #require(problem.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    try #require(rep.representation(using: .png, properties: [:])).write(to: f.root.appendingPathComponent("test.png"))
  }

  @Test func oneClickClassStartsTourAndPreservesInkOnExit() async throws {
    let f = try Fixture()
    try f.create()
    let logger = ClassroomTelemetry(directory: f.root.appendingPathComponent("logs"))
    let session = Session(defaults: f.defaults, telemetry: logger) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    try drawSampleQuestion(f)
    let image = f.root.appendingPathComponent("test.png")
    _ = try store.importBlackboardProblems(urls: [image, image], includeAxes: true)
    try store.setBlackboardSettings(.init(false))
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(Workspace().frame(width: 1200, height: 696)
      .environmentObject(session).defaultAppStorage(f.defaults))
    defer { session.studentStage.close(); window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    session.toggleOneClickClass()
    try await harness.settle(window, 650)
    let board = try #require(session.mountedCanvas(store))
    #expect(session.blackboardActive && session.boardTourActive)
    #expect(board.lecturing && board.activePenPreset == 1 && board.problems.count == 2)
    #expect(board.presenter == nil && !session.studentStage.isOpen)
    if ProcessInfo.processInfo.environment["ATLAS_CLASSROOM_SHOTS"] != nil {
      // Let the transient recognition result dismiss before recording the steady state.
      if session.problemRecognition.progress != nil { try await harness.settle(window, 8200) }
      try captureClassroom(window, "classroom")
    }
    try checkClassroomSurface(window, empty: false)
    try harness.key(window, "\u{1b}", code: 53)
    try await harness.settle(window, 100)
    #expect(board.lecturing && session.blackboardActive && session.boardTourActive && board.activePenPreset == 1)
    #expect(board.taughtStops().isEmpty)
    let first = try #require(board.problems.first)
    let second = try #require(board.problems.last)
    board.jumpToQuestion(second.id)
    #expect(board.boardTour?.current?.id == second.id && window.firstResponder === board.coordinates.surface)
    board.jumpToQuestion(first.id)
    try await harness.settle(window, 400)
    #expect(board.boardTour?.current?.id == first.id)
    try harness.key(window, "=", code: 24, mods: .command)
    try await harness.settle(window, 400)
    #expect(board.camera.zoom == 1.25)
    let host = try #require(window.contentView)
    try harness.click(window, x: 48, y: host.bounds.height - 30)
    try await harness.settle(window, 500)
    #expect(board.camera.zoom == 1 && window.firstResponder === board.coordinates.surface)
    try checkClassroomSurface(window, empty: false)
    let input = try #require(harness.native(CanvasSketchInputCapture.SketchInputView.self, in: host))
    func mouse(_ type: NSEvent.EventType, _ x: Double, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 300), modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1))
    }
    input.mouseDown(with: try mouse(.leftMouseDown, 160))
    for x in stride(from: 170.0, to: 320, by: 5) { input.mouseDragged(with: try mouse(.leftMouseDragged, x)) }
    input.mouseUp(with: try mouse(.leftMouseUp, 320))
    let pad = LectureScratchpad(store: store)
    let ink = try pad.load()
    try #require(ink.count == 1)
    let current = try #require(board.boardTour?.current)
    #expect(board.taughtStops() == [current.id])
    try harness.key(window, "e", code: 14)
    try await harness.settle(window, 150)
    input.mouseDown(with: try mouse(.leftMouseDown, 200))
    input.mouseDragged(with: try mouse(.leftMouseDragged, 220, .option))
    input.mouseUp(with: try mouse(.leftMouseUp, 220))
    #expect(try pad.load() == ink)
    input.mouseDown(with: try mouse(.leftMouseDown, 200))
    input.mouseUp(with: try mouse(.leftMouseUp, 220))
    #expect(try pad.load().isEmpty)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == ink)
    board.classroomAction(.openStage)
    board.classroomAction(.toggleFreeze)
    board.classroomAction(.timer(3))
    board.classroomAction(.prompter, source: .bar)
    #expect(board.presenter != nil && session.studentStage.isFrozen)
    session.toggleOneClickClass()
    try await harness.settle(window, 500)
    #expect(!session.blackboardActive && !session.boardTourActive && !board.lecturing)
    #expect(board.presenter == nil && !session.studentStage.isOpen && !board.countdown.active)
    #expect(try pad.load() == ink)
    let summary = try ClassroomTelemetry.summarize(file: logFile(logger))
    for key in ["class.enter", "tool.select:eraser", "stroke.finish:pen.1", "eraser.finish:restored_with_option",
                "eraser.finish:erased", "history.undo", "stage.open", "stage.freeze:on", "stage.close", "prompter.open",
                "prompter.close", "countdown.start:3m", "countdown.close", "class.exit"] {
      #expect(summary[key] == 1, "Missing or duplicate \(key) in \(summary)")
    }
  }
}

extension BlackboardLectureTests {
  @Test func mountedStandardLectureMovesAndUndoesGroupInSizedWindow() async throws {
    let f = try Fixture()
    try f.create()
    let logger = ClassroomTelemetry(directory: f.root.appendingPathComponent("logs"))
    let session = Session(defaults: f.defaults, telemetry: logger) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    try store.saveBoardTourRoute(.init(stops: [
      .init(title: "Lesson", targetKind: .viewport(x: 0, y: 0, width: 640, height: 360))
    ]))
    let harness = BoardOfficeTests()
    // An unconstrained NSHostingView can collapse to 1×1 without a display.
    let window = harness.nativeWindow(Workspace().frame(width: 1200, height: 696)
      .environmentObject(session).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let view = try #require(session.mountedCanvas(store))
    view.startBoardTour(byRegion: false)
    view.choosePen(1)
    try await harness.settle(window, 600)
    #expect(view.lecturing && !view.blackboard.enabled)
    let host = try #require(window.contentView)
    let input = try #require(harness.native(CanvasSketchInputCapture.SketchInputView.self, in: host))
    try #require(input.bounds.width > 675 && input.bounds.height > 530)
    func drag(_ a: CGPoint, _ b: CGPoint) throws {
      func event(_ type: NSEvent.EventType, _ p: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: input.convert(p, to: nil), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
      }
      input.mouseDown(with: try event(.leftMouseDown, a))
      input.mouseDragged(with: try event(.leftMouseDragged, b))
      input.mouseUp(with: try event(.leftMouseUp, b))
    }
    try drag(.init(x: 160, y: 390), .init(x: 310, y: 390))
    try drag(.init(x: 335, y: 390), .init(x: 385, y: 390))
    try harness.key(window, "4", code: 21)
    #expect(view.activePenPreset == 4)
    try harness.key(window, "o", code: 31)
    try await harness.settle(window, 120)
    try drag(.init(x: 470, y: 100), .init(x: 570, y: 200))
    try await harness.settle(window, 120)
    try drag(.init(x: 570, y: 200), .init(x: 620, y: 250))
    try await harness.settle(window, 120)
    let pad = LectureScratchpad(store: store)
    let before = try pad.load()
    try #require(before.count == 3 && before.last?.kind == .ellipse)
    try drag(.init(x: 675, y: 530), .init(x: 105, y: 75))
    try await harness.settle(window, 120)
    #expect(view.sketchController.selection.ids == Set(before.map(\.id)))
    try drag(.init(x: 300, y: 280), .init(x: 320, y: 300))
    try await harness.settle(window, 120)
    let moved = try pad.load()
    #expect(moved.count == before.count)
    #expect(zip(moved, before).allSatisfy { $0.geometryBounds.minX > $1.geometryBounds.minX })
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == before)
    #expect(try store.canvasSketches().isEmpty)
    view.finishBoardTour()
    let stats = try ClassroomTelemetry.summarize(file: logFile(logger))
    #expect(stats["history.undo"] == 1 && stats["stroke.finish:ellipse"] == 1)
  }
}

extension BlackboardLectureTests {
  @Test func classroomSlotsShortcutsAndThicknessStayIndependent() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .frame(width: 1200, height: 696).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    let surface = try #require(board.coordinates.surface)
    board.focusLayout()
    func send(_ text: String, _ code: UInt16, mods: NSEvent.ModifierFlags = []) throws {
      let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
        timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
        charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
      surface.keyDown(with: event)
    }
    let standard: [CanvasSketchTool] = [.select, .rectangle, .diamond, .ellipse]
    for i in 1...4 {
      try send(String(i), UInt16(17 + i))
      #expect(board.sketchTool == standard[i-1])
    }
    board.startOneClickClass()
    try await harness.settle(window, 150)
    try send("c", 8)
    #expect(board.activePenPreset == 2)
    try send("c", 8)
    #expect(board.activePenPreset == 1)
    for i in 1...4 {
      try send(String(i), UInt16(17 + i))
      #expect(board.activePenPreset == i)
      board.setPenWidth([0.8, 1.4, 2.4, 0.8][i - 1])
      #expect(CanvasSketchStyle.savedPen(i, defaults: f.defaults) == board.sketchStyle)
    }
    let before = board.penPresets
    board.selectPen(2, source: .bar)
    board.selectPen(3, source: .bar)
    board.penBinding.wrappedValue.strokeHex = "#008481"
    board.penBinding.wrappedValue.strokeOpacity = 0.42
    board.setPenWidth(1.4)
    for i in [0, 1, 3, 4] { #expect(board.penPresets[i] == before[i]) }
    try send("c", 8)
    #expect(board.activePenPreset == 2)
    try send("c", 8)
    #expect(board.activePenPreset == 3 && board.sketchStyle.strokeOpacity == 0.42)
    #expect(board.sketchStyle.width == 1.4 && board.sketchStyle.colorHex == "#008481")
    for (index, code) in [18,19,20,21,23].enumerated() {
      try send(String(index + 1), UInt16(code), mods: .option)
      #expect(board.activePenPreset == index + 1)
    }
    #expect(board.sketchStyle.highlighter && window.firstResponder === surface)
    try send("l", 37)
    #expect(board.sketchTool == .line)
    try send("v", 9)
    #expect(board.sketchTool == .select)
    board.endOneClickClass(showSummary: true)
    #expect(!board.blackboard.enabled && board.endSummary == nil)
  }

  @Test func shiftPenSnapsAndReturnsToPressureInk() throws {
    let controller = CanvasSketchController()
    var marks = [CanvasSketchElement]()
    let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .pen,
      style: .pen(4), sketches: [], cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 },
      eraseSweep: { _,_ in [] }, append: { marks.append($0) }, replace: { _,_ in }, commitErased: { _ in },
      passScroll: { _ in }, passMagnify: { _ in })
    let endpoints: [(CGPoint, CGPoint)] = [
      (.init(x: 100, y: 8), .init(x: 100, y: 0)), (.init(x: 96, y: 104), .init(x: 100, y: 100)),
      (.init(x: -5, y: 80), .init(x: 0, y: 80)), (.init(x: -90, y: 94), .init(x: -92, y: 92)),
      (.init(x: -90, y: -2), .init(x: -90, y: 0)), (.init(x: 100, y: 12), .init(x: 100, y: 12))]
    for (raw, target) in endpoints {
      editor.down(.zero, 1, pressure: 0.2)
      editor.drag(CGPoint(x: 30, y: 70), false)
      editor.drag(raw, true)
      #expect(controller.activeStroke?.points.map(\.cgPoint) == [.zero, target])
      editor.drag(raw, false) // Shift released just before the mouse-up sample.
      editor.up()
      let mark = try #require(marks.last)
      #expect(mark.kind == .line && mark.roughness == 0 && mark.points.map(\.cgPoint) == [.zero, target])
      #expect(mark.lectureInk == "#247A4B" && mark.strokeWidth == 1.4 && mark.inkOpacity == 1)
    }
    editor.down(.zero, 1)
    editor.drag(.init(x: 50, y: 12), false)
    editor.drag(.init(x: 80, y: 1), false)
    editor.up()
    #expect(marks.count == endpoints.count + 1)
    #expect(marks.last?.kind == .freehand && marks.last?.points.count == 3 && marks.last?.pressureInkVersion == 1)
  }

  @Test func classroomWritingRectAvoidsOnlyDockedPrompter() {
    let window = CGRect(x: 200, y: 100, width: 1200, height: 800)
    let full = CGRect(origin: .zero, size: window.size)
    let panel = CGRect(x: 960, y: 260, width: 420, height: 560)
    func area(_ frame: CGRect?, visible: Bool = true, compact: Bool = false) -> CGRect {
      ClassroomLayout.usableWritingRect(windowFrame: window, canvasSize: full.size,
        teleprompterFrame: frame, teleprompterVisible: visible, teleprompterCompact: compact)
    }
    let left = area(panel)
    #expect(left.width == 760 && left.midX == 380)
    let problem = CGRect(x: -310, y: 2900, width: 710, height: 100)
    let origin = ClassroomLayout.problemOrigin(for: problem, in: left)
    #expect(origin.y == 76 && left.contains(CGRect(origin: origin, size: problem.size)))
    #expect(window.minX + origin.x + problem.width < panel.minX)
    #expect(area(panel, compact: true) == full && area(panel, visible: false) == full)
    #expect(area(nil) == full && area(panel.offsetBy(dx: -720, dy: 0)) == full)
    #expect(area(panel.offsetBy(dx: 600, dy: 0)) == full && area(panel.offsetBy(dx: 0, dy: 900)) == full)
    #expect(area(CGRect(x: 600, y: 100, width: 800, height: 700)).width == 480)
  }

  @Test func summaryFreezesTheLastVisitAndIgnoresOlderInk() throws {
    let entry = MapEntry(id: "q", kind: "content", target: "q", x: 0, y: 0,
      readingWidth: 360, readingHeight: 120, expanded: true, board: BoardPlacement(presentation: .blackboardImage))
    let stop = BoardTourStop(id: "one", title: "Question", targetKind: .card(id: "q"))
    let ownership = BlackboardProblemOwnership(entries: [entry], cards: [:], stops: [stop])
    let now = Date()
    var lesson = ClassroomLessonSession(startedAt: now)
    lesson.advance(to: try #require(ownership.units.first), at: now)
    var stroke = CanvasSketchElement(kind: .freehand, points: [.init(.zero), .init(x: 40, y: 20)])
    stroke.sessionID = "previous"
    func summary(_ elapsed: Double) -> EndOfClassSummary {
      EndOfClassSummary(lesson: lesson, ownership: ownership, marks: [stroke], stop: stop,
        now: now.addingTimeInterval(elapsed))
    }
    #expect(!summary(14).hasWork && summary(14).untaught == 1)
    let result = summary(15)
    #expect(result.duration == 15 && result.taught == 1 && result.hasWork)
    #expect(lesson.taughtProblemIDs.isEmpty)
    stroke.sessionID = lesson.id
    #expect(summary(1).hasWork)
  }

  @Test func teachingHistoryAndClassDeliveryKeepInkIntact() async throws {
    let f = try Fixture()
    try f.create()
    let session = Session(defaults: f.defaults) { _ in nil }
    try session.open(f.project)
    let store = try #require(session.store)
    try drawSampleQuestion(f)
    let image = f.root.appendingPathComponent("test.png")
    _ = try store.importBlackboardProblems(urls: [image, image])
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: session, store: store)
      .frame(width: 1200, height: 696).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(session.mountedCanvas(store))
    board.startOneClickClass()
    try await harness.settle(window, 500)
    let surface = try #require(board.coordinates.surface)
    let first = try #require(board.boardTour?.current)
    let second = try #require(board.problems.last)
    let panel = PresenterTeleprompterPanel(defaults: f.defaults)
    defer { panel.close() }
    board.presenter = panel
    board.focusLayout()
    let tab = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\t",
      charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
    surface.keyDown(with: tab)
    #expect(panel.controls.compact && window.firstResponder === surface)
    surface.keyDown(with: tab)
    #expect(!panel.controls.compact && window.firstResponder === surface)
    let field = NSTextView()
    window.contentView?.addSubview(field)
    try #require(window.makeFirstResponder(field))
    #expect(!board.handleBoardTourShortcut(tab) && !panel.controls.compact)
    field.removeFromSuperview()
    board.focusLayout()
    let pose = MapCamera(x: -83, y: -47, zoom: 1.25, overview: false)
    board.camera = pose
    board.appendClassroomMarks([.init(kind: .freehand, points: [.init(x: 70, y: 260), .init(x: 180, y: 290)])])
    let ink = try board.scratchpad.load()
    try #require(ink.count == 1)
    let history = board.scratchUndo.count
    board.sketchController.activeStroke = ink[0]
    board.frameBoardTourStop()
    board.jumpToQuestion(second.id)
    #expect(board.boardTour?.current?.id == first.id && board.pendingGlideTarget == nil)
    board.sketchController.activeStroke = nil
    board.jumpToQuestion(second.id)
    #expect(board.teachingBackStack.count == 1 && board.boardTour?.current?.id == second.id)
    try harness.key(window, "[", code: 33, mods: .command)
    #expect(board.boardTour?.current?.id == first.id && board.teachingBackStack.isEmpty)
    #expect(board.camera.x == pose.x && board.camera.y == pose.y && board.camera.zoom == pose.zoom)
    #expect(board.scratchUndo.count == history && board.scratchRedo.isEmpty)
    #expect(try board.scratchpad.load() == ink)
    for i in 0..<14 { board.jumpToQuestion(i.isMultiple(of: 2) ? second.id : first.id) }
    #expect(board.teachingBackStack.count == 12)
    board.endOneClickClass(source: .bar, showSummary: true)
    let summary = try #require(board.endSummary)
    #expect(summary.hasWork && summary.taught == 1 && summary.untaught == 1)
    #expect(summary.notes.mode == .classroomNotes && !summary.notes.includeReferences)
    #expect(summary.notes.includeDiagrams && summary.notes.includeInk)
    let database = f.project.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    let pages = try summary.estimate(in: store)
    let result = try summary.export(in: store)
    let url = URL(fileURLWithPath: result.output)
    let pdf = try #require(PDFDocument(url: url))
    #expect(pages > 0 && result.pageCount == pages && pdf.pageCount == pages)
    #expect(result.problems.map(\.stopID) == [first.id])
    let content = try Data(contentsOf: url)
    let secondExport = try summary.export(in: store)
    #expect(result.output != secondExport.output)
    #expect(try Data(contentsOf: url) == content)
    let journal = StudentJournal(defaults: f.defaults, workspace: store.workspaceID, canvas: store.canvasID)
    try summary.record("  Check signs next time  ", in: journal)
    #expect(journal.entries(first).map(\.text) == ["Check signs next time"])
    #expect(try Data(contentsOf: database) == before)
    #expect(try board.scratchpad.load() == ink)
    board.endOneClickClass(showSummary: false)
    #expect(!board.blackboard.enabled && board.endSummary == nil && board.teachingBackStack.isEmpty)
    #expect(try board.scratchpad.load() == ink)
  }
}
