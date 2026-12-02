import AtlasIPC
import Foundation
import GRDB
import Testing
@testable import AtlasCore

@MainActor struct BoardRevisionDiffTests {
  @MainActor private final class Fixture {
    let root = URL(fileURLWithPath: "/private/tmp/la-diff-" + UUID().uuidString.prefix(8))
    let domain = "LivingAtlas.test.diff." + UUID().uuidString
    let defaults: UserDefaults
    let paths: AgentPaths
    let store: AtlasStore
    let service: AtlasAgentService
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")

    init() throws {
      defaults = try #require(UserDefaults(suiteName: domain))
      paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
      store = try AtlasStore(directory: root.appendingPathComponent("board"))
      service = AtlasAgentService(paths: paths, preferences: defaults)
    }

    func cleanUp() {
      service.revoke()
      defaults.removePersistentDomain(forName: domain)
      try? AtlasSearchIndex.removeCache(for: store.directory, workspaceID: store.workspaceID)
      try? FileManager.default.removeItem(at: root)
    }

    func call(_ arguments: [String], input: String? = nil, error: String? = nil) throws -> AgentValue {
      try BoardOfficeTests.runCLI(cli, paths: paths, arguments, input: input, error: error)
    }

    func dispatch(_ method: String, _ params: [String: AgentValue], grant: AtlasAgentGrant = .full) throws -> AgentValue {
      let request = AgentRequest(method: method, workspace: store.workspaceID, params: params, capability: "")
      return try service.dispatch(request, store: store.canvas(store.activeCanvasID()), grant: grant)
    }

    func board(_ json: String, syncing board: String? = nil, inCurrent: Bool = false) throws -> (board: String, batch: String, canvas: String) {
      var params: [String: AgentValue] = ["title": .string("Field Guide"), "apply": .bool(true)]
      params["structure"] = try JSONDecoder().decode(AgentValue.self, from: Data(json.utf8))
      if let board {
        params["title"] = nil
        params["board"] = .string(board)
        params["relayout"] = .string("keep")
      }
      if inCurrent { params["into-current"] = .bool(true) }
      let reply = try dispatch(board == nil ? "board.create" : "board.sync", params)
      #expect(reply.fields?["status"]?.text == "applied")
      return try (#require(reply.fields?["board_id"]?.text), #require(reply.fields?["batch_id"]?.text),
        #require(reply.fields?["canvas_id"]?.text))
    }

    func card(_ key: String, in canvas: String, board: String) throws -> MapEntry {
      try #require(try store.canvas(canvas).atlasMap().entries.first {
        $0.board?.sourceKey == key && $0.board?.boardID == board
      })
    }
  }

  private let original = #"""
    {"nodes":[
      {"key":"notes","role":"module","title":"Notes"},
      {"key":"draft","parent":"notes","role":"note","title":"Draft","body":"keep\nold\nend",
       "tags":[{"name":"待定","color":"ochre"}]},
      {"key":"old","parent":"notes","role":"note","title":"Obsolete"},
      {"key":"archive","role":"module","title":"Archive"}
    ],"relations":[{"from":"draft","to":"old","type":"related_to","explanation":"Earlier connection"}]}
    """#

  @Test func syncAndManualBatchesUseHistoricalTitlesBodiesTagsAndLocations() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let initial = try f.board(original)
    let store = f.store.canvas(initial.canvas)
    let start = try store.batchDiff(batchID: initial.batch)
    #expect(Set(start.addedCards.map(\.title)) == ["Notes", "Draft", "Obsolete", "Archive"])
    #expect(Set(start.addedRegions.map(\.title)) == ["Notes", "Archive"])
    #expect(start.addedEdges.first?.explanation == "Earlier connection")
    #expect(start.addedEdges.first?.fromTitle == "Draft" && start.addedEdges.first?.toTitle == "Obsolete")
    let revised = #"""
      {"nodes":[
        {"key":"notes","role":"module","title":"Field Notes"},
        {"key":"draft","parent":"notes","role":"note","title":"Revised draft","body":"keep\nnew\nend\nextra",
         "tags":[{"name":"待定","color":"ochre"}]},
        {"key":"fresh","parent":"notes","role":"note","title":"Fresh"},
        {"key":"survey","role":"module","title":"Survey"}
      ],"relations":[{"from":"draft","to":"fresh","type":"related_to","explanation":"New connection"}]}
      """#
    let sync = try f.board(revised, syncing: initial.board)
    let card = try f.card("draft", in: initial.canvas, board: initial.board)
    let result = try store.batchDiff(batchID: sync.batch)
    #expect(result.summaryCounts.addedCards == 2)
    #expect(result.summaryCounts.removedCards == 2)
    #expect(Set(result.removedCards.map(\.title)) == ["Obsolete", "Archive"])
    #expect(result.removedCards.allSatisfy { !$0.canLocate })
    #expect(result.addedRegions.map(\.title) == ["Survey"])
    #expect(result.removedRegions.map(\.title) == ["Archive"])
    #expect(result.renamedRegions.first?.title == .init(before: "Notes", after: "Field Notes"))
    #expect(result.addedEdges.first?.explanation == "New connection")
    #expect(result.removedEdges.first?.explanation == "Earlier connection")
    #expect(result.removedEdges.first?.fromTitle == "Draft")
    let changed = try #require(result.modifiedCards.first { $0.id == card.id })
    #expect(changed.title == .init(before: "Draft", after: "Revised draft"))
    #expect(changed.card.canLocate)
    let body = try #require(changed.body)
    #expect(body.addedCount == 2 && body.removedCount == 1)
    #expect(body.lines.map(\.text) == ["old", "new", "extra"])
    #expect(body.lines.map(\.number) == [2, 2, 4])
    #expect(body.lines.map(\.kind) == [.removed, .added, .added])

    try store.editBoardCard(card, title: "Manual title", body: "keep\nmanual\nend\nextra")
    let editID = try #require(try store.latestCanvasEditID())
    let approved = try #require(BoardTag.statuses.first { $0.name == "已定稿" })
    #expect(try store.replaceBoardStatusTag(for: card, named: "待定", with: approved))
    let tagID = try #require(try store.latestCanvasEditID())
    let current = try f.card("draft", in: initial.canvas, board: initial.board)
    try store.moveMapEntries([current], dx: 19, dy: -8, batchID: "move-draft")
    let move = try #require(try store.batchDiff(batchID: "move-draft").modifiedCards.first?.movement)
    #expect(move.deltaX == 19 && move.deltaY == -8)

    let tag = try #require(try store.batchDiff(batchID: tagID).modifiedCards.first { $0.id == card.id }?.statusTags)
    #expect(tag.before.map(\.name) == ["待定"] && tag.after == [approved])
    let edit = try #require(try store.batchDiff(batchID: editID).modifiedCards.first { $0.id == card.id })
    #expect(edit.title == .init(before: "Revised draft", after: "Manual title"))
    #expect(edit.body?.lines.map(\.text) == ["new", "manual"])
    #expect(edit.card.statusTags.map(\.name) == ["待定"])
    #expect(try store.batchDiff(batchID: sync.batch) == result)

    let region = try store.addMapTopic("Temporary")
    let addID = try #require(try store.latestCanvasEditID())
    try store.deleteMapRegion(region)
    let deleteID = try #require(try store.latestCanvasEditID())
    #expect(try store.batchDiff(batchID: addID).addedRegions.map(\.title) == ["Temporary"])
    #expect(try store.batchDiff(batchID: deleteID).removedRegions.map(\.title) == ["Temporary"])
  }

  @Test func rangeCollapsesChangesAndSkipsBothKindsOfRollback() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let initial = try f.board(original)
    let store = f.store.canvas(initial.canvas)
    let card = try f.card("draft", in: initial.canvas, board: initial.board)
    let boardEdit = original.replacingOccurrences(of: "\"Draft\"", with: "\"Discarded sync\"")
    let rolledBack = try f.board(boardEdit, syncing: initial.board)
    _ = try f.dispatch("batch.rollback", ["id": .string(rolledBack.batch)])
    #expect(try store.batchDiff(batchID: rolledBack.batch).batch.status == "rolled_back")
    #expect(try store.batchDiff(batchID: rolledBack.batch).modifiedCards.first { $0.id == card.id }?.title?.after == "Discarded sync")

    try store.editBoardCard(card, title: "First edit", body: "keep\ninterim\nend")
    let interim = try #require(try store.latestCanvasEditID())
    try store.editBoardCard(card, title: "Transient edit", body: "discard")
    let undo = try #require(try store.latestCanvasEditID())
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: undo))
    try store.editBoardCard(card, title: "Last edit", body: "keep\nfinal\nend")
    let temporary = try store.addBoardNote(at: CGPoint(x: 2000, y: 2000), body: "Temporary", exact: true)
    try store.removeMapEntries([temporary])
    let region = try store.addMapTopic("Transient")
    try store.deleteMapRegion(region)

    let diff = try store.diffSince(batchID: initial.batch, canvasID: initial.canvas)
    #expect(diff.modifiedCards.count == 1)
    let changed = try #require(diff.modifiedCards.first)
    #expect(changed.title == .init(before: "Draft", after: "Last edit"))
    #expect(changed.body?.lines.map(\.text) == ["old", "final"])
    #expect(diff.addedCards.isEmpty && diff.removedCards.isEmpty)
    #expect(diff.summaryCounts.regionChanges == 0 && diff.summaryCounts.edgeChanges == 0)
    #expect(try store.diffSince(batchID: interim, canvasID: initial.canvas).modifiedCards.first?.title?.before == "First edit")
    let sinceRolledBack = try store.diffSince(batchID: rolledBack.batch, canvasID: initial.canvas)
    #expect(sinceRolledBack.modifiedCards.first { $0.id == card.id }?.title?.before == "Discarded sync")
    let emptyCanvas = try store.createCanvasView(title: "Unrelated")
    #expect(try store.diffSince(batchID: initial.batch, canvasID: emptyCanvas.id).modifiedCards.isEmpty)
  }

  @Test func commandQueriesHonorHistoryAccessAndLeaveSQLiteUntouched() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let initial = try f.board(original)
    let other = try f.board(original, inCurrent: true)
    let unrelated = try f.card("draft", in: other.canvas, board: other.board)
    let card = try f.card("draft", in: initial.canvas, board: initial.board)
    try f.store.canvas(initial.canvas).editBoardCard(card, title: "Updated", body: "new body")
    try f.store.canvas(other.canvas).editBoardCard(unrelated, title: "Unrelated", body: "other body")
    let databaseURL = f.store.directory.appendingPathComponent("workspace.sqlite")
    let bytes = try Data(contentsOf: databaseURL)
    var grant = AtlasAgentGrant()
    grant.objects = nil
    let batchParams: [String: AgentValue] = ["batch": .string(initial.batch)]
    #expect(throws: AgentFault.denied) { try f.dispatch("board.diff", batchParams, grant: grant) }
    grant.history = true
    grant.objects = [card.target]
    #expect(throws: AgentFault.denied) { try f.dispatch("board.diff", batchParams, grant: grant) }
    grant.objects = nil
    let batch = try f.dispatch("board.diff", batchParams, grant: grant).decoded(BoardRevisionDiff.self)
    #expect(batch == (try f.store.batchDiff(batchID: initial.batch)))
    let markdownParams: [String: AgentValue] = ["batch": .string(initial.batch), "format": .string("markdown")]
    #expect(try f.dispatch("board.diff", markdownParams, grant: grant) == .string(BoardDiffMarkdown.render(batch)))
    grant.history = false
    #expect(throws: AgentFault.denied) { try f.dispatch("board.diff", markdownParams, grant: grant) }
    grant.history = true
    let range = try f.dispatch("board.diff", ["since": .string(initial.batch)], grant: grant).decoded(BoardRevisionDiff.self)
    #expect(Set(range.modifiedCards.map(\.id)) == [card.id])
    #expect(range.addedCards.contains { $0.id == unrelated.id })
    let selection = try f.dispatch("board.diff", ["since": .string(initial.batch), "board": .string(initial.board)],
      grant: grant).decoded(BoardRevisionDiff.self)
    #expect(selection.modifiedCards.map(\.id) == [card.id])
    #expect(selection.addedCards.isEmpty)
    #expect(try f.store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
    #expect(try Data(contentsOf: databaseURL) == bytes)
  }

  @Test func invalidCLIFormatUsesTheSharedReportErrorBeforeConnecting() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    func fault(_ args: [String]) throws -> AgentFault {
      let data = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, args, expectedStatus: 2)
      return try #require(JSONDecoder().decode(AgentReply.self, from: data).error)
    }
    let expected = try fault(["board", "doctor", "--format", "html"])
    #expect(expected.code == "INVALID_REQUEST")
    #expect(try fault(["board", "diff", "--batch", "checkpoint", "--format", "html"]) == expected)
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func cliAndMCPReturnReportsWithReadOnlyAccess() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let initial = try f.board(original)
    let other = try f.board(original, inCurrent: true)
    let card = try f.card("draft", in: initial.canvas, board: initial.board)
    let unrelated = try f.card("draft", in: other.canvas, board: other.board)
    try f.store.canvas(initial.canvas).editBoardCard(card, title: "Updated", body: "new body")
    try f.store.canvas(other.canvas).editBoardCard(unrelated, title: "Another board", body: "other body")

    f.service.attach(store: f.store)
    var grant = AtlasAgentGrant()
    grant.objects = nil
    try f.service.authorize(grant, for: f.store)
    _ = try f.call(["board", "diff", "--batch", initial.batch], error: "CAPABILITY_DENIED")
    grant.history = true
    grant.objects = [card.target]
    try f.service.authorize(grant, for: f.store)
    _ = try f.call(["board", "diff", "--batch", initial.batch], error: "CAPABILITY_DENIED")
    grant.objects = nil
    try f.service.authorize(grant, for: f.store)
    let databaseURL = f.store.directory.appendingPathComponent("workspace.sqlite")
    let bytes = try Data(contentsOf: databaseURL)

    let batch = try f.call(["board", "diff", "--batch", initial.batch]).decoded(BoardRevisionDiff.self)
    #expect(batch == (try f.store.batchDiff(batchID: initial.batch)))
    let batchArgs = ["board", "diff", "--batch", initial.batch]
    #expect(try f.call(batchArgs + ["--format", "json"]).decoded(BoardRevisionDiff.self) == batch)
    #expect(try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, batchArgs + ["--format", "markdown"])
      == Data(BoardDiffMarkdown.render(batch).utf8))
    let defaultRange = try f.call(["board", "diff", "--since", initial.batch]).decoded(BoardRevisionDiff.self)
    #expect(defaultRange == (try f.store.diffSince(batchID: initial.batch, canvasID: f.store.activeCanvasID())))
    let selected = try f.call(["board", "diff", "--since", initial.batch, "--board", initial.board]).decoded(BoardRevisionDiff.self)
    #expect(selected.boardID == initial.board)
    #expect(selected.modifiedCards.map(\.id) == [card.id])
    #expect(selected.addedCards.isEmpty)
    let rangeArgs = ["board", "diff", "--since", initial.batch, "--board", initial.board, "--format", "markdown"]
    #expect(try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, rangeArgs) == Data(BoardDiffMarkdown.render(selected).utf8))
    _ = try f.call(["board", "diff", "--since", initial.batch, "--batch", initial.batch], error: "INVALID_REQUEST")

    let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
      "params": ["name": "diff_board_changes", "arguments": ["since_batch_id": initial.batch, "board_id": initial.board]]]
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = f.cli
    process.arguments = ["mcp"]
    process.environment = ["LIVING_ATLAS_IPC_DIR": f.paths.directory.path]
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: request) + Data([10]))
    try input.fileHandleForWriting.close()
    let wire = try JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile()) as? [String: Any]
    process.waitUntilExit()
    let result = try #require(wire?["result"] as? [String: Any])
    #expect(result["isError"] as? Bool == false)
    let items = try #require(result["content"] as? [[String: String]])
    let text = try #require(items.first?["text"])
    let mcp = try JSONDecoder().decode(AgentReply.self, from: Data(text.utf8))
    #expect(try mcp.result?.decoded(BoardRevisionDiff.self) == selected)
    #expect(try f.store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
    #expect(try Data(contentsOf: databaseURL) == bytes)
  }
}
