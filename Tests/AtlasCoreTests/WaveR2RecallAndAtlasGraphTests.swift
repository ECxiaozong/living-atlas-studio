import AppKit
import CoreText
import PDFKit
import Testing
@testable import AtlasCore

struct WaveR2RecallAndAtlasGraphTests {
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  @Test func clozeAndFallback() throws {
    let one = try #require(RecallClozeParse.parse("A {{ lock }}."))
    #expect(one.prompt == "A […]." && one.answer == "A **lock**." && one.clozeCount == 1)
    let two = try #require(RecallClozeParse.parse("{{潮汐}}\n{{gravity}}"))
    #expect(two.prompt == "[…]\n[…]" && two.answer == "**潮汐**\n**gravity**" && two.clozeCount == 2)
    #expect(RecallClozeParse.parse("{{ }} plain") == nil)
    #expect(RecallClozeParse.parse("plain") == nil)
    let fallback = RecallPromptBuilder.build(title: "Title", body: "Body")
    #expect(fallback.prompt == "Title" && fallback.answer == "Body" && fallback.clozeSource == nil)
  }

  @Test func deterministicIntervals() {
    let card = RecallCard(canvasID: "a", placementID: "b", target: "c", title: "", prompt: "", answer: "",
      dueAt: now, createdAt: now)
    func rated(_ c: RecallCard, _ r: RecallRating) -> RecallCard { RecallScheduler.schedule(c, rating: r, now: now) }
    let first = rated(card, .good), second = rated(first, .good), third = rated(second, .good)
    #expect(first == rated(card, .good))
    #expect(first.intervalDays == 1 && second.intervalDays == 4 && third.intervalDays > second.intervalDays)
    let hard = rated(card, .hard), easy = rated(card, .easy)
    #expect(hard.intervalDays == 0.5 && rated(hard, .hard).intervalDays == 0.6 && hard.difficulty > card.difficulty)
    #expect(easy.intervalDays == 4 && rated(easy, .easy).intervalDays > easy.intervalDays && easy.difficulty == 4.5)
    #expect(RecallScheduler.previewIntervalLabel(for: third, rating: .good, now: now, isChinese: false) == "2w")
    #expect(RecallScheduler.previewIntervalLabel(for: third, rating: .good, now: now, isChinese: true) == "2 周")
    #expect(RecallStats(cards: [third, rated(third, .good)], asOf: now).mastered == 1)
    let again = rated(second, .again)
    #expect(again.lapses == 1 && again.repetitions == 0 && again.dueAt == now.addingTimeInterval(600))
    #expect(again.stability == 2 && again.difficulty == 5.8 && again.lastReviewedAt == now)
    for (rating, zh, en) in [(RecallRating.again, "10 分钟", "10m"), (.hard, "12 小时", "12h"),
                             (.good, "1 天", "1d"), (.easy, "4 天", "4d")] {
      #expect(RecallScheduler.previewIntervalLabel(for: card, rating: rating, now: now, isChinese: true) == zh)
      #expect(RecallScheduler.previewIntervalLabel(for: card, rating: rating, now: now, isChinese: false) == en)
    }
  }

  @Test func frozenRecallAndJournal() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let next = try createRatedExcerpt()
    let reopened = try AtlasStore(directory: root)
    let stats = try reopened.recallStats(asOf: now)
    #expect(stats.total == 1 && stats.dueNow == 0 && stats.reviewedToday == 1 && stats.mastered == 0)
    #expect(try reopened.dueRecallCards(asOf: next.dueAt) == [next])
    try reopened.unlockRecallCard(id: next.id)
    #expect(try reopened.recallCards().isEmpty)
  }

  // Release the exclusive workspace lease before reopening the database.
  private func createRatedExcerpt() throws -> RecallCard {
    let store = try AtlasStore(directory: root)
    let url = root.appendingPathComponent("Research.pdf")
    var rect = CGRect(x: 0, y: 0, width: 420, height: 320)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    cg.beginPDFPage(nil)
    cg.textPosition = CGPoint(x: 45, y: 120)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Gravity",
      attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
    cg.endPDFPage()
    cg.closePDF()
    let pdf = try store.importPDF(at: url, deferPlacement: true)
    let document = try store.readablePDF(pdf)
    let selection = try #require(document.findString("Gravity", withOptions: []).first)
    let anchor = try PDFAnchor.capture(selection, document: document, versionID: pdf.versionID)
    let entry = try store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, at: .zero).entry
    let card = try store.lockCardForRecall(placementID: entry.id, now: now)
    #expect(card.id == "atlas:" + entry.id && card.answer.contains("Gravity"))
    let source = try #require(card.pdfExcerpt)
    #expect(source == entry.board?.pdfExcerptSource)
    #expect(try store.canvasPDFAnchor(reference: source.referenceID) == anchor)
    #expect(try store.lockCardForRecall(placementID: entry.id) == card)
    #expect(try store.dueRecallCards(asOf: now) == [card])
    let journal = try store.openOrCreateDailyJournal(date: now, isChinese: false)
    let body = try #require(store.boardCards()[journal.entry.target]?.body)
    #expect(body.contains("## Due Knowledge Locks") && body.contains("[[" + card.title + "]]"))
    let markdown = DailyJournalBuilder.initialMarkdown(date: now, captures: [], isChinese: true,
      dueRecallCards: Array(repeating: card, count: 7))
    #expect(markdown.contains("待复习知识锁") && markdown.components(separatedBy: "[[").count == 6)
    let next = try store.submitRecallRating(cardID: card.id, rating: .good, now: now)
    #expect(next.dueAt == now.addingTimeInterval(86400))
    #expect(try store.lockCardForRecall(placementID: entry.id) == next)
    return next
  }

  @Test func graphBridgeProvenanceAndReplay() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let other = store.canvas(try store.createCanvasView(title: "Sea").id)
    let a = try store.quickCaptureCard(title: "Canopy", body: "diffusion 潮汐", at: .zero)
    let b = try store.quickCaptureCard(title: "Root", body: "[[Canopy]]", at: .zero)
    let c = try store.quickCaptureCard(title: "Soil", body: "[[Sea/Reef]] diffusion", at: .zero)
    let d = try other.quickCaptureCard(title: "Reef", body: "diffusion", at: .zero)
    let orphan = try other.quickCaptureCard(title: "Tide", body: "diffusion 海洋潮汐", at: .zero)
    for (board, entry, title, body) in [(store, a, "Canopy", "diffusion 潮汐"), (other, orphan, "Tide", "diffusion 海洋潮汐")] {
      try board.editBoardCard(entry, title: title, body: body, tags: [BoardTag("flow", .sage)])
    }
    try store.connectCards(fromCardID: b.id, toCardID: c.id)
    try other.lockCardForRecall(placementID: orphan.id, now: now)
    let graph = try store.atlasGraphSnapshot(asOf: now)
    #expect(graph == (try other.atlasGraphSnapshot(asOf: now)))
    #expect(graph.nodes.count == 5 && graph.edges.count == 3)
    #expect(graph.hubs.first?.degree == 2 && graph.orphans.map(\.cardID) == [orphan.id])
    #expect(graph.orphans.first?.isRecallDue == true)
    #expect(graph.edges.contains { $0.isCrossBoard && $0.isWikiLink })
    #expect(!graph.bridgePairs.contains { Set([$0.left.cardID, $0.right.cardID]) == [c.id, d.id] })
    let pair = try #require(graph.bridgePairs.first)
    #expect(pair.left.cardID == a.id && pair.right.cardID == orphan.id && pair.graphDistance == nil)
    #expect(pair.sharedSignals.contains("#flow") && pair.sharedSignals.contains("潮汐"))
    let ids = [a.id, orphan.id]
    let boards = [a.id: store.canvasID, orphan.id: other.canvasID]
    let sources = try store.crossBoardSynthesisSources(pairs: [(store.canvasID, a.id), (other.canvasID, orphan.id)])
    let text = BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: .analogy, isChinese: false)
    #expect(text.contains("[[Sea/Tide]]") && text.contains("/Canopy]]"))
    let created = try store.createSynthesisCard(sourceIDs: ids, intent: .analogy, title: "Bridge", body: text, sourceCanvases: boards)
    #expect(created.board?.synthesisMeta?.sourceCanvases == boards)
    let after = try store.atlasGraphSnapshot(asOf: now)
    #expect(after.edges.contains { !$0.isWikiLink && $0.isCrossBoard && $0.toID == "atlas:" + created.id })
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.atlasGraphSnapshot(asOf: now) == graph)
  }

  @Test func distanceAndLayout() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let region = try store.createMapRegion(title: "First", frame: CGRect(x: 0, y: 0, width: 600, height: 600))
    let a = try store.quickCaptureCard(title: "Alpha", body: "osmosis", regionID: region, at: .zero)
    _ = try store.quickCaptureCard(title: "Beta", body: "[[Alpha]]", at: .zero)
    _ = try store.quickCaptureCard(title: "Gamma", body: "[[Beta]] osmosis", at: .zero)
    let d = try store.quickCaptureCard(title: "Delta", body: "[[Gamma]] osmosis", at: .zero)
    let graph = try store.atlasGraphSnapshot()
    #expect(graph.bridgePairs.count == 1 && graph.bridgePairs.first?.graphDistance == 3)
    #expect(graph.bridgePairs.first?.left.cardID == a.id && graph.bridgePairs.first?.right.cardID == d.id)
    let nodes = (0..<360).map { i in
      AtlasGraphNode(canvasID: String(i % 4), canvasTitle: "", cardID: String(i), target: "", title: "",
        regionID: nil, regionTitle: nil, isRecallDue: false, clusterIndex: i % 20, tags: [], pdfDocumentID: nil)
    }
    let sample = AtlasGraphSnapshot(nodes: nodes, edges: [], hubs: [], orphans: nodes, bridgePairs: [])
    let size = CGSize(width: 900, height: 720)
    let (points, elapsed) = await Task.detached {
      let start = ContinuousClock.now
      let points = AtlasGraphLayout.positions(for: sample, size: size)
      return (points, start.duration(to: .now))
    }.value
    print("Wave R2 layout (360): \(elapsed)")
    #expect(elapsed < .milliseconds(15))
    #expect(points.count == nodes.count && points == AtlasGraphLayout.positions(for: sample, size: size))
    #expect(points.values.allSatisfy { $0.x.isFinite && $0.y.isFinite })
  }
}
