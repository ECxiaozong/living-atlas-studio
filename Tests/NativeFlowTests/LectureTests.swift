import AppKit
import AtlasIPC
import SwiftUI
import Testing
import WebKit

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct LectureTests {
  @Test func legacyJSONAndSessionReveals() throws {
    let data = Data(#"{"stops":[{"regionID":"r"}]}"#.utf8)
    let old = try JSONDecoder().decode(BoardTourRoute.self, from: data)
    #expect(old.stops.first?.targetKind == .region(key: "r"))
    let encoded = try AgentValue.encoded(old)
    #expect(encoded.fields?["spotlight"] == nil)
    let shape = try #require(try encoded.fields?["stops"]?.decoded([[String: AgentValue]].self).first)
    #expect(Set(shape.keys) == ["id", "title", "speakerNote", "targetKind"])
    var route = old
    route.spotlight = true
    route.stops[0].curtain = true
    route.stops.append(.init(title: "Next", targetKind: .card(id: "p")))
    #expect(try AgentValue.encoded(route).decoded(BoardTourRoute.self) == route)
    var playback = BoardTourPlayback(route: route)
    #expect(playback.covered && playback.spotlight)
    playback.reveal()
    playback.spotlight = false
    playback.step(.next)
    playback.step(.previous)
    #expect(!playback.covered && !playback.spotlight)
    let restart = BoardTourPlayback(route: playback.route)
    #expect(restart.covered && restart.spotlight)
  }

  @Test func panelSharingAndShortcuts() {
    let panel = PresenterTeleprompterPanel()
    defer { panel.close() }
    #expect(panel.isFloatingPanel)
    #expect(panel.sharingType == .none)
    panel.sharingType = .readOnly
    #expect(panel.sharingType == .none)
    let keys = CanvasSketchTool.allCases.flatMap(\.shortcuts)
    #expect(Set(keys).count == keys.count)
  }

  @Test func shortcutPairsAndFastEraserSweep() {
    let pairs: [(String, CanvasSketchTool)] = [
      ("v1", .select), ("r2", .rectangle), ("d3", .diamond), ("o4", .ellipse),
      ("a5", .arrow), ("l6", .line), ("px7", .pen), ("t8", .text), ("e0", .eraser), ("k", .laser)
    ]
    for (keys, tool) in pairs {
      for key in keys { #expect(CanvasSketchTool.excalidraw(for: String(key)) == tool) }
    }
    let marks = [20.0, 20, 75, 130].map { x in
      CanvasSketchElement(kind: .freehand, points: [.init(x: x, y: -20), .init(x: x, y: 20)])
    }
    let controller = CanvasSketchController()
    let sweep: (CGPoint, CGPoint) -> Set<String> = {
      CanvasSketchController.eraseHits(in: marks, from: $0, to: $1, zoom: 2, skipping: controller.erasingIDs)
    }
    let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .eraser,
      style: .init(), sketches: marks, cameraOrigin: .zero, cameraZoom: 2, worldPoint: { $0 },
      eraseSweep: sweep, append: { _ in Issue.record("unexpected ink") }, replace: { _, _ in },
      commitErased: { _ in Issue.record("cancelled sweep committed") }, passScroll: { _ in }, passMagnify: { _ in })
    editor.down(.zero, 1)
    editor.drag(CGPoint(x: 100, y: 0), false)
    #expect(controller.selection.erasingIDs == Set(marks.prefix(3).map(\.id)))
    controller.cancelActive()
    editor.up()
    #expect(controller.selection.erasingIDs.isEmpty)
  }

  @Test func eraserTracksTheVisibleEdgeAndOptionRestoresBeforeRelease() {
    func line(_ id: String, _ y: Double) -> CanvasSketchElement {
      var mark = CanvasSketchElement(id: id, kind: .freehand,
        points: [.init(x: 0,y: y), .init(x: 60,y: y), .init(x: 100,y: y)], strokeWidth: 1, thinning: 0)
      mark.pressureInkVersion = 1
      return mark
    }
    let marks = [line("a", 0), line("b", 10)]
    let controller = CanvasSketchController()
    var commits: [Set<String>] = []
    let editor = CanvasSketchEditor(controller: controller, selection: controller.selection, tool: .eraser,
      style: .init(), sketches: marks, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 },
      eraseSweep: { CanvasSketchController.eraseHits(in: marks, from: $0, to: $1, zoom: 1) },
      append: { _ in }, replace: { _, _ in }, commitErased: { commits.append($0) },
      passScroll: { _ in }, passMagnify: { _ in })
    editor.down(CGPoint(x: 40, y: -7), 1)
    #expect(controller.erasingIDs == ["a"])
    editor.drag(CGPoint(x: 40, y: 30), false)
    #expect(controller.erasingIDs == ["a","b"])
    editor.drag(CGPoint(x: 40, y: 10), false, restore: true)
    editor.drag(CGPoint(x: 40, y: 10), false)
    #expect(controller.erasingIDs == ["a"])
    editor.up()
    #expect(commits == [["a"]])
    #expect(controller.eraserTrail.isEmpty)
    let near = CGPoint(x: 40, y: -6)
    #expect(CanvasSketchController.eraseHits(in: marks, from: near, to: near, zoom: 2).isEmpty)
    let fast = CanvasSketchController.eraseHits(in: marks, from: CGPoint(x: 41, y: -2000),
      to: CGPoint(x: 41, y: 2000), zoom: 4)
    #expect(fast == ["a", "b"])
    let hollow = CanvasSketchElement(kind: .rectangle,
      points: [.init(x: 0,y: 0), .init(x: 100,y: 100)], roughness: 0)
    let center = CGPoint(x: 50,y: 50)
    #expect(CanvasSketchController.eraseHits(in: [hollow], from: center, to: center, zoom: 1).isEmpty)
  }

  @Test func selectionResizesAsOneEditAndProtectsConcurrentChanges() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let ring = CanvasSketchElement(kind: .ellipse, points: [.init(x: 10,y: 10), .init(x: 110,y: 110)], roughness: 0)
    let line = CanvasSketchElement(kind: .freehand, points: [.init(x: 35,y: 50,p: 0.5), .init(x: 80,y: 50,p: 0.3)])
    let outside = CanvasSketchElement(kind: .rectangle, points: [.init(x: 118,y: 10), .init(x: 135,y: 40)])
    let originals = [ring,line,outside]
    try f.store.saveCanvasSketches(originals, title: "test")
    let c = CanvasSketchController()
    let editor = CanvasSketchEditor(controller: c, selection: c.selection, tool: .select, style: .init(),
      sketches: originals, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _,_ in [] },
      append: { _ in Issue.record("unexpected append") }, replace: { _,_ in Issue.record("expected group") },
      replaceGroup: { before, after in
        do { try f.store.replaceCanvasSketches(before, with: after) } catch { Issue.record(error) }
      }, commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    // A box starting inside the hollow ring can isolate its contents.
    editor.down(CGPoint(x: 30, y: 35), 1)
    editor.drag(CGPoint(x: 94, y: 65), false)
    editor.up()
    #expect(c.selection.ids == [line.id])
    // The north resize grip sits directly on the ellipse at (60,10).
    // Shift on a grip starts proportionate resize. Click the exposed arc to toggle.
    editor.down(CGPoint(x: 30,y: 20), 1, modifiers: .shift)
    editor.up()
    #expect(c.selection.ids == [ring.id, line.id])
    editor.down(CGPoint(x: 60,y: 10), 1, modifiers: .shift)
    #expect(c.gesture?.handle == 4)
    editor.up()
    #expect(c.selection.ids == [ring.id, line.id])
    editor.down(CGPoint(x: 30,y: 20), 1, modifiers: .shift)
    editor.up()
    #expect(c.selection.ids == [line.id])
    editor.down(CGPoint(x: 125,y: 120), 1)
    editor.drag(.zero, false)
    editor.up()
    #expect(c.selection.ids == [ring.id,line.id])
    editor.down(CGPoint(x: 110,y: 110), 1)
    editor.drag(CGPoint(x: 160,y: 160), true, restore: true)
    editor.up()
    let resized = try f.store.canvasSketches()
    #expect(resized[0].geometryBounds == CGRect(x: -40,y: -40,width: 200,height: 200))
    #expect(resized[1].points[0] == .init(x: 10, y: 40, p: 0.5))
    #expect(resized[2] == outside)
    try f.store.replaceCanvasSketches(originals, with: originals.map { $0.translated(by: .init(width: 1,height: 1)) })
    #expect(try f.store.canvasSketches() == resized)
    #expect(try f.store.replayMapEdit(redo: false))
    #expect(try f.store.canvasSketches() == originals)
    #expect(try f.store.replayMapEdit(redo: true))
    #expect(try f.store.canvasSketches() == resized)
    let edge = CGPoint(x: 60,y: 4)
    #expect(CanvasSketchController.eraseHits(in: [ring], from: edge, to: edge, zoom: 1) == [ring.id])
    #expect(CanvasSketchController.eraseHits(in: [ring], from: edge, to: edge, zoom: 1, size: 2.5).isEmpty)
  }

  @Test func mountedLectureToolsKeepInkOffTheBoard() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let harness = BoardOfficeTests()
    let target = BoardTourStop.TargetKind.viewport(x: 0, y: 0, width: 640, height: 360)
    try f.store.saveBoardTourRoute(.init(stops: [
      .init(title: "函数的单调性", speakerNote: #"""
        【破题提问】怎样用导数判断函数的增减？

        - [ ] 先请学生说出定义域。
        - [ ] 算出导数，再判断它的符号。

        【标准得数】$f(x) = x^2 - 2x$，所以 $f'(x) = 2x - 2$。

        【易错坑点】别把导数为零直接当成极值条件。
        """#, targetKind: target, curtain: true),
      .init(title: "比较函数值", speakerNote: "Read across the rows.", targetKind: target)
    ], spotlight: true))
    f.session.area = .overview
    // Without a screen AppKit can otherwise collapse this host to 1 × 0.
    let window = harness.nativeWindow(LectureCanvas(session: f.session, store: f.store)
      .frame(width: 1200, height: 696))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let host = try #require(window.contentView)
    let surface = try #require(harness.native(MapSurface.self, in: host))
    f.session.boardTourRequest = UUID()
    try await harness.settle(window, 600)
    func send(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
      let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
      #expect(surface.tourShortcut?(event) == true)
    }
    try send("u", 32)
    try send("p", 35)
    try await harness.settle(window, 150)
    let input = try #require(harness.native(CanvasSketchInputCapture.SketchInputView.self, in: host))
    #expect(input.tool == .pen && input.allowsStylusEraser)
    func mouse(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 300), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1))
    }
    input.mouseDown(with: try mouse(.leftMouseDown, 160))
    input.mouseDragged(with: try mouse(.leftMouseDragged, 240))
    input.mouseUp(with: try mouse(.leftMouseUp, 310))
    try await harness.settle(window, 100)
    #expect(try LectureScratchpad(store: f.store).load().first?.kind == .freehand)
    #expect(try f.store.canvasSketches().isEmpty)
    try send("t", 17, [.command, .option])
    try await harness.settle(window, 550)
    let panel = try #require(NSApp.windows.compactMap { $0 as? PresenterTeleprompterPanel }.first { $0.isVisible })
    #expect(panel.sharingType == .none)
    let pad = LectureScratchpad(store: f.store)
    let firstStroke = try pad.load()
    input.mouseDown(with: try mouse(.leftMouseDown, 335))
    input.mouseUp(with: try mouse(.leftMouseUp, 385))
    try await harness.settle(window, 120)
    let original = try pad.load()
    #expect(original.count == 2)
    try harness.key(window, "e", code: 14)
    try await harness.settle(window, 120)
    #expect(input.tool == .eraser)
    input.mouseDown(with: try mouse(.leftMouseDown, 100))
    input.mouseUp(with: try mouse(.leftMouseUp, 400))
    #expect(try pad.load().isEmpty)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == original)
    try harness.key(window, "z", code: 6, mods: [.command,.shift])
    #expect(try pad.load().isEmpty)
    CanvasHistoryRoute.perform(redo: false, in: window)
    #expect(try pad.load() == original)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == firstStroke)
    try harness.key(window, "y", code: 16, mods: .command)
    #expect(try pad.load() == original)
    #expect(try f.store.canvasSketches().isEmpty)
    try harness.key(window, "e", code: 14)
    try await harness.settle(window, 120)
    #expect(input.tool == .pen)
    try harness.key(window, "2", code: 19, mods: .option)
    try await harness.settle(window, 120)
    #expect(input.tool == .pen)
    try harness.key(window, "]", code: 30)
    try await harness.settle(window, 120)
    input.mouseDown(with: try mouse(.leftMouseDown, 350))
    input.mouseUp(with: try mouse(.leftMouseUp, 440))
    let red = try #require(try pad.load().last)
    #expect(red.lectureInk == "#C93B32" && red.strokeWidth == 1.4)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == original)
    try harness.key(window, "2", code: 19)
    try await harness.settle(window, 120)
    #expect(input.tool == .pen)
    try harness.key(window, "r", code: 15)
    try await harness.settle(window, 120)
    #expect(input.tool == .rectangle)
    let field = NSTextView()
    host.addSubview(field)
    #expect(window.makeFirstResponder(field))
    try harness.key(window, "e", code: 14)
    #expect(field.string == "e")
    #expect(input.tool == .rectangle)
    input.mouseDown(with: try mouse(.leftMouseDown, 350))
    input.mouseUp(with: try mouse(.leftMouseUp, 350))
    #expect(window.firstResponder === surface)
    field.removeFromSuperview()
    #expect(window.makeFirstResponder(surface))
    func drag(_ start: CGPoint, _ end: CGPoint) throws {
      func packet(_ type: NSEvent.EventType, _ p: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: input.convert(p, to: nil), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
      }
      input.mouseDown(with: try packet(.leftMouseDown, start))
      input.mouseDragged(with: try packet(.leftMouseDragged, end))
      input.mouseUp(with: try packet(.leftMouseUp, end))
    }
    try harness.key(window, "o", code: 31)
    try await harness.settle(window, 100)
    try drag(CGPoint(x: 470,y: 100), CGPoint(x: 570,y: 200))
    try await harness.settle(window, 100)
    let drawn = try pad.load()
    #expect(drawn.last?.kind == .ellipse)
    #expect(input.tool == .select)
    try harness.capture(window, "circle-handles", environment: "ATLAS_PIN_SHOTS")
    try drag(CGPoint(x: 570,y: 200), CGPoint(x: 620,y: 250))
    try await harness.settle(window, 100)
    let enlarged = try pad.load()
    #expect(enlarged.count == drawn.count)
    #expect(abs(enlarged.last!.geometryBounds.width / drawn.last!.geometryBounds.width - 1.5) < 0.001)
    try harness.key(window, "p", code: 35)
    try await harness.settle(window, 90)
    try harness.key(window, "１", code: 18)
    try await harness.settle(window, 90)
    #expect(input.tool == .pen)
    try harness.key(window, "ｖ", code: 9)
    try await harness.settle(window, 90)
    #expect(input.tool == .select)
    try drag(CGPoint(x: 650,y: 280), CGPoint(x: 445,y: 80))
    try harness.key(window, "\u{7f}", code: 51)
    #expect(try pad.load() == original)
    try harness.key(window, "ｚ", code: 6, mods: .command)
    #expect(try pad.load() == enlarged)
    try harness.key(window, "z", code: 6, mods: .control)
    #expect(try pad.load() == drawn)
    try harness.key(window, "z", code: 6, mods: [.shift, .command])
    #expect(try pad.load() == enlarged)
    #expect(try f.store.canvasSketches().isEmpty)
    try await harness.settle(window, 120)
    try drag(CGPoint(x: 675,y: 530), CGPoint(x: 105,y: 75))
    try await harness.settle(window, 120)
    try harness.capture(window, "group-handles", environment: "ATLAS_PIN_SHOTS")
    try drag(CGPoint(x: 300,y: 280), CGPoint(x: 320,y: 300))
    try await harness.settle(window, 120)
    let moved = try pad.load()
    #expect(moved.count == enlarged.count)
    #expect(zip(moved, enlarged).allSatisfy { $0.geometryBounds.minX > $1.geometryBounds.minX })
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try pad.load() == enlarged)
    try harness.capture(window, "tour", environment: "ATLAS_LECTURE_SHOTS")
    try harness.capture(panel, "panel", environment: "ATLAS_LECTURE_SHOTS")
    try send("\u{1b}", 53)
    try await harness.settle(window, 450)
    #expect(!panel.isVisible && !f.session.boardTourActive)
  }

  @Test func longSheetEditingViewportAndRecovery() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let pad = LectureScratchpad(store: f.store)
    func stroke(_ i: Int) -> CanvasSketchElement {
      let x = Double(i * 71 % 950), y = Double(i * 15)
      var points = [CanvasSketchPoint]()
      for n in 0..<28 {
        let offset = sin(Double(n) / 4)
        points.append(.init(x: x + Double(n) * 1.6, y: y + offset * 8, p: 0.4 + offset * 0.25))
      }
      var mark = CanvasSketchElement(id: "mark-\(i)", kind: .freehand, points: points, strokeWidth: 1, thinning: 0.6)
      mark.pressureInkVersion = 1
      return mark
    }
    let original = (0..<3425).map(stroke)
    try f.store.saveViewState(original, key: pad.key)
    let before = CACurrentMediaTime()
    var full = try pad.load()
    full.append(stroke(3425))
    try f.store.saveViewState(full, key: pad.key)
    let legacy = (CACurrentMediaTime() - before) * 1000
    var snapshot = try pad.snapshot()
    let index = InkStripIndex()
    let rect = CGRect(x: -10, y: 22000, width: 1200, height: 820)
    let originalVisible = index.visible(full, in: rect)
    #expect(originalVisible == full.filter { $0.bounds.intersects(rect) })
    let queryStart = CACurrentMediaTime()
    var visited = 0
    for i in 0..<128 {
      visited += index.visible(full, in: rect.offsetBy(dx: 0, dy: Double(i * 130))).count
    }
    let query = (CACurrentMediaTime() - queryStart) * 1000 / 128
    #expect(visited > 6000 && visited < 8500)
    let controller = CanvasSketchController()
    let near = controller.eraseCandidates(in: full, temporary: true, from: CGPoint(x: 0,y: 22000),
      to: CGPoint(x: 1100,y: 22000), zoom: 1)
    #expect(near.count < 16)
    let hits = CanvasSketchController.eraseHits(in: near, from: CGPoint(x: 0,y: 22000), to: CGPoint(x: 1100,y: 22000), zoom: 1)
    #expect(!hits.isEmpty)
    #expect(hits == CanvasSketchController.eraseHits(in: full, from: CGPoint(x: 0,y: 22000), to: CGPoint(x: 1100,y: 22000), zoom: 1))
    var times: [Double] = []
    for i in 3426..<3450 {
      let mark = stroke(i)
      let start = CACurrentMediaTime()
      let result = try pad.updating(snapshot) { value, _ in value.append(mark) }
      snapshot = result.snapshot
      _ = index.visible(snapshot.strokes, in: rect)
      times.append((CACurrentMediaTime() - start) * 1000)
      #expect(!result.rebased)
    }
    print("LONG-INK 3425x28 points: legacy read/write ms \(legacy), append+index p50 \(times.sorted()[12]) p95 \(times.sorted()[22]), viewport avg \(query), candidates \(near.count)")
    #expect(times.sorted()[12] < legacy)
    #expect(try pad.load() == snapshot.strokes)
    let result = try pad.updating(snapshot) { value, _ in value.removeAll { hits.contains($0.id) } }
    let change = try #require(result.change)
    let undo = try pad.updating(result.snapshot) { value, _ in change.replay(&value, redo: false) }
    #expect(undo.snapshot.strokes == snapshot.strokes)
    try pad.edit { $0.append(stroke(9000)) }
    let stale = try pad.updating(undo.snapshot) { value, rebase in if !rebase { value.removeAll() } }
    #expect(stale.rebased && stale.snapshot.strokes.last?.id == "mark-9000")
    try pad.checkpoint()
    #expect(try f.store.readViewState([CanvasSketchElement].self, key: pad.key) == stale.snapshot.strokes)
    #expect(try pad.load() == stale.snapshot.strokes)
    try f.store.setBlackboardSettings(.init(true))
    try f.store.saveBoardTourRoute(.init(stops: [
      .init(title: "Long sheet", targetKind: .viewport(x: 0, y: 21000, width: 1100, height: 650))
    ]))
    f.session.area = .overview
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(LectureCanvas(session: f.session, store: f.store))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let host = try #require(window.contentView)
    let surface = try #require(harness.native(MapSurface.self, in: host))
    f.session.boardTourRequest = UUID()
    try await harness.settle(window, 900)
    let pan = try #require(surface.pan)
    let startPose = try #require(surface.cameraPresentation?())
    var frames: [Double] = []
    for tick in 0..<96 {
      let start = CACurrentMediaTime()
      pan(0, -23)
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      CATransaction.flush()
      frames.append((CACurrentMediaTime() - start) * 1000)
      try await Task.sleep(for: .milliseconds(tick % 16 == 15 ? 150 : 8))
    }
    #expect(abs((surface.cameraPresentation?().y ?? startPose.y) - startPose.y) > 1000)
    print("LONG-PAN 96 ticks p50 \(frames.sorted()[47]) p95 \(frames.sorted()[91]) max \(frames.sorted()[95])")
    #expect(f.session.boardTourActive)
  }

  @Test func scratchIsScopedAndCommitIsOneBoardEdit() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let pad = LectureScratchpad(store: store)
    let other = LectureScratchpad(store: store.canvas(try store.createCanvasView(title: "Other").id))
    let points = [CanvasSketchPoint(x: 10, y: 15, p: 0.3), CanvasSketchPoint(x: 80, y: 50, p: 0.8)]
    let base = CanvasSketchElement(kind: .rectangle, points: points)
    let ink = CanvasSketchElement(kind: .freehand, points: points)
    let arrow = CanvasSketchElement(kind: .arrow, points: points)
    try store.appendCanvasSketch(base)
    let batch = try store.latestCanvasEditID()
    try pad.edit { $0.append(ink) }
    #expect(try pad.load() == [ink])
    #expect(try other.load().isEmpty)
    #expect(try store.canvasSketches() == [base])
    try pad.clear()
    #expect(try pad.load().isEmpty)
    #expect(try store.latestCanvasEditID() == batch)
    try pad.edit { $0 = [ink, arrow] }
    try pad.commit()
    #expect(try pad.load().isEmpty)
    #expect(try store.canvasSketches() == [base, ink, arrow])
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.canvasSketches() == [base])
    #expect(try store.replayMapEdit(redo: true))
    #expect(try store.canvasSketches() == [base, ink, arrow])
  }

  @Test(.enabled(if: try BlackboardLectureTests.canBindSocket(), "Requires permission to bind a local Unix socket"))
  func commandLineTourOnAnotherCanvas() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let created = try f.call(["board", "create", "--template", "lecture-course", "--title", "Class", "--new-canvas", "--apply"])
    let board = try #require(created.fields?["board_id"]?.text)
    let canvas = try #require(created.fields?["canvas_id"]?.text)
    let destination = f.store.canvas(canvas)
    let args = ["board", "tour", "set", "--board", board, "--json", "-"]
    let payload = """
      {"spotlight":true,"stops":[{"key":"hook","title":"Begin","speaker_note":"Guess first."},
        {"key":"key_model","curtain":true},{"card":"comparison","aspect16x9":true},
        {"region":"mechanisms"},{"viewport":{"x":-20,"y":2,"width":1600,"height":900}}]}
      """
    let preview = try f.call(args, input: payload)
    #expect(preview.fields?["status"] == .string("preview"))
    #expect(try destination.boardTourRoute() == nil)
    let apply = args + ["--apply", "--focus", "--request-id", "lesson-1"]
    let saved = try f.call(apply, input: payload)
    #expect(try f.call(apply, input: payload) == saved)
    #expect(try f.store.activeCanvasID() == canvas)
    #expect(try f.store.boardTourRoute() == nil)
    let route = try #require(try destination.boardTourRoute())
    #expect(route.spotlight && route.stops.count == 5)
    let entries = try destination.atlasMap().entries
    let hook = try #require(entries.first { $0.board?.sourceKey == "id/hook" }?.regionID)
    let diagram = try #require(entries.first { $0.board?.sourceKey == "id/key_model" })
    let table = try #require(entries.first { $0.board?.sourceKey == "id/comparison" })
    #expect(route.stops[0].targetKind == .region(key: hook))
    #expect(route.stops[1].targetKind == .card(id: diagram.id) && route.stops[1].curtain)
    let frame = try #require(route.stops[2].targetKind.bounds(regions: [:], cardFrame: { _ in nil }))
    #expect(abs(frame.width / frame.height - 16.0 / 9) < 0.00001)
    #expect(frame.contains(CanvasFootprint.displayed(table)))
    let get = try f.call(["board", "tour", "--canvas", canvas])
    #expect(try get.fields?["route"]?.decoded(BoardTourRoute.self) == route)
    let markdown = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, ["board", "tour", "get", "--format", "markdown"])
    #expect(String(decoding: markdown, as: UTF8.self).contains("Guess first."))
    _ = try f.call(args + ["--apply"], input: #"{"stops":[{"key":"missing"}]}"#, error: "TOUR_TARGET_UNRESOLVED")
    _ = try f.call(args + ["--apply"], input: #"{"stops":[{"card":"comparison","region":"hook"}]}"#, error: "INVALID_REQUEST")
    _ = try f.call(["board", "tour", "reset"])
    #expect(try destination.boardTourRoute() == route)
    try f.authorize(apply: false)
    _ = try f.call(["board", "tour", "reset", "--apply"], error: "CAPABILITY_DENIED")
    try f.authorize()
    _ = try f.call(["board", "tour", "reset", "--board", board, "--apply"])
    #expect(try destination.boardTourRoute() == nil)
    try f.authorize(objects: [])
    _ = try f.call(["board", "tour"], error: "CAPABILITY_DENIED")
  }

  @Test(.enabled(if: try BlackboardLectureTests.canBindSocket(), "Requires permission to bind a local Unix socket"))
  func manualMarkersAndTitlesFromFile() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let region = try f.store.createMapRegion(title: "Break <!-- atlas:key=break -->",
      frame: CGRect(x: 0, y: 0, width: 640, height: 480))
    let entry = try f.store.quickCaptureCard(title: "Icebreaker", body: "Predict <!-- atlas:key=vote -->", at: .zero)
    let file = f.root.appendingPathComponent("route.json")
    let route = """
      {"stops":[{"key":"break"},{"card":"Icebreaker"},{"key":"vote"},{"card":"\(entry.id)"},{"region":"\(region)"}]}
      """
    try Data(route.utf8).write(to: file)
    let saved = try f.call(["board", "tour", "set", "--json", file.path, "--apply"])
    let result = try #require(try saved.fields?["route"]?.decoded(BoardTourRoute.self))
    #expect(result.stops.map(\.targetKind) == [.region(key: region), .card(id: entry.id),
      .card(id: entry.id), .card(id: entry.id), .region(key: region)])
    try f.store.addBoardNote(at: .zero, body: "Other <!-- atlas:key=break -->")
    _ = try f.call(["board", "tour", "set", "--json", file.path, "--apply"], error: "TOUR_TARGET_UNRESOLVED")
    #expect(try f.store.boardTourRoute() == result)
  }

  @Test(.enabled(if: try BlackboardLectureTests.canBindSocket(), "Requires permission to bind a local Unix socket"))
  func mcpTourToolsOverSocket() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    _ = try f.call(["board", "create", "--template", "lecture-course", "--title", "Class", "--apply", "--focus"])
    let input = """
      {"jsonrpc":"2.0","id":1,"method":"tools/list"}
      {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"set_board_tour","arguments":{"apply":true,"spotlight":true,"stops":[{"key":"key_model","aspect16x9":true,"speakerNote":"Explain"}]}}}
      {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_board_tour","arguments":{}}}
      {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"reset_board_tour","arguments":{"apply":true}}}
      """
    let output = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, ["mcp"], input: input + "\n")
    let results = try output.split(separator: 10).map { try JSONDecoder().decode(AgentValue.self, from: $0).fields?["result"] }
    try #require(results.count == 4)
    let tools = try #require(try results[0]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    for name in ["get_board_tour", "set_board_tour", "reset_board_tour"] {
      let tool = try #require(tools.first { $0["name"]?.text == name })
      #expect(tool["inputSchema"]?.fields?["properties"]?.fields?["canvas_id"] != nil)
    }
    func reply(_ index: Int) throws -> AgentValue? {
      let content = try #require(try results[index]?.fields?["content"]?.decoded([[String: String]].self))
      let text = try #require(content.first?["text"])
      return try JSONDecoder().decode(AgentReply.self, from: Data(text.utf8)).result
    }
    #expect(try reply(1)?.fields?["status"] == .string("applied"))
    let route = try #require(try reply(2)?.fields?["route"]?.decoded(BoardTourRoute.self))
    #expect(route.spotlight && route.stops.first?.speakerNote == "Explain")
    #expect(try reply(3)?.fields?["custom"] == .bool(false))
    #expect(try f.store.boardTourRoute() == nil)
  }

  @Test(.enabled("Requires a working WebKit content process") { try await BlackboardLectureTests.canRunWebKit() })
  func studioRecordsPacingThroughWidgetBridge() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let plugin = try LocalPluginRegistry.installLectureStudio(in: f.root.appendingPathComponent("plugins"))
    let entry = try f.store.addBoardNote(at: .zero, body: "```atlas-widget\nplugin: \(plugin.id)\n```")
    let descriptor = try #require(try f.store.boardWidgetDescriptor(entry: entry))
    let card = PluginWidgetCard(entry: entry, title: plugin.name, descriptor: descriptor, plugin: plugin)
    let url = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    let bridge = PluginWidgetBridge(card: card, store: f.store, url: url, presentation: .inline) { _ in }
    let web = bridge.makeWebView()
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 380, height: 620),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = web
    window.orderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    for _ in 0..<100 {
      if (try? await web.evaluateJavaScript("document.querySelector('#record')?.disabled === false") as? Bool) == true { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let success = try await web.evaluateJavaScript("""
      (() => {
        const field = name => document.getElementById(name);
        field('toggle').click();
        if (!field('minutes').disabled) return false;
        field('toggle').click();
        document.querySelector('fieldset input').click();
        field('note').value = 'Retry the example';
        field('record').click();
        return !field('minutes').disabled && field('record').disabled;
      })()
      """)
    #expect(success as? Bool == true)
    for _ in 0..<100 {
      if try await web.evaluateJavaScript("document.getElementById('note').value === ''") as? Bool == true { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let mark = try #require(try f.store.boardReviewMarks().first)
    #expect(mark.targetID == entry.id && mark.note.contains("1/4") && mark.note.contains("Retry the example"))
    #expect(mark.anchor?["segment"] != nil && mark.anchor?["remaining"] != nil)
  }

  @Test(.enabled("Requires a working WebKit content process") { try await BlackboardLectureTests.canRunWebKit() })
  func offlineHandoutPlaysAndEscapesNotes() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let region = try f.store.createMapRegion(title: "Intro", frame: CGRect(x: 0, y: 0, width: 640, height: 480))
    let exporter = try BoardShareExporter(f.store)
    let automatic = try await exporter.htmlDocument(selected: [])
    #expect(automatic.contains("id=\"lecture-tour\"") && automatic.contains("1 · Intro"))
    let note = "</option><script>alert(1)</script>"
    try f.store.saveBoardTourRoute(.init(stops: [
      .init(title: "Opening", speakerNote: note, targetKind: .region(key: region)),
      .init(title: "Final", speakerNote: "Done", targetKind: .viewport(x: 100, y: 50, width: 320, height: 180)),
    ]))
    let file = f.root.appendingPathComponent("student.html")
    try await exporter.html(to: file, selected: [])
    let html = try String(contentsOf: file, encoding: .utf8)
    #expect(!html.contains(note))
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 640))
    web.loadFileURL(file, allowingReadAccessTo: file)
    for _ in 0..<100 {
      if (try? await web.evaluateJavaScript("!!document.querySelector('#lecture-next')?.onclick") as? Bool) == true { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    let result = try await web.evaluateJavaScript("""
      (() => {
        const click = id => document.getElementById('lecture-' + id).click();
        const note = document.getElementById('lecture-note');
        click('next'); click('notes');
        if (note.hidden || !note.textContent.includes('alert(1)')) return false;
        click('next');
        if (note.textContent !== 'Done') return false;
        click('prev'); click('notes');
        return note.hidden && document.getElementById('lecture-stops').selectedIndex === 1;
      })()
      """)
    #expect(result as? Bool == true)
  }
}

private struct LectureCanvas: View {
  let session: Session
  let store: AtlasStore
  @ViewState private var presenting = false
  var body: some View { MapOverview(s: session, store: store, presentationMode: $presenting) }
}
