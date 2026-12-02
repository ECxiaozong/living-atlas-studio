import AppKit
import AtlasIPC
import Foundation
import GRDB
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct CardRelationsStudioTests {
  private func cards(_ store: AtlasStore) throws -> (MapEntry, MapEntry) {
    let source = try store.quickCaptureCard(title: "潮汐记录", body: "每轮观察一次。", at: CGPoint(x: 100, y: 100))
    let destination = try store.quickCaptureCard(title: "航向选择", body: "记录顺流和逆流。", at: CGPoint(x: 640, y: 100))
    return (source, destination)
  }

  @Test func cardLinksRoundTripThroughBoardUndoAndBatchRollback() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let (source, destination) = try cards(f.store)
    let emptyHistory = try f.store.latestCanvasEditID()
    #expect(throws: AtlasStoreError.self) {
      try f.store.connectCards(fromCardID: source.id, toCardID: source.id)
    }
    #expect(try f.store.latestCanvasEditID() == emptyHistory)

    let change = try f.store.connectCards(fromCardID: source.id, toCardID: destination.id, note: "核对来路")
    let duplicate = try f.store.connectCards(fromCardID: source.id, toCardID: destination.id)
    let reversed = try f.store.connectCards(fromCardID: destination.id, toCardID: source.id)
    #expect(duplicate.link == change.link && duplicate.batchID == nil)
    #expect(reversed.link == change.link && reversed.batchID == nil)
    #expect(try f.store.latestCanvasEditID() == change.batchID)
    #expect(change.link.fromTitle == "潮汐记录" && change.link.toTitle == "航向选择")
    #expect(change.link.relation == .related_to && change.link.relationLabel == MapRelation.related_to.label)
    #expect(change.link.note == "核对来路")
    #expect(try f.store.listCardLinks(canvasID: f.store.canvasID) == [change.link])
    #expect(try f.store.listCardLinks(cardID: source.id) == [change.link])
    #expect(try f.store.listCardLinks(cardID: destination.id) == [change.link])

    let other = try f.store.createCanvasView(title: "旁支")
    let otherStore = f.store.canvas(other.id)
    let foreign = try otherStore.quickCaptureCard(title: "旁支卡片", body: "", at: .zero)
    #expect(try f.store.listCardLinks(canvasID: other.id).isEmpty)
    #expect(throws: AtlasStoreError.self) {
      try f.store.connectCards(fromCardID: source.id, toCardID: foreign.id)
    }

    let removeBatch = try f.store.disconnectCardLink(linkID: change.link.id)
    #expect(try f.store.listCardLinks().isEmpty)
    #expect(try f.store.replayMapEdit(redo: false, expectedBatchID: removeBatch))
    #expect(try f.store.listCardLinks() == [change.link])
    #expect(try f.store.replayMapEdit(redo: true, expectedBatchID: removeBatch))
    #expect(try f.store.listCardLinks().isEmpty)

    var grant = AtlasAgentGrant()
    grant.objects = nil
    grant.rollback = true
    func rollback(_ batch: String) throws -> String? {
      let request = AgentRequest(method: "batch.rollback", workspace: f.store.workspaceID,
        params: ["id": .string(batch)], capability: "", requestID: UUID().uuidString)
      return try f.service.dispatch(request, store: f.store, grant: grant).fields?["status"]?.text
    }
    let replacement = try f.store.connectCards(fromCardID: source.id, toCardID: destination.id)
    do {
      _ = try rollback(removeBatch)
      Issue.record("A rollback restored a duplicate link")
    } catch let fault as AgentFault {
      #expect(fault.code == "VERSION_CONFLICT")
    }
    #expect(try f.store.listCardLinks() == [replacement.link])
    #expect(try rollback(#require(replacement.batchID)) == "rolled_back")
    #expect(try rollback(removeBatch) == "rolled_back")
    #expect(try f.store.listCardLinks() == [change.link])
    #expect(try rollback(#require(change.batchID)) == "rolled_back")
    #expect(try f.store.listCardLinks().isEmpty)
    let checks = try f.store.database.read { db in
      try (Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta"),
        String.fetchOne(db, sql: "PRAGMA integrity_check"),
        Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil)
    }
    #expect(checks.0 == 1 && checks.1 == "ok" && checks.2)
  }

  @Test func quickCapturePersistsOptionalStatusPills() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let pills = AtlasStore.quickCaptureStatuses
    #expect(pills == [.init("待定", .ochre), .init("已定稿", .sage), .init("风险", .terracotta), .init("砍项", .plum)])
    let statuses: [BoardTag?] = pills + [.init("核心", .slate), nil]
    for status in statuses {
      let note = try store.quickCaptureCard(title: "Sample", body: "", status: status, at: .zero)
      let stored = try #require(try store.atlasMap().entries.first { $0.id == note.id })
      #expect(stored.board?.tags == (status.map { [$0] } ?? []))
    }
  }

  @Test func quickCaptureWritesBothDestinationsWithBoardUndo() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let region = try f.store.addMapTopic("观测")
    let tag = try #require(AtlasStore.quickCaptureStatuses.first { $0.name == "风险" })
    let grouped = try f.store.quickCaptureCard(title: "  风暴指标  ", body: "风力上升\n记录时间", status: tag,
      regionID: region, at: CGPoint(x: 1800, y: 400))
    let groupBatch = try #require(try f.store.latestCanvasEditID())
    let groupFrame = try #require(try f.store.canvasRegions().first { $0.id == region }?.frame)
    #expect(groupFrame.contains(CanvasFootprint.reserved(grouped)))
    #expect(grouped.regionID == region && grouped.board?.presentation == .standard)
    #expect(grouped.board?.tags == [tag])
    let written = try #require(try f.store.boardCard(target: grouped.target))
    #expect(written.title == "风暴指标" && written.body == "风力上升\n记录时间")

    let center = CGPoint(x: 2400, y: 700)
    let sticky = try f.store.quickCaptureCard(title: "顺手记", body: "明天继续", at: center)
    let stickyBatch = try #require(try f.store.latestCanvasEditID())
    #expect(sticky.regionID == nil && sticky.board?.presentation == .stickyNote)
    #expect(sticky.board?.tags.isEmpty == true)
    #expect(CanvasFootprint.reserved(sticky).contains(center))
    let stickyContent = try #require(try f.store.boardCard(target: sticky.target))
    #expect(stickyContent.title == "顺手记" && stickyContent.body == "明天继续")

    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store), size: CGSize(width: 850, height: 580))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))

    #expect(try f.store.latestCanvasEditID() == stickyBatch)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try f.store.boardCard(target: sticky.target) == nil)
    #expect(try f.store.atlasMap().entries.map(\.id) == [grouped.id])
    #expect(try f.store.latestCanvasEditID() == groupBatch)
    try harness.key(window, "z", code: 6, mods: .command)
    #expect(try f.store.atlasMap().entries.isEmpty)
    #expect(try f.store.boardCard(target: grouped.target) == nil)
    try harness.key(window, "z", code: 6, mods: [.command, .shift])
    #expect(try f.store.atlasMap().entries.first?.board?.tags == [tag])
  }

  @Test func quickCaptureStartsHiddenAndCommandReturnCommitsInBothAppearances() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let harness = BoardOfficeTests()
    let window = harness.nativeWindow(MapOverview(s: f.session, store: f.store), size: CGSize(width: 850, height: 580))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await harness.settle(window)
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))
    #expect(window.firstResponder === surface)

    for (appearance, title) in [(NSAppearance.Name.aqua, "晨间记事"), (.darkAqua, "夜间记事")] {
      window.appearance = NSAppearance(named: appearance)
      try await harness.settle(window, 200)
      f.session.quickCaptureRequest = UUID()
      try await harness.settle(window)
      let editor = try #require(window.firstResponder as? NSTextView, "\(appearance.rawValue)")
      #expect(editor.isFieldEditor && editor.isEditable)
      editor.insertText(title, replacementRange: editor.selectedRange())
      try await harness.settle(window, 100)
      let submit = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
        timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: 36))
      if !window.performKeyEquivalent(with: submit) { window.sendEvent(submit) }
      try await harness.settle(window)
      #expect(window.firstResponder === surface)
      let entry = try #require(try f.store.atlasMap().entries.first)
      #expect(try f.store.boardCard(target: entry.target)?.title == title)
      #expect(entry.board?.presentation == .stickyNote)

      try harness.key(window, "z", code: 6, mods: .command)
      #expect(try f.store.atlasMap().entries.isEmpty)
    }
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires permission to bind a local Unix socket"))
  func cliAndMCPUseTheSameLinksAndRespectExplicitApply() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let (source, destination) = try cards(f.store)
    try f.authorize()

    let add = ["board", "link", "add", "--from", source.id, "--to", destination.id,
      "--relation", "contradicts", "--note", "观察结果不同"]
    #expect(try f.call(add).fields?["status"]?.text == "preview")
    #expect(try f.store.listCardLinks().isEmpty)
    let applied = try f.call(add + ["--apply", "--request-id", "link-add"])
    #expect(try f.call(add + ["--apply", "--request-id", "link-add"]) == applied)
    let link = try #require(try applied.fields?["link"]?.decoded(BoardCardLink.self))
    #expect(link.relation == .contradicts)
    let edge = try #require(try f.store.atlasMap().edges.first { $0.id == link.id })
    #expect(edge.relationKind == .contradicts)
    #expect(try f.store.canvasRelationSource(version: #require(edge.relationVersion)).kind == .contradicts)
    let cliList = try f.call(["board", "link", "list", "--card", destination.id])
    #expect(try cliList.fields?["links"]?.decoded([BoardCardLink].self) == [link])

    let responses = try mcp(f, [
      ["method": "tools/list"],
      call("list_card_links", ["card_id": source.id]),
      call("connect_cards", ["from_card_id": destination.id, "to_card_id": source.id, "relation": "supports"]),
      call("connect_cards", ["from_card_id": destination.id, "to_card_id": source.id, "relation": "supports", "apply": true]),
      call("list_card_links", ["card_id": destination.id]),
    ])
    let tools = try #require(try responses[0].fields?["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    let list = try #require(tools.first { $0["name"]?.text == "list_card_links" })
    #expect(list["annotations"]?.fields?["readOnlyHint"] == .bool(true))
    #expect(try mcpReply(responses[1]) == cliList)
    #expect(try mcpReply(responses[2]).fields?["status"]?.text == "preview")
    let mcpApplied = try mcpReply(responses[3])
    #expect(mcpApplied.fields?["status"]?.text == "applied")
    let connected = try #require(try mcpApplied.fields?["link"]?.decoded(BoardCardLink.self))
    #expect(connected.fromCardID == destination.id && connected.toCardID == source.id)
    #expect(try mcpReply(responses[4]).fields?["links"]?.decoded([BoardCardLink].self).count == 2)

    let remove = ["board", "link", "remove", "--id", link.id]
    #expect(try f.call(remove).fields?["status"]?.text == "preview")
    #expect(try f.store.listCardLinks().count == 2)
    let removed = try f.call(remove + ["--apply"])
    #expect(try f.store.listCardLinks() == [connected])
    let batch = try #require(removed.fields?["batch_id"]?.text)
    #expect(try f.call(["batch", "rollback", "--id", batch]).fields?["status"]?.text == "rolled_back")
    #expect(try f.store.listCardLinks().count == 2)

    try f.authorize(objects: [source.target])
    #expect(try f.call(["board", "link", "list"]).fields?["links"]?.decoded([BoardCardLink].self) == [])
    _ = try f.call(add + ["--apply"], error: AgentFault.denied.code)
    _ = try f.call(remove + ["--apply"], error: AgentFault.denied.code)
  }

  @Test func agentPreviewsAreReadOnlyAndScopedWritesRequireBothCards() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let (source, destination) = try cards(f.store)
    let endpoints = ["from": AgentValue.string(source.id), "to": .string(destination.id),
      "relation": .string("contradicts"), "note": .string("观察结果不同")]
    var grant = AtlasAgentGrant()
    grant.objects = nil
    func dispatch(_ method: String, _ params: [String: AgentValue] = [:]) throws -> AgentValue {
      let request = AgentRequest(method: "board.link." + method, workspace: f.store.workspaceID,
        params: params, capability: "", requestID: UUID().uuidString)
      return try f.service.dispatch(request, store: f.store, grant: grant)
    }
    let apply = endpoints.merging(["apply": .bool(true)]) { _, flag in flag }
    let database = f.store.directory.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    #expect(try dispatch("add", endpoints).fields?["status"]?.text == "preview")
    #expect(try dispatch("list").fields?["links"] == .list([]))
    #expect(try Data(contentsOf: database) == before)
    #expect(throws: AgentFault.denied) { try dispatch("add", apply) }

    grant.apply = true
    let added = try dispatch("add", apply)
    let link = try #require(try added.fields?["link"]?.decoded(BoardCardLink.self))
    #expect(link.relation == .contradicts && link.note == "观察结果不同")
    #expect(try dispatch("list", ["card": .string(destination.id)]).fields?["links"]?.decoded([BoardCardLink].self) == [link])
    let edge = try #require(try f.store.atlasMap().edges.first { $0.id == link.id })
    let version = try #require(edge.relationVersion)
    #expect(edge.relationKind == .contradicts)
    #expect(try f.store.canvasRelationSource(version: version).kind == .contradicts)

    let id: [String: AgentValue] = ["id": .string(link.id)]
    let delete = id.merging(["apply": .bool(true)]) { _, flag in flag }
    #expect(try dispatch("remove", id).fields?["status"]?.text == "preview")
    #expect(try f.store.listCardLinks() == [link])
    grant.objects = [source.target]
    #expect(try dispatch("list").fields?["links"] == .list([]))
    #expect(throws: AgentFault.denied) { try dispatch("add", apply) }
    #expect(throws: AgentFault.denied) { try dispatch("remove", delete) }
    grant.objects = nil
    #expect(try dispatch("remove", delete).fields?["status"]?.text == "applied")
    #expect(try f.store.listCardLinks().isEmpty)
  }

  @Test func cliHelpAndMCPAdvertiseCardLinksWithoutAService() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let help = try JSONDecoder().decode([String: [String]].self,
      from: run(f, arguments: ["board", "link", "--help"], input: Data()))
    let usage = try #require(help["usage"])
    #expect(usage.count == 3)
    #expect(usage[0] == "board link list [--card CARD_ID]")
    #expect(usage[1].contains("contradicts") && usage[1].contains("--apply"))
    #expect(usage[2] == "board link remove --id LINK_ID [--apply]")

    let responses = try mcp(f, [
      ["method": "tools/list"],
      call("list_card_links", ["card_id": 5]),
      call("connect_cards", ["from_card_id": "a", "to_card_id": "b", "apply": 1]),
    ])
    let tools = try #require(try responses[0].fields?["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    let list = try #require(tools.first { $0["name"]?.text == "list_card_links" })
    #expect(list["annotations"]?.fields?["readOnlyHint"] == .bool(true))
    let connect = try #require(tools.first { $0["name"]?.text == "connect_cards" })
    let required = try connect["inputSchema"]?.fields?["required"]?.decoded([String].self)
    #expect(required == ["from_card_id", "to_card_id"])
    for reply in responses.dropFirst() {
      #expect(reply.fields?["error"]?.fields?["code"]?.integer == -32602)
    }
  }

  @Test func commandPaletteFindsCaptureAndInspectionInBothLanguages() throws {
    for (language, capture, inspect) in [
      ("zh-Hans", "快速新建卡片", "查看选中卡片连线"),
      ("en", "Quick Capture Card", "Inspect Card Links"),
    ] {
      var actions: [String] = []
      let items = CanvasCommandPalette.cardStudioItems(language: language,
        capture: { actions.append("capture") }, inspect: { actions.append("inspect") })
      for title in [capture, inspect] {
        let item = try #require(CanvasCommandPalette.matchingItems(items, query: title).first)
        #expect(item.title == title)
        item.run()
      }
      #expect(actions == ["capture", "inspect"])
      let noSelection = CanvasCommandPalette.cardStudioItems(language: language, capture: {}, inspect: nil)
      #expect(CanvasCommandPalette.matchingItems(noSelection, query: inspect).isEmpty)
    }
  }

  private func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
    ["method": "tools/call", "params": ["name": name, "arguments": arguments]]
  }

  private func mcp(_ f: BoardOfficeTests.Fixture, _ requests: [[String: Any]]) throws -> [AgentValue] {
    var input = Data()
    for (id, var request) in requests.enumerated() {
      request["id"] = id
      request["jsonrpc"] = "2.0"
      input.append(try JSONSerialization.data(withJSONObject: request) + Data([10]))
    }
    let data = try run(f, arguments: ["mcp"], input: input)
    let responses = try data.split(separator: 10).map { try JSONDecoder().decode(AgentValue.self, from: Data($0)) }
    try #require(responses.count == requests.count)
    return responses
  }

  private func run(_ f: BoardOfficeTests.Fixture, arguments: [String], input data: Data) throws -> Data {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = f.cli
    process.arguments = arguments
    process.environment = ["LIVING_ATLAS_IPC_DIR": f.paths.directory.path]
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    try input.fileHandleForWriting.write(contentsOf: data)
    try input.fileHandleForWriting.close()
    let result = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    return result
  }

  private func mcpReply(_ value: AgentValue) throws -> AgentValue {
    let result = try #require(value.fields?["result"]?.fields)
    #expect(result["isError"] == .bool(false))
    let content = try #require(try result["content"]?.decoded([[String: String]].self))
    let text = try #require(content.first?["text"])
    let reply = try JSONDecoder().decode(AgentReply.self, from: Data(text.utf8))
    return try #require(reply.result)
  }
}
