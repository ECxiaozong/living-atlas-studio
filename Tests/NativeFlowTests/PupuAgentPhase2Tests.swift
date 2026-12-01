import CoreText
import GRDB
import PDFKit
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct PupuAgentPhase2Tests {
  private struct DirectoryEntry: Decodable {
    let id, title, kind: String
    let total_pages, total_chars: Int?
    let on_canvas: Bool
  }

  private struct Passage: Decodable {
    let document_title: String
    let total_pages, next_page, total_chars, next_offset: Int?
    let text: String?
    let pages: [String]?
  }

  private func file(_ folder: URL, dense: Bool = false) throws -> URL {
    let url = folder.appendingPathComponent("研究样本.pdf")
    var rect = CGRect(x: 0, y: 0, width: 950, height: dense ? 8500 : 720)
    let context = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
    for page in 1...(dense ? 1 : 7) {
      context.beginPDFPage(nil)
      for i in 0..<(dense ? 400 : 1) {
        context.textPosition = CGPoint(x: 24, y: rect.maxY - 30 - CGFloat(18 * i))
        let text = "Page \(page) line \(i)" + (dense ? String(repeating: " data", count: 22) : "")
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text,
          attributes: [.init(kCTFontAttributeName as String): font])), context)
      }
      context.endPDFPage()
    }
    context.closePDF()
    return url
  }

  private func read(_ tools: PupuTools, _ id: String, _ parameters: [String: Int] = [:]) throws -> Passage {
    var fields: [String: Any] = parameters
    fields["document_id"] = id
    let args = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    let result = try tools.execute("read_document_pages", arguments: String(decoding: args, as: UTF8.self))
    if result.document?.pages != nil { #expect(result.text.utf8.count <= 24 * 1024) }
    return try JSONDecoder().decode(Passage.self, from: Data(result.text.utf8))
  }

  @Test func documentDirectoryPageNumbersAndGraphemeOffsets() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: folder)
    let pdf = try store.importPDF(at: file(folder), canvasOrigin: .zero)
    let text = "# 材料\n\n" + String(repeating: "汉👩🏽‍🔬e\u{301}🇨🇳。\n", count: 2500)
    let md = try store.importMarkdown(from: folder.appendingPathComponent("资料.md"), original: Data(text.utf8),
      blocks: WrittenMarkdown.parse(text).blocks.map(\.content))
    let draft = try store.createWriting(.idea, initialText: "一段草稿📌")
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    let list = try tools.execute("list_documents", arguments: "{}").text
    #expect(try tools.execute("list_documents", arguments: "{}").text == list)
    let records = try JSONDecoder().decode([DirectoryEntry].self, from: Data(list.utf8))
    #expect(records.map(\.id) == records.sorted { ($0.title, $0.id) < ($1.title, $1.id) }.map(\.id))
    #expect(records.count == 3)
    let article = try #require(records.first { $0.id == md.id })
    let paper = try #require(records.first { $0.id == pdf.id })
    #expect(article.total_chars == text.count && article.kind == "markdown" && !article.on_canvas)
    #expect(paper.total_pages == 7 && paper.kind == "pdf" && paper.on_canvas && paper.title == pdf.title)
    #expect(try read(tools, draft.id, ["limit": 2]).next_offset == 2)
    _ = try store.saveWritingDraft(draft, body: "另一版")
    #expect(try read(tools, draft.id, ["offset": 2]).text == "草稿📌")
    #expect(try read(PupuTools(snapshot: store.pupuSnapshot()), draft.id).text == "另一版")
    let middle = try read(tools, pdf.id, ["start_page": 2, "end_page": 3])
    #expect(middle.document_title == pdf.title && middle.total_pages == 7 && middle.next_page == 4)
    let extracted = try #require(middle.pages)
    try #require(extracted.count == 2)
    for (index, part) in extracted.enumerated() {
      #expect(part.hasPrefix(CoreL10n.Collaborator.pageMarker(index + 2) + "\n") && part.contains("Page \(index + 2) line 0"))
    }
    #expect(try read(tools, pdf.id).next_page == 6)
    #expect(try read(tools, pdf.id, ["start_page": 6]).next_page == nil)
    #expect(throws: (any Error).self) { try read(tools, pdf.id, ["start_page": 0]) }
    #expect(throws: (any Error).self) { try read(tools, pdf.id, ["start_page": 3, "end_page": 2]) }
    #expect(throws: (any Error).self) { try read(tools, md.id, ["offset": -1]) }
    var offset = 0, rebuilt = ""
    repeat {
      let passage = try read(tools, md.id, ["offset": offset, "limit": 607])
      let fragment = try #require(passage.text)
      #expect(fragment == String(text.dropFirst(offset).prefix(607)))
      #expect(passage.total_chars == text.count)
      rebuilt += fragment
      guard let next = passage.next_offset else { break }
      try #require(next == offset + 607)
      offset = next
    } while true
    #expect(Data(rebuilt.utf8) == Data(text.utf8))
    #expect(try store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
  }

  @Test func oversizedPDFPageCanResumeOnTheSamePage() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: folder)
    let pdf = try store.importPDF(at: file(folder, dense: true))
    let original = try #require(try store.readablePDF(pdf).page(at: 0)?.string)
    try #require(original.utf8.count > 24 * 1024)
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    var offset = 0, result = ""
    repeat {
      let passage = try read(tools, pdf.id, ["start_page": 1, "offset": offset])
      let part = try #require(passage.pages?.first)
      let marker = CoreL10n.Collaborator.pageMarker(1) + "\n"
      #expect(part.hasPrefix(marker))
      result += part.dropFirst(marker.count)
      guard let more = passage.next_offset else {
        #expect(passage.next_page == nil)
        break
      }
      try #require(passage.next_page == 1 && more > offset)
      offset = more
    } while true
    #expect(Data(result.utf8) == Data(original.utf8))
  }

  @Test func connectPreviewsValidateAndOneUndoRestoresTheBoard() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let domain = "LivingAtlas.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(folder, creating: true)
    let store = try #require(session.store)
    let a = try store.addBoardNote(at: .zero, body: "现象")
    let b = try store.addBoardNote(at: .init(x: 550, y: 10), body: "原因")
    let c = try store.addBoardNote(at: .init(x: 1100, y: 10), body: "影响")
    let foreign = try store.canvas(store.createCanvasView(title: "旁页").id).addBoardNote(at: .zero, body: "旁页卡片")
    let tools = try PupuTools(snapshot: store.pupuSnapshot(selected: [a.id, b.id, c.id]))
    func link(_ from: String, _ to: String, _ label: String = "因果") -> CollaboratorEdit {
      .init(op: .connect, from: from, to: to, label: label, explanation: "先核实观察记录。")
    }
    func preview(_ ops: [CollaboratorEdit], using source: PupuTools) throws -> PupuTools.Result {
      try source.execute("propose_board_edits", arguments: pupuJSON(["operations": ops]))
    }
    let ab = link(a.id, b.id)
    for invalid in [[link(a.id, a.id)], [link(a.id, foreign.id)], [link("missing", b.id)],
                    [link(a.id, b.id, String(repeating: "字", count: 41))], [ab, ab],
                    [.init(op: .connect, from: a.id, to: b.id, explanation: String(repeating: "长", count: 241))]] {
      #expect(throws: (any Error).self) { try preview(invalid, using: tools) }
    }
    let focused = try PupuTools(snapshot: store.pupuSnapshot(selected: [a.id]))
    #expect(throws: (any Error).self) { try preview([ab], using: focused) }
    let proposal = try preview([ab, link(b.id, c.id, "前置"), link(c.id, a.id, "反馈")], using: tools)
    let edits = try #require(proposal.edits), scope = try #require(proposal.scope)
    let before = try store.atlasMap()
    #expect(before.edges.isEmpty)
    let thread = session.conversation(for: store)
    let reviewed = BoardConversation.Preview(context: scope, edits: edits, selected: [0, 1])
    let message = BoardConversation.Message(user: false, text: "", proposal: reviewed)
    thread.messages = [message]
    thread.apply(session: session, store: store, messageID: message.id)
    #expect(thread.messages.first?.appliedCount == 2 && thread.error.isEmpty)
    let map = try store.atlasMap()
    #expect(map.entries == before.entries && map.edges.count == 2)
    let edge = try #require(map.edges.first { $0.label == "因果" })
    #expect(edge.fromEntrance?.id == a.id && edge.toEntrance?.id == b.id && edge.directed)
    #expect(edge.explanation == "先核实观察记录。")
    let version = try #require(edge.relationVersion)
    #expect(try store.canvasRelationSource(version: version).actorKind == "ai")
    let fresh = try PupuTools(snapshot: store.pupuSnapshot())
    #expect(throws: (any Error).self) { try preview([ab], using: fresh) }
    #expect(throws: (any Error).self) { try store.applyCollaboratorEdits(edits, in: scope) }
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.atlasMap().edges.isEmpty && store.atlasMap().entries == before.entries)
    #expect(try store.replayMapEdit(redo: true))
    #expect(try Set(store.atlasMap().edges.map(\.label)) == ["因果", "前置"])
    try store.reviseMapRelation(edge, kind: .related_to, explanation: "修订说明", reverse: true)
    let revised = try #require(try store.atlasMap().edges.first { $0.id == edge.id })
    #expect(revised.label == "因果" && revised.directed && revised.fromEntrance?.id == b.id)
  }

  @Test func readStepsAndReportedUsageAcrossTurns() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: folder)
    let pdf = try store.importPDF(at: file(folder))
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    let profile = try ProviderProfile(codexModel: "test")
    let thread = BoardConversation()
    var message = BoardConversation.Message(user: false, text: "")
    var iteration = 0
    _ = try await PupuConversation().run(question: "翻阅两页", tools: tools, profile: profile) { event in
      message.receive(event)
      if case .step(let step) = event {
        #expect(step.document?.title == pdf.title && step.document?.pages == 2...3)
      }
    } send: { _, _, report, text in
      iteration += 1
      if iteration == 1 {
        try report(RunUsage(cli: ["inputTokens": 100, "cachedInputTokens": 40]))
        try await text("{\"tool\":\"read_document_pages\",\"arguments\":{\"document_id\":\"\(pdf.id)\",\"start_page\":2,\"end_page\":3}}")
      } else {
        try report(RunUsage(cli: ["outputTokens": 16]))
        try await text("已查阅。")
      }
    }
    let first = BoardConversation.UsageSummary([message])
    #expect(first.input == 100 && first.cached == 40 && first.output == 16 && first.calls == 1)
    var second = BoardConversation.Message(user: false, text: "")
    second.receive(.usage(RunUsage(chat: ["prompt_tokens": 50])))
    let partial = BoardConversation.UsageSummary([second])
    #expect(partial.cached == nil && partial.output == nil && partial.calls == 0)
    thread.messages = [message, second]
    let total = BoardConversation.UsageSummary(thread.messages)
    #expect(total.input == 150 && total.cached == 40 && total.output == 16 && total.calls == 1)
    thread.reset()
    let empty = BoardConversation.UsageSummary(thread.messages)
    #expect(empty.input == nil && empty.cached == nil && empty.output == nil && empty.calls == 0)
  }

  @Test func newConversationCapturesCurrentOutlineWithoutPriorMessages() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try AtlasStore(directory: folder)
    let entry = try store.addBoardNote(at: .zero, body: "起稿")
    try store.editBoardCard(entry, title: "旧标题", body: "起稿")
    let profile = try ProviderProfile(address: "https://example.invalid", model: "test")
    let thread = BoardConversation()
    func request(_ question: String) async throws -> [String] {
      let tools = try PupuTools(snapshot: store.pupuSnapshot())
      thread.messages.append(.init(user: false, text: ""))
      let index = thread.messages.count - 1
      var messages = [String]()
      _ = try await thread.transcript.run(question: question, tools: tools, profile: profile,
        event: { thread.receive($0, at: index) }) { packet, _, _, text in
          let body = try #require(JSONSerialization.jsonObject(with: packet) as? [String: Any])
          let rows = try #require(body["messages"] as? [[String: Any]])
          messages = rows.filter { $0["role"] as? String == "user" }.compactMap { $0["content"] as? String }
          try await text("完成。")
        }
      return messages
    }
    #expect(try await request("先前的问题").first?.contains("旧标题") == true)
    try store.editBoardCard(entry, title: "当前标题", body: "已修订")
    thread.reset()
    let messages = try await request("重新开始")
    #expect(messages.first?.contains("当前标题") == true)
    #expect(!messages.joined().contains("旧标题") && !messages.contains("先前的问题"))
    #expect(!messages.joined().contains("[画板增量变更]"))
  }
}
