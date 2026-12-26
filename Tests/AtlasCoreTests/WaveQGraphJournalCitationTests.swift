import Foundation
import Testing
@testable import AtlasCore

struct WaveQGraphJournalCitationTests {
  private var calendar: Calendar {
    var result = Calendar(identifier: .gregorian)
    result.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    return result
  }

  private func note(_ id: String, _ day: Int = 26) -> GlobalInboxNote {
    let stamp = "2026-12-\(day)T08:15:00Z"
    return .init(id: id, title: nil, body: "Capture \(id)", tags: ["field"], images: [],
      createdAt: stamp, updatedAt: stamp, pinned: false, archivedTo: nil)
  }

  @Test func mixedGraphCyclesAndIsolation() {
    let entries = ["a", "b", "c", "d", "e"].map {
      MapEntry(id: $0, kind: "content", target: "t" + $0, x: 0, y: 0, expanded: false)
    }
    let defaults = Dictionary(uniqueKeysWithValues: entries.map { ($0.target, $0) })
    let edge = MapEdge(id: "ab", from: "ta", to: "tb", label: "Related", explanation: "",
      relationKind: .related_to, directed: false, history: false)
    func graph(_ id: String, _ depth: Int) -> BoardNeighborhoodResult {
      BoardNeighborhood.compute(rootID: id, depth: depth, entries: entries, edges: [edge],
        endpoints: defaults, titles: { $0.target }, wikiLinksByCard: ["c": ["b", "d"], "d": ["a"], "a": ["a", "remote"]])
    }
    let one = graph("a", 0), two = graph("a", 3)
    #expect(one.depth == 1 && one.hop1 == ["b", "d"] && one.hop2.isEmpty)
    #expect(two.depth == 2 && two.hop2 == ["c"] && two.edges.count == 4)
    #expect(two.nodes.map(\.id) == ["a", "b", "d", "c"])
    #expect(two.nodes[1].relationLabel == "Related" && two.nodes[2].isBacklink)
    #expect(graph("e", 2).includedIDs == ["e"])
    #expect(two == graph("a", 2))
  }

  @Test func chronologicalBucketsAndIntensity() throws {
    let now = try Date("2026-12-26T10:00:00Z", strategy: .iso8601)
    let captures = [note("a", 24), note("b", 25), note("c", 25), note("d"), note("e"), note("f"), note("g")]
    let buckets = GlobalInboxTimeline.buckets(for: captures, now: now, calendar: calendar)
    #expect(buckets.count == 30 && buckets.first?.id == "2026-11-27" && buckets.last?.id == "2026-12-26")
    #expect(buckets.suffix(4).map(\.intensity) == [0, 1, 2, 3])
    #expect(buckets.suffix(4).map(\.count) == [0, 1, 2, 4])
    #expect(GlobalInboxTimeline.notes(in: captures, onDayKey: "2026-12-25", calendar: calendar).map(\.id) == ["b", "c"])
    #expect(GlobalInboxTimeline.buckets(for: captures, days: 0).isEmpty)
  }

  @Test func journalReusesAndAppendsOnlyFreshIDs() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let now = try Date("2026-12-26T10:00:00Z", strategy: .iso8601)
    let a = note("alpha"), b = note("beta")
    let first = try store.openOrCreateDailyJournal(date: now, captures: [a, a, note("old", 25)], isChinese: false, calendar: calendar)
    #expect(first.created && first.appendedCount == 1 && first.entry.board?.pinnedByUser == true)
    #expect(first.entry.board?.tags.first?.name == "journal")
    var changed = a
    changed.body = "Edited"
    let second = try store.openOrCreateDailyJournal(date: now, captures: [changed, b], isChinese: false, calendar: calendar)
    #expect(!second.created && second.appendedCount == 1 && second.entry.id == first.entry.id)
    let batch = try store.latestCanvasEditID()
    let third = try store.openOrCreateDailyJournal(date: now, captures: [a, b], isChinese: true, calendar: calendar)
    #expect(third.appendedCount == 0)
    #expect(try store.latestCanvasEditID() == batch)
    let card = try #require(try store.boardCard(target: first.entry.target))
    #expect(card.title == "2026-12-26" && card.body.contains("16:15 · Capture alpha #field"))
    #expect(!BoardInlineMarkdown.plainText(card.body).contains("inbox:alpha"))
    #expect(card.body.contains("## Today's Captures") && card.body.contains("## Connections & Reflections"))
    #expect(card.body.components(separatedBy: "inbox:alpha").count == 2)
    #expect(card.body.contains("Capture beta") && !card.body.contains("Edited") && !card.body.contains("old"))
    #expect(try store.atlasMap().entries.count == 1)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.boardCard(target: first.entry.target)?.body.contains("Capture beta") == false)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().entries.isEmpty)
  }

  @Test func citationStylesEscapingAndKeys() {
    let source = AcademicCitationSource(id: "1", kind: .web, title: "Field Guide", authors: ["Jane Smith", "Paul Doe"],
      year: "2024", url: "https://example.org", accessedDate: "2026-12-26", citeKey: "smith2024field")
    let format = AcademicCitationFormatter.format
    #expect(format(source, .apa) == "Smith, J., & Doe, P. (2024). Field Guide. https://example.org")
    #expect(format(source, .mla) == "Smith, Jane and Paul Doe. “Field Guide.” 2024, https://example.org. Accessed 26 Dec 2026.")
    #expect(format(source, .chicago) == "Smith, Jane and Paul Doe. “Field Guide.” 2024. Accessed December 26, 2026. https://example.org.")
    let article = AcademicCitationSource(id: "2", kind: .pdf, title: "Tides", authors: ["Jane Smith"],
      year: "2024", citeKey: "smith2024tides", journal: "Ocean Science")
    #expect(format(article, .bibtex).hasPrefix("@article{smith2024tides,"))
    let bib = format(source, .bibtex)
    #expect(bib.hasPrefix("@online{smith2024field,") && bib.contains("author = {Jane Smith and Paul Doe}"))
    #expect(bib.contains("urldate = {2026-12-26}") && bib.hasSuffix("\n}"))
    #expect(AcademicCitationFormatter.escapeBibTeX(#"\&%$#_{}"#) == ##"\textbackslash{}\&\%\$\#\_\{\}"##)
    var keys = Set<String>()
    let generated = (0..<3).map { _ in
      AcademicCitationFormatter.makeCiteKey(authors: ["Jane Smith"], year: "2024", title: "", existing: &keys)
    }
    #expect(generated == ["smith2024", "smith2024a", "smith2024b"])
    let key = AcademicCitationFormatter.makeCiteKey(authors: ["Ashish Vaswani"], year: "2017",
      title: "Attention Is All You Need", existing: &keys)
    #expect(key == "vaswani2017attention")
  }
}
