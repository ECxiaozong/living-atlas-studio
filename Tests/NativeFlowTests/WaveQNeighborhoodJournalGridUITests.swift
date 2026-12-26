import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

// Keep UI-only fixtures in the package build directory without starting the CLI service.
@MainActor struct BoardProjectionFixture {
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)
  let domain = "LivingAtlas.projection." + UUID().uuidString
  let defaults: UserDefaults
  let session: Session
  let store: AtlasStore

  init() throws {
    defaults = UserDefaults(suiteName: domain)!
    defaults.set(true, forKey: CanvasHint.skipKey)
    session = Session(defaults: defaults, atlasParent: root) { _ in nil }
    store = try AtlasStore(directory: root)
    session.store = store
    session.area = .overview
  }

  func cleanUp() {
    defaults.removePersistentDomain(forName: domain)
    try? FileManager.default.removeItem(at: root)
  }
}

@MainActor @Suite(.serialized)
struct WaveQNeighborhoodJournalGridUITests {
  private let harness = BoardOfficeTests()

  func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    return find(window)
  }

  func withWindow(_ view: some View, _ test: (NSWindow) async throws -> Void) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApplication.shared.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    let window = harness.nativeWindow(view.environment(\.accessibilityEnabled, true))
    defer {
      if let sheet = window.attachedSheet { window.endSheet(sheet) }
      window.orderOut(nil); window.contentView = nil; window.close()
      NSApp.accessibilitySetValue(previous, forAttribute: key)
    }
    try await harness.settle(window, 550)
    try await test(window)
  }

  func press(_ id: String, in window: NSWindow) async throws {
    let control = try #require(element(id, in: window), "\(id)")
    try #require(control.accessibilityPerformPress?() == true)
    try await harness.settle(window, 220)
  }

  @Test func miniGraphAndNeighborhoodSpotlight() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Root", body: "", at: .zero)
    let b = try f.store.quickCaptureCard(title: "Branch", body: "", at: .zero)
    let c = try f.store.quickCaptureCard(title: "Leaf", body: "See [[Branch]]", at: .zero)
    try f.store.connectCards(fromCardID: a.id, toCardID: b.id)
    let other = f.store.canvas(try f.store.createCanvasView(title: "Remote").id)
    let remote = try other.quickCaptureCard(title: "Elsewhere", body: "[[Root]]", at: .zero)
    var focused = false, closed = false, opened = "", jumped = ""
    let panel = CardRelationsPopover(card: a, title: "Root", candidates: [],
      load: { try f.store.cardGraphSummary(cardID: a.id) }, connect: { _, _ in }, remove: { _ in },
      open: { opened = $0 }, jump: { jumped = $0 + "/" + $1 }, close: { closed = true }, onFocusNeighborhood: { focused = true })
    try await withWindow(panel) { window in
      #expect(element("card.relations.miniGraph", in: window) != nil)
      try await press("card.relations.node." + b.id, in: window)
      #expect(opened == b.id)
      try await press("card.relations.node." + remote.id, in: window)
      #expect(jumped == other.canvasID + "/" + remote.id)
      try await press("card.relations.focusNeighborhood", in: window)
      #expect(focused && closed)
    }
    let map = MapOverview(s: f.session, store: f.store, selection: [a.id])
    try await withWindow(map.defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.update()
      #expect(board.cardLinkCounts[a.id] == 2)
      board.update()
      try await harness.settle(window)
      #expect(board.cardLinkCounts[a.id] == 2)
      let items = board.commandPaletteItems()
      let focus = try #require(items.first { $0.id == "cmd.neighborhood-spotlight" })
      let journal = try #require(items.first { $0.id == "cmd.daily-journal" })
      focus.run()
      try await harness.settle(window)
      #expect(element("canvas.neighborhood.pill", in: window) != nil)
      #expect(element("canvas.neighborhood.analogy", in: window) != nil)
      #expect(board.neighborhood?.includedIDs == [a.id, b.id])
      try await press("canvas.neighborhood.depth", in: window)
      #expect(board.neighborhoodDepth == 2 && board.neighborhood?.hop2 == [c.id])
      try await press("canvas.neighborhood.depth", in: window)
      #expect(board.neighborhoodDepth == 1 && board.neighborhood?.hop2.isEmpty == true)
      try harness.key(window, "\u{1b}", code: 53)
      try await harness.settle(window)
      #expect(board.neighborhoodRootID == nil)
      try harness.key(window, "h", code: 4, mods: [.shift, .command])
      try await harness.settle(window)
      #expect(board.neighborhoodRootID == a.id)
      try await press("canvas.neighborhood.close", in: window)
      journal.run()
      try await harness.settle(window, 500)
      let id = try #require(board.selection.first)
      let target = try #require(board.entries.first { $0.id == id }?.target)
      #expect(try f.store.boardCard(target: target)?.title == DailyJournalBuilder.title())
      board.focusNeighborhood(id)
      try #require(try f.store.replayMapEdit(redo: false))
      board.update()
      #expect(board.neighborhoodRootID == nil && board.neighborhood == nil)
    }
  }

  @Test func inboxDayAndJournal() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let inbox = GlobalInboxStore(directory: f.store.directory.appendingPathComponent("TestInbox"))
    let note = try inbox.add(body: "Today only")
    let controller = GlobalInboxController(store: inbox, recognizeImage: nil)
    try await withWindow(GlobalInboxView(controller: controller, board: f.store)) { window in
      #expect(element("inbox.timeline.strip", in: window) != nil)
      #expect(element("inbox.capture." + note.id, in: window) != nil)
      let yesterday = GlobalInboxTimeline.buckets(for: [note])[28].id
      try await press("inbox.timeline." + yesterday, in: window)
      #expect(element("inbox.timeline.clear", in: window) != nil)
      #expect(element("inbox.capture." + note.id, in: window) == nil)
      try await press("inbox.pullToJournal", in: window)
      try await press("inbox.timeline.clear", in: window)
      #expect(element("inbox.capture." + note.id, in: window) != nil)
      try await press("inbox.pullToJournal", in: window)
      let cards = try f.store.boardCards()
      let card = try #require(cards.values.first { $0.title == DailyJournalBuilder.title() })
      #expect(card.body.components(separatedBy: note.id).count == 2 && card.body.contains("Today only"))
      #expect(cards.count == 1)
    }
  }

  @Test func citationsFromRealDocuments() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let file = f.root.appendingPathComponent("Reference.pdf")
    let document = PDFDocument()
    document.insert(PDFPage(), at: 0)
    document.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Waves & Tides",
      PDFDocumentAttribute.authorAttribute: "Jane Smith",
      PDFDocumentAttribute.creationDateAttribute: try Date("2024-07-05T12:00:00Z", strategy: .iso8601)]
    try #require(document.write(to: file))
    let pdf = try f.store.importPDF(at: file)
    try f.store.placeLibraryItem(id: pdf.id, kind: "document")
    try f.store.placeLibraryItem(id: pdf.id, kind: "document")
    let page = try ExternalResearch.pasted("Field Guide", url: URL(string: "https://example.org/field")!)
    let ref = try f.store.freezeWeb(page, quote: page.text, save: true)
    let web = try #require(try f.store.frozenWeb(reference: ref))
    try f.store.placeLibraryItem(id: web.id, kind: "document")
    try f.store.quickCaptureCard(title: "Observations", body: "Notes", at: .zero)
    let sources = try f.store.academicCitationSources()
    #expect(sources.count == 3)
    let bib = AcademicCitationFormatter.formatAll(sources, style: .bibtex)
    #expect(bib.contains("@online{") && bib.contains("https://example.org/field"))
    let saved = try #require(PDFDocument(url: file)?.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date)
    let year = Calendar(identifier: .gregorian).component(.year, from: saved)
    #expect(bib.contains("@misc{smith\(year)waves,") && bib.contains("Waves \\& Tides") && bib.contains("Observations"))
    let sheet = BoardShareSheet(store: f.store, selectedRegions: [], viewport: .zero, zoom: 1)
    try await withWindow(sheet.environmentObject(f.session)) { window in
      try await press("share.mode.citations", in: window)
      #expect(element("share.citations.style", in: window) != nil)
      #expect(element("share.citations.scope", in: window) != nil)
      let picker = try #require(harness.native(NSSegmentedControl.self, in: window.contentView!))
      try #require(picker.segmentCount == 4)
      for (index, style) in AcademicCitationStyle.allCases.enumerated() {
        picker.selectedSegment = index
        try #require(picker.sendAction(picker.action, to: picker.target))
        try await harness.settle(window, 150)
        let preview = try #require(element("share.citations.preview", in: window))
        let raw: String? = preview.accessibilityValue?()
        let value = raw ?? preview.accessibilityLabel?() ?? ""
        #expect(value == AcademicCitationFormatter.formatAll(sources, style: style))
      }
      #expect(element("share.citations.copy", in: window) != nil)
      #expect(element("share.citations.export", in: window) != nil)
    }
  }

  @Test func gridKeyboardEscapeAndSelection() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "A", body: "", at: .zero)
    let b = try f.store.quickCaptureCard(title: "B", body: "", at: .zero)
    let stops = [BoardTourStop(title: "First", speakerNote: "Intro", targetKind: .card(id: a.id)),
                 BoardTourStop(title: "Second", targetKind: .card(id: b.id))]
    try f.store.saveBoardTourRoute(.init(stops: stops))
    try await withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.startBoardTour(byRegion: false)
      try await harness.settle(window)
      #expect(element("canvas.tour.gridToggle", in: window) != nil)
      try harness.key(window, "g", code: 5)
      try await harness.settle(window)
      #expect(element("canvas.tour.grid", in: window) != nil)
      try harness.key(window, "\u{1b}", code: 53)
      try await harness.settle(window)
      #expect(!board.showsTourGrid && board.boardTour?.index == 0)
      try harness.key(window, "g", code: 5)
      try await harness.settle(window)
      try await press("canvas.tour.grid.stop." + stops[1].id, in: window)
      #expect(!board.showsTourGrid && board.boardTour?.index == 1)
      #expect(element("canvas.tour.grid", in: window) == nil)
    }
  }
}
