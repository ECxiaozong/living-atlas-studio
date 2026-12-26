import AppKit
import CoreText
import PDFKit
import Testing
@testable import AtlasCore

struct WaveR1HardeningAndTableTests {
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)

  @Test func unlockedExcerptMetadataAndDocumentDeduplication() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let url = root.appendingPathComponent("text.pdf")
    var rect = CGRect(x: 0, y: 0, width: 500, height: 500)
    let context = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    context.beginPDFPage(nil)
    context.textPosition = CGPoint(x: 60, y: 200)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Tides",
      attributes: [.font: NSFont.systemFont(ofSize: 18)])), context)
    context.endPDFPage()
    context.closePDF()
    let doc = try #require(PDFDocument(url: url))
    doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Ocean Dynamics",
      PDFDocumentAttribute.authorAttribute: "Ada Chen",
      PDFDocumentAttribute.creationDateAttribute: try Date("2020-07-05T12:00:00Z", strategy: .iso8601)]
    let encrypted = root.appendingPathComponent("protected.pdf")
    try #require(doc.write(to: encrypted, withOptions: [.userPasswordOption: "test", .ownerPasswordOption: "owner"]))
    try #require(PDFDocument(url: encrypted)?.isLocked == true)
    let file = try store.importPDF(at: encrypted, password: "test", deferPlacement: true)
    let unlocked = try store.readablePDF(file)
    let saved = try #require(unlocked.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date)
    let hit = try #require(unlocked.findString("Tides", withOptions: []).first)
    let anchor = try PDFAnchor.capture(hit, document: unlocked, versionID: file.versionID)
    for _ in 0..<2 { _ = try store.createPDFExcerptCard(documentID: file.id, anchor: anchor, at: .zero) }
    let sources = try store.academicCitationSources()
    try #require(sources.count == 1)
    #expect(sources[0].id == file.id && sources[0].kind == .pdf)
    #expect(sources[0].title == "Ocean Dynamics" && sources[0].authors == ["Ada Chen"])
    #expect(sources[0].year == String(Calendar(identifier: .gregorian).component(.year, from: saved)))
    try store.placeLibraryItem(id: file.id, kind: "document")
    #expect(try store.academicCitationSources().count == 1)
    let other = store.canvas(try store.createCanvasView(title: "Extra").id)
    try other.quickCaptureCard(title: "Extra note", body: "", at: .zero)
    #expect(try store.academicCitationSources(boardOnly: false).count == 2)
  }

  @Test func renamedJournalKeepsIdentityAndTitleOnAppend() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let stamp = "2026-12-26T08:00:00Z"
    let day = try Date(stamp, strategy: .iso8601)
    let first = try store.openOrCreateDailyJournal(date: day, isChinese: false)
    let title = "2026-12-26 — Sprint Review"
    let body = try #require(try store.boardCard(target: first.entry.target)?.body)
    try store.editBoardCard(first.entry, title: title, body: body)
    let capture = GlobalInboxNote(id: "new", title: nil, body: "Finish", tags: [], images: [],
      createdAt: stamp, updatedAt: stamp, pinned: false, archivedTo: nil)
    let second = try store.openOrCreateDailyJournal(date: day, captures: [capture], isChinese: true)
    #expect(!second.created && second.appendedCount == 1 && second.entry.id == first.entry.id)
    let cards = try store.boardCards()
    #expect(cards.count == 1 && cards[first.entry.target]?.title == title)
    try store.editBoardCard(first.entry, title: "Sprint", body: body)
    #expect(try store.openOrCreateDailyJournal(date: day, isChinese: true).entry.id == first.entry.id)
  }

  @Test func sortingFilteringAndColumns() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let later = try store.createMapRegion(title: "Later", frame: CGRect(x: 0, y: 700, width: 500, height: 400))
    let first = try store.createMapRegion(title: "First", frame: CGRect(x: 0, y: 0, width: 500, height: 400))
    let a = try store.quickCaptureCard(title: "Zulu", body: "one two", regionID: first, reviewKind: .todo, at: .zero)
    try store.editBoardCard(a, title: "Zulu", body: "one two", tags: [.init("待确认", .ochre), .init("Ocean", .sage)])
    let b = try store.quickCaptureCard(title: "Alpha", body: "one", status: .init("风险", .terracotta), regionID: later, at: .zero)
    let c = try store.quickCaptureCard(title: "Alpha", body: "", at: .zero)
    let regions = try store.canvasRegions()
    let rows = BoardTableProjection.rows(entries: try store.atlasMap().entries, regions: regions, cards: try store.boardCards(),
      linkCounts: [a.id: 1, b.id: 2], marks: try store.boardReviewMarks(), title: { $0.target }, body: { _ in "" })
    let row = try #require(rows.first { $0.id == a.id })
    #expect(row.wordCount == 2 && row.unresolvedReviewCount == 1 && row.customTags == ["Ocean"])
    func sorted(_ key: BoardTableSort, _ asc: Bool, _ input: [BoardTableRow]) -> [String] {
      BoardTableProjection.filterAndSort(input, query: "", statusFilter: nil, tagFilter: nil, sort: key, ascending: asc).map(\.id)
    }
    let ties = [b.id, c.id].sorted() + [a.id]
    let expected: [BoardTableSort: [String]] = [.title: ties, .status: [a.id, b.id, c.id], .region: [c.id, a.id, b.id],
      .links: [c.id, a.id, b.id], .reviews: ties, .words: [c.id, b.id, a.id]]
    for key in BoardTableSort.allCases {
      let ids = sorted(key, true, rows)
      #expect(ids == expected[key])
      #expect(ids == sorted(key, true, rows.reversed()))
      #expect(sorted(key, false, rows) == Array(ids.reversed()))
    }
    let matches = BoardTableProjection.filterAndSort(rows, query: "fiRST", statusFilter: "待定", tagFilter: "ocean",
      sort: .title, ascending: true)
    #expect(matches == [row])
    let status = BoardTableProjection.kanbanColumns(from: rows, regions: regions, grouping: .byStatus, unclassifiedLabel: "-")
    #expect(status.map(\.statusName) == ["待定", "核心", "风险", "已定稿", "砍项", nil])
    #expect(status.map { $0.rows.map(\.id) } == [[a.id], [], [b.id], [], [], [c.id]])
    let groups = BoardTableProjection.kanbanColumns(from: rows, regions: regions, grouping: .byRegion, unclassifiedLabel: "-")
    #expect(groups.map(\.regionID) == [first, later, nil])
    #expect(groups.map { $0.rows.map(\.id) } == [[a.id], [b.id], [c.id]])
  }

  @Test func atomicRegionAndStatusReplay() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let region = try store.createMapRegion(title: "Research", frame: CGRect(x: 600, y: 200, width: 450, height: 500))
    let card = try store.quickCaptureCard(title: "A", body: "", at: .zero)
    let original = try store.atlasMap().entries
    try store.assignPlacementRegion(placementID: card.id, regionID: region)
    #expect(try store.atlasMap().entries.first?.regionID == region)
    try #require(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().entries == original)
    try #require(try store.replayMapEdit(redo: true))
    try store.assignPlacementRegion(placementID: card.id, regionID: nil)
    #expect(try store.atlasMap().entries.first?.regionID == nil)
    try #require(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().entries.first?.regionID == region)
    let second = try store.quickCaptureCard(title: "B", body: "", at: .zero)
    try store.editBoardCard(second, title: "B", body: "", tags: [.init("风险", .terracotta), .init("Keep", .sage)])
    let ids = [card.id, second.id]
    try store.replaceBoardStatusTag(placementIDs: ids, status: "核心", exclusive: true)
    #expect(try store.atlasMap().entries.allSatisfy { $0.primaryStatusTag?.name == "核心" })
    try store.replaceBoardStatusTag(placementIDs: ids, status: nil)
    #expect(try store.atlasMap().entries.allSatisfy { $0.primaryStatusTag == nil })
    #expect(try store.atlasMap().entries.first { $0.id == second.id }?.placementTags.map(\.name) == ["Keep"])
    try #require(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().entries.allSatisfy { $0.primaryStatusTag?.name == "核心" })
  }
}
