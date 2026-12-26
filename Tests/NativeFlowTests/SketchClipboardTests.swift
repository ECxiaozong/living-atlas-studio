import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct SketchClipboardTests {
  @Test func preservesPressureAndStylesAndOffsetsAtZoom() throws {
    var stroke = CanvasSketchElement(kind: .freehand, points: [.init(x: 10,y: 12,p: 0.15),.init(x: 120,y: 45,p: 0.91)], thinning: 0.7)
    stroke.strokeHex = "#A0032A"
    stroke.strokeOpacity = 0.61
    let text = CanvasSketchElement(kind: .text, points: [.init(x: 50,y: 60)], text: "P(1, −4)", fontSize: 18)
    let payload = SketchClipboard(marks: [stroke, text])
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try payload.write(to: board)
    let image = try #require(board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:)))
    #expect(image.colorAt(x: 0, y: 0)?.alphaComponent == 0)
    let decoded = try #require(SketchClipboard.read(from: board))
    #expect(decoded.marks == payload.marks)
    let viewport = CGRect(x: -200, y: -300, width: 700, height: 800)
    let placed = decoded.placed(in: viewport, zoom: 2)
    #expect(placed == payload.marks.map { $0.translated(by: CGSize(width: 12, height: 12)) })
    let anchor = CGPoint(x: decoded.bounds.midX,y: decoded.bounds.midY)
    #expect(decoded.placed(in: viewport, zoom: 2, pointer: anchor, step: 0) != decoded.placed(in: viewport, zoom: 2, pointer: anchor, step: 1))
    board.clearContents()
    board.setData(Data("[]".utf8), forType: SketchClipboard.type)
    #expect(SketchClipboard.read(from: board) == nil)
  }

  @Test func optionDragIsOneCopyAndHandleStillResizes() {
    let c = CanvasSketchController()
    let marks = [40.0, 120.0].map { y in
      CanvasSketchElement(kind: .line, points: [.init(x: 30,y: y), .init(x: 210,y: y)])
    }
    var copies = [[CanvasSketchElement]]()
    var edits = [[CanvasSketchElement]]()
    let e = CanvasSketchEditor(controller: c, selection: c.selection, tool: .select, style: .init(),
      sketches: marks, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _,_ in [] },
      append: { _ in }, replace: { _,_ in Issue.record("unexpected replacement") },
      replaceGroup: { _, updated in edits.append(updated) }, insertCopies: { copies.append($0) },
      commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    let center = CGPoint(x: 120, y: 80)
    c.selection.ids = Set(marks.map(\.id))
    e.down(center, 1, modifiers: .option)
    e.drag(CGPoint(x: 121,y: 81), false)
    e.up()
    #expect(copies.isEmpty)
    e.down(center, 1, modifiers: [.option,.shift])
    e.drag(CGPoint(x: 310,y: 90), true)
    #expect(c.selection.hiddenIDs.isEmpty && copies.isEmpty)
    e.up()
    #expect(copies == [marks.map { $0.translated(by: CGSize(width: 190,height: 0)) }])
    #expect(edits.isEmpty)
    e.down(center, 1)
    e.drag(CGPoint(x: 260,y: 80), false)
    #expect(c.selection.hiddenIDs.count == 2)
    e.drag(CGPoint(x: 290,y: 80), false, restore: true)
    #expect(c.selection.hiddenIDs.isEmpty)
    c.cancelActive()
    e.up()
    #expect(copies.count == 1 && edits.isEmpty)
    c.selection.ids = Set(marks.map(\.id))
    e.down(CGPoint(x: 210,y: 120), 1, modifiers: .option)
    e.drag(CGPoint(x: 230,y: 140), false, restore: true)
    e.up()
    #expect(copies.count == 1 && edits.count == 1)
    let corner = edits.first?.first?.points.first?.cgPoint ?? .zero
    #expect(hypot(corner.x - 10, corner.y - 20) < 1e-8)
  }

  @Test func mountedSelectionAndShortcuts() async throws {
    let fixture = try BoardOfficeTests.Fixture()
    defer { fixture.cleanUp() }
    let helper = BoardOfficeTests()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let store = fixture.store
    let pad = LectureScratchpad(store: store)
    try store.setBlackboardSettings(.init(true))
    try store.saveBoardTourRoute(.init(stops: [
      .init(title: "A", targetKind: .viewport(x:0,y:0,width:900,height:500)),
      .init(title: "B", targetKind: .viewport(x:0,y:2000,width:900,height:500))
    ]))
    fixture.session.area = .overview
    let window = helper.nativeWindow(MapOverview(s: fixture.session, store: store, clipboard: board))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await helper.settle(window)
    fixture.session.boardTourRequest = UUID()
    try await helper.settle(window, 650)
    let host = try #require(window.contentView)
    let surface = try #require(helper.native(MapSurface.self, in: host))
    #expect(window.makeFirstResponder(surface))
    func key(_ k: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async throws {
      try helper.key(window, k, code: code, mods: flags)
      try await helper.settle(window, 90)
    }
    try await key("p",35,[])
    let input = try #require(helper.native(CanvasSketchInputCapture.SketchInputView.self, in: host))
    func drag(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double, _ flags: NSEvent.ModifierFlags = []) async throws {
      func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: input.convert(CGPoint(x:x,y:y), to:nil),
          modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
      }
      input.mouseDown(with: try mouse(.leftMouseDown,x,y))
      input.mouseDragged(with: try mouse(.leftMouseDragged,x2,y2))
      input.mouseUp(with: try mouse(.leftMouseUp,x2,y2))
      try await helper.settle(window, 120)
    }
    try await drag(180,180,300,260)
    try await drag(180,260,300,180)
    try await drag(900,300,960,300)
    let original = try pad.load()
    try #require(original.count == 3)
    try await key("1",18,[])
    try await drag(150,150,340,300)
    try await key("ｃ",8)
    let snapshot = try #require(SketchClipboard.read(from: board))
    #expect(snapshot.marks == Array(original.prefix(2)))
    let change = board.changeCount
    try await key("d",2)
    let result = try pad.load()
    try #require(result.count == 5)
    #expect(result.prefix(3).elementsEqual(original))
    #expect(Set(result.map(\.id)).count == 5)
    try await key("d",2)
    #expect(try pad.load().count == 7)
    try await key("z",6)
    #expect(try pad.load() == result)
    try await key("z",6)
    #expect(try pad.load() == original)
    try await drag(150,150,340,300)
    try await drag(240,220,535,220,.option)
    let dragged = try pad.load()
    try #require(dragged.count == 5)
    #expect(dragged.prefix(3).elementsEqual(original))
    #expect(board.changeCount == change)
    try helper.capture(window, "drag", environment: "ATLAS_COPY_SHOTS")
    try await key("\u{7f}",51,[])
    #expect(try pad.load() == original)
    try await key("z",6)
    #expect(try pad.load() == dragged)
    try await key("\u{f703}",124,[])
    try await helper.settle(window, 500)
    try await key("v",9)
    let pasted = try pad.load()
    try #require(pasted.count == 7)
    #expect(pasted.suffix(2).allSatisfy { $0.geometryBounds.midY > 1500 })
    try await key("v",9)
    let twice = try pad.load()
    try #require(twice.count == 9)
    #expect(twice.last?.points != pasted.last?.points)
    try await key("z",6)
    #expect(try pad.load() == pasted)
    try await key("z",6,[.command,.shift])
    #expect(try pad.load() == twice)
    #expect(try store.canvasSketches().isEmpty)
    #expect(try store.atlasMap().entries.isEmpty)
  }
}
