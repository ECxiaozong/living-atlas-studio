import AppKit
import AtlasIPC
import CoreText
import PDFKit
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) struct Wave2CLITests {
  typealias Fields = [String: AgentValue]
  private final class Client {
    let f: Wave1CLITests.Fixture
    let service: AtlasAgentService
    let live: AtlasStore?
    let workspace: String
    init(ipc: Bool) throws {
      f = try Wave1CLITests.Fixture()
      workspace = try f.create()
      service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
      live = try ipc ? AtlasStore(directory: f.project) : nil
      service.attach(store: live)
    }
    deinit { service.attach(store: nil) }

    @discardableResult func call(_ args: [String], input: String = "", error: String? = nil) throws -> Fields {
      try f.call(args, project: live == nil, input: input, error: error)
    }
    func setGrant(_ grant: AtlasAgentGrant) throws {
      if let live { try service.authorize(grant, for: live) }
      else {
        let key = "atlas.agent.override." + workspace + "." + atlasHash(Data(f.project.standardizedFileURL.path.utf8))
        f.defaults.set(try JSONEncoder().encode(grant), forKey: key)
        f.defaults.synchronize()
      }
    }
  }

  @Test(arguments: [false,true]) func inquiryAndMarkdown(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let create = ["doc","create-markdown","--title","Report","--body","-"]
    let body = "# Heading\n\nThe 🌊 **tide** rises."
    #expect(try c.call(create, input: body)["status"] == .string("preview"))
    #expect(try c.call(["doc","list"])["documents"] == .list([]))
    let doc = try c.call(create + ["--apply"], input: body)
    let id = try #require(doc["document_id"]?.text)
    let v = try #require(doc["version_id"]?.text)
    let mark = try c.call(["doc","annotate","--id",id,"--kind","note","--quote","tide","--note","Check","--ink","green","--apply"])
    let aid = try #require(mark["annotation_id"]?.text)
    let ask = ["ask","--question","Why?","--from",id,"--quote","tide","--answer-body","🌊 Waves at dawn"]
    #expect(try c.call(ask)["status"] == .string("preview"))
    #expect(try c.call(["inquiry","list"])["turns"] == .list([]))
    let parent = try c.call(ask + ["--apply"])
    let turn = try #require(parent["turn_id"]?.text)
    let version = try #require(parent["answer_version_id"]?.text)
    let placement = try #require(parent["placement_id"]?.text)
    let branch = ["inquiry","ask","--question","Where?","--from",placement,"--answer-body","Here"]
    try c.call(branch + ["--quote","missing","--apply"], error: "INVALID_REQUEST")
    let child = try c.call(branch + ["--start","2","--end","7","--apply"])
    let childID = try #require(child["turn_id"]?.text)
    try c.call(["inquiry","retry","--turn",turn,"--answer-body","Changed","--apply"])
    let back = try c.call(["inquiry","locate-source","--turn",childID])
    #expect(back["exact"] == .string("Waves"))
    #expect(back["start"] == .number(2))
    #expect(back["offset_unit"] == .string("unicode_code_points"))
    #expect(back["content_version_id"] == .string(version))
    #expect(back["anchor_status"] == .string("historical"))
    try c.call(["inquiry","select-version","--turn",turn,"--version",version,"--apply"])
    let detail = try c.call(["inquiry","get","--id",placement])
    #expect(detail["answer"] == .string("🌊 Waves at dawn"))
    #expect(try detail["runs"]?.decoded([Fields].self).count == 2)
    #expect(detail["context_manifest"]?.fields?["materials"] != nil)
    try c.call(["doc","edit-markdown","--id",id,"--title","Revised","--body","New body","--apply"])
    let original = try c.call(["doc","get","--id",id,"--version",v])
    #expect(original["body"] == .string(body))
    let source = try c.call(["inquiry","locate-source","--turn",turn])
    #expect(source["document_version_id"] == .string(v))
    #expect(source["exact"] == .string("tide"))
    #expect(source["anchor_status"] == .string("historical"))
    let annotations = ["doc","annotations","--id",id,"--version",v]
    let first = try c.call(annotations)["annotations"]?.decoded([Fields].self).first
    #expect(first?["note"] == .string("Check"))
    #expect(first?["ink"] == .string("green"))
    try c.call(["doc","remove-annotation","--annotation-id",aid,"--apply"])
    #expect(try c.call(annotations)["annotations"] == .list([]))
    let output = c.f.root.appendingPathComponent("out.md")
    try c.call(["doc","export","--id",id,"--format","markdown","--output",output.path])
    #expect(try String(contentsOf: output, encoding: .utf8).contains("New body"))
  }

  @Test(arguments: [false,true]) func placementsAcrossCanvases(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let canvas = try #require(c.call(["canvas","create","--title","Second"])["canvas_id"]?.text)
    let group = try #require(c.call(["region","create","--canvas",canvas,"--title","Group","--apply"])["region_id"]?.text)
    let doc = try c.call(["doc","create-markdown","--canvas",canvas,"--region",group,"--title","Test","--body","Quote","--apply"])
    let from = try #require(doc["placement_id"]?.text)
    let answer = try c.call(["ask","--question","Why?","--from",from,"--answer-body","Yes","--apply"])
    let placement = try #require(answer["placement_id"]?.text)
    #expect(answer["canvas_id"] == .string(canvas))
    #expect(try c.call(["inquiry","get","--id",placement])["canvas_id"] == .string(canvas))
    #expect(try c.call(["inquiry","list","--canvas","atlas"])["turns"] == .list([]))
    let all = try c.call(["inquiry","list"])["turns"]?.decoded([Fields].self)
    #expect(all?.first?["placement_id"] == .string(placement))
    #expect(all?.first?["canvas_id"] == .string(canvas))
  }

  @Test(arguments: [false,true]) func pdfSourceAndExport(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let input = c.f.root.appendingPathComponent("a.pdf"), output = c.f.root.appendingPathComponent("b.pdf")
    var box = CGRect(x: 0, y: 0, width: 600, height: 400)
    let ctx = try #require(CGContext(input as CFURL, mediaBox: &box, nil))
    for line in ["Cover","A stable passage"] {
      ctx.beginPDFPage(nil)
      ctx.textPosition = CGPoint(x: 30, y: 280)
      let s = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 16)])
      CTLineDraw(CTLineCreateWithAttributedString(s), ctx)
      ctx.endPDFPage()
    }
    ctx.closePDF()
    let original = try Data(contentsOf: input)
    let file = try c.call(["doc","import-pdf","--file",input.path,"--title","PDF","--canvas","atlas","--x","30","--y","50","--apply"])
    let id = try #require(file["document_id"]?.text)
    #expect(try c.call(["doc","get","--id",id,"--page","2"])["body"]?.text?.contains("stable") == true)
    let passage = ["--quote","stable","--page","2","--apply"]
    try c.call(["doc","annotate","--id",id,"--kind","highlight","--ink","#cc9933"] + passage)
    let answer = try c.call(["inquiry","ask","--question","Why?","--from",id,"--answer-body","OK"] + passage)
    let turn = try #require(answer["turn_id"]?.text)
    let source = try c.call(["inquiry","locate-source","--turn",turn])
    #expect(source["page_index"] == .number(1))
    #expect(source["exact"] == .string("stable"))
    #expect(source["start"] == .number(2))
    try c.call(["doc","export","--id",id,"--format","pdf","--output",output.path])
    #expect(try Data(contentsOf: input) == original)
    #expect(PDFDocument(url: output)?.page(at: 1)?.annotations.isEmpty == false)
  }

  @Test(arguments: [false,true]) func archiveAndOrganization(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let file = c.f.root.appendingPathComponent("conversation.json")
    let chat = #"[{"id":"c1","title":"Trip","mapping":{"u":{"id":"u","message":{"id":"m1","author":{"role":"user"},"content":{"content_type":"text","parts":["What time?"]}},"parent":null,"children":["a"]},"a":{"id":"a","message":{"id":"m2","author":{"role":"assistant"},"content":{"content_type":"text","parts":["At noon."]}},"parent":"u","children":[]}}}]"#
    try Data(chat.utf8).write(to: file)
    let preview = try c.call(["chat","preview","--input",file.path])
    #expect(preview["sha256"] == .string(atlasHash(Data(chat.utf8))))
    #expect(try c.call(["chat","list"])["archives"] == .list([]))
    let conversation = try #require(try preview["conversations"]?.decoded([Fields].self).first?["id"]?.text)
    let load = ["chat","import","--input",file.path,"--conversations",conversation,"--apply"]
    let archive = try #require(c.call(load)["archive_id"]?.text)
    #expect(try c.call(load)["archive_id"] == .string(archive))
    let messages = try #require(try c.call(["chat","messages","--archive",archive])["messages"]?.decoded([Fields].self))
    #expect(messages.count == 2)
    let source = try #require(messages[0]["source"])
    let item = AgentValue.object(["kind": .string("interpretation"), "title": .string("Plan"),
                                  "body": .string("Check the time"), "sources": .list([source])])
    let plan = try JSONEncoder().encode(AgentValue.object(["items": .list([item])]))
    let projectPlan = ["chat","project","--archive",archive,"--mode","proposal","--json","-"]
    let proposed = try c.call(projectPlan, input: String(decoding: plan, as: UTF8.self))
    #expect(proposed["status"] == .string("preview"))
    let project = ["chat","project","--archive",archive,"--mode","raw"]
    #expect(try c.call(project)["status"] == .string("preview"))
    #expect(try c.call(["organize","inspect"])["objects"] == .list([]))
    let rows = try #require(try c.call(project + ["--apply"])["items"]?.decoded([Fields].self))
    try #require(rows.count == 2)
    let refs = try rows[0]["references"]?.decoded([Fields].self)
    #expect(refs?.first?["message_version_id"] == messages[0]["message_version_id"])
    let a = try #require(rows[0]["placement_id"]?.text), b = try #require(rows[1]["placement_id"]?.text)
    let ask = try c.call(["ask","--question","More","--from",a,"--answer-body","Reply","--apply"])
    let turn = try #require(ask["turn_id"]?.text)
    #expect(try c.call(["inquiry","locate-source","--turn",turn])["exact"] == messages[0]["body"])
    let inspect = ["organize","inspect","--ids",a + "," + b]
    let before = try c.call(inspect)
    let proposal = #"{"title":"Group","placements":["\#(a)","\#(b)"],"edits":[{"action":"move","target":"\#(a)","peer":"\#(b)","reason":"Pair"}]}"#
    let submit = ["organize","submit","--json","-"]
    #expect(try c.call(submit, input: proposal)["status"] == .string("preview"))
    #expect(try c.call(inspect) == before)
    let applied = try c.call(submit + ["--apply"], input: proposal)
    let batch = try #require(applied["batch_id"]?.text)
    #expect(try c.call(inspect) != before)
    try c.call(["batch","rollback","--id",batch])
    let old = try before["objects"]?.decoded([OrganizationObject].self)
    let restored = try c.call(inspect)["objects"]?.decoded([OrganizationObject].self)
    #expect(old?.map(\.x) == restored?.map(\.x))
    #expect(old?.map(\.y) == restored?.map(\.y))
    let projected = try c.call(projectPlan + ["--apply"], input: String(decoding: plan, as: UTF8.self))
    let interpretation = try projected["items"]?.decoded([Fields].self).first
    let projectedRefs = try interpretation?["references"]?.decoded([Fields].self)
    #expect(projectedRefs?.first?["message_version_id"] == messages[0]["message_version_id"])
  }
  @Test(arguments: [false,true]) func evidenceThreadsAndGrants(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let source = try c.call(["research","record-source","--url","https://example.org/report","--title","Report",
                             "--body","Evidence","--apply"])
    #expect(source["source_only"] == .bool(true))
    #expect(try c.call(["research","fetch","--query-or-url","example"])["status"] == .string("preview"))
    let first = try c.call(["pupu","send","--message","Begin","--reply-body","A"])
    let thread = try #require(first["thread_id"]?.text)
    try c.call(["pupu","send","--thread",thread,"--message","Next","--reply-body","B"])
    let threads = try c.call(["pupu","list"])["threads"]?.decoded([Fields].self)
    #expect(threads?.first?["message_count"] == .number(4))
    var grant = AtlasAgentGrant.full
    grant.history = false
    try c.setGrant(grant)
    try c.call(["pupu","list"], error: "CAPABILITY_DENIED")
    grant.apply = false
    try c.setGrant(grant)
    try c.call(["ask","--question","Denied","--answer-body","No","--apply"], error: "CAPABILITY_DENIED")
    grant.objects = []
    try c.setGrant(grant)
    try c.call(["organize","inspect"], error: "CAPABILITY_DENIED")
    let store = try c.live ?? AtlasStore(directory: c.f.project)
    let ref = try #require(source["reference_id"]?.text)
    #expect(try store.frozenWeb(reference: ref)?.body == "Evidence")
    let uuid = try #require(UUID(uuidString: thread))
    let record = try store.pupuThread(uuid, messages: BoardConversation.Message.self)
    #expect(record?.messages.map(\.text) == ["Begin","A","Next","B"])
  }

  @Test func registryAndMCP() throws {
    let c = try Client(ipc: false)
    let project = c.f.project.path
    let lines = [
      #"{"jsonrpc":"2.0","method":"tools/list","id":1}"#,
      #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"ask_inquiry","arguments":{"project_dir":"\#(project)","question":"MCP","answer_body":"OK","apply":true}}}"#,
      #"{"jsonrpc":"2.0","method":"tools/call","id":3,"params":{"name":"list_inquiries","arguments":{"project_dir":"\#(project)"}}}"#,
      #"{"jsonrpc":"2.0","method":"tools/call","id":4,"params":{"name":"create_markdown","arguments":{"project_dir":"\#(project)","title":"t","body":"a","bad":true}}}"#,
    ]
    let replies = try c.f.run(["mcp"], input: lines.joined(separator: "\n") + "\n").split(separator: 10).map {
      try JSONDecoder().decode(AgentValue.self, from: Data($0)).fields ?? [:]
    }
    try #require(replies.count == 4)
    let tools = try #require(try replies[0]["result"]?.fields?["tools"]?.decoded([Fields].self))
    let names = Set(tools.compactMap { $0["name"]?.text })
    for command in AtlasCommandCatalog.inquiryCommands {
      #expect(names.contains(command.toolName ?? ""))
      let args = command.path.split(separator: " ").map(String.init)
      let help = try JSONDecoder().decode([String:[String]].self, from: c.f.run(args + ["--help"]))
      #expect(help["usage"]?.isEmpty == false)
    }
    for reply in replies[1...2] {
      #expect(reply["result"]?.fields?["isError"] == .bool(false))
      let body = try reply["result"]?.fields?["content"]?.decoded([Fields].self).first?["text"]?.text
      #expect(body?.contains("MCP") == true)
    }
    #expect(replies[3]["error"]?.fields?["code"] == .number(-32602))
  }

  @Test(arguments: [false,true]) func codexProvider(ipc: Bool) throws {
    let c = try Client(ipc: ipc)
    let mock = c.f.root.appendingPathComponent("codex-fixture")
    let server = """
    #!/usr/bin/python3
    import json, sys
    def send(packet):
        print(json.dumps(packet), flush=True)
    for line in sys.stdin:
        req = json.loads(line)
        if "id" not in req:
            continue
        method = req["method"]
        result = {
            "initialize": {},
            "account/read": {"account":{"type":"chatgpt"}},
            "model/list": {"data":[{"isDefault":True, "model":"local-fixture"}]},
            "thread/start": {"model":"local-fixture","modelProvider":"openai","thread":{"id":"t"}},
            "turn/start": {"turn":{"id":"r"}}
        }[method]
        send({"id":req["id"],"result":result})
        if method == "turn/start":
            assert "Test prompt" in line
            send({"method":"item/agentMessage/delta","params":{"threadId":"t","turnId":"r","itemId":"a","delta":"CLI reply"}})
            send({"method":"turn/completed","params":{"threadId":"t","turn":{"id":"r","status":"completed"}}})
    """
    try Data(server.utf8).write(to: mock)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
    c.f.defaults.set(mock.path, forKey: CodexCLI.pathPreference)
    c.f.defaults.synchronize()
    let answer = try c.call(["ask","--question","Test prompt","--provider","codex-cli","--apply"])
    #expect(answer["model"] == .string("local-fixture"))
    #expect(answer["answer"] == .string("CLI reply"))
  }

  @MainActor @Test(arguments: ["headless","ipc","revoke"]) func configuredStreamingProvider(mode: String) async throws {
    let ipc = mode != "headless"
    let c = try Client(ipc: ipc)
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    let limit = Date.now.addingTimeInterval(15)
    while (replay.listener.port?.rawValue ?? 0) == 0 && Date.now < limit { try await Task.sleep(for: .milliseconds(20)) }
    let port = try #require(replay.listener.port?.rawValue)
    try #require(port > 0)
    let profile = try ProviderProfile(address: "http://127.0.0.1:\(port)", model: "local-test")
    c.f.defaults.set(try JSONEncoder().encode(profile), forKey: "modelProfile")
    c.f.defaults.synchronize()
    let done = c.f.root.appendingPathComponent("done")
    let pending = Task.detached { [f = c.f] in
      defer { try? Data().write(to: done) }
      return try f.run(["ask","--provider","active","--question","Live prompt","--apply"] + (ipc ? [] : ["--project",f.project.path]))
    }
    while replay.streams.isEmpty && !FileManager.default.fileExists(atPath: done.path) && Date.now < limit { try await Task.sleep(for: .milliseconds(20)) }
    if mode == "revoke" { try c.setGrant(AtlasAgentGrant()) }
    if !replay.streams.isEmpty { try replay.emit("Local reply", to: 0, finish: true) }
    let output = try await pending.value
    let reply = try JSONDecoder().decode(AgentReply.self, from: output)
    try #require(replay.streams.count == 1, "\(String(decoding: output, as: UTF8.self))")
    if mode == "revoke" {
      #expect(reply.error?.code == "CAPABILITY_DENIED")
      #expect(try c.live?.runs().first?.answer == "")
      return
    }
    let result = try #require(reply.result?.fields)
    #expect(result["answer"] == .string("Local reply"))
    #expect(result["run_status"] == .string("completed"))
    #expect(result["context_manifest"]?.fields?["model_id"] == .string("local-test"))
  }
}
