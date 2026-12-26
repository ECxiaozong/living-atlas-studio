import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveMGraphAndSynthesisUITests {
  private let harness = BoardOfficeTests()

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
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

  private func withWindow(_ view: some View, _ test: (NSWindow) async throws -> Void) async throws {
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

  @Test func inspectorShowsContextAndJumpsToBothRemotePlacements() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let target = try f.store.quickCaptureCard(title: "Depth", body: "8m", at: .zero)
    let other = f.store.canvas(try f.store.createCanvasView(title: "Expedition").id)
    let copy = try other.placeLibraryItem(id: target.target, kind: target.kind)
    let source = try other.quickCaptureCard(title: "Log", body: "Compare [[Depth]] at dawn", at: .zero)
    var jumps: [String] = []
    let panel = CardRelationsPopover(card: target, title: "Depth", candidates: [],
      load: { try f.store.cardGraphSummary(cardID: target.id) }, connect: { _, _ in }, remove: { _ in },
      open: { _ in }, jump: { jumps.append($0 + ":" + $1) }, close: {})
    try await withWindow(panel) { window in
      let link = try #require(element("card.backlink." + source.id, in: window))
      let label = try #require(link.accessibilityLabel?())
      #expect(label.contains("Compare [[Depth]] at dawn") && label.contains("Expedition"))
      let pill = try #require(element("card.presence." + copy.id, in: window))
      try #require(link.accessibilityPerformPress?() == true)
      try #require(pill.accessibilityPerformPress?() == true)
      #expect(jumps == [other.canvasID + ":" + source.id, other.canvasID + ":" + copy.id])
    }
  }

  @Test func autocompletePrefersLocalEvenOverExactRemoteAndClickFocusesDestination() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let local = try f.store.quickCaptureCard(title: "Depth chart", body: "", at: .zero)
    let other = f.store.canvas(try f.store.createCanvasView(title: "Expedition").id)
    let remote = try other.quickCaptureCard(title: "Depth", body: "", at: .zero)
    let named = f.store.canvas(try f.store.createCanvasView(title: "Field / Notes").id)
    let special = try named.quickCaptureCard(title: "Soundings", body: "", at: .zero)
    let targets = BoardWikiLinkAutocomplete.Targets(regions: [], cards: [local],
      titles: try f.store.boardCards(), workspace: try f.store.crossBoardWikiTargets())
    let fallback = try #require(targets.suggestions("Soundings").first)
    #expect(fallback.insertion == "[[\(special.id)|Soundings]]")
    try f.store.quickCaptureCard(title: "Index", body: fallback.insertion, at: .zero)
    #expect(try named.cardGraphSummary(cardID: special.id).backlinks.count == 1)
    let results = targets.suggestions("Depth")
    try #require(results.map(\.id) == [local.id, remote.id])
    #expect(results[1].subtitle == "Expedition")
    let query = try #require(BoardInlineMarkdown.parse(results[1].insertion).first?.link
      .flatMap(BoardInlineMarkdown.atlasTarget(from:)))
    #expect(query == "Expedition/Depth")
    try await withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { _ in
      let board = try #require(f.session.mountedCanvas(f.store))
      #expect(try BoardAtlasJumpResolver.resolve("Depth", regions: [], entries: [local], cards: f.store.boardCards(),
        workspace: f.store.crossBoardWikiTargets()) == .card(id: remote.id))
      let url = try #require(BoardInlineLink.encoded("#atlas:" + query))
      board.openBoardInlineLink(url)
      #expect(f.session.store?.canvasID == other.canvasID)
      guard case .entry(let id) = f.session.canvasJump?.target else { Issue.record("Missing focus"); return }
      #expect(id == remote.id)
    }
  }

  // Host the production menu content without starting an AppKit modal tracking loop.
  private func press(_ id: String, actions: some View, in window: NSWindow) async throws {
    let host = NSHostingView(rootView: VStack { actions }.environment(\.accessibilityEnabled, true))
    host.frame = CGRect(x: 10, y: 10, width: 320, height: 240)
    window.contentView?.addSubview(host)
    defer { host.removeFromSuperview() }
    try await harness.settle(window, 180)
    let button = try #require(element(id, in: window))
    try #require(button.accessibilityPerformPress?() == true)
    try await harness.settle(window, 550)
  }

  @Test func toolbarCustomQuestionAndSwitchIntentOnSameCard() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Gauge", body: "9m", at: CGPoint(x: 150, y: 200))
    let b = try f.store.quickCaptureCard(title: "Dock", body: "8m", at: CGPoint(x: 510, y: 200))
    let ids = [a.id, b.id]
    let view = MapOverview(s: f.session, store: f.store, selection: ids).defaultAppStorage(f.defaults)
    try await withWindow(view) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      #expect(board.commandPaletteItems().contains { $0.id == "cmd.synthesize-custom" })
      #expect(element("board.batch.synthesize", in: window) != nil)
      try await press("board.batch.synthesize.custom", actions: board.boardBatchToolbar().synthesisActions, in: window)
      let sheet = try #require(window.attachedSheet)
      #expect(element("board.synthesis.customInput", in: sheet) != nil)
      let editor = try #require(sheet.firstResponder as? NSTextView)
      let question = "Where is it deeper?"
      editor.insertText(question, replacementRange: editor.selectedRange())
      try await harness.settle(sheet, 100)
      try harness.key(sheet, "\r", code: 36)
      try await harness.settle(window, 700)
      #expect(window.attachedSheet == nil)
      let entry = try #require(try f.store.atlasMap().entries.first { $0.board?.synthesisMeta != nil })
      let meta = try #require(entry.board?.synthesisMeta)
      #expect(meta.customInstruction == question && Set(meta.sourceIDs) == Set(ids))
      #expect(try f.store.listCardLinks(cardID: entry.id).count == 2)
      #expect(try f.store.boardCard(target: entry.target)?.title == question)
      #expect(element("card.synthesis.resynthesize." + entry.id, in: window) != nil)
      try await press("card.synthesis.intent.actions", actions: board.resynthesisMenu(entry, meta: meta).actions, in: window)
      let updated = try f.store.atlasMap().entries
      #expect(updated.count == 3)
      let newMeta = try #require(updated.first { $0.id == entry.id }?.board?.synthesisMeta)
      #expect(newMeta.intent == .actions && newMeta.customInstruction == nil)
      #expect(try f.store.boardCard(target: entry.target)?.body.contains("- [ ]") == true)
    }
  }

  @Test func denseGraphPanKeepsCachedCounts() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.store.canvasDatabase.write { db in
      var edits: [RegionEdit] = []
      for i in 0..<300 {
        let (_, changes) = try AtlasStore.prepareManualBoardEntry(db, meta: .init(presentation: .standard),
          title: "Card \(i)", body: "Compare [[Card \((i + 1) % 300)]] twice [[Card \((i + 1) % 300)]]",
          at: CGPoint(x: 320 * (i % 20), y: 220 * (i / 20)), size: CGSize(width: 290, height: 190))
        edits += changes
      }
      try saveRegionBatch(db, edits, title: "Dense graph")
    }
    try await withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      let surface = try #require(CanvasHistoryRoute.canvas(in: window))
      let counts = board.cardLinkCounts
      #expect(counts.count == 300 && counts.values.allSatisfy { $0 == 1 })
      let start = try #require(surface.cameraPresentation?())
      #if DEBUG
      var scenes = 0
      surface.sceneEvaluated = { scenes += 1 }
      #endif
      for i in 0..<32 {
        surface.pan?(-4, 1)
        surface.magnify?(i < 16 ? 1.001 : 1/1.001, CGPoint(x: 410, y: 260))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(8))
      }
      let end = try #require(surface.cameraPresentation?())
      #expect(abs(end.x - start.x) > 40 && board.cardLinkCounts == counts)
      #if DEBUG
      #expect(scenes <= 3)
      #endif
    }
  }

  @Test func streamingMarkdownUsesFormattedHeadingsAndLinkedText() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "A", body: "First", at: .zero)
    let b = try f.store.quickCaptureCard(title: "B", body: "Second", at: .zero)
    let entry = try f.store.createSynthesisCard(sourceIDs: [a.id,b.id], intent: .brief, title: "Summary", body: "")
    let controller = BoardSynthesisController(cardID: entry.id)
    let preview = SynthesisPreview(controller: controller, title: "Summary", links: nil)
    try await withWindow(preview) { window in
      let notice = await controller.receive(store: f.store) { emit in
        try await emit("## **Result** [[A]]\n- *note*\n- [x] done\n> quote\n---")
        try await harness.settle(window, 180)
        let blocks = SynthesisLiveMarkdownView(markdown: controller.preview).blocks
        #expect(blocks == [.heading(2, "**Result** [[A]]"), .bullet("*note*"), .task(true, "done"), .quote("quote"), .rule])
        guard case .heading(_, let text) = blocks.first else { Issue.record("Missing heading"); return }
        let rendered = BoardInlineAttributedCache.attributed(text, size: 16, baseColor: AtlasPalette.ink, boldColor: AtlasPalette.ink)
        #expect(String(rendered.characters) == "Result A")
        #expect(rendered.runs.contains { $0.link != nil && $0.foregroundColor == AtlasPalette.blueInk })
        try await emit("\n- [ ] check")
        #expect(controller.preview.hasSuffix("check"))
      }
      #expect(notice == nil)
    }
  }
}
