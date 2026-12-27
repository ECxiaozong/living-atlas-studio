import AtlasIPC
import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAUBoardBacklinksCLIAndMilestoneTests {
  @Test func headlessBoardBacklinksCLIAndMCPForCardsAndWritings() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()

    let targetCardID: String
    let linkingCardID: String
    let unlinkedCardID: String
    let noteID: String
    let board2ID: String

    do {
      let store = try AtlasStore(directory: f.project)

      let target = try store.quickCaptureCard(
        title: "知识锁机制",
        body: "用认知突破替代数值钥匙。",
        status: BoardTag("核心", .sage),
        at: CGPoint(x: 0, y: 0)
      )
      let linker = try store.quickCaptureCard(
        title: "箱庭循环验证",
        body: "此循环直接依托 [[知识锁机制]] 与 [[涌现式设计]] 形成闭环。",
        status: BoardTag("已定稿", .slate),
        at: CGPoint(x: 240, y: 0)
      )
      let mentioner = try store.quickCaptureCard(
        title: "自然提及样本",
        body: "在自由探索中，知识锁机制 让玩家通过观察开启捷径。",
        status: BoardTag("待定", .ochre),
        at: CGPoint(x: 480, y: 0)
      )
      try store.connectCards(fromCardID: linker.id, toCardID: target.id, relation: .supports, note: "实证支撑")

      let note = try store.createWriting(
        .markdown,
        initialText: "# 涌现式设计\n\n所有视角共享同一份版本化卡片。",
        title: "涌现式设计"
      )

      let board2 = try store.createCanvasView(title: "论文写作板")
      let store2 = store.canvas(board2.id)
      _ = try store2.quickCaptureCard(
        title: "架构论证",
        body: "参见 [[涌现式设计]] 与 [[知识锁机制]] 的双层协同。",
        status: BoardTag("核心", .sage),
        at: .zero
      )

      targetCardID = target.id
      linkingCardID = linker.id
      unlinkedCardID = mentioner.id
      noteID = note.id
      board2ID = board2.id
    }

    func runJSON(_ args: [String]) throws -> [String: AgentValue] {
      let data = try f.run(args)
      let value = try JSONDecoder().decode(AgentValue.self, from: data)
      return try #require(value.fields)
    }

    // 1. CLI: board backlinks --card <targetCardID>
    let cardPayload = try runJSON(["board", "backlinks", "--project", f.project.path, "--card", targetCardID])
    let cardResult = try #require(cardPayload["result"]?.fields)
    #expect(cardResult["mode"] == .string("card"))
    #expect(cardResult["card_id"] == .string(targetCardID))
    let cardCounts = try #require(cardResult["counts"]?.fields)
    #expect(cardCounts["links"] == .number(1))
    #expect(cardCounts["backlinks"] == .number(2))
    #expect(cardCounts["unlinked_mentions"] == .number(1))
    let cardLinks = try #require(try cardResult["links"]?.decoded([AgentValue].self))
    #expect(cardLinks.first?.fields?["from_card_id"] == .string(linkingCardID))
    let cardUnlinked = try #require(try cardResult["unlinked_mentions"]?.decoded([AgentValue].self))
    #expect(cardUnlinked.first?.fields?["source_card_id"] == .string(unlinkedCardID))

    // 2. CLI: board backlinks --writing <noteID> (unplaced Markdown note)
    let notePayload = try runJSON(["board", "backlinks", "--project", f.project.path, "--writing", noteID])
    let noteResult = try #require(notePayload["result"]?.fields)
    #expect(noteResult["mode"] == .string("writing"))
    #expect(noteResult["writing_id"] == .string(noteID))
    let noteCounts = try #require(noteResult["counts"]?.fields)
    #expect(noteCounts["backlinks"] == .number(2))
    let noteBacklinks = try #require(try noteResult["backlinks"]?.decoded([AgentValue].self))
    #expect(noteBacklinks.contains { $0.fields?["source_canvas_id"] == .string(board2ID) })

    // 3. CLI: board backlinks --title "涌现式设计"
    let titlePayload = try runJSON(["board", "backlinks", "--project", f.project.path, "--title", "涌现式设计"])
    let titleResult = try #require(titlePayload["result"]?.fields)
    #expect(titleResult["writing_id"] == .string(noteID))
    #expect(titleResult["counts"]?.fields?["backlinks"] == .number(2))

    // 4. MCP initialize + tools/list + tools/call for board_backlinks
    let encodedPath = String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self)
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let listReq = #"{"jsonrpc":"2.0","method":"tools/list","id":2}"# + "\n"
    let callCardReq = #"{"jsonrpc":"2.0","method":"tools/call","id":3,"params":{"name":"board_backlinks","arguments":{"project_dir":"#
      + encodedPath + #","card_id":"# + String(decoding: try JSONEncoder().encode(targetCardID), as: UTF8.self) + #"}}}"# + "\n"
    let callNoteReq = #"{"jsonrpc":"2.0","method":"tools/call","id":4,"params":{"name":"board_backlinks","arguments":{"project_dir":"#
      + encodedPath + #","writing_id":"# + String(decoding: try JSONEncoder().encode(noteID), as: UTF8.self) + #"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + listReq + callCardReq + callNoteReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 4)

    let initResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[0].utf8))
    #expect(initResp.fields?["result"]?.fields?["serverInfo"]?.fields?["version"] == .string("0.73.0"))

    let listResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    let tools = try #require(try listResp.fields?["result"]?.fields?["tools"]?.decoded([AgentValue].self))
    #expect(tools.contains { $0.fields?["name"] == .string("board_backlinks") })

    let callCardResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[2].utf8))
    #expect(callCardResp.fields?["result"]?.fields?["isError"] == .bool(false))

    let callNoteResp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[3].utf8))
    #expect(callNoteResp.fields?["result"]?.fields?["isError"] == .bool(false))

    // 5. Command palette parity mapping upgraded to board.backlinks
    #expect(CanvasCommandPalette.cliCommandMap["cmd.inspect-card-links"] == "board.backlinks")
  }
}
