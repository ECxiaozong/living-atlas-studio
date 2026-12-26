import AppKit
import GRDB
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardPresentationTourTests {
  private func group(_ id: String, x: Double, y: Double, parent: String? = nil) -> CanvasRegion {
    .init(id: id, viewID: "atlas", title: id, topicID: nil, parentID: parent,
      frame: CGRect(x: x, y: y, width: 240, height: 180), collapsed: false, revision: 1)
  }

  private func card(_ id: String, x: Double, y: Double, parent: String? = nil, region: String? = nil) -> MapEntry {
    var placement = BoardPlacement(presentation: .standard)
    placement.parent = parent
    return .init(id: id, kind: "content", target: "content." + id, topic: region, x: x, y: y, expanded: false, board: placement)
  }

  @Test func defaultRouteFollowsVisualOrderAndFallsBackToTopLevelCards() {
    let groups = [group("bottom", x: -40, y: 400), group("right", x: 300, y: 50),
      group("child", x: 5, y: 0, parent: "right"), group("left", x: 30, y: 50)]
    let cards = [card("lower-card", x: 20, y: 120), card("right-card", x: 300, y: 20),
      card("nested-card", x: 10, y: 0, parent: "right-card"), card("left-card", x: 0, y: 20)]

    let route = BoardTourRoute.byRegion(groups, entries: cards, title: \.id)
    #expect(route.stops.map(\.title) == ["left", "right", "bottom"])
    #expect(route.stops.map(\.targetKind) == [.region(key: "left"), .region(key: "right"), .region(key: "bottom")])
    #expect(BoardTourRoute.byRegion(Array(groups.reversed()), entries: cards, title: \.id) == route)

    let fallback = BoardTourRoute.byRegion([], entries: cards, title: \.id)
    #expect(fallback.stops.map(\.targetKind) == [.card(id: "left-card"), .card(id: "right-card"), .card(id: "lower-card")])
    #expect(BoardTourRoute.byRegion([], entries: [], title: \.id).stops.isEmpty)
  }

  @Test func routeEditsRoundTripThroughCanvasSettingsWithSchemaOne() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let defaults = BoardTourRoute.byRegion([group("top", x: 0, y: 0), group("bottom", x: 0, y: 500)], entries: [], title: \.id)
    let viewport = BoardTourStop(title: "Opening view",
      targetKind: .viewport(x: -30, y: 45, width: 920, height: 610))
    let selected = BoardTourStop(title: "Selected card", targetKind: .card(id: "example-card"))
    var custom = defaults
    custom.stops.append(viewport)
    custom.stops.append(selected)
    custom.move(viewport.id, .previous)
    custom.move(viewport.id, .previous)
    custom.move(viewport.id, .previous)
    var edited = viewport
    edited.title = "Opening"
    edited.speakerNote = "Start with the layout.\nThen introduce the cards."
    custom.edit(edited)
    custom.remove(defaults.stops[1].id)
    #expect(custom.stops == [edited, defaults.stops[0], selected])

    let otherID: String
    do {
      let store = try AtlasStore(directory: directory)
      otherID = try store.createCanvasView(title: "Another board").id
      #expect(try store.boardTourRoute() == nil)
      try store.saveBoardTourRoute(custom)
      #expect(try store.canvas(otherID).boardTourRoute() == nil)
      try store.canvas(otherID).saveBoardTourRoute(.init(stops: []))
    }
    do {
      let reopened = try AtlasStore(directory: directory)
      #expect(try reopened.boardTourRoute() == custom)
      #expect(try reopened.canvas(otherID).boardTourRoute() == BoardTourRoute(stops: []))
      let stored = try reopened.database.read { db in
        try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key = ?",
          arguments: ["view.board.tour.v1." + reopened.canvasID])
      }
      let json = try #require(stored)
      #expect(try JSONDecoder().decode(BoardTourRoute.self, from: Data(json.utf8)) == custom)
      try reopened.saveBoardTourRoute(nil)
    }
    let reset = try AtlasStore(directory: directory)
    #expect(try (reset.boardTourRoute() ?? defaults) == defaults)
    #expect(try reset.canvas(otherID).boardTourRoute()?.stops.isEmpty == true)
    #expect(try reset.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
  }

  @Test func regionAgendaFollowsLinksInReadingOrderAndCarriesSpeakerNotes() {
    let agenda = group("agenda", x: 0, y: 0)
    let nested = group("nested", x: 0, y: 100, parent: agenda.id)
    let review = group("review", x: 800, y: 0)
    let later = card("later", x: 20, y: 240, region: nested.id)
    let start = card("intro", x: 20, y: 50, region: agenda.id)
    let decisions = card("decisions", x: 1000, y: 80, region: review.id)
    let regions = [agenda, nested, review]
    let cards = [
      start.target: BoardCard(title: "Outline [[review|Review area]]", body: "Discuss the draft. [[review]]", ocr: nil),
      later.target: BoardCard(title: "Next steps", body: "Confirm ownership. [Decisions](#atlas:decisions) [[missing]]", ocr: nil),
      decisions.target: BoardCard(title: "Decisions", body: "[[nested]]", ocr: nil),
    ]
    let route = BoardTourRoute.forRegion(agenda, regions: regions, entries: [later, decisions, start], cards: cards) {
      cards[$0.target]?.title ?? $0.id
    }
    #expect(route.stops.map(\.targetKind) == [.region(key: agenda.id), .region(key: review.id), .card(id: decisions.id)])
    #expect(route.stops.map(\.title) == ["agenda", "review", "Decisions"])
    #expect(route.stops.map(\.speakerNote) == ["", "Outline Review area\nDiscuss the draft. review",
      "Next steps\nConfirm ownership. Decisions missing"])
  }

  @Test func regionWithoutReachableLinksToursItsCardsOrTheEmptyRegion() {
    let outer = group("outer", x: 0, y: 0)
    let nested = group("nested", x: 10, y: 20, parent: outer.id)
    let empty = group("empty", x: 300, y: 0)
    let regions = [outer, nested, empty]
    let right = card("right", x: 300, y: 20, region: outer.id)
    let left = card("left", x: 20, y: 20, region: nested.id)
    let lower = card("lower", x: 0, y: 140, region: outer.id)
    let outside = card("outside", x: 0, y: 0)
    let entries = [lower, outside, right, left]
    let cards = [right.target: BoardCard(title: "Right", body: "[[missing]]", ocr: nil)]
    let route = BoardTourRoute.forRegion(outer, regions: regions, entries: entries, cards: cards, title: \.id)
    #expect(route.stops.map(\.targetKind) == [.card(id: "left"), .card(id: "right"), .card(id: "lower")])
    let fallback = BoardTourRoute.forRegion(empty, regions: regions, entries: entries, cards: [:], title: \.id)
    #expect(fallback.stops.map(\.targetKind) == [.region(key: empty.id)])
  }

  @Test func playbackHasBoundariesAndResolvesWorldTargets() throws {
    let region = group("group", x: 400, y: 520)
    let cardFrame = CGRect(x: 15, y: 30, width: 240, height: 144)
    let viewport = CGRect(x: -80, y: -20, width: 390, height: 270)
    let stops = [
      BoardTourStop(id: "region", title: "Group", targetKind: .region(key: region.id)),
      BoardTourStop(id: "card", title: "Card", speakerNote: "  Mention the source.  ", targetKind: .card(id: "card")),
      BoardTourStop(id: "view", title: "View", targetKind: .init(viewport: viewport)),
    ]
    func bounds(_ target: BoardTourStop.TargetKind) -> CGRect? {
      target.bounds(regions: [region.id: region]) { $0 == "card" ? cardFrame : nil }
    }
    #expect(stops.map { bounds($0.targetKind) } == [region.frame, cardFrame, viewport])
    #expect(bounds(.card(id: "removed")) == nil)
    #expect(bounds(.region(key: "removed")) == nil)
    #expect(bounds(.viewport(x: 0, y: 0, width: -1, height: 12)) == nil)
    #expect(bounds(.viewport(x: 0, y: .infinity, width: 5, height: 12)) == nil)

    var playback = BoardTourPlayback(route: .init(stops: stops))
    #expect(playback.current == stops[0])
    #expect(!playback.canStep(.previous))
    let beforeFirst = playback.step(.previous)
    #expect(!beforeFirst)
    let reachedCard = playback.step(.next)
    #expect(reachedCard)
    #expect(playback.visibleNote == nil)
    playback.notesShown = true
    #expect(playback.current == stops[1] && playback.visibleNote == "Mention the source.")
    playback.notesShown = false
    #expect(playback.visibleNote == nil)
    #expect(playback.step(.next) && playback.current == stops[2])
    for _ in 0..<4 { #expect(!playback.canStep(.next) && !playback.step(.next)) }
    #expect(playback.current == stops[2])
    let returnedToCard = playback.step(.previous)
    #expect(returnedToCard)
    playback.replaceRoute(.init(stops: [stops[1], stops[0]]))
    #expect(playback.index == 0 && playback.current == stops[1])
    let selectedMissing = playback.select("removed")
    #expect(!selectedMissing)
    playback.replaceRoute(.init(stops: []))
    #expect(playback.current == nil)
    #expect(!playback.step(.next) && !playback.step(.previous))
  }

  @Test func commandPaletteFindsAndRunsBothTourCommandsInEitherLanguage() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let session = Session(defaults: defaults) { _ in nil }
    let store = try AtlasStore(directory: directory)
    let overview = MapOverview(s: session, store: store)
    let palette = overview.commandPaletteItems()
    #expect(CanvasCommandPalette.matchingItems(palette, query: AtlasL10n.Tour.start).contains { $0.id == "cmd.tour.toggle" })
    #expect(CanvasCommandPalette.matchingItems(palette, query: AtlasL10n.Tour.byRegion).contains { $0.id == "cmd.tour.regions" })

    var invoked: [String] = []
    let items = CanvasCommandPalette.boardTourItems(isActive: false, toggle: { invoked.append("toggle") },
      byRegion: { invoked.append("regions") })
    for query in ["开始画板巡演", "Start Board Tour"] {
      let command = try #require(CanvasCommandPalette.matchingItems(items, query: query).first)
      #expect(command.id == "cmd.tour.toggle" && command.shortcut == "⇧⌘P")
      command.run()
    }
    for query in ["按大区巡演", "Tour by Region"] {
      let command = try #require(CanvasCommandPalette.matchingItems(items, query: query).first)
      #expect(command.id == "cmd.tour.regions")
      command.run()
    }
    #expect(invoked == ["toggle", "toggle", "regions", "regions"])
  }

  private func settle(_ host: NSView, session: Session) async throws {
    // Allow the request to reach SwiftUI, then wait for the actual glide. Tour
    // duration depends on distance and zoom and can exceed the old 550 ms delay.
    try await Task.sleep(for: .milliseconds(550))
    let deadline = ContinuousClock.now + .seconds(2)
    var moving = true
    repeat {
      host.layoutSubtreeIfNeeded()
      session.liveCanvas.send { moving = $0.pendingGlideTarget != nil }
      if !moving { return }
      try await Task.sleep(for: .milliseconds(30))
    } while ContinuousClock.now < deadline
    try #require(!moving)
  }

  @Test func mountedCanvasRoutesTourKeysAndRestoresTheCamera() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let first = CGRect(x: -140, y: 100, width: 540, height: 360)
    let second = first.offsetBy(dx: 1000, dy: 520)
    try store.saveBoardTourRoute(.init(stops: [
      .init(title: "First", speakerNote: "Show the opening view.", targetKind: .init(viewport: first)),
      .init(title: "Second", targetKind: .init(viewport: second)),
    ]))

    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    let host = NSHostingView(rootView: HostedTourCanvas(session: session, store: store))
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 820, height: 560),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
      try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    func expectFramed(_ rect: CGRect, hasNote: Bool, by surface: MapSurface) throws {
      let pose = try #require(surface.cameraPresentation?())
      let clearance = BoardPresentationHUD.bottomClearance(hasNote: hasNote)
      #expect(abs(pose.x + rect.midX * pose.zoom - surface.bounds.midX) < 1)
      #expect(pose.y + rect.maxY * pose.zoom <= surface.bounds.height - clearance)
    }

    try await settle(host, session: session)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    let initial = try #require(surface.cameraPresentation?())
    #expect(surface.tourShortcut == nil)
    session.boardTourRequest = UUID()
    try await settle(host, session: session)
    #expect(session.boardTourActive)
    try expectFramed(first, hasNote: false, by: surface)

    let editor = NSTextView(frame: CGRect(x: 5, y: 5, width: 50, height: 30))
    host.addSubview(editor)
    #expect(window.makeFirstResponder(editor))
    #expect(try surface.tourShortcut?(key(49, " ")) == false)
    editor.removeFromSuperview()
    #expect(window.makeFirstResponder(surface))
    surface.keyDown(with: try key(49, " "))
    try await settle(host, session: session)
    try expectFramed(second, hasNote: false, by: surface)
    surface.keyDown(with: try key(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!)))
    try await settle(host, session: session)
    try expectFramed(first, hasNote: false, by: surface)
    surface.keyDown(with: try key(53, "\u{1b}"))
    try await settle(host, session: session)
    #expect(!session.boardTourActive && surface.tourShortcut == nil)
    #expect(surface.cameraPresentation?() == initial)
  }

  @Test func selectedRegionTourStepsAndLeavesTheSavedBoardRouteIntact() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let agendaFrame = CGRect(x: 30, y: 30, width: 490, height: 420)
    let reviewFrame = CGRect(x: 1100, y: 550, width: 490, height: 420)
    let agenda = try store.createMapRegion(title: "Agenda", frame: agendaFrame)
    _ = try store.createMapRegion(title: "Review Area", frame: reviewFrame)
    _ = try store.quickCaptureCard(title: "Opening", body: "[[Review Area]]", regionID: agenda, at: .zero)
    let custom = BoardTourRoute(stops: [
      .init(title: "Opening view", speakerNote: "Saved note", targetKind: .init(viewport: CGRect(x: 3100, y: 30, width: 420, height: 340))),
    ])
    try store.saveBoardTourRoute(custom)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    session.area = .overview
    let host = NSHostingView(rootView: HostedTourCanvas(session: session, store: store))
    let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 820, height: 560),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    func region(in view: NSView) -> RegionHitSurface? {
      if let hit = view as? RegionHitSurface, hit.chrome?.region.id == agenda { return hit }
      return view.subviews.lazy.compactMap { region(in: $0) }.first
    }
    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
      try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    try await settle(host, session: session)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    let initial = try #require(surface.cameraPresentation?())
    func expectCentered(_ frame: CGRect) throws {
      let pose = try #require(surface.cameraPresentation?())
      #expect(abs(pose.x + frame.midX * pose.zoom - surface.bounds.midX) < 1)
    }

    let chrome = try #require(region(in: host)?.chrome)
    chrome.select()
    session.boardTourRequest = UUID()
    try await settle(host, session: session)
    #expect(session.boardTourActive)
    try expectCentered(agendaFrame)
    surface.keyDown(with: try key(124, String(UnicodeScalar(NSRightArrowFunctionKey)!)))
    try await settle(host, session: session)
    try expectCentered(reviewFrame)
    surface.keyDown(with: try key(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!)))
    try await settle(host, session: session)
    try expectCentered(agendaFrame)
    surface.keyDown(with: try key(53, "\u{1b}"))
    try await settle(host, session: session)
    #expect(!session.boardTourActive)
    #expect(surface.cameraPresentation?() == initial)
    #expect(try store.boardTourRoute() == custom)
  }
}

private struct HostedTourCanvas: View {
  let session: Session
  let store: AtlasStore
  @ViewState private var presenting = false

  var body: some View { MapOverview(s: session, store: store, presentationMode: $presenting) }
}
