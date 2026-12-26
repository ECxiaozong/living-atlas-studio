import AppKit
import Darwin
import GRDB
import Testing

@testable import AtlasCore
@testable import AtlasIPC
@testable import LivingAtlas

private func allowsTemplateSocketBinding() throws -> Bool {
  let path = "/private/tmp/la-template-" + UUID().uuidString + ".sock"
  let fd = try SocketIO.make()
  defer { close(fd) }
  let error = try SocketIO.address(path) { bind(fd, $0, $1) == 0 ? 0 : errno }
  switch error {
  case 0:
    unlink(path)
    return true
  case EPERM, EACCES: return false
  default: throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
  }
}

@MainActor struct BoardTemplateTests {
  @Test func localizedTemplatesKeepStableKeysStatusesAndTables() throws {
    let titles: [String: (String, String)] = [
      "system-design": ("系统架构与技术评审", "System Architecture & Tech Review"),
      "product-spec": ("产品需求与里程碑", "Product Spec & Milestones"),
      "meeting-review": ("评审会议与拍板清单", "Design Review & Decisions"),
      "research-synthesis": ("资料调研与方案对比", "Research & Option Matrix"),
      "lecture-course": ("网课教案", "Online lecture"),
      "creative-prototype": ("创意原型与体验循环", "Creative Prototype & Loop"),
    ]
    let templates = BoardTemplateCatalog.templates
    #expect(templates.count == 6)
    #expect(Set(templates.map(\.id)) == Set(titles.keys))
    for template in templates {
      let expected = try #require(titles[template.id])
      #expect(template.title(language: "zh-Hans") == expected.0)
      #expect(template.title(language: "en") == expected.1)
      #expect(!template.summary(language: "zh-Hans").isEmpty)
      #expect(!template.summary(language: "en").isEmpty)
      #expect(template.summary(language: "zh-Hans") != template.summary(language: "en"))
      #expect(NSImage(systemSymbolName: template.icon, accessibilityDescription: nil) != nil)
      #expect(template.regionCount == 4)

      let chinese = try parse(template, language: "zh-Hans")
      let english = try parse(template, language: "en")
      #expect(chinese.nodes.map(\.key) == english.nodes.map(\.key))
      #expect(chinese.nodes.map(\.parent) == english.nodes.map(\.parent))
      #expect(chinese.nodes.map(\.role) == english.nodes.map(\.role))
      #expect(chinese.nodes.map(\.tags) == english.nodes.map(\.tags), "\(template.id)")
      #expect(english.nodes.allSatisfy { $0.key.hasPrefix("id/") })
      #expect(english.nodes.filter { $0.role != .table && $0.role != .diagram }.allSatisfy { $0.anchor.quote.contains("<!-- atlas:key=") })
      for (structure, language) in [(chinese, "zh-Hans"), (english, "en")] {
        let modules = structure.nodes.filter { $0.role == .module }
        #expect(modules.map(\.title) == template.regionTitles(language: language))
        #expect(modules.count == template.regionCount)
        #expect(structure.nodes.contains { $0.role == .note && $0.tags.contains { $0.name == "待定" } })
        let table = try #require(structure.nodes.first { $0.role == .table })
        #expect(table.key.hasPrefix("id/"))
        let grid = BoardTable(table.body)
        #expect(grid.columns >= 3 && grid.rows.count >= 2)
        let widths = grid.columnWidths(for: grid.width)
        #expect(Set(widths).count > 1)
        if template.id == "lecture-course" {
          #expect(structure.nodes.map(\.key) == ["hook", "core_question", "mechanisms", "key_model", "comparison",
            "worked_example", "pitfalls", "wrap_up", "qa_prompt"].map { "id/" + $0 })
          #expect(structure.nodes.contains { $0.role == .diagram && $0.body.contains("flowchart LR") })
        }
        if template.id == "research-synthesis" {
          #expect(table.key == "id/option-matrix")
          #expect(grid.rows.first?[1] == (language == "en" ? "Weight" : "权重"))
          #expect(grid.rows.dropFirst().compactMap { Int($0[1]) } == [40, 35, 25])
        }
        if template.id == "meeting-review" {
          #expect(Set(structure.nodes.flatMap(\.tags).map(\.name)) == ["已定稿", "风险", "待定"])
          #expect(BoardTag.statusPill(forCell: grid.rows[1][3])?.name == "待定")
        }
      }
    }
  }

  private func parse(_ template: BoardTemplateCatalog.Template, language: String) throws -> BoardStructure {
    try BoardDocumentParser.parse(.init(id: "template", version: "version", title: template.title(language: language),
      body: template.markdown(language: language), images: [:]))
  }

  @Test func agentCreatesAndRollsBackEveryTemplate() throws {
    try checkCreateAndRollback(usingCLI: false)
  }

  @Test(.enabled(if: try allowsTemplateSocketBinding(), "Unix socket binding is denied by the environment"))
  func cliCreatesAndRollsBackEveryTemplate() throws {
    try checkCreateAndRollback(usingCLI: true)
  }

  private func checkCreateAndRollback(usingCLI: Bool) throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    if usingCLI { try f.authorize() }
    func dispatch(_ method: String, _ params: [String: AgentValue]) throws -> AgentValue {
      let request = AgentRequest(method: method, workspace: f.store.workspaceID, params: params, capability: "")
      return try f.service.dispatch(request, store: f.store.canvas(f.store.activeCanvasID()), grant: .full)
    }
    let original = try f.store.canvasViews()
    let destinations: [[String: AgentValue]] = [
      ["new-canvas": .bool(true)], [:], ["into-current": .bool(true)],
      ["canvas": .string(f.store.canvasID)], ["new-canvas": .bool(true)], ["new-canvas": .bool(true)],
    ]
    for (index, template) in BoardTemplateCatalog.templates.enumerated() {
      let title = "Template " + template.id
      let destination = destinations[index]
      let result: AgentValue
      if usingCLI {
        let args = ["board", "create", "--title", title, "--template", template.id, "--apply", "--focus"]
        let flags = destination.flatMap { key, value in ["--" + key] + (value.text.map { [$0] } ?? []) }
        result = try BoardOfficeTests.runCLI(f.cli, paths: f.paths, args + flags)
      } else {
        let params: [String: AgentValue] = ["title": .string(title), "template": .string(template.id),
                                           "apply": .bool(true), "focus": .bool(true)]
        result = try dispatch("board.create", params.merging(destination) { _, next in next })
      }
      let fields = try #require(result.fields)
      let board = try #require(fields["board_id"]?.text)
      let batch = try #require(fields["batch_id"]?.text)
      let canvas = try #require(fields["canvas_id"]?.text)
      #expect(fields["status"]?.text == "applied")
      #expect(fields["layout_warnings"] == .list([]))
      #expect(fields["focus_board"]?.text == board)
      #expect(try f.store.activeCanvasID() == canvas)
      let expectedTitle = index == 2 || index == 3 ? original.first?.title : title
      #expect(try f.store.canvasViews().first { $0.id == canvas }?.title == expectedTitle)
      try checkLayout(f.store.canvas(canvas), boardID: board, template: template)

      let rollback = usingCLI
        ? try BoardOfficeTests.runCLI(f.cli, paths: f.paths, ["batch", "rollback", "--id", batch])
        : try dispatch("batch.rollback", ["id": .string(batch)])
      #expect(rollback.fields?["status"]?.text == "rolled_back")
      #expect(try f.store.allBoardSummaries().isEmpty)
      #expect(try f.store.canvasViews() == original)
      #expect(try f.store.activeCanvasID() == f.store.canvasID)
      #expect(try f.store.database.read {
        try String.fetchOne($0, sql: "SELECT status FROM change_batch WHERE id=?", arguments: [batch])
      } == "rolled_back")
    }
  }

  @Test func nativeTemplatesUseTheBoardUndoStack() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let original = try f.store.canvasViews()
    for (index, template) in BoardTemplateCatalog.templates.enumerated() {
      let inCurrent = index.isMultiple(of: 2)
      let result = try f.store.createBoard(from: template, title: template.title(language: "en"),
        inCurrentCanvas: inCurrent, language: "en")
      try f.store.activateCanvas(result.canvasID)
      let target = f.store.canvas(result.canvasID)
      try checkLayout(target, boardID: result.boardID, template: template)
      #expect(try target.canvasRegions().map(\.title) == template.regionTitles(language: "en"))
      #expect(try target.latestCanvasEditID() == result.batchID)
      #expect(try target.replayMapEdit(redo: false, expectedBatchID: result.batchID))
      #expect(try f.store.allBoardSummaries().isEmpty)
      #expect(try f.store.canvasViews() == original)
      #expect(try f.store.activeCanvasID() == f.store.canvasID)
    }
  }

  private func checkLayout(_ store: AtlasStore, boardID: String, template: BoardTemplateCatalog.Template) throws {
    let groups = try store.canvasRegions()
    let entries = try store.atlasMap().entries
    #expect(groups.count == template.regionCount)
    #expect(!entries.isEmpty && entries.allSatisfy { $0.board?.boardID == boardID })
    for (index, group) in groups.enumerated() {
      #expect(groups.dropFirst(index + 1).allSatisfy { !group.frame.intersects($0.frame) })
    }
    let frames = entries.map { CanvasFootprint.reserved($0) }
    for (index, frame) in frames.enumerated() {
      #expect(frames.dropFirst(index + 1).allSatisfy { !frame.intersects($0) })
      #expect(groups.contains { $0.id == entries[index].regionID && $0.frame.contains(frame) })
    }
    try store.canvasDatabase.read { db in
      let layout = try BoardSpatialLayout.groups(db, board: boardID)
      let escaped = try BoardSpatialLayout.outOfBoundsCards(db, board: boardID, groups: layout)
      #expect(BoardSpatialLayout.warnings(layout, outOfBounds: escaped) == .list([]))
      #expect(try Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta") == 1)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM pragma_foreign_key_check") == 0)
    }
  }

  @Test func cliListsTemplatesAndValidatesInputWithoutAnAppConnection() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    f.service.revoke()
    let results = try BoardOfficeTests.runCLI(f.cli, paths: f.paths, ["board", "templates"])
    let decoded = try results.fields?["templates"]?.decoded([[String: AgentValue]].self)
    let items = try #require(decoded)
    #expect(items.count == BoardTemplateCatalog.templates.count)
    for (item, template) in zip(items, BoardTemplateCatalog.templates) {
      #expect(Set(item.keys) == ["id", "title", "summary", "region_count"])
      #expect(item["id"]?.text == template.id)
      #expect(item["title"]?.text?.isEmpty == false)
      #expect(item["summary"]?.text?.isEmpty == false)
      #expect(item["region_count"]?.integer == template.regionCount)
    }
    let failures: [([String], String)] = [
      (["--template", "unknown"], "UNKNOWN_TEMPLATE"),
      (["--template"], "MISSING_TEMPLATE"),
      (["--template", "", "--apply"], "MISSING_TEMPLATE"),
      (["--template", "--apply"], "MISSING_TEMPLATE"),
      ([], "MISSING_BOARD_INPUT"),
      (["--template", "system-design", "--markdown", "-"], "BOARD_INPUT_CONFLICT"),
      (["--json", "-", "--template", "system-design"], "BOARD_INPUT_CONFLICT"),
    ]
    for (arguments, code) in failures {
      let (data, status) = try run(f, ["board", "create", "--title", "Template"] + arguments)
      let error = try #require(JSONDecoder().decode(AgentReply.self, from: data).error)
      #expect(status == 2)
      #expect(error.code == code)
      if code != "BOARD_INPUT_CONFLICT" {
        #expect(BoardTemplateCatalog.templates.allSatisfy { error.message.contains($0.id) })
      }
    }
    _ = try BoardOfficeTests.runCLI(f.cli, paths: f.paths,
      ["board", "create", "--title", "Template", "--template", "system-design"], error: "APP_NOT_RUNNING")
    #expect(try f.store.allBoardSummaries().isEmpty)
  }

  @Test func mcpAdvertisesListsAndValidatesTemplates() throws {
    try checkMCP(connected: false)
  }

  @Test(.enabled(if: try allowsTemplateSocketBinding(), "Unix socket binding is denied by the environment"))
  func mcpCreatesFromTemplates() throws {
    try checkMCP(connected: true)
  }

  private func checkMCP(connected: Bool) throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    if connected { try f.authorize() } else { f.service.revoke() }
    let calls: [String] = [
      #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
      #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_board_templates","arguments":{}}}"#,
      #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"create_board","arguments":{"title":"Review","template":"meeting-review","new_canvas":true,"focus":true}}}"#,
      #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"create_board","arguments":{"title":"Review","template":"missing"}}}"#,
    ]
    let (data, status) = try run(f, ["mcp"], input: calls.joined(separator: "\n") + "\n")
    #expect(status == 0)
    let replies = try String(decoding: data, as: UTF8.self).split(separator: "\n").map {
      try JSONDecoder().decode(AgentValue.self, from: Data($0.utf8))
    }
    try #require(replies.count == calls.count)
    let tools = try #require(try replies[0].fields?["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    #expect(tools.contains { $0["name"]?.text == "list_board_templates" && $0["annotations"]?.fields?["readOnlyHint"] == .bool(true) })
    let create = try #require(tools.first { $0["name"]?.text == "create_board" })
    #expect(create["inputSchema"]?.fields?["properties"]?.fields?["template"] != nil)

    func payload(_ index: Int, error: Bool = false) throws -> String {
      let result = try #require(replies[index].fields?["result"]?.fields)
      #expect(result["isError"] == .bool(error))
      let content = try #require(try result["content"]?.decoded([[String: String]].self))
      return try #require(content.first?["text"])
    }
    let listed = try JSONDecoder().decode(AgentReply.self, from: Data(payload(1).utf8))
    #expect(listed.result?.fields?["templates"] != nil)
    if connected {
      let created = try JSONDecoder().decode(AgentReply.self, from: Data(payload(2).utf8))
      #expect(created.result?.fields?["status"]?.text == "applied")
      #expect(created.result?.fields?["canvas_id"]?.text != f.store.canvasID)
      #expect(created.result?.fields?["layout_warnings"] == .list([]))
    } else {
      #expect(try payload(2, error: true).contains("APP_NOT_RUNNING"))
    }
    let error = try payload(3, error: true)
    #expect(error.contains("UNKNOWN_TEMPLATE") && error.contains("meeting-review"))
  }

  private func run(_ f: BoardOfficeTests.Fixture, _ args: [String], input: String? = nil) throws -> (Data, Int32) {
    let process = Process(), output = Pipe(), stdin = Pipe()
    process.executableURL = f.cli
    process.arguments = args
    process.environment = ["LIVING_ATLAS_IPC_DIR": f.paths.directory.path]
    process.standardInput = stdin
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
    try stdin.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (data, process.terminationStatus)
  }

  @Test(arguments: ["zh-Hans", "en"])
  func commandPaletteFindsTheGalleryAndEachTemplateByName(_ language: String) throws {
    var opened = false
    var created: String?
    let items = CanvasCommandPalette.boardTemplateItems(language: language, open: { opened = true }, create: { created = $0.id })
    let command = language == "en" ? "New Board from Template" : "从模板新建画板"
    let initial = CanvasCommandPalette.matchingItems(items, query: "")
    #expect(initial.map(\.id) == ["cmd.board-templates"])
    let result = try #require(CanvasCommandPalette.matchingItems(items, query: command).first)
    #expect(result.title == command && result.shortcut == "⌥⌘N")
    result.run()
    #expect(opened)
    for template in BoardTemplateCatalog.templates {
      let title = template.title(language: language)
      let item = try #require(CanvasCommandPalette.matchingItems(items, query: title).first)
      #expect(item.title == title && item.id == "template." + template.id)
      item.run()
      #expect(created == template.id)
    }
  }
}
