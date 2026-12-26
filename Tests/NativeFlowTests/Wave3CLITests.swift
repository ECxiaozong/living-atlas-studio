import AppKit
import AtlasIPC
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@Suite(.serialized) struct Wave3CLITests {
  typealias Fixture = Wave1CLITests.Fixture
  typealias Fields = [String:AgentValue]

  @Test func preferencesAndPermissions() throws {
    let f = try Fixture()
    let id = try f.create()
    try f.call(["ui","state"], error: "APP_NOT_RUNNING")
    try f.call(["ui","camera","--unknown","42"], error: "INVALID_REQUEST")
    try f.call(["share","start"], error: "APP_NOT_RUNNING")
    let file = f.root.appendingPathComponent("Living Atlas/theme.json")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let custom = ##"{"version":1,"colors":{"ink":"#323232","metadata":"private"},"other":"preserved"}"##
    try Data(custom.utf8).write(to: file)
    try f.call(["config","set","--theme","dark","--smooth-cursor","false","--model","local-test"])
    try f.call(["config","set","--provider-url","http://127.0.0.1:8210"])
    let settings = try f.call(["config","get"])
    #expect(settings["smooth_cursor"] == .bool(false))
    #expect(settings["theme"] == .string("dark"))
    #expect(settings["model"] == .string("local-test"))
    #expect(settings["provider_url"] == .string("http://127.0.0.1:8210/chat/completions"))
    #expect(settings["api_key"] == nil)
    #expect(settings["colors"] == .object(["ink":.string("#323232")]))
    #expect(settings["other"] == nil)
    let theme = try JSONDecoder().decode(Fields.self, from: Data(contentsOf: file))
    #expect(theme["appearance"] == .string("dark"))
    #expect(theme["other"] == .string("preserved"))
    try f.call(["sync","configure","--repo","owner/repo","--branch","docs","--auto-minutes","8"])
    try f.call(["sync","configure","--branch","bad..name"], error: "INVALID_REQUEST")
    let sync = try f.call(["sync","status"])
    #expect(sync["repo"] == .string("owner/repo"))
    #expect(sync["branch"] == .string("docs"))
    #expect(sync["auto_minutes"] == .number(8))
    #expect(sync["token"] == nil)
    let key = "atlas.agent.override." + id + "." + atlasHash(Data(f.project.standardizedFileURL.path.utf8))
    var grant = AtlasAgentGrant.full
    grant.apply = false
    f.defaults.set(try JSONEncoder().encode(grant), forKey: key)
    f.defaults.synchronize()
    for args in [["sync","run","--mode","push"], ["sync","resolve","--keep","remote"],
                 ["plugin","install","--id","atlas-github-sync"], ["config","set","--agent-enabled","true"]] {
      try f.call(args, error: "CAPABILITY_DENIED")
    }
    let mcp = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"widget_install","arguments":{"source":"missing.zip","project_dir":"\#(f.project.path)"}}}"#
    let response = try String(decoding: f.run(["mcp"],input: mcp + "\n"), as: UTF8.self)
    #expect(response.contains("CAPABILITY_DENIED"))
    f.defaults.set(try JSONEncoder().encode(AtlasAgentGrant.full), forKey: key)
    f.defaults.synchronize()
    try f.call(["config","set","--agent-enabled","false"])
    try f.call(["config","set","--agent-enabled","true"], error: "CAPABILITY_DENIED")
  }

  @Test func localPlugins() throws {
    let f = try Fixture()
    try f.create()
    let featured = try #require(try f.call(["plugin","list"])["plugins"]?.decoded([Fields].self))
    for id in ["atlas-github-sync","atlas-meeting-timer","atlas-lecture-studio"] {
      #expect(featured.contains { $0["id"] == .string(id) && $0["featured"] == .bool(true) })
      let result = try f.call(["plugin","install","--id",id])
      #expect(result["installed"] == .bool(true))
    }
    let folder = f.root.appendingPathComponent("fixture")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let manifest = #"{"schemaVersion":1,"id":"demo-echo","name":"Echo","command":"echo.sh"}"#
    try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json"))
    try Data("echo OK\necho warning >&2\nexit 7\n".utf8).write(to: folder.appendingPathComponent("echo.sh"))
    try f.call(["plugin","install","--source",folder.path])
    let which = ["--id","demo-echo"]
    try f.call(["plugin","disable"] + which)
    try f.call(["plugin","run"] + which, error: "CAPABILITY_DENIED")
    try f.call(["plugin","enable"] + which)
    let receipt = try f.call(["plugin","run"] + which)
    #expect(receipt["stdout"]?.text?.contains("OK") == true)
    #expect(receipt["stderr"]?.text?.contains("warning") == true)
    #expect(receipt["exitCode"] == .number(7))
    try f.call(["plugin","uninstall"] + which)
    #expect(FileManager.default.fileExists(atPath: folder.path))
    try f.call(["plugin","run"] + which, error: "INVALID_REQUEST")
  }

  @Test(arguments: [false,true]) func reports(ipc: Bool) throws {
    let f = try Fixture()
    try f.create()
    try f.call(["card","create","--title","Decision A","--body","Text","--status","risk","--apply"])
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults)
    let store = try ipc ? AtlasStore(directory: f.project) : nil
    service.attach(store: store)
    defer { service.attach(store: nil) }
    for kind in ["full-markdown","action-brief","review-summary","decision-list","unresolved-todos","health-todos"] {
      let args = ["board","report","--kind",kind,"--canvas","atlas"] + (ipc ? [] : ["--project",f.project.path])
      let text = try String(decoding: f.run(args), as: UTF8.self)
      #expect(!text.contains("protocol_version"))
      if ["full-markdown","decision-list","review-summary"].contains(kind) { #expect(text.contains("Decision A")) }
    }
  }

  @MainActor @Test func liveCanvasAndLecture() async throws {
    let f = try Fixture()
    try f.create()
    let group = try #require(f.call(["region","create","--title","Group","--apply"])["region_id"]?.text)
    let result = try f.call(["card","create","--title","Opening","--body","Notes","--tags","topic","--status","risk",
                             "--region",group,"--apply"])
    let card = try #require(result["placement_id"]?.text ?? result["id"]?.text)
    let service = AtlasAgentService(paths: f.paths, preferences: f.defaults, pluginDirectory: f.root.appendingPathComponent("plugins"))
    let s = Session(defaults: f.defaults, agentAccess: service) { _ in nil }
    s.phoneSharing = PhoneShareSession(bindHost: "127.0.0.1")
    try s.open(f.project)
    defer { service.attach(store: nil) }
    let store = try #require(s.store)
    try store.saveBoardTourRoute(.init(stops: [
      .init(id: "first", title: "Start", targetKind: .card(id: card), curtain: true),
      .init(id: "last", title: "Finish", speakerNote: "- [ ] First\n- [x] Done", targetKind: .region(key: group))
    ], spotlight: false))
    let pad = LectureScratchpad(store: store)
    try pad.edit { $0.append(CanvasSketchElement(kind: .line, points: [.init(x: 30, y: 50), .init(x: 170, y: 50)])) }
    let other = store.canvas(try store.createCanvasView(title: "Second course").id)
    try other.saveBoardTourRoute(.init(stops: [.init(id: "extra", title: "Review",
      targetKind: .viewport(x: 0, y: 0, width: 500, height: 300))]))
    s.area = .overview
    // Swift Testing has no NSApplication.run loop. Finish AppKit launch so
    // the process can resolve its own virtual SwiftUI accessibility tree.
    let app = NSApplication.shared
    if !app.isRunning { app.finishLaunching() }
    let helper = BoardOfficeTests()
    let window = helper.nativeWindow(Workspace().environmentObject(s).defaultAppStorage(s.defaults))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await helper.settle(window)
    @discardableResult func ui(_ args: [String], error: String? = nil) async throws -> Fields {
      try await Task.detached { try f.call(["ui"] + args, project: true, error: error) }.value
    }
    let initial = try await ui(["state","--launch"])
    #expect(initial["workspace_id"] == .string(store.workspaceID))
    let actions = try await ui(["actions","--query","Opening"])
    #expect((actions["total"]?.integer ?? 0) > 0)
    let controls = try await ui(["controls"])
    #expect((controls["total"]?.integer ?? 0) > 0)
    try await ui(["perform","--id","unknown","--action","press"], error: "INVALID_REQUEST")
    try await ui(["drawing","--action","tool","--tool","line"])
    let drawn = try await ui(["drawing","--action","pen","--preset","1","--width","2"])
    #expect(drawn["pen"]?.fields?["width"] == .number(2))
    let reset = try await ui(["drawing","--action","reset-pen","--preset","1"])
    #expect(reset["pen"]?.fields?["width"] == .number(1))
    try await ui(["drawing","--action","close"])
    let pose = try await ui(["camera","--x","40","--y","32","--zoom","1.25","--mode","reading"])
    #expect(pose["camera"]?.fields?["zoom"] == .number(1.25))
    let focus = try await ui(["focus","--card","Opening"])
    #expect(focus["card_ids"] == .list([.string(card)]))
    try await ui(["select","--regions",group,"--cards",card])
    try await ui(["camera","--fit","selection"])
    try await ui(["select","--clear"])
    let filter = try await ui(["spotlight","--status","risk","--tag","topic"])
    #expect(filter["spotlight"]?.fields?["card_ids"] == .list([.string(card)]))
    try await ui(["spotlight","--clear"])
    let panel = try await ui(["open","--panel","review-hub"])
    #expect(panel["active_panel"] == .string("review-hub"))
    try await ui(["open","--panel","review-hub","--close"])
    let reader = try await ui(["reader","--open",card])
    #expect(reader["active_panel"] == .string("reader"))
    try await ui(["reader","--close"])
    try await helper.settle(window)
    let tour = try await ui(["tour","--action","start"])
    #expect(tour["tour"]?.fields?["curtain"] == .bool(true))
    let path = f.root.appendingPathComponent("sweep.json")
    try Data(#"[{"x":60,"y":0},{"x":60,"y":90}]"#.utf8).write(to: path)
    try await ui(["drawing","--action","erase","--json",path.path])
    #expect(try pad.load().isEmpty)
    try await ui(["history","--action","undo"])
    #expect(try pad.load().count == 1)
    try await ui(["history","--action","redo"])
    #expect(try pad.load().isEmpty)
    try await ui(["tour","--action","reveal"])
    try await ui(["tour","--action","next"])
    try await ui(["tour","--action","previous"])
    let last = try await ui(["tour","--action","jump","--stop","2"])
    #expect(last["tour"]?.fields?["stop_id"] == .string("last"))
    try await ui(["tour","--action","tool","--tool","pen"])
    let pen = try await ui(["tour","--action","pen","--preset","2","--color","#6633cc","--width","3.5",
      "--opacity","0.65","--thinning","0.8"])
    #expect(pen["pen"]?.fields?["color"] == .string("#6633CC"))
    #expect(pen["pen"]?.fields?["width"] == .number(3.5))
    try await ui(["tour","--action","pen","--color","#GG1122"], error: "INVALID_REQUEST")
    try await ui(["tour","--action","pen","--width","99"], error: "INVALID_REQUEST")
    try await ui(["tour","--action","pen","--preset","1"])
    let restored = try await ui(["tour","--action","pen","--preset","2"])
    #expect(restored["pen"] == pen["pen"])
    try await ui(["tour","--action","spotlight","--enabled","true"])
    try await ui(["teleprompter","--action","open"])
    try await helper.settle(window, 180)
    let picker = try await ui(["controls","--window","presenter","--query","presenter.tools"])
    let buttons = try #require(try picker["controls"]?.decoded([[String:AgentValue]].self))
    let toggleID = try #require(buttons.first?["id"]?.text)
    // AppKit posts an NSEvent when performing AXPress. Swift Testing lacks
    // NSApplication.run and exits on that wake-up. Exercise successful presses
    // in the standalone process test, and rejection + semantic commands here.
    try await ui(["perform","--window","presenter","--id",toggleID,"--action","increment"], error: "INVALID_REQUEST")
    try await ui(["teleprompter","--action","tools","--enabled","true"])
    try await helper.settle(window, 100)
    let toggled = try await ui(["state"])
    #expect(toggled["teleprompter"]?.fields?["tools"] == .bool(true))
    try await ui(["teleprompter","--action","tools","--enabled","false"])
    let checked = try await ui(["teleprompter","--action","check","--step","1","--enabled","true"])
    #expect(checked["teleprompter"]?.fields?["steps"] == .list([.bool(true),.bool(true)]))
    try await ui(["teleprompter","--action","check","--step","3","--enabled","true"], error: "INVALID_REQUEST")
    let cleared = try await ui(["teleprompter","--action","reset-progress"])
    #expect(cleared["teleprompter"]?.fields?["steps"] == .list([.bool(false),.bool(true)]))
    let dim = try await ui(["teleprompter","--action","auto-dim","--enabled","true"])
    #expect(dim["teleprompter"]?.fields?["auto_dim"] == .bool(true))
    let opacity = try await ui(["teleprompter","--action","opacity","--opacity","0.72"])
    #expect(opacity["teleprompter"]?.fields?["opacity"] == .number(0.72))
    try await ui(["teleprompter","--action","opacity","--opacity","0.1"], error:"INVALID_REQUEST")
    let compact = try await ui(["teleprompter","--action","compact","--enabled","true"])
    #expect(compact["teleprompter"]?.fields?["compact"] == .bool(true))
    try await ui(["teleprompter","--action","compact","--enabled","false"])
    try await ui(["teleprompter","--action","font-size","--size","22"])
    let journal = try await ui(["journal","--action","add","--text","Private trial chain rule"])
    #expect(journal["stop_id"] == .string("last"))
    let notes = try await ui(["journal","--action","search","--query","Finish chain"])
    #expect(notes["total"] == .number(1))
    try await ui(["journal","--action","add","--canvas",other.canvasID,"--stop","extra","--text","Private trial 2"])
    let cross = try await ui(["journal","--action","search","--query","Private trial"])
    #expect(cross["total"] == .number(2))
    let snapshot = try await ui(["state"])
    #expect(!String(describing: snapshot).contains("Private trial"))
    let started = try await ui(["teleprompter","--action","timer-start"])
    let larger = try await ui(["teleprompter","--action","font-up"])
    let initialSize = try #require(started["teleprompter"]?.fields?["font_size"]).decoded(Double.self)
    #expect(larger["teleprompter"]?.fields?["font_size"] == .number(initialSize + 2))
    #expect(larger["teleprompter"]?.fields?["timer_running"] == .bool(true))
    try await ui(["teleprompter","--action","timer-pause"])
    try await ui(["teleprompter","--action","capture-shield","--shield","false"], error: "INVALID_REQUEST")
    let protected = try await ui(["teleprompter","--action","capture-shield","--shield","true"])
    #expect(protected["teleprompter"]?.fields?["shield"] == .bool(true))
    #expect(protected["teleprompter"]?.fields?["capture_prevention_guaranteed"] == .bool(false))
    try await ui(["teleprompter","--action","close"])
    let stopped = try await ui(["tour","--action","stop"])
    #expect(stopped["tour_active"] == .bool(false))
    let status = try await Task.detached { try f.call(["share","status"], project: false) }.value
    #expect(status["running"] == .bool(false))
    @discardableResult func share(_ args: [String]) async throws -> Fields {
      try await Task.detached { try f.call(["share"] + args, project: false) }.value
    }
    let pairing = try await share(["start"])
    let port = try #require(pairing["port"]?.integer)
    #expect(pairing["url"]?.text?.hasPrefix("http://127.0.0.1:") == true)
    let sharing = try await share(["status"])
    #expect(sharing["running"] == .bool(true))
    #expect(sharing["token"] == nil)
    try await share(["stop"])
    let restarted = try await share(["start","--port",String(port)])
    #expect(restarted["port"] == pairing["port"])
    #expect(restarted["token"] != pairing["token"])
    try await share(["stop"])
    let mcp = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ui_state","arguments":{}}}"#
    let output = try await Task.detached { try f.run(["mcp"],input: mcp + "\n") }.value
    #expect(String(decoding: output,as: UTF8.self).contains(store.workspaceID))
    var partial = AtlasAgentGrant.full
    partial.history = false
    try service.authorize(partial, for: store)
    for args in [["controls"],["perform","--id","unknown","--action","press"],["journal","--action","list"],
                 ["actions"],["history","--action","undo"],["drawing","--action","cycle-pen"]] {
      try await ui(args, error: "CAPABILITY_DENIED")
    }
    try service.authorize(AtlasAgentGrant(), for: store)
    try await ui(["state"], error: "CAPABILITY_DENIED")
    try service.authorize(.full, for: store)
    let disabled = try await Task.detached {
      try f.call(["config","set","--agent-enabled","false"],project: false)
    }.value
    #expect(disabled["agent_enabled"] == .bool(false))
    #expect(!service.enabled)
  }
}
