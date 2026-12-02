import AppKit
import AtlasIPC
import GRDB
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BoardOfficeTests {
  private let draft = """
    # 体验目标 <!-- atlas:goals -->
    ## 海图远航 <!-- atlas:vision -->
    - 每回合共同决定航向。 <!-- atlas:goal -->
    - 旧提案：队长拥有否决权。 <!-- atlas:veto -->

    # 核心机制 <!-- atlas:core -->
    ## 潮汐回合 <!-- atlas:tides -->
    每回合先揭示潮汐，再由船员分配行动点。
    - 航向选择：顺流省 1 点，逆流多消耗 1 点。 <!-- atlas:route -->
    - 风暴预报：连续两次进入深海后刷新。 <!-- atlas:storm -->

    # 船员成长 <!-- atlas:crew -->
    ## 瞭望技能 <!-- atlas:scout -->
    能提前揭示相邻海域的一条路线。
    - 默认解锁：完成第一次靠港补给。 <!-- atlas:unlock -->

    # 首局引导 <!-- atlas:tutorial -->
    ## 港口教学 <!-- atlas:port -->
    三个步骤练习观测、选择航向和确认行动。
    """

  private var revision: String {
    draft.replacingOccurrences(of: "- 旧提案：队长拥有否决权。 <!-- atlas:veto -->\n", with: "")
      .replacingOccurrences(of: "每回合先揭示潮汐，再由船员分配行动点。",
      with: "公布下一回合的潮汐预报，再由船员分配行动点。")
      .replacingOccurrences(of: "- 风暴预报：连续两次进入深海后刷新。 <!-- atlas:storm -->",
        with: "- 风暴预警：连续两次进入深海后刷新。 <!-- atlas:forecast -->\n- [TODO] 试玩时记录选择耗时。 <!-- atlas:timing -->")
  }

  @MainActor final class Fixture {
    let root: URL
    let defaults: UserDefaults
    let domain = "LivingAtlas.test.v14." + UUID().uuidString
    let paths: AgentPaths
    let session: Session
    let store: AtlasStore
    let service: AtlasAgentService
    let cli: URL

    init() throws {
      root = URL(fileURLWithPath: "/private/tmp/la14-" + UUID().uuidString.prefix(10))
      defaults = try #require(UserDefaults(suiteName: domain))
      defaults.set(true, forKey: CanvasHint.skipKey)
      paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
      session = Session(defaults: defaults) { _ in nil }
      try session.open(root.appendingPathComponent("远航系统策划"), creating: true)
      store = try #require(session.store)
      service = AtlasAgentService(paths: paths, preferences: defaults)
      service.attach(store: store)
      cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
    }

    func cleanUp() {
      service.revoke()
      defaults.removePersistentDomain(forName: domain)
      try? AtlasSearchIndex.removeCache(for: store.directory, workspaceID: store.workspaceID)
      try? FileManager.default.removeItem(at: root)
    }

    func authorize(apply: Bool = true, objects: Set<String>? = nil) throws {
      var grant = AtlasAgentGrant()
      grant.objects = objects
      grant.create = true
      grant.propose = true
      grant.apply = apply
      grant.rollback = true
      grant.removeEntrance = true
      try service.authorize(grant, for: store)
    }

    func call(_ args: [String], input: String? = nil, error: String? = nil) throws -> AgentValue {
      try BoardOfficeTests.runCLI(cli, paths: paths, args, input: input, error: error)
    }

    func card(_ key: String) throws -> MapEntry {
      try #require(try store.atlasMap().entries.first { $0.board?.sourceKey == "id/" + key })
    }
  }

  static func runCLI(_ cli: URL, paths: AgentPaths, _ args: [String], input: String? = nil,
                             error: String? = nil) throws -> AgentValue {
    let data = try cliOutput(cli, paths: paths, args, input: input, expectedStatus: error == nil ? 0 : 2)
    let reply = try JSONDecoder().decode(AgentReply.self, from: data)
    #expect(reply.error?.code == error, "\(args) \(String(decoding: data, as: UTF8.self))")
    return reply.result ?? .null
  }

  static func cliOutput(_ cli: URL, paths: AgentPaths, _ args: [String], input: String? = nil,
                        expectedStatus: Int32 = 0) throws -> Data {
    let proc = Process()
    let out = Pipe()
    let stdin = Pipe()
    proc.executableURL = cli
    proc.arguments = args
    proc.environment = ["LIVING_ATLAS_IPC_DIR": paths.directory.path]
    proc.standardOutput = out
    proc.standardInput = stdin
    proc.standardError = FileHandle.nullDevice
    try proc.run()
    if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
    try stdin.fileHandleForWriting.close()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    #expect(proc.terminationStatus == expectedStatus)
    return data
  }

  @Test func cliMixedBoardImportsRelativeAndAbsoluteArtAndSyncsLanes() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let art = f.root.appendingPathComponent("潮池 稿.svg")
    try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><rect width="200" height="100" fill="blue"/></svg>"#.utf8).write(to: art)
    let path = f.root.appendingPathComponent("plan.md")
    let markdown = """
      # 三项能力
      ## 河豚 <!-- atlas:puffer -->
      - [核心][知识锁] 上浮：鼓气。 <!-- atlas:rise -->
      - 高跃
      - [砍项] 横冲
      ## 手枪虾 <!-- atlas:shrimp -->
      - [联动] 后拳滑行
      - [已确认] 破障
      - [待定][风险] 刺池落点
      ## 第三能力 <!-- atlas:third -->
      - 空中修正
      - 机关定位
      - 边界去重
      ```mermaid
      %% title: 接力
      flowchart TD
        A --> B
      ```
      | 能力 | 边界 |
      | --- | --- |
      | 河豚 | 垂直 |
      ![潮池](<潮池 稿.svg>) <!-- atlas:art -->
      ![失效](missing.png)
      """
    try markdown.write(to: path, atomically: true, encoding: .utf8)
    let result = try f.call(["board","create","--title","三项能力与去重","--markdown",path.path])
    let batch = try #require(result.fields?["batch_id"]?.text)
    _ = try f.call(["batch","apply","--id",batch])
    let board = try #require(result.fields?["board_id"]?.text)
    let image = try f.card("art")
    #expect(try f.store.readBoardImage(placement: image.id).aspect == 2)
    let before = try f.card("rise")
    let a = try f.card("puffer"), b = try f.card("shrimp"), c = try f.card("third")
    #expect(a.y == b.y && b.y == c.y && a.x < b.x && b.x < c.x)
    #expect(before.x == a.x && before.y > a.y)
    let changed = markdown.replacingOccurrences(of: "鼓气。", with: "鼓气浮水。")
      .replacingOccurrences(of: "<潮池 稿.svg>", with: "<" + art.path + ">")
      .replacingOccurrences(of: "- 高跃", with: "- [进阶] 深潜\n- 高跃")
    _ = try f.call(["board","sync","--board",board,"--markdown","-","--apply"], input: changed)
    #expect(try f.card("art").id == image.id)
    #expect(try f.card("rise").id == before.id)
    let cards = try f.store.boardCards()
    let placements = try f.store.atlasMap().entries
    let deep = try #require(placements.first { cards[$0.target]?.title == "深潜" })
    #expect(deep.x == a.x && deep.y > before.y)
    #expect(placements.filter { $0.board?.role == .image }.count == 1)
    #expect(placements.contains { $0.board?.role == .table && cards[$0.target]?.title == "能力对比" })
    try assertClear(f.store)
    try assertSQLite(f.store)
  }

  @Test func realCLICreateSyncMarksRollbackAndSQLite() throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let store = fixture.store
    try fixture.authorize()
    let args = ["board", "create", "--title", "远航系统策划", "--markdown", "-", "--apply", "--request-id", "create-v14"]
    let first = try fixture.call(args, input: draft)
    #expect(first == (try fixture.call(args, input: draft)))
    _ = try fixture.call(args, input: revision, error: "REQUEST_CONFLICT")
    let board = try #require(first.fields?["board_id"]?.text)
    let creation = try #require(first.fields?["batch_id"]?.text)
    let source = try #require(first.fields?["source_id"]?.text)
    #expect(try store.boardSource(id: source).body == draft)
    #expect(first.fields?["module_count"]?.integer == 4)
    #expect(first.fields?["node_count"]?.integer == 13)
    let listed = try #require(try fixture.call(["board", "list"]).fields?["boards"]?.decoded([BoardSummary].self))
    #expect(listed.first?.id == board)
    #expect(listed.first?.title == "远航系统策划")
    try assertClear(store)

    let tides = try fixture.card("tides")
    let storm = try fixture.card("storm")
    let region = try #require(tides.regionID)
    let a = try store.addBoardReviewMark(targetID: tides.id, kind: .risk, note: "逆流扣点会拖慢第一局吗？")
    let b = try store.addBoardReviewMark(targetID: storm.id, kind: .todo, note: "保留风暴刷新待测数据。")
    let g = try store.addBoardReviewMark(targetID: region, kind: .approved, note: "模块边界定稿。")
    try store.moveMapEntries([tides], dx: 12.5, dy: 3.25)
    let moved = try fixture.card("tides")
    let note = try store.addBoardNote(at: CGPoint(x: 820, y: 155), body: "美术保留手绘海图版")
    let context = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.58, green: 0.42, blue: 0.29, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let pixels = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
    let image = try BoardImage.decode(#require(pixels.representation(using: .png, properties: [:])))
    let picture = try store.addBoardImage(image, caption: "手绘海图", at: CGPoint(x: 1220, y: 155))
    let unresolved = try #require(try fixture.call(["board", "marks", "--board", board, "--unresolved"])
      .fields?["marks"]?.decoded([AgentValue].self))
    #expect(unresolved.count == 3)
    let risk = try #require(unresolved.first { $0.fields?["id"]?.text == a.id }?.fields)
    #expect(risk["target_id"]?.text == tides.id)
    #expect(risk["target_title"]?.text == "潮汐回合")
    #expect(risk["target_excerpt"]?.text?.contains("行动点") == true)
    #expect(risk["region_title"]?.text == "核心机制")
    #expect(risk["created_at"]?.text == a.createdAt)
    #expect(risk["resolution"] == .null)
    #expect(try fixture.call(["board", "marks", "--unresolved", "--kind", "risk"]).fields?["total"]?.integer == 1)

    try fixture.authorize(objects: [tides.target])
    #expect(try fixture.call(["board", "marks", "--unresolved"]).fields?["total"]?.integer == 1)
    _ = try fixture.call(["board", "mark-resolve", "--id", b.id, "--resolution", "越权"], error: "CAPABILITY_DENIED")
    try fixture.authorize()
    let sync = try fixture.call(["board", "sync", "--board", board, "--markdown", "-", "--apply", "--focus"], input: revision)
    let update = try #require(sync.fields?["batch_id"]?.text)
    #expect(sync.fields?["status"]?.text == "applied")
    #expect(sync.fields?["updated"]?.integer == 1)
    #expect(sync.fields?["added"]?.integer == 2)
    #expect(sync.fields?["removed"]?.integer == 1)
    #expect(sync.fields?["protected"]?.integer == 1)
    #expect(sync.fields?["focus_board"]?.text == board)
    let after = try fixture.card("tides")
    #expect(after.id == moved.id && after.x == moved.x && after.y == moved.y)
    #expect(try store.boardCards()[after.target]?.body.contains("下一回合") == true)
    #expect(try store.atlasMap().entries.contains(note))
    #expect(try store.atlasMap().entries.contains(picture))
    #expect(try store.boardReviewMarks() == [a, b, g])
    try assertClear(store)

    let markReply = try fixture.call(["board", "mark-resolve", "--id", a.id, "--resolution", "每回合先显示预报。"])
    let resolved = try #require(try store.boardReviewMarks().first { $0.id == a.id })
    #expect(resolved.resolved && resolved.resolution == "每回合先显示预报。" && resolved.resolvedAt != nil)
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.boardReviewMarks().first { $0.id == a.id } == a)
    #expect(try store.replayMapEdit(redo: true))
    _ = try fixture.call(["batch", "rollback", "--id", update])
    #expect(try fixture.card("veto").board?.sourceKey == "id/veto")
    #expect(try fixture.card("tides") == moved)
    #expect(try store.boardCards()[tides.target]?.body.contains("先揭示潮汐") == true)
    #expect(try store.atlasMap().entries.contains(note))
    #expect(try store.atlasMap().entries.contains(picture))
    #expect(try store.boardReviewMarks().first { $0.id == a.id } == resolved)
    _ = try fixture.call(["batch", "rollback", "--id", creation], error: "VERSION_CONFLICT")

    let updatedMark = try #require(try store.boardReviewMarks().first { $0.id == b.id })
    #expect(try store.editBoardReviewMark(updatedMark, kind: .todo, note: "复核刷新数据。\n检查不同船速。"))
    let edited = try #require(try store.boardReviewMarks().first { $0.id == b.id })
    #expect(try store.deleteBoardReviewMark(edited))
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.boardReviewMarks().contains(edited))
    let minutes = BoardMeetingMinutes.markdown(title: "远航系统策划", marks: try store.boardReviewMarks())
    for section in ["待确认与风险项", "待修改项", "已解决与结论"] { #expect(minutes.contains("## " + section)) }
    #expect(minutes.contains("### 核心机制"))
    #expect(minutes.contains("结论：每回合先显示预报。"))
    #expect(minutes.contains("\n  检查不同船速。"))
    _ = try fixture.call(["batch", "rollback", "--id", try #require(markReply.fields?["batch_id"]?.text)])
    #expect(try store.boardReviewMarks().first { $0.id == a.id } == a)

    let renewed = try #require(try store.boardReviewMarks().first { $0.id == a.id })
    #expect(try store.resolveBoardReviewMark(renewed, resolution: "每回合先显示预报。"))
    let latest = try #require(try store.boardReviewMarks().first { $0.id == a.id })
    #expect(try store.resolveBoardReviewMark(latest, resolved: false))
    let saved = fixture.root.appendingPathComponent("重开样本")
    try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
    do {
      let copy = try DatabaseQueue(path: saved.appendingPathComponent("workspace.sqlite").path)
      try store.database.backup(to: copy)
    }
    let reopened = try AtlasStore(directory: saved)
    #expect(try reopened.boardReviewMarks().contains { $0.id == a.id && !$0.resolved && $0.resolvedAt == nil })
    try assertSQLite(reopened)
  }

  @Test func jsonDraftRequiresAuthorizationAndCanBeAppliedAndRolledBack() throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize(apply: false)
    let json = """
      {"nodes":[{"key":"practice","role":"module","title":"试航"},
        {"key":"timing","parent":"practice","role":"note","title":"计时","body":"首局用时。"}],
       "relations":[{"from":"practice","to":"timing","type":"related_to","explanation":"在试航时计时。"}]}
      """
    let file = fixture.root.appendingPathComponent("plan.json")
    try json.write(to: file, atomically: true, encoding: .utf8)
    let result = try fixture.call(["board", "create", "--title", "试航", "--json", file.path, "--apply"], input: nil)
    #expect(result.fields?["status"]?.text == "reviewable")
    let batch = try #require(result.fields?["batch_id"]?.text)
    #expect(try fixture.store.atlasMap().entries.isEmpty)
    #expect(try fixture.call(["batch", "diff", "--id", batch]).fields?["status"]?.text == "reviewable")
    _ = try fixture.call(["batch", "apply", "--id", batch], error: "approval_required")
    try fixture.authorize()
    let args = ["batch", "apply", "--id", batch, "--request-id", "approve"]
    let applied = try fixture.call(args)
    #expect(applied.fields?["status"]?.text == "applied")
    #expect(applied == (try fixture.call(args)))
    #expect(try fixture.store.atlasMap().entries.count == 2)
    _ = try fixture.call(["batch", "rollback", "--id", batch])
    #expect(try fixture.store.atlasMap().entries.isEmpty)
    try assertSQLite(fixture.store)
  }

  @Test func nativeMeetingPresentationAndStickyNote() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let session = fixture.session, store = fixture.store
    try fixture.authorize()
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }
    let window = nativeWindow(Workspace().environmentObject(session)
      .defaultAppStorage(session.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    app.activate(ignoringOtherApps: true)
    session.area = .overview
    try await settle(window)
    let host = try #require(window.contentView)
    let surface = try #require(native(MapSurface.self, in: host))
    #expect(window.makeFirstResponder(surface))
    let board = try fixture.call(["board", "create", "--title", "远航系统策划",
      "--markdown", "-", "--apply", "--focus"], input: draft)
    let id = try #require(board.fields?["board_id"]?.text)
    try await settle(window, 850)
    let wide = try #require(surface.cameraPresentation?())
    #expect(wide.zoom < 0.8)

    let tide = try fixture.card("tides"), scout = try fixture.card("scout")
    session.assistantDestination = tide.id
    try await settle(window, 660)
    #expect(session.assistantSelectedEntrances == [tide.id])
    try await addReview(window, surface: surface, text: "行动点不足时，玩家能否放弃本回合？", secondLine: "首局需要给出复盘提示。")
    try await addReview(window, surface: surface, text: "船员何时看到下一轮潮汐预报？")
    _ = try store.addBoardReviewMark(targetID: scout.id, kind: .todo, note: "把瞭望解锁条件加进首局提示。")
    try key(window, "m", code: 46)
    try await settle(window, 150)
    _ = try #require(window.firstResponder as? ReviewEditor.Field)
    try capture(window, "01-会中原地挂疑问与卡片角标")
    try key(window, "\u{1b}", code: 53)
    #expect(try store.boardReviewMarks().filter { $0.targetID == tide.id }.count == 2)
    #expect(try store.boardReviewMarks().first?.note.contains("\n首局") == true)

    session.openCanvasPalette()
    try await settle(window, 170)
    let search = try #require(window.firstResponder as? NSTextView)
    search.insertText("评审待办", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle(window, 120)
    try key(window, "\r", code: 36)
    try await settle(window, 340)
    try capture(window, "02-会后逐条镜头巡检与导出纪要")
    try await settle(window, 400)
    let firstView = try #require(surface.cameraPresentation?())
    try await exerciseReviewActions(window, fixture: fixture, tide: tide)
    #expect(window.makeFirstResponder(surface))
    try key(window, "\u{f701}", code: 125)
    try await settle(window, 90)
    try key(window, "\u{f701}", code: 125)
    try await settle(window, 650)
    #expect(session.assistantSelectedEntrances == [scout.id])
    #expect(surface.cameraPresentation?() != firstView)
    try key(window, "\u{1b}", code: 53)
    try key(window, "\u{1b}", code: 53)
    let before = try #require(surface.cameraPresentation?())
    let workWidth = surface.bounds.width
    try key(window, "p", code: 35, mods: [.option, .command])
    try await settle(window, 680)
    #expect(surface.isPresenting)
    #expect(surface.bounds.width > workWidth + 40)
    try key(window, "\u{f703}", code: 124)
    try await settle(window, 640)
    let onStage = try #require(surface.cameraPresentation?())
    let region = try #require(try store.canvasRegions().first { $0.title == "核心机制" })
    #expect(abs(onStage.worldCenter(in: surface.bounds.size).y - region.frame.midY) < 2)
    try capture(window, "03-纯净投屏按分组镜头巡演")
    try key(window, "m", code: 46)
    try await settle(window, 150)
    let regional = try #require(window.firstResponder as? ReviewEditor.Field)
    regional.insertText("请保留操作顺序图。", replacementRange: NSRange(location: NSNotFound, length: 0))
    try key(window, "\r", code: 36)
    try await settle(window, 150)
    #expect(surface.isPresenting)
    #expect(try store.boardReviewMarks().contains { $0.targetID == region.id })
    try key(window, "\u{1b}", code: 53)
    try await settle(window, 460)
    #expect(!surface.isPresenting)
    #expect(surface.cameraPresentation?() == before)
    #expect(abs(surface.bounds.width - workWidth) < 2)

    surface.box?(.zero, false, true)
    try await settle(window, 100)
    try key(window, "n", code: 45)
    try await settle(window, 220)
    let editor = try #require(window.firstResponder as? ReviewEditor.Field)
    editor.insertText("试玩记录：第二关保留逆流路线。", replacementRange: NSRange(location: NSNotFound, length: 0))
    try key(window, "\r", code: 36)
    try await settle(window, 150)
    let sticky = try #require(try store.atlasMap().entries.first { $0.board?.presentation == .stickyNote })
    #expect(try store.boardCards()[sticky.target]?.body == "试玩记录：第二关保留逆流路线。")
    try assertClear(store)
    try key(window, "z", code: 6, mods: .command)
    try await settle(window, 140)
    #expect(!(try store.atlasMap().entries.contains { $0.id == sticky.id }))
    try key(window, "z", code: 6, mods: [.shift, .command])
    try await settle(window, 180)
    // Manually offset the bottom groups and park a loose note beside the board before sync.
    let originalRegions = try store.canvasRegions()
    let crew = try #require(originalRegions.first { $0.title == "船员成长" })
    let tutorial = try #require(originalRegions.first { $0.title == "首局引导" })
    try store.moveCanvasSelection(regionIDs: [crew.id, tutorial.id], placementIDs: [], dx: 0, dy: 90)
    let right = try #require(originalRegions.map(\.frame.maxX).max())
    try store.moveMapEntries([sticky], dx: right + 54 - sticky.x, dy: region.frame.minY + 116 - sticky.y)
    let handPlaced = try #require(store.atlasMap().entries.first { $0.id == sticky.id })
    let updated = try fixture.call(["board", "sync", "--board", id, "--markdown", "-", "--apply", "--focus"], input: revision)
    #expect(updated.fields?["status"]?.text == "applied")
    try await settle(window, 900)
    #expect(try store.atlasMap().entries.contains(handPlaced))
    #expect(try store.boardReviewMarks().filter { !$0.resolved }.count == 4)
    try assertClear(store)
    try capture(window, "04-外部Agent_CLI一键建板与增量同步")

    try click(window, x: 1141, y: 633)
    try await settle(window, 550)
    try click(window, x: 660, y: 378)
    try await settle(window, 340)
    let branch = try #require(try store.canvasDrafts().first {
      $0.sourcePlacementID == tide.id && $0.text.contains("行动点不足")
    })
    #expect(branch.referenceID != nil)
    #expect(branch.text.contains("潮汐回合") && branch.text.contains("下一回合的潮汐预报"))

    session.settingsSection = .agent
    let settings = nativeWindow(SettingsCenterView().environmentObject(session)
      .defaultAppStorage(session.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top)
      .frame(maxWidth: .infinity, maxHeight: .infinity).background(AtlasPalette.paper), size: CGSize(width: 820, height: 580))
    defer { settings.orderOut(nil); settings.contentView = nil; settings.close() }
    try await settle(settings)
    try capture(settings, "05-设置页CLI安装与外部Skill接入")
  }

  private func exerciseReviewActions(_ window: NSWindow, fixture: Fixture, tide: MapEntry) async throws {
    let board = NSPasteboard.general
    let previous: [NSPasteboardItem] = board.pasteboardItems?.map { old in
      let copy = NSPasteboardItem()
      for type in old.types { if let data = old.data(forType: type) { copy.setData(data, forType: type) } }
      return copy
    } ?? []
    defer { board.clearContents(); if !previous.isEmpty { board.writeObjects(previous) } }
    try click(window, x: 1067, y: 441)
    try await settle(window, 100)
    let markdown = try #require(board.string(forType: .string))
    #expect(markdown.contains("待确认与风险项") && markdown.contains("行动点不足"))

    let file = fixture.root.appendingPathComponent("会议核对.md")
    try markdown.write(to: file, atomically: true, encoding: .utf8)
    #expect(try String(contentsOf: file, encoding: .utf8) == markdown)
    if let location = ProcessInfo.processInfo.environment["ATLAS_V14_SHOTS"] {
      try markdown.write(to: URL(fileURLWithPath: location).appendingPathComponent("示例会议纪要.md"),
        atomically: true, encoding: .utf8)
    }

    try click(window, x: 583, y: 378)
    try await settle(window, 180)
    let editor = try #require(window.firstResponder as? ReviewEditor.Field)
    editor.insertText("允许跳过，结算后提示空过原因。", replacementRange: NSRange(location: NSNotFound, length: 0))
    try key(window, "\r", code: 36)
    try await settle(window, 200)
    #expect(try fixture.store.boardReviewMarks().contains {
      $0.targetID == tide.id && $0.resolved && $0.resolution == "允许跳过，结算后提示空过原因。"
    })
    try key(window, "z", code: 6, mods: .command)
    try await settle(window, 140)
    #expect(try fixture.store.boardReviewMarks().allSatisfy { !$0.resolved })
  }

  func click(_ window: NSWindow, x: CGFloat, y: CGFloat) throws {
    let height = try #require(window.contentView).bounds.height
    for (kind, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, Float(0))] {
      let event = try #require(NSEvent.mouseEvent(with: kind, location: CGPoint(x: x, y: height - y),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: pressure))
      window.sendEvent(event)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V14_RELEASE_EVIDENCE"] != nil))
  func packagedAppRestartsWithMarksAndSchema1() async throws {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let app = package.appendingPathComponent("dist/Living Atlas.app")
    let executable = app.appendingPathComponent("Contents/MacOS/LivingAtlas")
    let cli = app.appendingPathComponent("Contents/Helpers/atlas")
    let skill = app.appendingPathComponent("Contents/Resources/Skills/living-atlas-board/SKILL.md")
    #expect(FileManager.default.isExecutableFile(atPath: cli.path))
    #expect(try Data(contentsOf: skill) == Data(contentsOf: package.appendingPathComponent("Resources/Skills/living-atlas-board/SKILL.md")))
    let root = URL(fileURLWithPath: "/private/tmp/la14-release-" + UUID().uuidString.prefix(8))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let project = root.appendingPathComponent("独立进程样本")
    try FileManager.default.copyItem(at: package.appendingPathComponent("验证/R3原生写作/样本 Atlas"), to: project)
    let home = root.appendingPathComponent("home")
    let paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
    let defaults = try TrialPreferences.open(at: home, inheritModelFrom: nil)
    let preferencesID = try String(contentsOf: home.appendingPathComponent("preferences-id"), encoding: .utf8)
    defer { defaults.removePersistentDomain(forName: "local.livingatlas.trial." + preferencesID) }
    let (mark, entriesBefore) = try prepareReleaseProject(project, paths: paths, defaults: defaults)

    func launch() throws -> Process {
      let process = Process()
      process.executableURL = executable
      process.environment = ProcessInfo.processInfo.environment.merging([
        "LIVING_ATLAS_TRIAL_HOME": home.path, "LIVING_ATLAS_IPC_DIR": paths.directory.path,
      ]) { _, new in new }
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      try process.run()
      return process
    }
    func stop(_ app: Process) { if app.isRunning { app.terminate(); app.waitUntilExit() } }
    func ready(_ app: Process) async throws {
      for _ in 0..<80 {
        if (try? AgentClient.request(method: "workspace.list", workspace: nil, params: [:], id: "test-ready", paths: paths).result) != nil {
          return
        }
        guard app.isRunning else { break }
        try await Task.sleep(for: .milliseconds(120))
      }
      throw AgentFault("APP_NOT_READY", "签名应用未恢复工作区本机接口。")
    }

    let first = try launch()
    defer { stop(first) }
    try await ready(first)
    if let probe = ProcessInfo.processInfo.environment["ATLAS_V14_EXPORT_PROBE"] {
      let file = root.appendingPathComponent("会议纪要.md")
      let target = ["pid": String(first.processIdentifier), "path": file.path]
      try JSONEncoder().encode(target).write(to: URL(fileURLWithPath: probe), options: .atomic)
      for _ in 0..<180 {
        if FileManager.default.fileExists(atPath: file.path) { break }
        try await Task.sleep(for: .milliseconds(200))
      }
      let contents = try String(contentsOf: file, encoding: .utf8)
      #expect(contents.contains("请复核这张旧版卡片的引用。") && contents.contains("## 已解决与结论"))
      try contents.write(toFile: probe + ".md", atomically: true, encoding: .utf8)
    }
    let before = try Self.runCLI(cli, paths: paths, ["board", "marks", "--unresolved"])
    try #require(before.fields?["total"]?.integer == 1)
    let result = try Self.runCLI(cli, paths: paths, ["board", "create", "--title", "发行包验收",
      "--markdown", "-", "--apply", "--focus"], input: draft)
    #expect(result.fields?["status"]?.text == "applied")
    _ = try Self.runCLI(cli, paths: paths, ["board", "mark-resolve", "--id", mark, "--resolution", "保留批注作为下次评审依据。"])
    stop(first)

    let second = try launch()
    defer { stop(second) }
    try await ready(second)
    let unresolved = try Self.runCLI(cli, paths: paths, ["board", "marks", "--unresolved"])
    #expect(unresolved.fields?["total"]?.integer == 0)
    let all = try #require(try Self.runCLI(cli, paths: paths, ["board", "marks"]).fields?["marks"]?.decoded([AgentValue].self))
    try #require(all.first?.fields?["resolution"]?.text == "保留批注作为下次评审依据。")
    #expect(all.first?.fields?["id"]?.text == mark)
    let boards = try #require(try Self.runCLI(cli, paths: paths, ["board", "list"]).fields?["boards"]?.decoded([BoardSummary].self))
    #expect(boards.contains { $0.id == result.fields?["board_id"]?.text })

    var readonly = Configuration()
    readonly.readonly = true
    let sqlite = try DatabaseQueue(path: project.appendingPathComponent("workspace.sqlite").path, configuration: readonly)
    let canvas = try #require(result.fields?["canvas_id"]?.text)
    #expect(canvas != "atlas" && boards.contains { $0.canvas_id == canvas })
    let canvases = try #require(try Self.runCLI(cli, paths: paths, ["canvas","list"]).fields?["canvases"]?.decoded([AgentValue].self))
    #expect(canvases.contains { $0.fields?["id"]?.text == canvas && $0.fields?["is_active"] == .bool(true) })
    let (version, integrity, foreignKeys, placements, added) = try await sqlite.read { db in
      (try Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta") ?? 0,
        try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "",
        try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count,
        try Int.fetchOne(db, sql: "SELECT count(*) FROM placement WHERE view_id='atlas'") ?? 0,
        try Int.fetchOne(db, sql: "SELECT count(*) FROM placement WHERE view_id=?", arguments: [canvas]) ?? 0)
    }
    #expect(first.processIdentifier != second.processIdentifier)
    #expect(version == 1 && integrity == "ok" && foreignKeys == 0)
    #expect(placements == entriesBefore && added == result.fields?["node_count"]?.integer)
    let evidence = """
      首次启动 PID \(first.processIdentifier)
      重启 PID \(second.processIdentifier)
      Release Helper 通过 Unix Socket 完成建板、读取疑问与写结论
      重启留存新增画板及解决结论
      schema_version = \(version)
      integrity_check = \(integrity)
      foreign_key_check 行数 = \(foreignKeys)
      主画板卡片 \(entriesBefore) → \(placements)
      独立画板 \(canvas) 新增 \(added) 张卡片，重启后仍为活动画板
      """
    let filename = try #require(ProcessInfo.processInfo.environment["ATLAS_V14_RELEASE_EVIDENCE"])
    try (evidence + "\n").write(toFile: filename, atomically: true, encoding: .utf8)
  }

  private func prepareReleaseProject(_ project: URL, paths: AgentPaths, defaults: UserDefaults) throws -> (String, Int) {
    let store = try AtlasStore(directory: project)
    let map = try store.atlasMap()
    let readable = Set(try store.agentObjectOptions().map(\.id))
    let entry = try #require(map.entries.first { $0.kind != "turn" && readable.contains($0.target) })
    let mark = try store.addBoardReviewMark(targetID: entry.id, note: "请复核这张旧版卡片的引用。")
    let service = AtlasAgentService(paths: paths, preferences: defaults)
    var grant = AtlasAgentGrant()
    grant.objects = nil
    grant.create = true
    grant.propose = true
    grant.apply = true
    grant.rollback = true
    service.attach(store: store)
    try service.authorize(grant, for: store)
    service.attach(store: nil)
    defaults.set(project.path, forKey: "recentAtlas")
    defaults.set(true, forKey: CanvasHint.skipKey)
    defaults.synchronize()
    return (mark.id, map.entries.count)
  }

  func assertSQLite(_ store: AtlasStore) throws {
    let (version, integrity, foreignKeys) = try store.database.read { db in
      (try Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta"),
        try String.fetchOne(db, sql: "PRAGMA integrity_check"), try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count)
    }
    #expect(version == 1)
    #expect(integrity == "ok")
    #expect(foreignKeys == 0)
  }

  func assertClear(_ store: AtlasStore) throws {
    let entries = try store.atlasMap().entries
    for (index, entry) in entries.enumerated() {
      let frame = CanvasFootprint.reserved(entry)
      for other in entries.dropFirst(index + 1) {
        let overlap = frame.intersection(CanvasFootprint.reserved(other))
        #expect(overlap.isNull || overlap.isEmpty, "\(entry.id) × \(other.id)")
      }
    }
    let regions = try store.canvasRegions()
    for (index, region) in regions.enumerated() where region.parentID == nil {
      for other in regions.dropFirst(index + 1) where other.parentID == nil {
        #expect(region.frame.intersection(other.frame).isEmpty || region.frame.intersection(other.frame).isNull)
      }
    }
  }

  func nativeWindow(_ view: some View, size: CGSize = CGSize(width: 1200, height: 696)) -> NSWindow {
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 38, y: 48), size: size),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.title = "Living Atlas"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.makeKeyAndOrderFront(nil)
    return window
  }

  func native<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    view as? T ?? view.subviews.lazy.compactMap { native(type, in: $0) }.first
  }

  func settle(_ window: NSWindow, _ milliseconds: Int = 330) async throws {
    try await Task.sleep(for: .milliseconds(milliseconds))
    window.contentView?.layoutSubtreeIfNeeded()
  }

  func key(_ window: NSWindow, _ char: String, code: UInt16, mods: NSEvent.ModifierFlags = []) throws {
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: char, charactersIgnoringModifiers: char, isARepeat: false, keyCode: code))
    if mods.contains(.command), let host = window.contentView, let surface = native(MapSurface.self, in: host) {
      #expect(surface.performKeyEquivalent(with: event))
    } else {
      window.sendEvent(event)
    }
  }

  private func addReview(_ window: NSWindow, surface: MapSurface, text: String, secondLine: String? = nil) async throws {
    #expect(window.makeFirstResponder(surface))
    try key(window, "m", code: 46)
    try await settle(window, 160)
    let field = try #require(window.firstResponder as? ReviewEditor.Field)
    field.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    if let secondLine {
      try key(window, "\r", code: 36, mods: .shift)
      field.insertText(secondLine, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    try key(window, "\r", code: 36)
    try await settle(window, 175)
  }

  @Test func deferredCanvasCreationAndApprovalRemainAtomic() throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize(apply: false)
    _ = try fixture.call(["canvas","create","--title","未经确认"], error: "CAPABILITY_DENIED")
    let args = ["board","create","--new-canvas","--title","讨论稿","--markdown","-","--apply","--request-id","pending"]
    let proposed = try fixture.call(args, input: draft)
    let id = try #require(proposed.fields?["canvas_id"]?.text), batch = try #require(proposed.fields?["batch_id"]?.text)
    #expect(proposed.fields?["status"]?.text == "reviewable")
    #expect(try fixture.store.canvasViews().count == 1)
    let another = try fixture.store.createCanvasView(title: "临时手记")
    try fixture.store.activateCanvas(another.id)
    #expect(try fixture.call(args, input: draft) == proposed)
    try fixture.authorize()
    let applied = try fixture.call(["batch","apply","--id",batch])
    #expect(applied.fields?["canvas_id"]?.text == id)
    #expect(try fixture.store.atlasMap(viewID: another.id).entries.isEmpty)
    #expect(try fixture.store.atlasMap(viewID: id).entries.count == 13)
    _ = try fixture.call(["batch","rollback","--id",batch])
    #expect(try fixture.store.canvasViews().map(\.id) == ["atlas", another.id])
    let named = try fixture.call(["board","create","--canvas",another.id,"--title","明确目标","--markdown","-","--apply"], input: draft)
    #expect(named.fields?["canvas_id"]?.text == another.id)
    #expect(named.fields?["canvas_title"]?.text == "临时手记")
  }

  @Test func multipleCanvasesShareMaterialsAndRouteCLI() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize()
    let store = fixture.store, session = fixture.session
    let listing = try fixture.call(["canvas", "list"])
    #expect(try listing.fields?["canvases"]?.decoded([AgentValue].self).count == 1)
    let first = try fixture.call(["board", "create", "--title", "远航系统策划", "--markdown", "-", "--apply", "--focus"], input: draft)
    #expect(first.fields?["canvas_id"]?.text == "atlas")
    #expect(first.fields?["canvas_title"]?.text == "远航系统策划")
    let mainSnapshot = try store.atlasMap().entries
    let mainGroups = try store.canvasRegions()
    let material = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 2000, y: 1000), initialText: "玩法资料共用笔记")
    let reference = try store.writing(id: material.id)
    let window = nativeWindow(Workspace().environmentObject(session)
      .defaultAppStorage(session.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    NSApp.activate(ignoringOtherApps: true)
    session.area = .overview
    try await settle(window)
    let host = try #require(window.contentView)
    let surface = try #require(native(MapSurface.self, in: host))
    #expect(window.makeFirstResponder(surface))
    session.assistantDestination = try fixture.card("tides").id
    try await settle(window, 820)
    try capture(window, "01-单画布零干扰保持原貌", environment: "ATLAS_V16_SHOTS")

    let independent = """
      # 海岸观测 <!-- atlas:coast -->
      ## 潮位采样 <!-- atlas:sample -->
      - 每日记录清晨与傍晚的水位。 <!-- atlas:record -->
      ## 港口访谈 <!-- atlas:port -->
      - 收集船员对靠港路线的反馈。 <!-- atlas:interview -->
      """
    let result = try fixture.call(["board", "create", "--title", "海岸田野调查", "--markdown", "-", "--apply", "--focus"], input: independent)
    let canvas = try #require(result.fields?["canvas_id"]?.text)
    let board = try #require(result.fields?["board_id"]?.text)
    let remote = store.canvas(canvas)
    try await settle(window, 950)
    #expect(canvas != "atlas" && session.store?.canvasID == canvas)
    #expect(try remote.atlasMap().entries.allSatisfy { $0.board?.boardID == board })
    #expect(try store.canvasRegions() == mainGroups)
    #expect(try store.atlasMap().entries.filter { $0.target != material.id } == mainSnapshot)
    try capture(window, "02-一库多画板顶部轻切换条", environment: "ATLAS_V16_SHOTS")

    try session.placeFromLibrary(material.id, kind: "document")
    try await settle(window, 650)
    #expect(try remote.atlasMap().entries.filter { $0.target == material.id }.count == 1)
    #expect(try store.atlasMap().entries.filter { $0.target == material.id }.count == 1)
    session.openCanvasPalette()
    try await settle(window, 200)
    let search = try #require(window.firstResponder as? NSTextView)
    search.insertText("玩法资料共用笔记", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle(window, 350)
    try capture(window, "03-跨画板CmdK直达与资料库复用", environment: "ATLAS_V16_SHOTS")
    try key(window, "\u{f701}", code: 125)
    // Let SwiftUI commit the highlighted row before dispatching Return.
    try await settle(window, 100)
    try key(window, "\r", code: 36)
    try await settle(window, 750)
    #expect(session.store?.canvasID == "atlas")
    #expect(session.assistantSelectedEntrances == ["map.document." + material.id])

    let append = try fixture.call(["board", "create", "--into-current", "--title", "航线复盘", "--markdown", "-", "--apply", "--focus"],
      input: "# 航线复盘\n## 港口补给\n- 记录物资余量。")
    #expect(append.fields?["canvas_id"]?.text == "atlas")
    #expect(try store.canvasViews().count == 2)
    try await settle(window, 950)
    try capture(window, "04-外部CLI新建独立白板与原地追加", environment: "ATLAS_V16_SHOTS")
    let target = try #require(try remote.atlasMap().entries.first { $0.board?.sourceKey == "id/sample" })
    let mark = try remote.addBoardReviewMark(targetID: target.id, note: "谁负责校准潮位计？")
    let rows = try #require(try fixture.call(["board","marks","--board",board]).fields?["marks"]?.decoded([AgentValue].self))
    #expect(rows.first?.fields?["canvas_id"]?.text == canvas && rows.first?.fields?["id"]?.text == mark.id)
    #expect(try store.boardReviewMarks(viewID: "atlas").isEmpty)
    let boards = try #require(try fixture.call(["board","list"]).fields?["boards"]?.decoded([BoardSummary].self))
    #expect(boards.first { $0.id == board }?.canvas_title == "海岸田野调查")
    let beforeSync = try remote.atlasMap().entries
    let sync = try fixture.call(["board","sync","--board",board,"--markdown","-","--apply"], input: independent + "\n- 记录风速。")
    #expect(sync.fields?["canvas_id"]?.text == canvas)
    _ = try fixture.call(["batch","rollback","--id",try #require(sync.fields?["batch_id"]?.text)])
    #expect(try remote.atlasMap().entries == beforeSync)
    let empty = try fixture.call(["canvas","create","--title","空画板"])
    let emptyID = try #require(empty.fields?["id"]?.text)
    #expect(try store.atlasMap(viewID: emptyID).entries.isEmpty)
    #expect(try store.canvasRegions(viewID: emptyID).isEmpty)
    try store.renameCanvasView(id: emptyID, title: "会议手记")
    try store.deleteCanvasView(id: emptyID)
    try store.deleteCanvasView(id: canvas)
    #expect(try store.writing(id: material.id) == reference)
    #expect(try store.canvasViews().count == 1)
    try assertSQLite(store)
  }

  @Test func syncResizesTextAndRollbackRestoresTheOriginalLayout() throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize()
    let text = "# 航线\n- 天气 <!-- atlas:forecast -->\n- [TODO] 风势：待确认 <!-- atlas:risk -->\n- 补给"
    let create = try fixture.call(["board", "create", "--title", "云潮", "--markdown", "-", "--apply"], input: text)
    let board = try #require(create.fields?["board_id"]?.text)
    let before = try fixture.store.atlasMap().entries
    let regions = try fixture.store.canvasRegions()
    let long = String(repeating: "航线需要根据潮汐重新评估。", count: 7)
    let updated = text.replacingOccurrences(of: "天气 ", with: "天气：\(long) ")
      .replacingOccurrences(of: "待确认 ", with: "\(long) ")
    let result = try fixture.call(["board", "sync", "--board", board, "--markdown", "-", "--apply"], input: updated)
    for key in ["forecast", "risk"] {
      let entry = try fixture.card(key)
      let original = try #require(before.first { $0.id == entry.id })
      let next = CanvasFootprint.reserved(entry)
      #expect(next.height > CanvasFootprint.reserved(original).height)
      let group = try #require(try fixture.store.canvasRegions().first { $0.id == entry.regionID })
      #expect(group.frame.contains(next))
    }
    try assertClear(fixture.store)
    _ = try fixture.call(["batch", "rollback", "--id", try #require(result.fields?["batch_id"]?.text)])
    #expect(try fixture.store.atlasMap().entries == before)
    #expect(try fixture.store.canvasRegions().map(\.id) == regions.map(\.id))
    #expect(try fixture.store.canvasRegions().map(\.frame) == regions.map(\.frame))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V161_SHOTS"] != nil))
  func cloudtideRetinaOverviewAndReadingViews() async throws {
    struct Camera: Codable { var x, y, zoom: Double; var overview: Bool }
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let sample = project.appendingPathComponent("验证/白板双列与清晰阅读_v16_1/云潮商队-演练原稿.md")
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize()
    _ = try fixture.call(["board", "create", "--title", "云潮商队", "--markdown", "-", "--apply"],
      input: String(contentsOf: sample, encoding: .utf8))
    let store = fixture.store
    let groups = try store.canvasRegions()
    let entries = try store.atlasMap().entries
    try #require(groups.count == 6 && entries.count == 43)
    try assertClear(store)
    try assertSQLite(store)
    try #require(Set(groups.map(\.frame.minX)).count == 2)
    let screen = try #require(NSScreen.main)
    let size = screen.frame.size
    func mount() -> NSWindow {
      let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: MapOverview(s: fixture.session, store: store)
        .defaultAppStorage(fixture.defaults).preferredColorScheme(.light))
      window.orderFrontRegardless()
      return window
    }
    var window = mount()
    func close() { window.orderOut(nil); window.contentView = nil; window.close() }
    defer { close() }
    try await settle(window, 850)
    try key(window, "0", code: 29, mods: .command)
    try await settle(window, 1300)
    let overview = try #require(try store.readViewState(Camera.self, key: "map.camera"))
    let bounds = groups.reduce(CGRect.null) { $0.union($1.frame) }
    print("Cloudtide full extent \(bounds.size), fit \(overview.zoom), window \(window.frame.size)")
    try #require(overview.overview && overview.zoom >= 0.39)
    try capture(window, "01-六模块宽屏双列总览", environment: "ATLAS_V161_SHOTS")

    for (key, filename) in [
      ("loop", "02-正常阅读大小90%_核心循环完整不截断"),
      ("review", "03-正常阅读大小90%_待评审风险便签清晰可读")
    ] {
      let root = try fixture.card(key)
      let group = try #require(groups.first { $0.id == root.regionID })
      let content = entries.filter { $0.regionID == group.id }
      if key == "review" { try #require(content.filter { $0.board?.role == .note }.count == 4) }
      close()
      try await Task.sleep(for: .milliseconds(150))
      let zoom = 0.90
      let pose = Camera(x: size.width / 2 - group.frame.midX * zoom,
        y: size.height / 2 - group.frame.midY * zoom, zoom: zoom, overview: false)
      try store.saveViewState(pose, key: "map.camera")
      window = mount()
      try await settle(window, 850)
      let host = try #require(window.contentView)
      let surface = try #require(native(MapSurface.self, in: host))
      let actual = try #require(surface.cameraPresentation?())
      try #require(actual.zoom == 0.90)
      try capture(window, filename, environment: "ATLAS_V161_SHOTS")
    }
  }

  func capture(_ window: NSWindow, _ filename: String, environment: String = "ATLAS_V14_SHOTS") throws {
    guard let destination = ProcessInfo.processInfo.environment[environment] else { return }
    let directory = URL(fileURLWithPath: destination, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let host = try #require(window.contentView)
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    #expect(window.backingScaleFactor == 2)
    #expect(bitmap.pixelsWide == Int(host.bounds.width * 2))
    #expect(bitmap.pixelsHigh == Int(host.bounds.height * 2))
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: directory.appendingPathComponent(filename + ".png"))
  }
}
