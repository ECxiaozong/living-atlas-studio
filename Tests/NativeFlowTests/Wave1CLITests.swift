import AtlasIPC
import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) struct Wave1CLITests {
  final class Fixture: @unchecked Sendable {
    let root: URL
    let project: URL
    let paths: AgentPaths
    let defaults: UserDefaults
    let domain: String
    let cli: URL
    init() throws {
      let build = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build")
      root = build.appendingPathComponent("wave-" + UUID().uuidString.prefix(6))
      project = root.appendingPathComponent("one")
      paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
      cli = build.appendingPathComponent("debug/atlas")
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      let key = UUID().uuidString
      try Data(key.utf8).write(to: root.appendingPathComponent("preferences-id"))
      domain = "local.livingatlas.trial." + key
      defaults = try #require(UserDefaults(suiteName: domain))
    }
    deinit {
      defaults.removePersistentDomain(forName: domain)
      try? FileManager.default.removeItem(at: root)
    }
    func run(_ arguments: [String], input: String = "") throws -> Data {
      let proc = Process(), out = Pipe(), stdin = Pipe()
      proc.executableURL = cli
      proc.arguments = arguments
      proc.environment = ProcessInfo.processInfo.environment.merging([
        "LIVING_ATLAS_IPC_DIR": paths.directory.path, "LIVING_ATLAS_TRIAL_HOME": root.path,
        "LIVING_ATLAS_INBOX_DIR": root.appendingPathComponent("inbox").path
      ]) { _, new in new }
      proc.standardOutput = out
      proc.standardError = FileHandle.nullDevice
      proc.standardInput = stdin
      try proc.run()
      try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
      try stdin.fileHandleForWriting.close()
      let data = out.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()
      return data
    }
    @discardableResult
    func call(_ args: [String], project explicit: Bool = true, input: String = "", error: String? = nil) throws -> [String: AgentValue] {
      let output = try run(args + (explicit ? ["--project", project.path] : []), input: input)
      let reply = try JSONDecoder().decode(AgentReply.self, from: output)
      #expect(reply.error?.code == error, "\(args) \(String(decoding: output, as: UTF8.self))")
      return reply.result?.fields ?? [:]
    }
    @discardableResult func create() throws -> String {
      let result = try call(["workspace","create","--path",project.path,"--title","First"])
      #expect(result["schema_version"] == .number(1))
      return try #require(result["workspace_id"]?.text)
    }
    func rollback(_ result: [String: AgentValue]) throws {
      let batch = try #require(result["batch_id"]?.text)
      let undo = try call(["batch","rollback","--id",batch])
      #expect(undo["status"] == .string("rolled_back"))
    }
  }

  @Test func headlessPermissionsAndStrictFlags() throws {
    let f = try Fixture()
    let workspace = try f.create()
    try f.call(["workspace","list"], project: false, error: "APP_NOT_RUNNING")
    try f.call(["card","create","--title","Bad","--unexpected","true"], error: "INVALID_REQUEST")
    try f.call(["card","move","--id","missing","--folded","yes"], error: "INVALID_REQUEST")
    let key = "atlas.agent.override." + workspace + "." + atlasHash(Data(f.project.standardizedFileURL.path.utf8))
    func deny(_ bit: WritableKeyPath<AtlasAgentGrant, Bool>, _ args: [String]) throws {
      var grant = AtlasAgentGrant.full
      grant[keyPath: bit] = false
      f.defaults.set(try JSONEncoder().encode(grant), forKey: key)
      f.defaults.synchronize()
      try f.call(args, error: "CAPABILITY_DENIED")
    }
    try deny(\.create, ["card","create","--title","Denied","--apply"])
    try deny(\.apply, ["workspace","rename","--title","Denied","--apply"])
    try deny(\.propose, ["region","create","--title","Denied"])
    try deny(\.removeEntrance, ["card","remove","--id","missing","--apply"])
    try deny(\.history, ["package","export","--output",f.root.appendingPathComponent("a.latlas").path])
    try deny(\.rollback, ["batch","rollback","--id","missing"])
    f.defaults.set(try JSONEncoder().encode(AtlasAgentGrant()), forKey: key)
    f.defaults.synchronize()
    try f.call(["inbox","list"], error: "CAPABILITY_DENIED")
    f.defaults.removeObject(forKey: key)
    f.defaults.set(false, forKey: "atlas.agent.enabled.v20")
    f.defaults.synchronize()
    try f.call(["workspace","list"], error: "CAPABILITY_DENIED")
    #expect(!FileManager.default.fileExists(atPath: f.paths.credential.path))
  }

  @Test func headlessPaginationAndAppAvailability() throws {
    let f = try Fixture()
    try f.create()
    #expect(try f.call(["app","status"], project: false)["running"] == .bool(false))
    try f.call(["workspace","open","--path",f.project.path], project: false, error: "APP_NOT_RUNNING")
    try f.call(["--project",f.project.path,"workspace","list"], project: false)
    try f.call(["workspace","list","--project",f.project.path], error: "INVALID_REQUEST")
    let file = f.root.appendingPathComponent("body.txt")
    try Data(String(repeating: "X", count: 4097).utf8).write(to: file)
    let first = try f.call(["card","create","--title","First","--body",file.path,"--apply"])
    try f.call(["card","create","--title","Second","--apply"])
    let read = ["read","--limit","1"]
    let page = try f.call(read)
    let cursor = try #require(page["next_cursor"]?.text)
    let next = try f.call(read + ["--cursor",cursor])
    #expect(page["items"] != next["items"])
    let body = read + ["--id",try #require(first["content_id"]?.text)]
    let token = try #require(f.call(body)["next_cursor"]?.text)
    let chunk = try f.call(body + ["--cursor",token])
    #expect(try chunk["items"]?.decoded([[String: AgentValue]].self).first?["start"] == .number(2048))
    try f.call(body + ["--cursor",cursor], error: "CURSOR_STALE")
  }

  @Test @MainActor func openRotatesSocketAndRoutesToLiveStore() async throws {
    let f = try Fixture()
    try f.create()
    // A copied folder can share the live workspace ID. Routing must still distinguish the two.
    let copy = f.root.appendingPathComponent("copy")
    try FileManager.default.copyItem(at: f.project, to: copy)
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let session = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    defer { service.attach(store: nil) }
    try session.open(f.project)
    let live = try #require(session.store)
    #expect(try f.call(["app","launch","--wait"])["workspace_id"]?.text == live.workspaceID)
    let offline = try f.call(["card","create","--project",copy.path,"--title","Offline","--apply"], project: false)
    #expect(try !live.atlasMap().entries.contains { $0.id == offline["id"]?.text })
    #expect(try f.call(["card","get","--project",copy.path,"--id","Offline"], project: false)["id"] == offline["id"])
    let created = try f.call(["card","create","--title","Live","--apply"])
    #expect(try live.atlasMap().entries.contains { $0.id == created["id"]?.text })
    try service.authorize(AtlasAgentGrant(), for: live)
    try f.call(["card","create","--title","No","--apply"], error: "CAPABILITY_DENIED")
    try service.authorize(.full, for: live)
    let other = f.root.appendingPathComponent("two")
    let otherID = try AtlasStore(directory: other).workspaceID
    let result = try await Task.detached {
      try f.call(["workspace","open","--path",other.path], project: false)
    }.value
    #expect(result["workspace_id"]?.text == otherID)
    #expect(session.store?.workspaceID == otherID)
    #expect(try f.call(["app","status"], project: false)["workspace_id"]?.text == otherID)
  }

  @Test func projectLifecycleAndPackage() throws {
    let f = try Fixture()
    let original = try f.create()
    let rename = ["workspace","rename","--title","Second"]
    #expect(try f.call(rename)["status"] == .string("preview"))
    try f.call(rename + ["--apply"])
    let listing = try f.call(["workspace","list"])
    #expect(try listing["workspaces"]?.decoded([[String: AgentValue]].self).first?["title"] == .string("Second"))
    let card = try f.call(["card","create","--title","Note","--apply"])
    let id = try #require(card["content_id"]?.text)
    let trash = ["workspace","trash","--kind","content","--action"]
    try f.call(trash + ["trash","--id",id,"--apply"])
    let list = try f.call(trash + ["list"])
    #expect(try list["items"]?.decoded([[String: AgentValue]].self).first?["deleted"] == .bool(true))
    try f.call(trash + ["restore","--id",id,"--apply"])
    let file = f.root.appendingPathComponent("copy.latlas"), copy = f.root.appendingPathComponent("restored")
    try f.call(["package","export","--output",file.path])
    #expect(try f.call(["package","verify","--input",file.path])["valid"] == .bool(true))
    let restored = try f.call(["package","import","--input",file.path,"--output",copy.path,"--project",copy.path], project: false)
    #expect(try #require(restored["workspace_id"]?.text) != original)
    let store = try AtlasStore(directory: copy)
    #expect(try store.atlasMap().entries.contains { $0.target == id })
    try? AtlasSearchIndex.removeCache(for: copy, workspaceID: store.workspaceID)
  }

  @Test func cardRegionCanvasAndRollback() throws {
    let f = try Fixture()
    try f.create()
    let group = try f.call(["region","create","--title","Group","--apply"])
    let region = try #require(group["id"]?.text)
    let groupEdit = try f.call(["region","edit","--id",region,"--title","New","--pinned","true","--collapsed","true","--apply"])
    try f.rollback(groupEdit)
    let create = ["card","create","--title","Alpha","--region",region,"--tags","a,b","--status","pending","--x","40","--y","80"]
    #expect(try f.call(create)["status"] == .string("preview"))
    try f.call(["card","get","--id","Alpha"], error: "INVALID_REQUEST")
    let card = try f.call(create + ["--body","-","--apply"], input: "hello")
    let id = try #require(card["id"]?.text)
    let get = ["card","get","--id",id]
    let edit = try f.call(["card","edit","--id",id,"--title","Revised","--status","approved","--body","changed","--apply"])
    #expect(try f.call(get)["status"] == .string("approved"))
    try f.rollback(edit)
    #expect(try f.call(get)["body"] == .string("hello"))
    let move = try f.call(["card","move","--id",id,"--x","120","--width","300","--region","none","--folded","false","--pinned","true","--apply"])
    let moved = try f.call(get)
    #expect(moved["x"] == .number(120) && moved["region_id"] == .null && moved["pinned"] == .bool(true))
    try f.rollback(move)
    let second = try f.call(["card","create","--title","Beta","--x","300","--apply"])
    let other = try #require(second["id"]?.text)
    let align = try f.call(["card","align","--mode","left","--ids",id + "," + other,"--apply"])
    #expect(try f.call(["card","get","--id",other])["x"] == .number(40))
    try f.rollback(align)
    let removed = try f.call(["card","remove","--id",id,"--apply"])
    try f.call(get, error: "INVALID_REQUEST")
    try f.rollback(removed)
    #expect(try f.call(get)["region_id"] == .string(region))
    let duplicate = try f.call(["canvas","duplicate","--id","atlas","--apply"])
    let copy = try #require(duplicate["canvas_id"]?.text)
    let rename = try f.call(["canvas","rename","--id",copy,"--title","Other","--apply"])
    let activate = try f.call(["canvas","switch","--id",copy])
    #expect(try f.call(["card","get","--id","Alpha"])["content_id"] == card["content_id"])
    try f.rollback(f.call(["canvas","delete","--id",copy,"--apply"]))
    try f.rollback(activate)
    try f.rollback(rename)
    try f.rollback(duplicate)
    try f.rollback(second)
    try f.rollback(card)
    try f.rollback(group)
  }

  @Test func inboxAndMCP() throws {
    let f = try Fixture()
    try f.create()
    let note = try f.call(["inbox","add","--body","-","--tags","t","--pinned"], input: "quick")
    let id = try #require(note["id"]?.text)
    #expect(note["pinned"] == .bool(true))
    try f.call(["inbox","edit","--id",id,"--title","Saved","--pinned","false"])
    let query = ["inbox","list","--query","Saved","--tag","t"]
    #expect(try f.call(query)["notes"]?.decoded([GlobalInboxNote].self).count == 1)
    let promote = ["inbox","promote","--id",id]
    #expect(try f.call(promote)["status"] == .string("preview"))
    let sent = try f.call(promote + ["--apply"])
    #expect(try f.call(query)["notes"] == .list([]))
    let archived = try f.call(query + ["--include-archived"])["notes"]?.decoded([GlobalInboxNote].self).first
    #expect(archived?.archivedTo?.entryID == sent["id"]?.text)
    try f.rollback(sent)
    #expect(try f.call(query)["notes"]?.decoded([GlobalInboxNote].self).count == 1)
    let again = try f.call(promote + ["--apply"])
    try f.rollback(sent)
    #expect(try f.call(query)["notes"] == .list([]))
    try f.rollback(again)
    try f.call(["inbox","delete","--id",id])
    #expect(try f.call(query)["notes"] == .list([]))
    let lines = [
      #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
      #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"create_card","arguments":{"project_dir":"\#(f.project.path)","title":"MCP","apply":true}}}"#,
      #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_card","arguments":{"project_dir":"\#(f.project.path)","id":"MCP"}}}"#,
      #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"create_card","arguments":{"project_dir":"\#(f.project.path)","title":"MCP","typo":1}}}"#,
    ]
    let replies = try f.run(["mcp"], input: lines.joined(separator: "\n") + "\n").split(separator: 10).map {
      try JSONDecoder().decode(AgentValue.self, from: Data($0)).fields ?? [:]
    }
    try #require(replies.count == 4)
    let tools = try #require(try replies[0]["result"]?.fields?["tools"]?.decoded([[String: AgentValue]].self))
    #expect(tools.contains { $0["name"]?.text == "create_card" && $0["inputSchema"]?.fields?["properties"]?.fields?["project_dir"] != nil })
    #expect(replies[1]["result"]?.fields?["isError"] == .bool(false))
    #expect(replies[2]["result"]?.fields?["isError"] == .bool(false))
    #expect(replies[3]["error"]?.fields?["code"] == .number(-32602))
  }
}
