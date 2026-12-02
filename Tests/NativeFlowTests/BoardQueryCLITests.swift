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
    for command in [["search", "--query", "tide"], ["canvas", "list"]] {
      let data = try BoardOfficeTests.cliOutput(cli, paths: paths, command + ["--format", "html"], expectedStatus: 2)
      let fault = try #require(JSONDecoder().decode(AgentReply.self, from: data).error)
      #expect(fault.code == "INVALID_REQUEST")
      #expect(throws: fault) { try AgentBoardReportFormat(parameter: .string("html")) }
    }
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func printsRawMarkdownAndPreservesDefaultJSON() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let active = try f.store.createCanvasView(title: "Field notes")
    try f.store.activateCanvas(active.id)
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
