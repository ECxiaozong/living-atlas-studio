import Foundation
import Testing
import GRDB
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) @MainActor struct PupuAgentTests {
  private func args(_ id: String) throws -> String { try pupuJSON(["ids": [id]]) }

  @Test func fullTextSearchAnnotationsCanvasesAndPreview() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let body = "| 项目 | 数量 |\n|---|---|\n" + (1...600).map { "| 样本 | \($0) |" }.joined(separator: "\n") + "\n```mermaid\ngraph LR\nA-->B\n```"
    let card = try store.addBoardNote(at: .zero, body: body)
    let other = try store.addBoardNote(at: CGPoint(x: 600, y: 40), body: "另一张卡片")
    let next = try store.createCanvasView(title: "校验记录")
    let remote = store.canvas(next.id)
    let peer = try remote.addBoardNote(at: .zero, body: "另页独有内容")
    let article = "未上板文档里的紫色矿石编号"
    _ = try store.importMarkdown(from: dir.appendingPathComponent("样本.md"), original: Data(article.utf8),
      blocks: WrittenMarkdown.parse(article).blocks.map(\.content))
    let mark = try store.addBoardReviewMark(targetID: card.id, note: "核实基准值", anchor: ["x":"10","y":"20"])
    let sticker = CanvasSketchElement(kind: .text, points: [.init(x: card.x + 4, y: card.y + 6)], ink: .red, text: "红字贴纸")
    try store.appendCanvasSketch(sticker)
    let snapshot = try store.pupuSnapshot(selected: [card.id])
    let tools = PupuTools(snapshot: snapshot, searchCache: dir.appendingPathComponent("cache"))
    #expect(snapshot.outline.markdown.contains(other.id))
    #expect(snapshot.outline.markdown.contains("红字贴纸"))
    #expect(snapshot.outline.markdown.contains("批注 1"))
    #expect(snapshot.outline.markdown.contains("表格"))
    #expect(snapshot.outline.markdown.contains("Mermaid"))
    let read = try tools.execute("read_cards", arguments: args(card.id))
    let detail = try #require(JSONSerialization.jsonObject(with: Data(read.text.utf8)) as? [String: Any])
    #expect(detail["body"] as? String == body)
    #expect(try snapshot.focus()?.contains(read.text) == true)
    let search = try tools.execute("search_workspace", arguments: #"{"query":"紫色矿石","limit":4}"#)
    #expect(search.text.contains(article))
    #expect(try tools.execute("search_workspace", arguments: #"{"query":"另页独有内容"}"#).text.contains("另页独有内容"))
    let annotations = try tools.execute("list_marks_and_sketches", arguments: #"{"unresolved_only":true}"#).text
    for value in [mark.id, "核实基准值", "anchor", "targetFrame", sticker.id, "红字贴纸", "red", card.id] {
      #expect(annotations.contains(value))
    }
    #expect(try tools.execute("list_canvases", arguments: "{}").text.contains(next.id))
    let tab = try pupuJSON(["canvas_id": next.id])
    #expect(try tools.execute("read_canvas_outline", arguments: tab).text.contains(peer.id))
    #expect(try !tools.execute("list_marks_and_sketches", arguments: tab).text.contains(sticker.id))
    let before = try store.atlasMap().entries
    func proposal(_ id: String) throws -> String {
      try pupuJSON(["operations":[["op":"update","target":id,"body":"修订值"]]])
    }
    let edits = try #require(try tools.execute("propose_board_edits", arguments: proposal(card.id)).edits)
    #expect(throws: (any Error).self) { try tools.execute("propose_board_edits", arguments: proposal(other.id)) }
    #expect(try store.boardCard(target: card.target)?.body == body)
    #expect(try store.atlasMap().entries == before)
    try store.moveMapEntries([card], dx: 10, dy: 20)
    #expect(throws: (any Error).self) { try store.applyCollaboratorEdits(edits, in: snapshot.context) }
  }

  @Test func stableWirePrefixAfterMovingAndEditing() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let card = try store.addBoardNote(at: .zero, body: "初版正文")
    for responses in [false, true] {
      let profile = try responses ? ProviderProfile(subscriptionAccount: "fixture", model: "test") :
        ProviderProfile(address: "https://example.invalid", model: "test")
      var transcript = PupuConversation(), bodies = [Data]()
      for round in 1...3 {
        let entry = try #require(try store.atlasMap().entries.first { $0.id == card.id })
        if round == 2 { try store.moveMapEntries([entry], dx: 13, dy: 7) }
        if round == 3 { try store.editBoardCard(entry, title: "修订 \(responses)", body: "正文保持等长") }
        let snapshot = try store.pupuSnapshot(selected: round == 1 ? [card.id] : [])
        let result = try await transcript.run(question: "问题 \(round)", tools: .init(snapshot: snapshot),
          profile: profile, event: { _ in }) { data, _, _, delta in
            bodies.append(data)
            try await delta("回复 \(round)")
          }
        transcript = result.conversation
      }
      for i in 1..<bodies.count {
        // Compare the actual bytes up to the closing bracket of input/messages, including all prior turns.
        let suffix = responses ? "],\"instructions\":" : "],\"model\":"
        let end = try #require(bodies[i-1].range(of: Data(suffix.utf8)))
        #expect(bodies[i].starts(with: bodies[i-1][..<end.lowerBound]))
        let tail = try #require(bodies[i].range(of: Data(suffix.utf8)))
        #expect(bodies[i][tail.lowerBound...] == bodies[i-1][end.lowerBound...])
      }
      let texts = bodies.map { String(decoding: $0, as: UTF8.self) }
      #expect(texts.allSatisfy { !$0.contains("layoutRevision") && !$0.contains("groupRevisions") })
      #expect(!texts[1].contains("[画板增量变更]") && texts[2].contains("[画板增量变更]"))
    }
  }

  /// URLProtocol supplies real HTTP/SSE bytes to URLSession without binding a port or contacting a service.
  private final class Replay: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
      do {
        var requestBody = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
          stream.open()
          defer { stream.close() }
          var buffer = [UInt8](repeating: 0, count: 8192)
          while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else { throw URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            requestBody.append(contentsOf: buffer.prefix(count))
          }
        }
        let payload = try #require(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
        var frames = [[String: Any]]()
        if let input = payload["input"] as? [[String: Any]] {
          let hasOutput = input.contains { $0["type"] as? String == "function_call_output" }
          let items: [[String: Any]]
          if hasOutput {
            frames.append(["type":"response.output_text.delta", "delta":"已查阅。"])
            items = [["type":"message","role":"assistant","content":[["type":"output_text","text":"已查阅。","annotations":[]]]]]
          } else {
            items = [["type":"reasoning","id":"rs_1","summary":[],"encrypted_content":"opaque"],
              ["type":"function_call","id":"fc_1","call_id":"call_1","name":"list_canvases","arguments":"{}"]]
          }
          frames.append(["type":"response.completed", "response":["output":items,
            "usage":["input_tokens":500, "input_tokens_details":["cached_tokens":384]]]])
        } else {
          let messages = try #require(payload["messages"] as? [[String: Any]])
          if let results = messages.last, results["role"] as? String == "tool" {
            let outputs = messages.compactMap { $0["role"] as? String == "tool" ? $0["content"] as? String : nil }
            let complete = outputs.count == 2 && outputs[0].contains("答案在末行") && outputs[1].contains("红字已复核")
            frames.append(["choices": [["delta": ["content": complete ? "末行已复核。" : "材料不足。"], "finish_reason":"stop"]],
              "usage": ["prompt_tokens": 800, "prompt_tokens_details": ["cached_tokens":640]]])
          } else {
            let id = try #require(messages.last?["content"] as? String)
            let calls: [[String: Any]] = [
              ["index":0, "id":"a", "function":["name":"read_", "arguments":"{\"ids\":["]],
              ["index":1, "id":"b", "function":["name":"list_marks_and_sketches","arguments":"{"]]]
            frames.append(["choices":[["delta":["tool_calls":calls, "reasoning_content":"verify"]]]])
            let fragments: [[String: Any]] = [
              ["index":1, "function":["arguments":"}"]],
              ["index":0, "function":["name":"cards","arguments":"\"\(id)\"]}"]]]
            frames.append(["choices":[["delta":["tool_calls":fragments],"finish_reason":"tool_calls"]],
              "usage":["prompt_tokens":200,"prompt_cache_hit_tokens":160]])
          }
        }
        let body = try frames.map { "data: " + String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined()
        let response = try #require(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
          headerFields: ["Content-Type":"text/event-stream"]))
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body + "data: [DONE]\n\n").utf8))
        client?.urlProtocolDidFinishLoading(self)
      } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
  }

  @Test func streamedParallelCallsRoundTripToSidebar() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let card = try store.addBoardNote(at: .zero, body: String(repeating: "资料", count: 500) + "答案在末行")
    try store.appendCanvasSketch(.init(kind: .text, points: [.init(x: card.x, y: card.y)], ink: .red, text: "红字已复核"))
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    let profile = try ProviderProfile(address: "https://replay.invalid", model: "fixture")
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Replay.self]
    var message = BoardConversation.Message(user: false, text: ""), states = [Bool](), requests = [Data]()
    let turn = try await PupuConversation().run(question: card.id, tools: tools, profile: profile) { event in
      message.receive(event)
      if case .step(let step) = event { states.append(step.complete) }
    } send: { body, stream, usage, text in
      requests.append(body)
      try await profile.send(body: body, key: nil, agent: stream, configuration: config, onUsage: usage, onText: text)
    }
    #expect(requests.count == 2)
    #expect(turn.answer == "末行已复核。" && message.text == turn.answer)
    #expect(message.steps.map(\.name) == ["read_cards","list_marks_and_sketches"])
    #expect(message.steps.first?.cards[card.id] != nil && states == [false,true,false,true])
    #expect(message.usage.map(\.cachedInput) == [160,640] && message.cachePercent == 80)
    #expect(String(decoding: requests[1], as: UTF8.self).contains("\"reasoning_content\":\"verify\""))
  }
}

extension PupuAgentTests {
  @Test func responsesReplaysReasoningFunctionAndOutputBeforeNextQuestion() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    let profile = try ProviderProfile(subscriptionAccount: "fixture", model: "test")
    var requests = [Data](), usage = [RunUsage]()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Replay.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let service = SubscriptionService(session: session, locks: dir, readTokens: { _ in
      PlanTokens(access: "test", refresh: "test", idToken: "test",
        expires: Date().addingTimeInterval(3600), scopes: ["chatgpt.tokens.use.direct"])
    }, writeTokens: { _, _ in Issue.record("Unexpected OAuth refresh") })
    let turn = try await PupuConversation().run(question: "查看标签页", tools: tools, profile: profile) { event in
      if case .usage(let sample) = event { usage.append(sample) }
    } send: { body, stream, report, text in
      requests.append(body)
      if requests.count == 2 {
        let packet = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let input = try #require(packet["input"] as? [[String: Any]])
        #expect(input.suffix(3).compactMap { $0["type"] as? String } == ["reasoning","function_call","function_call_output"])
        #expect(input.last?["call_id"] as? String == "call_1")
        #expect((input.last?["output"] as? String)?.contains(store.canvasID) == true)
      }
      try await service.send(body: body, profile: profile, agent: stream, onUsage: report, onText: text)
    }
    #expect(turn.answer == "已查阅。" && usage.first?.cachedInput == 384)
    _ = try await turn.conversation.run(question: "继续", tools: tools, profile: profile, event: { _ in }) { body, _, _, text in
      let previous = try #require(requests.last)
      let end = try #require(previous.range(of: Data("],\"instructions\":".utf8)))
      #expect(body.starts(with: previous[..<end.lowerBound]))
      try await text("完成。")
    }
  }

  @Test func unsupportedToolsAndCLIUseTextProtocolAndStopRepeats() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    for profile in [try ProviderProfile(address: "https://example.invalid", model: "test"), try ProviderProfile(codexModel: "test")] {
      var attempts = 0, completed = [PupuStep](), rejected = false
      let result = try await PupuConversation().run(question: "有哪些画板", tools: tools, profile: profile) { event in
        if case .step(let step) = event, step.complete { completed.append(step) }
      } send: { body, _, _, text in
        let packet = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        if packet["tools"] != nil {
          try #require(!rejected && !profile.isCodexCLI)
          rejected = true
          throw PupuCompatibility.unsupported
        }
        _ = try CodexCLI.envelope(body)
        attempts += 1
        if attempts <= 2 { try await text(#"{"tool":"list_canvases","arguments":{}}"#) }
        else { try await text("已查阅。") }
      }
      #expect(result.answer == "已查阅。" && attempts == 3)
      #expect(completed.map(\.failed) == [false,true])
    }
  }

  @Test func toolBudgetAndCancellation() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let tools = try PupuTools(snapshot: store.pupuSnapshot(), searchCache: dir.appendingPathComponent("cache"))
    let profile = try ProviderProfile(address: "https://example.invalid", model: "test")
    var calls = 0, rounds = 0
    let result = try await PupuConversation().run(question: "查阅", tools: tools, profile: profile) { event in
      if case .step(let step) = event, step.complete { calls += 1 }
    } send: { body, stream, _, text in
      rounds += 1
      if rounds <= 6 {
        try stream.chatDelta(["tool_calls":[["index":0,"id":"call-\(rounds)","function":["name":"search_workspace","arguments":"{\"query\":\"样本\(rounds)\"}"]]]])
      } else {
        #expect(String(decoding: body, as: UTF8.self).contains("\"tool_choice\":\"none\""))
        try await text("材料不足。")
      }
    }
    #expect(calls == 6 && rounds == 7 && result.answer == "材料不足。")
    let task = Task {
      try await PupuConversation().run(question: "停", tools: tools, profile: profile, event: { _ in }) { _, _, _, _ in
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func hugeCardsCanBeReadInOrderWithoutCuttingUnicode() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let body = String(repeating: "|汉字|👩🏽‍🔬|e\u{301}|\n", count: 4200)
    let card = try store.addBoardNote(at: .zero, body: body)
    let tools = try PupuTools(snapshot: store.pupuSnapshot())
    #expect(try tools.execute("read_cards", arguments: args(card.id)).text.contains("offset=0"))
    var offset = 0, rebuilt = ""
    repeat {
      let result = try tools.execute("read_cards", arguments: "{\"ids\":[\"\(card.id)\"],\"offset\":\(offset)}")
      #expect(result.text.utf8.count <= 65_536)
      let page = try #require(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any])
      rebuilt += try #require(page["fragment"] as? String)
      guard let next = page["next_offset"] as? Int else { break }
      try #require(next > offset)
      offset = next
    } while true
    let record = try #require(JSONSerialization.jsonObject(with: Data(rebuilt.utf8)) as? [String: Any])
    let markdown = try #require(record["body"] as? String)
    #expect(Data(markdown.utf8) == Data(body.utf8))
  }
}

extension PupuAgentTests {
  @Test func frozenGroupAndFocusedDraftRetainTheVisibleSource() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let draft = try store.createWriting(.markdown, canvasOrigin: .zero, initialText: "未发表的原文")
    let entry = try #require(try store.atlasMap().entries.first { $0.target == draft.id })
    let other = try store.addBoardNote(at: .init(x: 700, y: 0), body: "旁注全文")
    let group = try store.createMapRegion(title: "待校验", frame: .init(x: 0, y: 0, width: 600, height: 460),
      placementIDs: [entry.id])
    let scope = try store.pupuSnapshot(group: group)
    let focus = try #require(try scope.focus())
    #expect(focus.contains(group) && focus.contains(entry.id) && !focus.contains(other.id))
    #expect(scope.outline.markdown.contains(other.id) && !focus.contains("未发表的原文"))
    let pinned = try store.pupuSnapshot(selected: [entry.id])
    _ = try store.saveWritingDraft(draft, body: "后来编辑的原文")
    let old = try PupuTools(snapshot: pinned).execute("read_cards", arguments: args(entry.id))
    #expect(old.text.contains("未发表的原文"))
    let changed = try store.pupuSnapshot(selected: [entry.id])
    #expect(try changed.focus()?.contains("后来编辑的原文") == true)
    #expect(changed.outline.delta(from: pinned.outline)?.contains(entry.id) == true)
    #expect(try store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
  }

  @Test func legacySketchLayerRemainsReadableAndUndoRestoresInheritedLayer() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AtlasStore(directory: dir)
    let other = try store.canvas(store.createCanvasView(title: "页二").id)
    let inherited = CanvasSketchElement(kind: .text, points: [.init(x: 2, y: 4)], text: "旧贴纸")
    try store.database.write { db in
      try db.execute(sql: "INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES(?,?,1,?)",
        arguments: [AtlasStore.sketchesSettingsKey, try pupuJSON([inherited]), "test"])
    }
    let new = CanvasSketchElement(kind: .text, points: [.init(x: 5, y: 6)], text: "新贴纸")
    try other.appendCanvasSketch(new)
    #expect(try other.canvasSketches() == [inherited,new])
    #expect(try store.canvasSketches() == [inherited])
    #expect(try other.replayMapEdit(redo: false))
    #expect(try other.canvasSketches() == [inherited])
  }
}
