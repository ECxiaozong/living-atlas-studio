import Darwin
import Foundation
import Testing

@testable import AtlasCore
@testable import AtlasIPC

@Suite struct AgentCommandTests {
  @Test func cliAndRunningHostSharePermissionsHistoryAndTransactions() throws {
    let root = URL(fileURLWithPath: "/private/tmp/la-" + UUID().uuidString.prefix(10))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
    let suite = "atlas.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = try AtlasStore(directory: root.appendingPathComponent("sample"))
    defer {
      try? AtlasSearchIndex.removeCache(for: store.directory, workspaceID: store.workspaceID)
    }
    let service = AtlasAgentService(paths: paths, preferences: defaults)
    defer { service.revoke() }
    service.attach(store: store)
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        ".build/out/Products/Debug/atlas")
    var steps: [[String: String]] = []
    func call(_ args: [String], _ expected: String = "OK") throws -> AgentValue {
      let task = Process()
      let out = Pipe()
      let err = Pipe()
      task.executableURL = cli
      task.arguments = args
      task.environment = ["LIVING_ATLAS_IPC_DIR": paths.directory.path]
      task.standardOutput = out
      task.standardError = err
      try task.run()
      let data = out.fileHandleForReading.readDataToEndOfFile()
      task.waitUntilExit()
      let reply = try JSONDecoder().decode(AgentReply.self, from: data)
      let actual = reply.error?.code ?? "OK"
      #expect(actual == expected)
      #expect(task.terminationStatus == (expected == "OK" ? 0 : 2))
      steps.append([
        "command": args.prefix(while: { !$0.hasPrefix("--") }).joined(separator: " "),
        "result": actual,
      ])
      return reply.result ?? .null
    }
    func object(_ body: String) throws -> WritingItem {
      let x = try store.createWriting(.idea)
      return try store.publishWriting(
        store.saveWritingDraft(x, body: body),
        blocks: [.init(kind: "paragraph", start: 0, end: body.unicodeScalars.count, text: body)])
    }
    let body = "长材料原始版本。" + String(repeating: "金石共鸣，分段复核。", count: 570)
    let item = try object(body)
    let other = try object("另一份不授权的内容。")
    let companion = try object("金石共鸣，第二条材料。")
    let all = try store.atlasMap().entries
    let entry = try #require(all.first { $0.target == item.id })
    _ = try call(["workspace", "list"])
    var grant = AtlasAgentGrant()
    grant.objects = [item.id, companion.id]
    try service.authorize(grant, for: store)
    #expect(try paths.checkedSocket() > 0)
    for (url, mode) in [(paths.directory, 0o700), (paths.socket, 0o700), (paths.credential, 0o600)] {
      let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
      #expect(attrs[.posixPermissions] as? Int == mode)
    }
    _ = try call(["workspace", "list"])
    _ = try call(["workspace", "list", "--workspace", "other-workspace"], "CAPABILITY_DENIED")
    _ = try call(["read", "--id", other.id], "CAPABILITY_DENIED")
    _ = try call(["content", "create", "--body", "新灵感"], "CAPABILITY_DENIED")
    let found = try call(["search", "--query", "金石共鸣", "--limit", "1"])
    let next = try #require(found.fields?["next_cursor"]?.text)
    _ = try call(["search", "--query", "金石共鸣", "--limit", "1", "--cursor", next])
    let page = try call(["read", "--id", item.id, "--limit", "1"])
    let cursor = try #require(page.fields?["next_cursor"]?.text)
    let changed = try store.saveWritingDraft(item, body: "正式第二版。")
    _ = try store.publishWriting(
      changed, blocks: [.init(kind: "paragraph", start: 0, end: 6, text: "正式第二版。")])
    let pinned = try call(["read", "--id", item.id, "--limit", "1", "--cursor", cursor])
    let row = try #require(try pinned.fields?["items"]?.decoded([AgentValue].self).first)
    #expect(row.fields?["version"]?.text == item.currentVersionID)
    #expect(row.fields?["start"]?.integer == 2048)
    _ = try call(
      ["read", "--id", item.id, "--version", item.currentVersionID!], "CAPABILITY_DENIED")
    let fd = try SocketIO.make()
    defer { close(fd) }
    #expect(try SocketIO.address(paths.socket.path, { connect(fd, $0, $1) }) == 0)
    let old = try paths.readCredential()
    let wire = try SocketIO.frame(
      JSONEncoder().encode(
        AgentRequest(
          method: "workspace.list", workspace: store.workspaceID, capability: old.token,
          requestID: "wire")))
    try SocketIO.write(fd, data: Data(wire.prefix(2)))
    try SocketIO.write(fd, data: Data(wire.dropFirst(2)) + wire)
    for _ in 0..<2 {
      #expect(try JSONDecoder().decode(AgentReply.self, from: SocketIO.next(fd)).result != nil)
    }
    for invalid in [Data([0xff]), Data("{".utf8)] {
      try SocketIO.write(fd, data: SocketIO.frame(invalid))
      #expect(
        try JSONDecoder().decode(AgentReply.self, from: SocketIO.next(fd)).error?.code
          == "INVALID_REQUEST")
    }
    grant.create = true
    grant.propose = true
    grant.history = true
    try service.authorize(grant, for: store)
    try SocketIO.write(fd, data: wire)
    #expect(
      try JSONDecoder().decode(AgentReply.self, from: SocketIO.next(fd)).error?.code
        == "CAPABILITY_DENIED")
    try SocketIO.write(fd, data: Data([0, 16, 0, 1]))
    #expect(throws: AgentFault.self) { try SocketIO.next(fd) }
    _ = try call(["read", "--id", item.id, "--version", item.currentVersionID!, "--limit", "1"])
    let create = ["content", "create", "--request-id", "event-1", "--body", "命令行写入的测试灵感。"]
    let created = try call(create)
    let again = try call(create)
    #expect(created == again)
    _ = try call(
      ["content", "create", "--request-id", "event-1", "--body", "不同载荷"], "REQUEST_CONFLICT")
    #expect(try store.writings().filter { $0.id == created.fields?["id"]?.text }.count == 1)
    let edit = OrganizationEdit(
      id: "move", action: .move, target: entry.id, reason: "测试可逆整理", x: 410, y: 420)
    func proposal(_ e: OrganizationEdit) throws -> String {
      let input: AgentValue = .object([
        "title": .string("本机复评"), "placements": .list([.string(entry.id)]),
        "edits": try .encoded([e]),
      ])
      let value = try call([
        "proposal", "submit", "--json",
        String(decoding: try JSONEncoder().encode(input), as: UTF8.self),
      ])
      return try #require(value.fields?["id"]?.text)
    }
    let plan = try proposal(edit)
    #expect(try store.organizationPlans().contains { $0.id == plan && $0.status == "reviewable" })
    _ = try call(["batch", "diff", "--id", plan])
    _ = try call(["batch", "apply", "--id", plan], "approval_required")
    grant.apply = true
    grant.rollback = true
    try service.authorize(grant, for: store)
    let apply = ["batch", "apply", "--id", plan, "--request-id", "change-one"]
    #expect(try call(apply) == call(apply))
    _ = try call(["batch", "rollback", "--id", plan])
    #expect(try store.atlasMap().entries.first { $0.id == entry.id }?.x == entry.x)
    let remove = try proposal(
      .init(id: "remove", action: .removeEntrance, target: entry.id, reason: "测试未经授权移除"))
    _ = try call(["batch", "apply", "--id", remove], "approval_required")
    let rewrite = try proposal(
      .init(
        id: "text", action: .rewrite, target: entry.id, reason: "测试 CLI 作者和原始版本分工",
        body: "经过终端提案核实的新正文。"))
    _ = try call(["batch", "apply", "--id", rewrite])
    let revised = try #require(store.writings().first { $0.id == item.id })
    #expect(try store.writingVersions(revised).first?.body == "经过终端提案核实的新正文。")
    _ = try call(["batch", "rollback", "--id", rewrite])
    let conflict = try proposal(edit)
    _ = try call(["batch", "apply", "--id", conflict])
    let currentEntry = try #require(store.atlasMap().entries.first { $0.id == entry.id })
    try store.moveMapEntries([currentEntry], dx: 7, dy: 8)
    _ = try call(["batch", "rollback", "--id", conflict], "VERSION_CONFLICT")
    let archive = root.appendingPathComponent("out.latlas")
    _ = try store.exportProject(to: archive)
    let dest = root.appendingPathComponent("restore")
    let newID = try AtlasStore.restoreProject(from: archive, to: dest)
    defer { try? AtlasSearchIndex.removeCache(for: dest, workspaceID: newID) }
    let restored = try AtlasStore(directory: dest)
    service.attach(store: restored)
    #expect(newID != store.workspaceID && service.permissions(for: restored) == .full)
    _ = try call(["workspace", "list"])
    service.attach(store: store)
    _ = try call(["workspace", "list"])
    #expect(service.permissions(for: store) == grant)
    try service.clearOverride(for: store)
    #expect(service.permissions(for: store) == .full)
    let idea = try #require(created.fields?["batch_id"]?.text)
    _ = try call(["batch", "rollback", "--id", idea])
    #expect(try store.writings().allSatisfy { $0.id != created.fields?["id"]?.text })
    let canvas = try call(["canvas", "create", "--title", "一次会议", "--focus"])
    let creation = try #require(canvas.fields?["batch_id"]?.text)
    _ = try call(["batch", "rollback", "--id", creation])
    #expect(try store.activeCanvasID() == "atlas")
    #expect(try store.canvasViews().allSatisfy { $0.id != canvas.fields?["id"]?.text })
    service.revoke()
    service.attach(store: restored)
    #expect(!service.enabled && service.permissions(for: restored) == nil)
    #expect(throws: AgentFault.self) { try service.authorize(.full, for: restored) }
    _ = try call(["workspace", "list"], "APP_NOT_RUNNING")
    #expect(!FileManager.default.fileExists(atPath: paths.credential.path))
    let relaunched = AtlasAgentService(paths: paths, preferences: defaults)
    relaunched.attach(store: restored)
    #expect(!relaunched.enabled && relaunched.permissions(for: restored) == nil)
    if let path = ProcessInfo.processInfo.environment["ATLAS_R9_EVIDENCE"] {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(steps).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
  }
}
