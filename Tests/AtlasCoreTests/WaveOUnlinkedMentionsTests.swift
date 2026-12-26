import Foundation
import Testing
@testable import AtlasCore

struct WaveOUnlinkedMentionsTests {
  private func withStore(_ run: (AtlasStore) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try run(AtlasStore(directory: root))
  }

  @Test func meaningfulTitlesAndProtectedMarkdown() throws {
    try withStore { store in
      let tide = try store.quickCaptureCard(title: "**潮汐**", body: "了解潮汐", at: .zero)
      let moon = try store.quickCaptureCard(title: "Moon", body: "Moon", at: .zero)
      let skip = ["A", "1", "Map", "浪", "笔记", "Note", "未命名卡片", "Untitled", "a b 3"]
      let short = try skip.map { try store.quickCaptureCard(title: $0, body: "", at: .zero) }
      try store.quickCaptureCard(title: "Protected", body: """
        [[Moon]] [[Other|潮汐]] `潮汐` ``Moon``
        [link](assets/Moon/潮汐) https://host/Moon HTTP://host/潮汐
        Moonlight halfMoon Moon_7
        ```swift
        Moon 潮汐
        ```
        ~~~
        Moon 潮汐
        ~~~
        """, at: .zero)
      let text = "🌕 see mOOn, 观察潮汐变化。Moon 潮汐 " + skip.joined(separator: " ") + String(repeating: " ...", count: 50)
      let source = try store.quickCaptureCard(title: "Observations", body: text, at: .zero)
      for target in short {
        #expect(try store.cardGraphSummary(cardID: target.id).unlinkedMentions.isEmpty)
      }
      let chinese = try store.cardGraphSummary(cardID: tide.id).unlinkedMentions
      #expect(chinese.map(\.sourceCardID) == [source.id])
      let latin = try store.cardGraphSummary(cardID: moon.id).unlinkedMentions
      #expect(latin.map(\.sourceCardID) == [source.id])
      let hit = try #require(latin.first)
      #expect(hit.id == "\(store.canvasID):\(source.id):7")
      #expect(hit.matchedText == "mOOn" && hit.snippet.contains("see mOOn") && hit.snippet.count <= 90)
    }
  }

  @Test func exactEditReloadAndUndoAcrossBoards() throws {
    try withStore { store in
      try store.renameCanvasView(id: store.canvasID, title: "Research")
      let target = try store.quickCaptureCard(title: "Tides", body: "", at: .zero)
      let other = store.canvas(try store.createCanvasView(title: "Log").id)
      try other.quickCaptureCard(title: "Tides", body: "", at: .zero)
      for sourceStore in [store, other] {
        let local = store.canvasID == sourceStore.canvasID
        let prefix = "🌊 `Tides` [link](Tides)\n  "
        let original = prefix + "tides!\n"
        let source = try sourceStore.quickCaptureCard(title: "Field", body: original, at: .zero)
        func graph() throws -> BoardCardGraphSummary { try store.cardGraphSummary(cardID: target.id) }
        let hit = try #require(try graph().unlinkedMentions.first { $0.sourceCardID == source.id })
        #expect(hit.isCurrentCanvas == local)
        try store.linkUnlinkedMention(mention: hit, targetTitle: "Tides")
        let expected = local ? "[[Tides]]" : "[[Research/Tides|Tides]]"
        #expect(try sourceStore.boardCard(target: source.target)?.body == prefix + expected + "!\n")
        #expect(try graph().backlinks.map(\.sourceCardID) == [source.id])
        #expect(try !graph().unlinkedMentions.contains(hit))
        #expect(throws: AtlasStoreError.self) { try store.linkUnlinkedMention(mention: hit, targetTitle: "Tides") }
        #expect(try store.replayMapEdit(redo: false))
        #expect(try sourceStore.boardCard(target: source.target)?.body == original)
        #expect(try graph().backlinks.isEmpty)
        #expect(try graph().unlinkedMentions.contains(hit))
      }
    }
  }

  @Test func markdownDraftAndPublishedDocumentRemainUndoable() throws {
    try withStore { store in
      let target = try store.quickCaptureCard(title: "潮汐", body: "", at: .zero)
      let text = "观测潮汐。"
      let item = try store.createWriting(.markdown, initialText: text)
      for published in [false, true] {
        if published {
          let current = try store.writing(id: item.id)
          _ = try store.publishWriting(current, blocks: [.init(kind: "paragraph", start: 0, end: text.count, text: text)])
        }
        let hit = try #require(try store.cardGraphSummary(cardID: target.id).unlinkedMentions.first)
        try store.linkUnlinkedMention(mention: hit, targetTitle: "潮汐")
        #expect(try store.writing(id: item.id).draft == "观测[[潮汐]]。")
        #expect(try store.cardGraphSummary(cardID: target.id).backlinks.count == 1)
        #expect(try store.replayMapEdit(redo: false))
        #expect(try store.writing(id: item.id).draft == (published ? nil : text))
        #expect(try store.replayMapEdit(redo: true))
        #expect(try store.writing(id: item.id).draft == "观测[[潮汐]]。")
        #expect(try store.replayMapEdit(redo: false))
      }
    }
  }

  @Test func discoveryPrioritizesLocalAndLimitsResultsWithoutChangingIndex() throws {
    try withStore { store in
      let other = store.canvas(try store.createCanvasView(title: "Logs").id)
      for i in 0..<21 {
        try other.quickCaptureCard(title: "Report \(i)", body: "Moon Moon", at: .zero)
      }
      let target = try store.quickCaptureCard(title: "Moon", body: "Moon", at: .zero)
      let local = try store.quickCaptureCard(title: "Local", body: "Moon", at: .zero)
      let hits = try store.cardGraphSummary(cardID: target.id).unlinkedMentions
      #expect(hits.count == 20)
      #expect(hits.first?.sourceCardID == local.id)
      #expect(Set(hits.map(\.sourceCardID)).count == 20)
      #expect(try store.boardConnectionIndex().backlinks.isEmpty)
    }
  }

  @Test func staleEditsLeaveSourceAndHistoryIntact() throws {
    try withStore { store in
      let target = try store.quickCaptureCard(title: "Moon", body: "", at: .zero)
      let note = try store.quickCaptureCard(title: "Log", body: "Moon and stars", at: .zero)
      let hit = try #require(try store.cardGraphSummary(cardID: target.id).unlinkedMentions.first)
      try store.editBoardCard(note, title: "Log", body: "Moon and planets")
      let batch = try store.latestCanvasEditID()
      #expect(throws: AtlasStoreError.self) { try store.linkUnlinkedMention(mention: hit, targetTitle: "Moon") }
      #expect(try store.latestCanvasEditID() == batch)
      #expect(try store.boardCard(target: note.target)?.body == "Moon and planets")
    }
  }
}
