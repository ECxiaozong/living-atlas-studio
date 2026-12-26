import AppKit
import CoreText
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveIMultiSourceSynthesisTests {
  private typealias Fixture = BoardOfficeTests.Fixture
  private let harness = BoardOfficeTests()

  private func cards(_ store: AtlasStore, count: Int = 3) throws -> [MapEntry] {
    try (0..<count).map { i in
      try store.quickCaptureCard(title: "Source \(i)", body: "Observation \(i)",
        at: CGPoint(x: 180 + (i % 3) * 360, y: 160 + (i / 3) * 320))
    }
  }

  @Test func mixedSourcesIncludePublishedMarkdownAnswerAndPinnedPDFPage() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let note = try store.addBoardNote(at: .zero, body: "Rain\n\n" + String(repeating: "forest ", count: 500))
    let md = "# Methods\n\nObserve the tide"
    let writing = try store.importMarkdown(from: f.root.appendingPathComponent("Methods.md"),
      original: Data(md.utf8), blocks: WrittenMarkdown.parse(md).blocks.map(\.content))
    let parent = try store.start(question: "Why tides?")
    _ = try store.append("The Moon", to: parent.id)
    _ = try store.finish(parent.id, status: .completed)
    let url = f.root.appendingPathComponent("Research.pdf")
    var box = CGRect(x: 0, y: 0, width: 420, height: 320)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for page in ["Excluded", "Ocean measurements"] {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 44, y: 120)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: page,
        attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try store.importPDF(at: url, deferPlacement: true)
    let page = try store.canvasPage(pdf, index: 1, at: CGPoint(x: 1900, y: 0))
    try store.putCanvasEntries([page])
    let entries = try store.atlasMap().entries
    let ids = entries.map(\.id)
    let sources = try store.synthesisSources(for: Array(ids.reversed()) + [note.id])
    #expect(sources.map(\.cardID) == entries.sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }.map(\.id))
    let sticky = try #require(sources.first { $0.cardID == note.id })
    #expect(sticky.excerpt.hasPrefix("Rain forest") && sticky.excerpt.count <= 1600 && sticky.excerpt.hasSuffix("…"))
    let markdown = try #require(entries.first { $0.target == writing.id })
    #expect(sources.contains { $0.cardID == markdown.id && $0.excerpt.contains("Observe the tide") })
    #expect(sources.contains { $0.excerpt.contains("Why tides?") && $0.excerpt.contains("The Moon") })
    #expect(sources.first { $0.cardID == page.id }?.excerpt == "Ocean measurements")
    let result = try store.createSynthesisCard(sourceIDs: ids, intent: .brief, title: "Overview", body: "Notes")
    #expect(try store.listCardLinks(cardID: result.id).count == ids.count)
  }

  @Test func firstDraftCanBeCitedWithoutPublishingOrReplacingIt() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let note = try store.createWriting(.markdown, initialText: "Unpublished notes")
    let idea = try store.createWriting(.idea, initialText: "Unpublished idea")
    let ids = try store.atlasMap().entries.map(\.id)
    let sources = try store.synthesisSources(for: ids)
    #expect(Set(sources.map(\.excerpt)) == ["Unpublished notes", "Unpublished idea"])
    for _ in 0..<2 {
      let result = try store.createSynthesisCard(sourceIDs: ids, intent: .brief, title: "Summary", body: "Draft")
      #expect(try store.listCardLinks(cardID: result.id).count == 2)
      #expect(try store.replayMapEdit(redo: false))
      for original in [note, idea] {
        #expect(try store.writing(id: original.id) == original)
        #expect(try store.writingVersions(original).count == 1)
      }
    }
  }

  @Test func boundedMaterialsAndBilingualMarkdownForEveryIntent() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let ids = try cards(f.store, count: 12).map(\.id)
    let sources = try f.store.synthesisSources(for: ids, limit: 50)
    #expect(sources.count == 10)
    #expect(try f.store.synthesisSources(for: ids, limit: -1).isEmpty)
    let profile = try ProviderProfile(address: "http://localhost:8888", model: "test")
    for intent in BoardSynthesisIntent.allCases {
      for chinese in [true, false] {
        let markdown = BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: intent, isChinese: chinese)
        #expect(markdown == BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: intent, isChinese: chinese))
        #expect(markdown.contains(chinese ? "连接模型" : "Connect a model"))
        #expect(markdown.contains(intent == .actions ? "- [ ]" : intent == .consensus ? "| ---" : "### [["))
        let packet = try BoardSynthesisBuilder.prepare(profile: profile, sources: sources, intent: intent, isChinese: chinese)
        #expect(packet.systemPrompt.contains(chinese ? "简体中文" : "English"))
        #expect(packet.systemPrompt.contains("[["))
        for (source, material) in zip(sources, packet.materials) {
          #expect(markdown.contains("[[\(source.title)]]") && markdown.contains(source.excerpt))
          #expect(material.text.contains("[[\(source.title)]]") && material.text.contains(source.excerpt))
        }
      }
    }
    let card = try f.store.createSynthesisCard(sourceIDs: ids, intent: .actions, title: "Steps", body: "Steps")
    #expect(try f.store.listCardLinks(cardID: card.id).count == 12)
  }

  @Test func placementLinksAndStreamShareUndoAndRedo() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let selected = try cards(store, count: 2)
    let ids = selected.map(\.id)
    let bounds = selected.reduce(CGRect.null) { $0.union(CanvasFootprint.reserved($1)) }
    let blocker = CGRect(x: bounds.maxX + 52, y: bounds.minY, width: 600, height: 400)
    try store.createMapRegion(title: "Reserved", frame: blocker)
    try store.addBoardNote(at: CGPoint(x: blocker.minX, y: blocker.maxY + 36), body: "Occupied", exact: true)
    let before = try store.atlasMap().entries
    let prior = try store.latestCanvasEditID()
    #expect(throws: AtlasStoreError.self) {
      try store.createSynthesisCard(sourceIDs: ids + ["gone"], intent: .brief, title: "Brief", body: "")
    }
    #expect(try store.latestCanvasEditID() == prior)
    let result = try store.createSynthesisCard(sourceIDs: ids + ids, intent: .consensus, title: "Comparison", body: "Offline")
    let box = CanvasFootprint.reserved(result)
    #expect(result.board?.pinnedByUser == true && box.minX > bounds.maxX)
    #expect(!box.intersects(blocker) && !before.contains { box.intersects(CanvasFootprint.reserved($0)) })
    let links = try store.listCardLinks(cardID: result.id)
    #expect(Set(links.map(\.fromCardID)) == Set(ids))
    #expect(links.allSatisfy { $0.toCardID == result.id && $0.relation == .compares })
    let batch = try #require(try store.latestCanvasEditID())
    let controller = BoardSynthesisController(cardID: result.id)
    let notice = await controller.receive(store: store) { emit in
      try await emit("## Overview")
      #expect(controller.preview == "## Overview")
      #expect(try store.boardCard(target: result.target)?.body == "Offline")
      try await emit("\n[[Source 0]]")
    }
    #expect(notice == nil)
    #expect(try store.latestCanvasEditID() == batch)
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: batch))
    #expect(try store.latestCanvasEditID() == prior)
    #expect(try store.atlasMap().entries == before)
    #expect(try store.listCardLinks().isEmpty)
    #expect(throws: AtlasStoreError.self) { try store.updateSynthesisCardBody(cardID: result.id, body: "late") }
    #expect(try store.replayMapEdit(redo: true, expectedBatchID: batch))
    #expect(try store.listCardLinks() == links)
    #expect(try store.boardCard(target: result.target)?.body == "## Overview\n[[Source 0]]")
  }

  @Test func earlyFailureKeepsFallbackAndPartialFailurePreservesReceivedText() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let ids = try cards(f.store).map(\.id)
    let result = try f.store.createSynthesisCard(sourceIDs: ids, intent: .actions, title: "Actions", body: "Local")
    #expect(try f.store.listCardLinks().allSatisfy { $0.relation == .supports })
    let controller = BoardSynthesisController(cardID: result.id)
    let offline = await controller.receive(store: f.store) { _ in throw ServiceError.interrupted }
    #expect(offline == AtlasL10n.Synthesis.offline)
    #expect(try f.store.boardCard(target: result.target)?.body == "Local")
    let partial = await controller.receive(store: f.store) { emit in
      try await emit("Partial")
      throw ServiceError.interrupted
    }
    #expect(partial == AtlasL10n.Synthesis.partial)
    #expect(try f.store.boardCard(target: result.target)?.body == "Partial")
    try f.store.editBoardCard(result, title: "Actions", body: "My edit")
    #expect(throws: AtlasStoreError.self) { try f.store.updateSynthesisCardBody(cardID: result.id, body: "late") }
    #expect(try f.store.boardCard(target: result.target)?.body == "My edit")
  }

  @Test func stopPreservesPartialTextAndCommandZRemovesTheEntireSynthesis() async throws {
    _ = NSApplication.shared
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let sources = try cards(store, count: 2)
    let result = try store.createSynthesisCard(sourceIDs: sources.map(\.id), intent: .brief, title: "Brief", body: "Local")
    let controller = BoardSynthesisController(cardID: result.id)
    let notice: String? = await withCheckedContinuation { continuation in
      controller.start(store: store) { emit in
        try await emit("First paragraph")
        controller.cancel()
        try await emit("Unexpected paragraph")
      } finished: { continuation.resume(returning: $0) }
    }
    #expect(notice == AtlasL10n.Synthesis.partial)
    #expect(try store.boardCard(target: result.target)?.body == "First paragraph")
    let window = harness.nativeWindow(MapOverview(s: f.session, store: store).defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try store.listCardLinks().isEmpty)
    #expect(try store.atlasMap().entries.map(\.id) == sources.map(\.id))
  }

  @Test func unequalGridAndCyclicFlowTreeAreDeterministicAndUndoable() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let items = try cards(store, count: 5)
    for (i, card) in items.enumerated() {
      try store.resizeMapEntry(card, width: i == 3 ? 950 : 230, height: i == 1 ? 720 : 150)
    }
    for (a, b) in [(0, 1), (1, 2), (2, 0), (1, 3), (3, 4)] {
      try store.connectCards(fromCardID: items[a].id, toCardID: items[b].id, relation: .supports)
    }
    let before = try store.atlasMap().entries
    let frames = Dictionary(uniqueKeysWithValues: before.map { ($0.id, CanvasFootprint.reserved($0)) })
    let bounds = frames.values.reduce(CGRect.null) { $0.union($1) }
    let prior = try store.latestCanvasEditID()
    for action in [CanvasAlignment.arrangeGrid, .arrangeFlowTree] {
      var previous: [MapEntry]?
      for _ in 0..<2 {
        try store.alignCanvas(action, frames: frames, groups: false)
        let after = try store.atlasMap().entries
        if let previous { #expect(previous == after) }
        previous = after
        let boxes = after.map { CanvasFootprint.reserved($0) }
        #expect(boxes.reduce(CGRect.null) { $0.union($1) }.origin == bounds.origin)
        for (i, box) in boxes.enumerated() {
          #expect(!boxes.dropFirst(i + 1).contains { $0.intersects(box) })
        }
        if action == .arrangeGrid {
          #expect(boxes[1].minX == boxes[3].maxX + 28)
          #expect(boxes[3].minY == boxes[1].maxY + 28)
        } else {
          #expect(boxes[1].minX == boxes[0].maxX + 64)
          #expect(boxes[2].minX == boxes[3].minX)
          #expect(boxes[4].minX == boxes[3].maxX + 64)
          #expect(boxes[3].minY >= boxes[2].maxY + 28)
        }
        #expect(try store.replayMapEdit(redo: false))
        #expect(try store.latestCanvasEditID() == prior)
        #expect(try store.atlasMap().entries == before)
      }
    }
  }

  @Test func treeFollowsQuestionParentageAndHandlesRegionsWithoutEdges() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let run = try store.start(question: "Where?")
    _ = try store.append("North", to: run.id)
    _ = try store.finish(run.id, status: .completed)
    let child = try store.start(question: "How far?",
      excerpt: AnswerExcerpt(runID: run.id, body: "North", start: 0, end: 5),
      requestProfile: ProviderProfile(address: "http://localhost:8765", model: "test"))
    _ = try store.append("One mile", to: child.id)
    _ = try store.finish(child.id, status: .completed)
    let entries = try store.atlasMap().entries
    let frames = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, CanvasFootprint.reserved($0)) })
    try store.alignCanvas(.arrangeFlowTree, frames: frames, groups: false)
    let moved = try store.atlasMap().entries
    let root = try #require(moved.first { $0.target == run.turnID })
    let next = try #require(moved.first { $0.target == child.turnID })
    #expect(abs(next.x - CanvasFootprint.reserved(root).maxX - 64) < 0.000001)
    try store.createMapRegion(title: "A", frame: CGRect(x: 10, y: 800, width: 480, height: 320))
    try store.createMapRegion(title: "B", frame: CGRect(x: 800, y: 900, width: 580, height: 420))
    let regions = try store.canvasRegions()
    let originals = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0.frame) })
    try store.alignCanvas(.arrangeFlowTree, frames: originals, groups: true)
    let boxes = try store.canvasRegions().map(\.frame).sorted { $0.minY < $1.minY }
    #expect(boxes[0].minX == boxes[1].minX && boxes[1].minY == boxes[0].maxY + 28)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try Dictionary(uniqueKeysWithValues: store.canvasRegions().map { ($0.id, $0.frame) }) == originals)
  }

  @Test func paletteRequiresTwoCardsAndSynthesisCommandCreatesLocalComparison() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let items = try cards(f.store)
    let ids = Set(["cmd.synthesize", "cmd.arrange-grid", "cmd.arrange-tree"])
    let single = MapOverview(s: f.session, store: f.store, selection: [items[0].id])
    #expect(ids.isDisjoint(with: single.commandPaletteItems().map(\.id)))
    let overview = MapOverview(s: f.session, store: f.store, map: try f.store.atlasMap(), selection: items.map(\.id))
    let commands = overview.commandPaletteItems().filter { ids.contains($0.id) }
    #expect(Set(commands.map(\.id)) == ids)
    let command = try #require(CanvasCommandPalette.matchingItems(commands, query: "merge").first)
    #expect(command.id == "cmd.synthesize")
    command.run()
    let saved = try #require(try f.store.atlasMap().entries.last)
    #expect(try f.store.boardCard(target: saved.target)?.body.contains("[[Source 0]]") == true)
    #expect(try f.store.listCardLinks(cardID: saved.id).count == items.count)
    #expect(f.session.error.isEmpty)
  }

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

  @Test func toolbarAndPillsOpenCardRelationsPopover() async throws {
    _ = NSApplication.shared
    let f = try Fixture()
    defer { f.cleanUp() }
    let items = try cards(f.store)
    try f.store.connectCards(fromCardID: items[0].id, toCardID: items[1].id, relation: .supports)
    try f.store.connectCards(fromCardID: items[1].id, toCardID: items[0].id, relation: .critiques)
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    defer { NSApp.accessibilitySetValue(previous, forAttribute: key) }
    let overview = MapOverview(s: f.session, store: f.store, selection: items.map(\.id))
    let window = harness.nativeWindow(overview.defaultAppStorage(f.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window, 600)
    #expect(element("board.batch.toolbar", in: window) != nil)
    #expect(element("board.batch.synthesize", in: window) != nil)
    #expect(element("card.links.pill." + items[2].id, in: window) == nil)
    let pill = try #require(element("card.links.pill." + items[1].id, in: window))
    #expect(pill.accessibilityLabel?() == AtlasL10n.Synthesis.links(2))
    try #require(pill.accessibilityPerformPress?() == true)
    try await harness.settle(window)
    #expect(NSApp.windows.contains { $0.isVisible && element("card.links.panel." + items[1].id, in: $0) != nil })
  }
}
