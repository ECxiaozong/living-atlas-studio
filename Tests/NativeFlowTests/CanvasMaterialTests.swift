import AtlasCore
import Foundation
import PDFKit
import Testing

@testable import LivingAtlas

@MainActor struct CanvasMaterialTests {
  @Test func mixedQuestionKeepsThreeFrozenPassagesAndNeverAcquiresAParentBranch() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let profile = try ProviderProfile(address: "http://127.0.0.1:19468", model: "canvas-replay")
    let pdfQuote = "进程结束后，ViewModel 中的对象也随之释放。"
    let noteQuote = "只保留查询条件。"
    let answerQuote = "🚀结果应重新查询。"
    let unrelated = "这部分讨论不在本题的材料之内。"
    let question = "结合三处材料，恢复时应保留什么？"
    let original: String
    let turn: String
    let body: Data
    let citations: [CanvasCitation]
    do {
      let s = try AtlasStore(directory: url)
      let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
      let file = try s.importPDF(
        at: project.appendingPathComponent("验证/原文与当前追问/同内容复评/进程恢复实验手册.pdf"))
      let doc = try s.readablePDF(file)
      let selection = try #require(doc.findString(pdfQuote, withOptions: []).first)
      let anchor = try PDFAnchor.capture(selection, document: doc, versionID: file.versionID)
      let note = "# 恢复笔记\n\n" + noteQuote
      let item = try s.publishWriting(
        s.saveWritingDraft(s.createWriting(.markdown), body: note),
        blocks: WrittenMarkdown.parse(note).blocks.map(\.content))
      let v1 = try #require(item.currentVersionID)
      let passage = WritingSelection(
        block: 1, start: 0, end: noteQuote.unicodeScalars.count, quote: noteQuote)
      let md = CanvasMaterial.markdown(version: v1, selection: [passage])
      let ancestor = try s.start(question: "上一个话题")
      _ = try s.append(unrelated, to: ancestor.id)
      _ = try s.finish(ancestor.id, status: .completed)
      let parent = try s.start(question: "如何刷新？", following: ancestor.id)
      _ = try s.append(answerQuote, to: parent.id)
      let excerpt = try AnswerExcerpt(
        runID: parent.id, body: answerQuote, start: 0, end: answerQuote.unicodeScalars.count)
      var draft = try s.beginCanvasQuestion(x: 424, y: 160)
      draft = try s.addCanvasMaterial(.pdf(anchor), to: draft)
      #expect(throws: (any Error).self) { try s.addCanvasMaterial(.pdf(anchor), to: draft) }
      let first = draft
      draft = try s.addCanvasMaterial(md, to: draft)
      #expect(throws: (any Error).self) { try s.addCanvasMaterial(.answer(excerpt), to: first) }
      draft = try s.removeCanvasMaterial(try #require(draft.citations.last?.id), from: draft)
      #expect(draft.citations.count == 1)
      draft = try s.addCanvasMaterial(md, to: draft)
      draft = try s.addCanvasMaterial(.answer(excerpt), to: draft)
      #expect(throws: (any Error).self) { try s.addCanvasMaterial(.answer(excerpt), to: draft) }
      _ = try s.append("这里是选句后才到达的新输出。", to: parent.id)
      _ = try s.finish(parent.id, status: .completed)
      let revised = "# 修订\n\n这个段落后来改写了。"
      _ = try s.publishWriting(
        s.saveWritingDraft(item, body: revised),
        blocks: WrittenMarkdown.parse(revised).blocks.map(\.content))
      let region = try s.createMapRegion(
        title: "查询恢复", frame: .init(x: 10, y: 10, width: 500, height: 400))
      let topic = try #require(try s.canvasRegions().first { $0.id == region }?.topicID)
      draft = try s.setCanvasTopic(draft, topicID: topic)
      draft = try s.editCanvasQuestion(draft, text: question)
      #expect(draft.regionID == nil && draft.referenceID == nil)
      citations = draft.citations
      #expect(citations.map(\.kind) == [.pdf, .markdown, .answer])
      try s.setContextSettings(.init(includePath: true, inputBudget: 1))
      #expect(throws: (any Error).self) {
        try s.start(question: question, requestProfile: profile, canvas: draft)
      }
      #expect(try s.canvasDrafts() == [draft])
      try s.setContextSettings(.init(includePath: true, inputBudget: 16000))
      let run = try s.start(question: question, requestProfile: profile, canvas: draft)
      original = run.id
      turn = run.turnID
      #expect(
        run.extraCitationCount == 3 && run.parentRunID == nil && run.sourceReferenceID == nil
          && run.anchor == nil)
      let map = try s.atlasMap()
      #expect(!map.edges.contains { $0.to == turn })
      let entry = try #require(map.entries.first { $0.target == turn })
      #expect(try s.topicIDsForPlacement(entry.id) == [topic])
      body = try s.frozenBody(for: original)
      let manifest = try #require(try s.materialManifest(original))
      let json = try #require(
        JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any])
      let entries = try #require(json["materials"] as? [[String: Any]])
      #expect(
        entries.compactMap { $0["selection_kind"] as? String } == [
          "explicit", "explicit", "explicit",
        ])
      #expect(
        entries.compactMap { ($0["source"] as? [String: Any])?["version_id"] as? String }
          == citations.map(\.versionID))
      #expect(
        entries.compactMap { ($0["provided"] as? [String: Any])?["text"] as? String } == [
          pdfQuote, noteQuote, answerQuote,
        ])
      #expect(!String(decoding: body, as: UTF8.self).contains(unrelated))
      let branch = try s.beginCanvasQuestion(x: 30, y: 60, excerpt: excerpt)
      let enriched = try s.addCanvasMaterial(.pdf(anchor), to: branch)
      let withText = try s.editCanvasQuestion(enriched, text: "保留实际父问题")
      let child = try s.start(
        question: withText.text, referenceID: withText.referenceID, requestProfile: profile,
        canvas: withText)
      #expect(
        child.parentRunID == parent.id && child.extraCitationCount == 1 && child.anchor == nil)
      _ = try s.finish(original, status: .cancelled)
    }
    let opened = try AtlasStore(directory: url)
    #expect(try opened.canvasCitations(forTurn: turn) == citations)
    let anchored = try #require(try opened.canvasPDFAnchor(reference: citations[0].id))
    let doc = try opened.readablePDF(opened.pdf(versionID: anchored.versionID))
    #expect(try anchored.selection(in: doc).string == pdfQuote)
    #expect(
      try opened.resolveWritingSource(citations[1].id, in: citations[1].versionID)?.first?.quote
        == noteQuote)
    let selected = try #require(try opened.canvasAnswerExcerpt(reference: citations[2].id))
    #expect(selected.body == answerQuote && selected.quote == answerQuote)
    let rerun = try opened.retry(original, requestProfile: profile)
    #expect(try opened.frozenBody(for: rerun.id) == body)
  }
}
