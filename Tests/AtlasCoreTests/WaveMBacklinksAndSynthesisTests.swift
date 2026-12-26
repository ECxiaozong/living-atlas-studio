import Foundation
import Testing
@testable import AtlasCore

struct WaveMBacklinksAndSynthesisTests {
  private func withStore(_ work: (AtlasStore) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try work(AtlasStore(directory: root))
  }

  @Test func localAndRemoteCitationsAreDistinctFromExplicitEdgesAndPresence() throws {
    try withStore { store in
      try store.renameCanvasView(id: store.canvasID, title: "Research")
      let target = try store.quickCaptureCard(title: "Tides", body: "[[Tides]]", at: .zero)
      let note = try store.quickCaptureCard(title: "Local", body: "🌊 See [[Tides|chart]]\nthen [[Tides]]", at: .zero)
      try store.connectCards(fromCardID: note.id, toCardID: target.id)
      let canvas = try store.createCanvasView(title: "Archive")
      let remote = store.canvas(canvas.id)
      let copy = try remote.placeLibraryItem(id: target.target, kind: target.kind)
      let body = String(repeating: "ocean ", count: 30) + "before [[Research/Tides|waves]] after\n" + String(repeating: "x", count: 90)
      let citation = try remote.quickCaptureCard(title: "Remote", body: body, at: .zero)
      try remote.quickCaptureCard(title: "Syntax", body: "`[[Tides]]` or \\[[Tides]]\n```\n[[Tides]]\n```", at: .zero)
      let plain = try remote.quickCaptureCard(title: "Remote plain", body: "Look at [[Tides]]", at: .zero)
      let graph = try store.cardGraphSummary(cardID: target.id)
      #expect(graph.links.count == 1)
      #expect(graph.backlinks.count == 3)
      let local = try #require(graph.backlinks.first { $0.isCurrentCanvas })
      #expect(local.id == "\(store.canvasID):\(note.id):6")
      #expect(local.snippet == "🌊 See [[Tides|chart]] then [[Tides]]")
      let foreign = try #require(graph.backlinks.first { $0.sourceCardID == citation.id })
      #expect(foreign.sourceCanvasTitle == "Archive" && foreign.sourceCanvasID == canvas.id)
      #expect(!foreign.isCurrentCanvas && foreign.sourceCardTitle == "Remote")
      #expect(foreign.snippet.contains("before [[Research/Tides|waves]] after"))
      #expect(foreign.snippet.count <= 104 && !foreign.snippet.contains("\n"))
      #expect(graph.backlinks.contains { $0.sourceCardID == plain.id })
      #expect(graph.otherBoards.map(\.id) == ["\(canvas.id):\(copy.id)"])
      let counts = try store.boardConnectionCounts()
      #expect(counts[target.id] == 5 && counts[note.id] == 1)
      #expect(try store.crossBoardWikiTargets().contains { $0.cardID == citation.id && $0.title == "Remote" })
      #expect(try store.cardGraphSummary(cardID: target.id) == graph)
    }
  }

  @Test func sameTitleUsesSourceBoardUnlessQualifiedAndDocumentPresenceIsPerBoard() throws {
    try withStore { store in
      try store.renameCanvasView(id: store.canvasID, title: "A")
      let target = try store.quickCaptureCard(title: "Moon", body: "", at: .zero)
      let document = try store.createWriting(.markdown, initialText: "Notes on [[Moon]]")
      let original = try #require(try store.atlasMap().entries.first { $0.target == document.id })
      let other = store.canvas(try store.createCanvasView(title: "B").id)
      try other.quickCaptureCard(title: "Moon", body: "", at: .zero)
      try other.quickCaptureCard(title: "Local to B", body: "[[Moon]]", at: .zero)
      let qualified = try other.quickCaptureCard(title: "Specific", body: "[[A/Moon]]", at: .zero)
      let copy = try other.placeLibraryItem(id: document.id, kind: original.kind)
      try other.placeLibraryItem(id: document.id, kind: original.kind)
      let presence = try store.cardGraphSummary(cardID: original.id).otherBoards
      #expect(presence.map(\.placementID) == [copy.id])
      let graph = try store.cardGraphSummary(cardID: target.id)
      #expect(Set(graph.backlinks.map(\.sourceCardID)) == [qualified.id, original.id])
    }
  }

  @Test func customEvidenceAndUndoableRevisionKeepSourcesAndRejectStaleStreams() throws {
    try withStore { store in
      let a = try store.quickCaptureCard(title: "Gauge", body: "Other. Depth reached 8.5m.", at: .zero)
      let b = try store.quickCaptureCard(title: "Dock", body: "Depth reached 9m.", at: .zero)
      let ids = [a.id, b.id]
      let sources = try store.synthesisSources(for: ids)
      let question = "Which depth was greater?"
      let profile = try ProviderProfile(address: "http://localhost:8888", model: "test")
      for chinese in [true, false] {
        let request = try BoardSynthesisBuilder.prepare(profile: profile, sources: sources, intent: .actions,
          customInstruction: question, isChinese: chinese)
        #expect(request.question.contains(question) && request.question.contains("[["))
        #expect(request.materials.count == 2)
        let md = BoardSynthesisBuilder.offlineMarkdown(sources: sources, intent: .actions,
          customInstruction: question, isChinese: chinese)
        #expect(md.hasPrefix("## " + question) && md.contains("[[Gauge]]") && md.contains("[[Dock]]"))
        #expect(md.contains("Depth reached 8.5m") && !md.contains("Other.") && !md.contains("- [ ]"))
      }
      let entry = try store.createSynthesisCard(sourceIDs: ids + ids, intent: .brief, title: question,
        body: "Initial", customInstruction: "  " + question)
      let batch = try #require(try store.latestCanvasEditID())
      func saved() throws -> BoardSynthesisMeta? {
        try store.atlasMap().entries.first { $0.id == entry.id }?.board?.synthesisMeta
      }
      let initial = BoardSynthesisMeta(sourceIDs: ids, intent: .brief, customInstruction: question)
      #expect(try saved() == initial)
      let links = try store.listCardLinks(cardID: entry.id)
      let revised = try store.resynthesizeCard(cardID: entry.id, intent: .actions, body: "Offline")
      #expect(revised.id == entry.id && revised.target == entry.target)
      #expect(try saved() == .init(sourceIDs: ids, intent: .actions))
      #expect(throws: AtlasStoreError.self) {
        try store.updateSynthesisCardBody(cardID: entry.id, body: "Stale", expectedBatchID: batch)
      }
      try store.updateSynthesisCardBody(cardID: entry.id, body: "Final")
      #expect(try store.listCardLinks(cardID: entry.id).map(\.id) == links.map(\.id))
      #expect(try store.replayMapEdit(redo: false))
      #expect(try saved() == initial)
      #expect(try store.boardCard(target: entry.target)?.body == "Initial")
      #expect(try store.replayMapEdit(redo: true))
      #expect(try store.boardCard(target: entry.target)?.body == "Final")
      #expect(try saved()?.intent == .actions)
    }
  }
}
