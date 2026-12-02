import AppKit
import AtlasIPC
import GRDB
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct BoardDoctorTests {
  @Test func diagnosesStructureAndReviewsWithoutChangingDatabaseBytes() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let liveGroup = try store.createMapRegion(title: "Design", frame: CGRect(x: 0, y: 0, width: 900, height: 800))
    let subgroup = try store.createMapRegion(title: "Rules", parentID: liveGroup,
      frame: CGRect(x: 15, y: 15, width: 870, height: 740))
    let emptyGroup = try store.createMapRegion(title: "Unused", frame: CGRect(x: 960, y: 0, width: 500, height: 500))
    let pending = try addCard(store, title: "Turn order", x: 50, y: 60, region: subgroup,
      tags: [.init("核心", .slate), .init("待定", .ochre), .init("风险", .terracotta)])
    let finalized = try addCard(store, title: "Action limit", x: 210, y: 100, region: subgroup, tags: [.init("已定稿", .sage)])
    let cut = try addCard(store, title: "Extra turn", x: 480, y: 60, region: subgroup, tags: [.init("砍项", .plum)])
    let legacy = try addCard(store, title: "Draft rules", x: 50, y: 260, region: subgroup, tags: [.init("未定稿", .ochre)])
    let heading = try addCard(store, title: "Unused heading", x: 980, y: 30, region: emptyGroup, role: .module)
    let sticky = try store.addBoardNote(at: CGPoint(x: 1650, y: 190), body: "Keep this", exact: true)
    let writing = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 2200, y: 200), initialText: "# Loose plan")
    let document = try #require(try store.canvasDatabase.read(AtlasStore.mapEntries).first { $0.target == writing.id })

    let plugins = f.root.appendingPathComponent("plugins")
    let editor = plugins.appendingPathComponent("board-doctor-editor")
    try FileManager.default.createDirectory(at: editor, withIntermediateDirectories: true)
    try Data(#"{"schemaVersion":2,"id":"board-doctor-editor","name":"Editor","widget":{"entry":"index.html"}}"#.utf8)
      .write(to: editor.appendingPathComponent("manifest.json"))
    try Data("<title>Editor</title>".utf8).write(to: editor.appendingPathComponent("index.html"))
    try Data("{}".utf8).write(to: store.directory.appendingPathComponent("present.json"))
    let missingPlugin = try addCard(store, title: "Prototype", x: 50, y: 440, region: subgroup,
      body: widget(plugin: "board-doctor-absent", file: "present.json"))
    let missingFile = try addCard(store, title: "Level editor", x: 400, y: 440, region: subgroup,
      body: widget(plugin: "board-doctor-editor", file: "missing.json"))
    let working = try addCard(store, title: "Live editor", x: 50, y: 610, region: subgroup,
      body: widget(plugin: "board-doctor-editor", file: "present.json"))
    let anchor = ["room": "lobby", "x": "52.5", "y": "18"]
    let mark = try store.addBoardReviewMark(targetID: missingFile.id, kind: .risk, note: "Check this coordinate", anchor: anchor)
    let groupMark = try store.addBoardReviewMark(targetID: liveGroup, note: "Discuss the full section")
    let resolved = try store.addBoardReviewMark(targetID: working.id, note: "Already done")
    try store.resolveBoardReviewMark(resolved)
    let removed = try addCard(store, title: "Removed card", x: 1600, y: 360)
    let orphan = try store.addBoardReviewMark(targetID: removed.id, note: "Retain the decision history")
    // Simulate a mark persisted before it recorded the owning canvas.
    try store.canvasDatabase.write { db in
      try db.execute(sql: "UPDATE workspace_settings SET value_json=json_remove(value_json,'$.canvas_id') WHERE key=?",
                     arguments: [BoardReviewMark.prefix + orphan.id])
    }
    try store.removeMapEntries([removed])
    let another = try store.createCanvasView(title: "Other board")
    let other = store.canvas(another.id)
    let otherCard = try addCard(other, title: "Another card", x: 10, y: 20)
    let otherMark = try other.addBoardReviewMark(targetID: otherCard.id, note: "Different board")
    try other.removeMapEntries([otherCard])

    let sticker = CanvasSketchElement(id: "sticker", kind: .text, points: [.init(x: 65.25, y: 74.5)],
                                    ink: .red, text: "Review pacing")
    try store.appendCanvasSketch(sticker)
    try store.appendCanvasSketch(.init(id: "pen", kind: .freehand,
      points: [.init(x: 32, y: 44), .init(x: 80, y: 90)], ink: .red))

    let database = store.directory.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    let report = try BoardDoctor.inspect(store, pluginsDirectory: plugins)
    let counts = report.statusCounts
    #expect(counts.total == 10)
    #expect(counts.core == 1 && counts.finalized == 1 && counts.pending == 2 && counts.risk == 1 && counts.cut == 1)
    #expect(counts.noStatus == 6)
    #expect(report.pendingAndRiskCards.map(\.id) == [pending.id, legacy.id])
    #expect(report.pendingAndRiskCards.first?.tags == pending.board?.tags)
    #expect(report.pendingAndRiskCards.first?.regionTitle == "Rules")
    #expect(Set(report.unresolvedMarks.map(\.id)) == [mark.id, groupMark.id, orphan.id])
    #expect(report.unresolvedMarks.first { $0.id == mark.id }?.anchor == anchor)
    let annotation = try #require(report.sketchAnnotations.first)
    #expect(report.sketchAnnotations.count == 1 && annotation.id == sticker.id && annotation.text == sticker.text)
    #expect(annotation.x == 65.25 && annotation.y == 74.5)
    #expect(annotation.targetCardID == pending.id && annotation.regionID == subgroup && annotation.regionTitle == "Rules")

    let byKind = Dictionary(grouping: report.findings, by: \.kind)
    #expect(report.findings.count == 7)
    let overlap = try #require(byKind[.overlappingCards]?.first)
    #expect(overlap.target?.id == pending.id && overlap.otherCard?.id == finalized.id)
    #expect(byKind[.emptyRegion]?.map { $0.target?.id } == [emptyGroup])
    #expect(byKind[.ungroupedStickyNote]?.map { $0.target?.id } == [sticky.id])
    #expect(byKind[.ungroupedCard]?.map { $0.target?.id } == [document.id])
    #expect(byKind[.missingWidgetPlugin]?.first?.target?.id == missingPlugin.id)
    #expect(byKind[.missingWidgetPlugin]?.first?.pluginID == "board-doctor-absent")
    #expect(byKind[.missingWidgetFile]?.first?.target?.id == missingFile.id)
    #expect(byKind[.missingWidgetFile]?.first?.file == "missing.json")
    #expect(byKind[.orphanedMark]?.map(\.markID) == [orphan.id])
    #expect(!report.findings.contains { $0.target?.id == heading.id || $0.target?.id == cut.id })
    #expect(try BoardDoctor.inspect(store, boardID: another.id, pluginsDirectory: plugins).unresolvedMarks == [otherMark])
    #expect(try store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") } == 1)
    #expect(try Data(contentsOf: database) == before)

    let orphanedMark = try #require(report.unresolvedMarks.first { $0.id == orphan.id })
    #expect(try store.resolveBoardReviewMark(orphanedMark))
    let afterResolve = try BoardDoctor.inspect(store, pluginsDirectory: plugins)
    #expect(!afterResolve.unresolvedMarks.contains { $0.id == orphan.id })
    #expect(!afterResolve.findings.contains { $0.kind == .orphanedMark })
  }

  @Test func finalizeReplacesPendingAndCommandZRestoresTheOriginalTags() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let tags: [BoardTag] = [.init("待定", .ochre), .init("核心", .slate), .init("风险", .terracotta)]
    let card = try addCard(f.store, title: "Turn order", x: 90, y: 90, tags: tags)
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store), size: CGSize(width: 850, height: 580))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))
    #expect(try f.store.finalizeBoardCard(card))
    #expect(try !f.store.finalizeBoardCard(card))
    #expect(try tagsFor(card, in: f.store) == ["已定稿", "核心", "风险"])

    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try tagsFor(card, in: f.store) == tags.map(\.name))
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    #expect(try tagsFor(card, in: f.store) == ["已定稿", "核心", "风险"])

    let risk = try addCard(f.store, title: "Balance", x: 380, y: 90, tags: [.init("风险", .terracotta)])
    #expect(try f.store.finalizeBoardCard(risk))
    #expect(try tagsFor(risk, in: f.store) == ["风险", "已定稿"])
  }

  @Test func agentDispatchAndOfflineCLIExposeTheReadOnlyCommand() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let setup = try reportFixture(f.store)
    let expected = try BoardDoctor.inspect(f.store)
    let request = AgentRequest(method: "board.doctor", workspace: f.store.workspaceID, params: [:],
      capability: "", requestID: "doctor-test")
    let reply = try f.service.dispatch(request, store: f.store, grant: readOnlyGrant)
    #expect(try reply.decoded(BoardHealthReport.self) == expected)
    #expect(expected.canvasID == setup.activeCanvas)
    #expect(throws: AgentFault.denied) { try f.service.dispatch(request, store: f.store, grant: AtlasAgentGrant()) }
    let target = AgentRequest(method: "board.doctor", workspace: f.store.workspaceID, params: ["board": .string(setup.board)],
      capability: "", requestID: "doctor-test-target")
    let selected = try f.service.dispatch(target, store: f.store, grant: readOnlyGrant).decoded(BoardHealthReport.self)
    #expect(selected.boardID == setup.board && selected.canvasID == "atlas")
    #expect(selected.statusCounts.pending == 1 && selected.statusCounts.risk == 0)

    let help = try JSONDecoder().decode([String: [String]].self, from: runCLI(f, ["board", "doctor", "--help"]))
    #expect(help["usage"] == ["board doctor [--board BOARD_ID] [--format json|markdown]"])
    let markdown = AgentRequest(method: "board.doctor", workspace: f.store.workspaceID,
      params: ["format": .string("markdown")], capability: "")
    #expect(try f.service.dispatch(markdown, store: f.store, grant: readOnlyGrant) == .string(BoardReviewSummaryMarkdown.render(expected)))
    let invalid = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths,
      ["board", "doctor", "--format", "html"], expectedStatus: 2)
    let error = try #require(try JSONDecoder().decode(AgentReply.self, from: invalid).error)
    #expect(error.code == "INVALID_REQUEST")
    #expect(error.message.contains("--format json") && error.message.contains("--format markdown"))
    let responses = try runMCP(f, requests: [
      #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
      #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"diagnose_board_health","arguments":{"board_id":123}}}"#,
    ])
    let tools = try #require(try responses.first?.fields?["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    let doctor = try #require(tools.first { $0["name"]?.text == "diagnose_board_health" })
    #expect(doctor["annotations"]?.fields?["readOnlyHint"] == .bool(true))
    #expect(responses.last?.fields?["error"]?.fields?["code"]?.integer == -32602)
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires permission to bind a local Unix socket"))
  func cliAndMCPReturnTheSameReadOnlyReports() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let (board, activeCanvas, activeCard) = try reportFixture(f.store)
    let activeStore = f.store.canvas(activeCanvas)
    let note = String(repeating: "x", count: 8_000)
    // Exercise a complete report beyond the ordinary IPC page limit.
    for _ in 0..<132 { try activeStore.addBoardReviewMark(targetID: activeCard.id, note: note) }
    try f.service.authorize(readOnlyGrant, for: f.store)

    let database = f.store.directory.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    let active = try f.call(["board", "doctor"]).decoded(BoardHealthReport.self)
    #expect(active == (try BoardDoctor.inspect(f.store)))
    #expect(active.canvasID == activeCanvas && active.pendingAndRiskCards.map(\.id) == [activeCard.id])
    #expect(active.unresolvedMarks.count == 132)
    let selected = try f.call(["board", "doctor", "--board", board]).decoded(BoardHealthReport.self)
    #expect(selected == (try BoardDoctor.inspect(f.store, boardID: board)))
    #expect(selected.boardID == board && selected.canvasID == "atlas")
    #expect(selected.statusCounts.pending == 1 && selected.statusCounts.risk == 0)
    #expect(try f.call(["board", "doctor", "--board", board, "--format", "json"]).decoded(BoardHealthReport.self) == selected)
    let markdown = try runCLI(f, ["board", "doctor", "--board", board, "--format", "markdown"])
    #expect(markdown == Data(BoardReviewSummaryMarkdown.render(selected).utf8))
    _ = try f.call(["board", "doctor", "--board", "missing"], error: "BOARD_NOT_FOUND")

    let requests = [
      #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
      #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"diagnose_board_health","arguments":{}}}"#,
      #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"diagnose_board_health","arguments":{"board_id":"\#(board)"}}}"#,
    ]
    let responses = try runMCP(f, requests: requests)
    try #require(responses.count == requests.count)
    let tools = try #require(try responses[0].fields?["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    let tool = try #require(tools.first { $0["name"]?.text == "diagnose_board_health" })
    #expect(tool["annotations"]?.fields?["readOnlyHint"] == .bool(true))
    for (response, expected) in zip(responses.dropFirst(), [active, selected]) {
      let result = try #require(response.fields?["result"]?.fields)
      #expect(result["isError"] == .bool(false))
      let content = try #require(try result["content"]?.decoded([[String: String]].self))
      let text = try #require(content.first?["text"])
      let reply = try JSONDecoder().decode(AgentReply.self, from: Data(text.utf8))
      #expect(try reply.result?.decoded(BoardHealthReport.self) == expected)
    }
    var restricted = readOnlyGrant
    restricted.objects = [activeCard.target]
    try f.service.authorize(restricted, for: f.store)
    _ = try f.call(["board", "doctor"], error: "CAPABILITY_DENIED")
    #expect(try Data(contentsOf: database) == before)
  }

  @Test func bilingualPaletteCommandOpensTheInboxAndEscapeClosesIt() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let harness = BoardOfficeTests()
    let map = MapOverview(s: f.session, store: f.store)
    let window = harness.nativeWindow(map.frame(width: 850, height: 580), size: CGSize(width: 850, height: 580))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    #expect(!f.session.boardReviewHubOpen)
    for (language, title, query) in [
      ("zh-Hans", "打开评审与健康体检", "评审 健康体检"),
      ("en", "Open Review & Health Inbox", "review health inbox"),
    ] {
      f.session.openCanvasPalette()
      #expect(f.session.commandPalette)
      let item = CanvasCommandPalette.reviewHubItem(language: language, open: f.session.openBoardReviewHub)
      let result = try #require(CanvasCommandPalette.matchingItems([item], query: query).first)
      #expect(result.title == title && result.shortcut == "⇧⌘R")
      let wired = try #require(CanvasCommandPalette.matchingItems(map.commandPaletteItems(), query: query)
        .first { $0.id == item.id })
      wired.run()
      #expect(f.session.boardReviewHubOpen && !f.session.commandPalette)
      try await harness.settle(window, 180)
      let surface = try #require(CanvasHistoryRoute.canvas(in: window))
      #expect(window.makeFirstResponder(surface))
      let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
      surface.keyDown(with: escape)
      #expect(!f.session.boardReviewHubOpen)
    }
  }

  private var readOnlyGrant: AtlasAgentGrant {
    var grant = AtlasAgentGrant()
    grant.objects = nil
    return grant
  }

  private func reportFixture(_ store: AtlasStore) throws -> (board: String, activeCanvas: String, activeCard: MapEntry) {
    let board = UUID().uuidString
    _ = try addCard(store, title: "Rules", x: 150, y: 100, tags: [.init("待定", .ochre)], boardID: board)
    _ = try addCard(store, title: "Other rules", x: 420, y: 100,
      tags: [.init("风险", .terracotta)], boardID: UUID().uuidString)
    let canvas = try store.createCanvasView(title: "Active board")
    try store.activateCanvas(canvas.id)
    let activeCard = try addCard(store.canvas(canvas.id), title: "Current decision", x: 50, y: 70, tags: [.init("待定", .ochre)])
    return (board, canvas.id, activeCard)
  }

  private func addCard(_ store: AtlasStore, title: String, x: Double, y: Double, region: String? = nil,
                       tags: [BoardTag] = [], role: BoardNode.Role = .outline, body: String = "",
                       boardID: String? = nil) throws -> MapEntry {
    var metadata = BoardPlacement(presentation: .standard)
    metadata.tags = tags
    metadata.role = role
    metadata.boardID = boardID
    return try store.canvasDatabase.write {
      try AtlasStore.addManualBoardEntry($0, meta: metadata, title: title, body: body, at: CGPoint(x: x, y: y),
        size: CGSize(width: 240, height: 130), label: title, region: region, insertion: .atPointer)
    }
  }

  private func tagsFor(_ entry: MapEntry, in store: AtlasStore) throws -> [String] {
    try #require(try store.canvasDatabase.read(AtlasStore.mapEntries).first { $0.id == entry.id }?.board?.tags.map(\.name))
  }

  private func widget(plugin: String, file: String) -> String {
    "```atlas-widget\nplugin: \(plugin)\nfile: \(file)\n```"
  }

  private func runMCP(_ f: BoardOfficeTests.Fixture, requests: [String]) throws -> [AgentValue] {
    let data = try runCLI(f, ["mcp"], input: requests.joined(separator: "\n") + "\n")
    return try String(decoding: data, as: UTF8.self).split(separator: "\n").map {
      try JSONDecoder().decode(AgentValue.self, from: Data($0.utf8))
    }
  }

  private func runCLI(_ f: BoardOfficeTests.Fixture, _ arguments: [String], input text: String? = nil) throws -> Data {
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = f.cli
    process.arguments = arguments
    process.environment = ["LIVING_ATLAS_IPC_DIR": f.paths.directory.path]
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    if let text { try input.fileHandleForWriting.write(contentsOf: Data(text.utf8)) }
    try input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return data
  }

  nonisolated static func localSocketAvailable() -> Bool {
    let directory = URL(fileURLWithPath: "/private/tmp/la-doctor-" + UUID().uuidString.prefix(12))
    defer { try? FileManager.default.removeItem(at: directory) }
    let server = AgentSocketServer(paths: AgentPaths(directory: directory)) { AgentReply($0.requestID, error: .invalid) }
    do {
      try server.start()
      server.stop()
      return true
    } catch let error as AgentFault {
      return error.code != "IPC_IN_USE"
    } catch {
      return true
    }
  }
}
