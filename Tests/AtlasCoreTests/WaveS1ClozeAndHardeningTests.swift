import Foundation
import Testing
@testable import AtlasCore

@Suite struct WaveS1ClozeAndHardeningTests {
  private func makeStore() throws -> (AtlasStore, URL) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("WaveS1-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return (try AtlasStore(directory: root), root)
  }

  @Test func clozeParserSkipsCodeMathAndEscapes() throws {
    let source = """
    Key insight: {{constructive interference}} happens when `{{code}}` and $\\frac{{1}}{{2}}$ or $$x^{{2}}$$ and \\{{literal}} appear.

    ```swift
    let ignored = "{{fenced}}"
    ```
    """
    let parsed = try #require(RecallClozeParse.parse(source))
    #expect(parsed.clozeCount == 1)
    #expect(parsed.answer.contains("**constructive interference**"))
    #expect(parsed.prompt.contains("[…]"))
    #expect(parsed.prompt.contains("`{{code}}`"))
    #expect(parsed.prompt.contains("$\\frac{{1}}{{2}}$"))
    #expect(parsed.prompt.contains("$$x^{{2}}$$"))
    #expect(parsed.prompt.contains("{{fenced}}"))

    let runs = BoardInlineMarkdown.parse("See {{**bold** and [[Target]]}} plus `{{code}}` and $a^{{2}}$")
    #expect(runs.contains { $0.cloze && $0.bold && $0.text == "bold" })
    #expect(runs.contains { $0.cloze && $0.link == "#atlas:Target" && $0.text == "Target" })
    #expect(runs.contains { $0.code && !$0.cloze && $0.text == "{{code}}" })
    #expect(runs.allSatisfy { !($0.cloze && $0.text.contains("a^")) })

    let html = BoardInlineMarkdown.html("Focus on {{entropy}} in $E={{mc^2}}$")
    #expect(html.contains("<mark class=\"atlas-cloze\">entropy</mark>"))
    #expect(!html.contains("<mark class=\"atlas-cloze\">mc^2</mark>"))

    let parser = WrittenParser(labels: "var atlasLabels = {};")
    let blocks = try parser.parse("Focus on {{entropy}} and `{{raw}}` and $a^{{2}}$")
    let rendered = blocks.map(\.html).joined(separator: "\n")
    #expect(rendered.contains("<mark class=\"atlas-cloze\">entropy</mark>"))
    #expect(!rendered.contains("<mark class=\"atlas-cloze\">raw</mark>"))
  }

  @Test func alreadySparkedCrossBoardBridgeRetiresFromRadar() throws {
    let (store, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try store.quickCaptureCard(title: "Leaves", body: "diffusion transport", at: .zero)
    let remoteID = try store.createCanvasView(title: "Ocean").id
    let remote = store.canvas(remoteID)
    let b = try remote.quickCaptureCard(title: "Reef", body: "diffusion transport", at: .zero)

    let before = try store.atlasGraphSnapshot()
    #expect(before.bridgePairs.contains {
      Set([$0.left.cardID, $0.right.cardID]) == [a.id, b.id]
    })

    // Spark a synthesis card on the main board that links both Leaves and Ocean/Reef (2 hops apart).
    _ = try store.quickCaptureCard(
      title: "Analogy Synthesis",
      body: "Bridges [[Leaves]] and [[Ocean/Reef]]",
      at: CGPoint(x: 240, y: 0)
    )
    let after = try store.atlasGraphSnapshot()
    #expect(!after.bridgePairs.contains {
      Set([$0.left.cardID, $0.right.cardID]) == [a.id, b.id]
    })
  }

  @Test func deletingCanvasPrunesItsRecallCards() throws {
    let (store, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let local = try store.quickCaptureCard(title: "Local", body: "{{stay}}", at: .zero)
    try store.lockCardForRecall(placementID: local.id)

    let tempID = try store.createCanvasView(title: "Temp Board").id
    let temp = store.canvas(tempID)
    let tempCard = try temp.quickCaptureCard(title: "Temp Card", body: "{{ephemeral}}", at: .zero)
    try temp.lockCardForRecall(placementID: tempCard.id)

    #expect(try store.recallCards().count == 2)
    try store.deleteCanvasView(id: tempID)
    let remaining = try store.recallCards()
    #expect(remaining.count == 1)
    #expect(remaining.first?.placementID == local.id)
  }

  @Test func dailyJournalQualifiesCrossBoardDueRecallLinks() throws {
    let (store, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let local = try store.quickCaptureCard(title: "Local Note", body: "{{alpha}}", at: .zero)
    try store.lockCardForRecall(placementID: local.id)

    let remoteID = try store.createCanvasView(title: "Physics").id
    let remote = store.canvas(remoteID)
    let remoteCard = try remote.quickCaptureCard(title: "Wave Equation", body: "{{beta}}", at: .zero)
    try remote.lockCardForRecall(placementID: remoteCard.id)

    let journal = try store.openOrCreateDailyJournal(date: Date(), isChinese: false)
    let body = try #require(try store.boardCards()[journal.entry.target]?.body)
    #expect(body.contains("[[Local Note]]"))
    #expect(body.contains("[[Physics/Wave Equation|Wave Equation]]"))
  }
}
