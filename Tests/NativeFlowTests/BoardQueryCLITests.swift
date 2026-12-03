@testable import AtlasCore
import AtlasIPC
import Foundation
import Testing

@MainActor struct BoardQueryCLITests {
  private var cli: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
  }

  @Test func invalidFormatReturnsSharedFaultBeforeConnecting() throws {
    let paths = AgentPaths(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    for command in [["search", "--query", "tide"], ["canvas", "list"], ["board", "tags"]] {
      let data = try BoardOfficeTests.cliOutput(cli, paths: paths, command + ["--format", "html"], expectedStatus: 2)
      let fault = try #require(JSONDecoder().decode(AgentReply.self, from: data).error)
      #expect(fault.code == "INVALID_REQUEST")
      #expect(throws: fault) { try AgentBoardReportFormat(parameter: .string("html")) }
    }
  }

  @Test func tagsRespectBoardScopeDeletionAndReadGrants() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let service = AtlasAgentService()
    func addCard(owner: String, tag: String) throws -> MapEntry {
      var meta = BoardPlacement(presentation: .standard)
      meta.boardID = owner
      meta.tags = [.init(tag, .sage)]
      return try store.canvasDatabase.write {
        try AtlasStore.addManualBoardEntry($0, meta: meta, title: "Sample", body: "", at: .zero,
          size: CGSize(width: 200, height: 100), label: "Sample")
      }
    }
    let live = try addCard(owner: "survey", tag: "Coast")
    let deleted = try addCard(owner: "survey", tag: "Deleted")
    _ = try addCard(owner: "field", tag: "Final")
    try store.canvasDatabase.write {
      try $0.execute(sql: "UPDATE content_node SET deleted_at=CURRENT_TIMESTAMP WHERE id=?", arguments: [deleted.target])
    }
    let active = try store.createCanvasView(title: "Empty board")
    try store.activateCanvas(active.id)
    var grant = AtlasAgentGrant()
    grant.objects = nil
    func query(_ params: [String: AgentValue]) throws -> AgentValue {
      try service.dispatch(AgentRequest(method: "board.tags", workspace: store.workspaceID, params: params,
        capability: ""), store: store, grant: grant)
    }
    let database = root.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    #expect(try query([:]).decoded(BoardTagsReport.self).isEmpty)
    #expect(try query(["board": .string(store.canvasID)]).decoded(BoardTagsReport.self).taggedCardCount == 2)
    let selected = ["board": AgentValue.string("survey")]
    let report = try query(selected).decoded(BoardTagsReport.self)
    #expect(report.taggedCardCount == 1 && report.customTags.first?.cardIDs == [live.id])
    #expect(try query(["board": .string("survey"), "format": .string("json")]) == query(selected))
    let title = try store.boardTags(boardID: "survey").title
    #expect(try query(["board": .string("survey"), "format": .string("markdown")]) == .string(report.markdown(boardTitle: title)))
    grant.objects = [live.target]
    #expect(throws: AgentFault.denied) { try query(selected) }
    #expect(try Data(contentsOf: database) == before)
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func printsRawMarkdownAndPreservesDefaultJSON() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let active = try f.store.createCanvasView(title: "Field notes")
    try f.store.activateCanvas(active.id)
    _ = try f.store.canvas(active.id).quickCaptureCard(title: "Tide", body: "", status: .init("风险", .terracotta), at: .zero)
    let tags = ["board", "tags"]
    let expectedTags = try f.store.boardTags()
    let defaultTags = try f.call(tags)
    #expect(try defaultTags.decoded(BoardTagsReport.self).taggedCardCount == 1)
    #expect(try f.call(tags + ["--board", active.id, "--format", "json"]) == defaultTags)
    #expect(try BoardOfficeTests.cliOutput(cli, paths: f.paths, tags + ["--format", "markdown"]) ==
      Data(expectedTags.report.markdown(boardTitle: expectedTags.title).utf8))

    let list = ["canvas", "list"]
    let canvases = try BoardOfficeTests.runCLI(cli, paths: f.paths, list)
    #expect(canvases.fields?["canvases"] != nil)
    #expect(try BoardOfficeTests.runCLI(cli, paths: f.paths, list + ["--format", "json"]) == canvases)
    let expectedList = BoardQueryMarkdown.renderCanvases(try f.store.canvasViews(), activeID: active.id)
    #expect(try BoardOfficeTests.cliOutput(cli, paths: f.paths, list + ["--format", "markdown"]) == Data(expectedList.utf8))

    _ = try BoardOfficeTests.runCLI(cli, paths: f.paths, ["content", "create", "--body", "tide observations"])
    let search = ["search", "--query", "tide"]
    let found = try BoardOfficeTests.runCLI(cli, paths: f.paths, search)
    let items = try #require(found.fields?["items"]).decoded([AgentValue].self)
    #expect(!items.isEmpty)
    #expect(try BoardOfficeTests.runCLI(cli, paths: f.paths, search + ["--format", "json"]) == found)
    let expectedSearch = BoardQueryMarkdown.renderSearch(query: "tide", results: items)
    #expect(try BoardOfficeTests.cliOutput(cli, paths: f.paths, search + ["--format", "markdown"]) == Data(expectedSearch.utf8))
  }
}
