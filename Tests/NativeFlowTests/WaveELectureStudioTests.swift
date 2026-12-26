import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveELectureStudioTests {
  private typealias Fixture = BoardOfficeTests.Fixture
  private let harness = BoardOfficeTests()

  // SwiftUI nodes expose AppKit selectors without always conforming to NSAccessibilityProtocol.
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

  @Test func summaryCountsOnlyThisLessonAndGroupsDiagramParts() throws {
    let lesson = ClassroomLessonSession()
    var stroke = CanvasSketchElement(kind: .freehand, points: [.init(.zero), .init(x: 100, y: 50)])
    stroke.sessionID = lesson.id
    var diagram = BlackboardGuides.axes(origin: .zero)
    for index in diagram.indices {
      diagram[index].diagramID = "axes"
      diagram[index].sessionID = lesson.id
    }
    var previous = stroke
    previous.sessionID = "earlier"
    let freehand = EndOfClassSummary(lesson: lesson, ownership: .init(entries: [], cards: [:]),
      marks: [stroke, previous] + diagram, stop: nil)
    #expect(freehand.preparedCount == 0 && freehand.strokeCount == 2 && freehand.hasWork)
    let entries = ["a", "b"].enumerated().map { index, id in
      MapEntry(id: id, kind: "content", target: id, x: 0, y: Double(index) * 2600,
        readingWidth: 360, readingHeight: 120, expanded: true, board: BoardPlacement(presentation: .blackboardImage))
    }
    let ownership = BlackboardProblemOwnership(entries: entries, cards: [:])
    stroke.problemGroupID = try #require(ownership.units.first).problemID
    let prepared = EndOfClassSummary(lesson: lesson, ownership: ownership, marks: [stroke], stop: nil)
    #expect(prepared.preparedCount == 2 && prepared.taught == 1 && prepared.untaught == 1)
  }

  @Test func welcomeFiltersFilesAndLaysOutProblems() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    for ext in ["pdf", "PNG", "jpeg", "jpg", "heic", "tiff", "webp", "txt"] {
      let file = f.root.appendingPathComponent("test." + ext)
      try Data().write(to: file)
      #expect(BlackboardClassroom.isProblemFile(file) == (ext != "txt"))
    }
    let folder = f.root.appendingPathComponent("folder.pdf", isDirectory: false)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    #expect(!BlackboardClassroom.isProblemFile(folder))
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 360, pixelsHigh: 120,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    memset(try #require(image.bitmapData), 200, image.bytesPerRow * 120)
    let file = f.root.appendingPathComponent("worksheet.png")
    try #require(image.representation(using: .png, properties: [:])).write(to: file)
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    board.startOneClickClass()
    try await harness.settle(window)
    #expect(!board.importClassroomProblems(urls: [folder], source: .welcome))
    try #require(board.importClassroomProblems(urls: [file, folder, file], source: .welcome))
    for _ in 0..<100 {
      if !board.classroomBusy { break }
      try await harness.settle(window, 50)
    }
    try #require(!board.classroomBusy)
    let stops = try #require(try f.store.boardTourRoute()).stops
    #expect(stops.count == 2 && board.problems == stops)
    #expect(board.navigationTour?.current?.id == stops.first?.id)
    let items = board.pinnedItems
    try #require(items.count == 2)
    #expect(abs(items[1].frame.minY - items[0].frame.maxY - 2400) < 1)
  }

  @Test func classroomControlsAndStudentStatus() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store)
      .defaultAppStorage(f.defaults).environment(\.accessibilityEnabled, true))
    defer { f.session.studentStage.close(); window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let board = try #require(f.session.mountedCanvas(f.store))
    #expect(element("blackboard.laser", in: window) == nil)
    board.startOneClickClass()
    try await harness.settle(window)
    let stage = "blackboard.studentStage"
    func press(_ id: String) async throws {
      let button = try #require(element(id, in: window))
      try #require(button.accessibilityPerformPress?() == true)
      try await harness.settle(window, 160)
    }
    func checkStatus(_ text: String) throws {
      let status = try #require(element(stage + ".status", in: window))
      let value: String? = status.accessibilityValue?()
      #expect(value == text || status.accessibilityLabel?() == text)
    }
    board.appendClassroomMarks([.init(kind: .line, points: [.init(.zero), .init(x: 100, y: 100)])])
    try await harness.settle(window, 160)
    try #require(board.sketches.count == 1)
    try await press("blackboard.undo")
    #expect(board.sketches.isEmpty)
    try await press("blackboard.laser")
    #expect(board.sketchTool == .laser)
    try await press(stage)
    try checkStatus(AtlasL10n.Classroom.live)
    try await press(stage + ".freeze")
    try checkStatus(AtlasL10n.Classroom.frozen)
    try await press(stage + ".freeze")
    try checkStatus(AtlasL10n.Classroom.live)
    try await press(stage)
    #expect(!f.session.studentStage.isOpen && element(stage + ".status", in: window) == nil)
  }

  @Test func studentPixelsTrackSuccessiveGestureTargetsUntilFreeze() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let host = StudentStageHost(), flight = CanvasGestureCamera()
    host.open(near: nil)
    defer { host.close() }
    let window = try #require(host.window)
    let size = CGSize(width: 400, height: 240)
    window.setContentSize(size)
    window.appearance = NSAppearance(named: .aqua)
    let content = try #require(window.contentView)
    let line = CanvasSketchElement(kind: .line, points: [.init(x: 40, y: 40), .init(x: 360, y: 40)],
      strokeWidth: 8, roughness: 0)
    let snapshot = StudentStageSnapshot(canvasID: f.store.canvasID, teacherSize: size,
      camera: StudentStageCamera(MapCamera(x: 0, y: 0, zoom: 1)), sketches: [line])
    host.sync(snapshot, gestureCamera: flight, sketchController: CanvasSketchController(),
      countdown: BlackboardCountdown(), boardImages: BoardImageCache(), store: f.store)
    func visibleRows() async throws -> [Int] {
      try await harness.settle(window, 140)
      let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
      content.cacheDisplay(in: content.bounds, to: bitmap)
      return try [40, 100, 140].filter { y in
        let pixel = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: y * bitmap.pixelsHigh / 240))
        return try #require(pixel.usingColorSpace(.deviceRGB)).redComponent < 0.5
      }
    }
    #expect(try await visibleRows() == [40])
    flight.target = MapCamera(x: 0, y: 60, zoom: 1)
    #expect(try await visibleRows() == [100])
    flight.target = MapCamera(x: 0, y: 60, zoom: 2)
    #expect(try await visibleRows() == [140])
    host.setFrozen(true)
    flight.target = MapCamera(x: 0, y: 0, zoom: 1)
    #expect(try await visibleRows() == [140])
    #expect(host.frame?.live == nil && host.snapshot?.camera.zoom == 2)
  }

  @Test func emptyNoteOffersBriefOnlyOnRequest() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    // This panel creates its own host. Request its accessibility tree only in the test process.
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let ai = LectureAI(session: f.session, store: f.store)
    let panel = PresenterTeleprompterPanel(assistant: ai, defaults: f.defaults)
    defer { panel.close() }
    let remote = LectureRemote(step: { _ in }, select: { _ in }, reveal: {}, spotlight: {}, tool: { _ in },
      clear: {}, save: {})
    let stops = [BoardTourStop(title: "A", targetKind: .card(id: "a")),
      BoardTourStop(title: "B", speakerNote: "Notes", targetKind: .card(id: "b"))]
    var playback = BoardTourPlayback(route: .init(stops: stops))
    panel.display(playback, remote: remote)
    panel.orderFront(nil)
    try await harness.settle(panel)
    func position() throws -> String? {
      let counter = try #require(element("presenter.position", in: panel))
      return counter.accessibilityValue?()
    }
    #expect(try position() == "1/2")
    let id = "presenter.empty.generateBrief"
    let button = try #require(element(id, in: panel))
    #expect(!ai.showsQuickActions && ai.action == nil)
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(panel, 120)
    #expect(ai.action == .brief && ai.showsQuickActions)
    playback.step(.next)
    panel.display(playback, remote: remote)
    try await harness.settle(panel)
    #expect(element(id, in: panel) == nil && !ai.showsQuickActions)
    panel.setCompact(true)
    try await harness.settle(panel)
    #expect(try position() == "2/2")
  }
}
