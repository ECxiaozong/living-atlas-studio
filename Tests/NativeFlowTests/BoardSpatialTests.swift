import AppKit
import AtlasIPC
import GRDB
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

/// Keep the full native workspace at reading scale even on a laptop display.
@MainActor private final class BoardReviewWindow: NSWindow {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

extension BoardOfficeTests {
  private var spatialProject: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  }
  private var spatialTitles: [String] { ["核心定位", "三项能力", "死结排雷", "首关白盒", "剧情设计", "项目推进"] }

  private func spatialPlan(expanded: Bool) -> String {
    let shore = spatialProject.appendingPathComponent("Sources/LivingAtlas/Art/world-cape.png").path
    let plan = """
      # 核心定位 <!-- atlas:identity -->
      - [核心] 潮汐探险：用水位变化打开归港航线。
      - [已定稿] 单局目标：在落潮前抵达灯塔。
      ```mermaid
      %% title: 潮汐航路
      flowchart LR
        A[观潮] --> B[破障] --> C[归港]
      ```
      # 三项能力 <!-- atlas:abilities -->
      - [核心] 浮升：观察高处的航路。
      - [联动] 破障：蓄力击碎浅水礁石。
      - 滑行：借浪越过碎石滩。
      **行动边界**
      | 能力 | 地形 | 结果 |
      | --- | --- | --- |
      | 浮升 | 深水 | 抵达高台 |
      | 破障 | 浅礁 | 打通航路 |
      # 死结排雷 <!-- atlas:risks -->
      - [风险] 搁浅：低水位时仍保留返航通道。
      - [待定] 视线：确认雾中路标的辨识距离。
      # 首关白盒 <!-- atlas:level -->
      - 码头：沿山脊辨认灯塔。
      - 旧路：经过两处折返教学点。 <!-- atlas:obsolete -->
      # 剧情设计 <!-- atlas:story -->
      海图师沿着退潮后浮现的石阶寻找失落的港图。灯塔的守望者在礁石尽头等待下一艘归航的船。
      # 项目推进 <!-- atlas:production -->
      ## 原型 <!-- atlas:prototype -->
      """
    guard expanded else { return plan }
    return plan.replacingOccurrences(of: "- 旧路：经过两处折返教学点。 <!-- atlas:obsolete -->", with: """
      ![近岸地形草图](<\(shore)>)
      """) + """

      - [核心] 走查：跑通从码头到灯塔的路线。
      - 计时：记录首次落潮的通关时间。
      ## 美术 <!-- atlas:art -->
      - 地貌：标出高水线与浅滩边界。
      - 路标：统一山脊、灯塔与码头的轮廓。
      ## 验证 <!-- atlas:verify -->
      - 试玩：回收首次迷路的位置。
      - 回归：重走每条返航路线。
      """
  }

  @Test func sixGroupsGrowAroundDraggedRegionAndStayInReadingOrder() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let create = try f.call(["board","create","--title","潮汐海岸 · 首关评审","--apply","--markdown","-"], input: spatialPlan(expanded: false))
    let id = try #require(create.fields?["board_id"]?.text)
    func sync(_ text: String, mode: String = "auto") throws -> AgentValue {
      try f.call(["board","sync","--board",id,"--relayout",mode,"--apply","--markdown","-"], input: text)
    }
    let updated = spatialPlan(expanded: true)
    let first = try sync(updated)
    let groups = try #require(try first.fields?["regions"]?.decoded([BoardGroupGeometry].self))
    #expect(groups.map(\.title) == spatialTitles)
    #expect(groups.filter(\.pinned).isEmpty)
    #expect(first.fields?["layout_warnings"] == .list([]))
    #expect(try sync(updated).fields?["status"] == .string("unchanged"))
    let lanes = try ["prototype","art","verify"].map(f.card)
    #expect(lanes[0].y == lanes[1].y && lanes[1].y == lanes[2].y)
    #expect(lanes[0].x < lanes[1].x && lanes[1].x < lanes[2].x)
    #expect(try f.store.atlasMap().entries.contains { $0.board?.role == .image })
    #expect(first.fields?["removed"]?.integer == 1)
    try assertClear(f.store)

    let session = f.session
    session.area = .overview
    session.assistantShown = false
    let frame = CGRect(x: 20, y: 20, width: 2180, height: 1410)
    let window = BoardReviewWindow(contentRect: frame, styleMask: [.titled, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.contentView = NSHostingView(rootView: Workspace().environmentObject(session)
      .defaultAppStorage(f.defaults).preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top))
    window.makeKeyAndOrderFront(nil)
    window.setFrame(frame, display: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await settle(window, 450)
    func frameAll() async throws {
      try key(window, "0", code: 29, mods: .command)
      try await settle(window, 700)
      let surface = try #require(window.contentView.flatMap { native(MapSurface.self, in: $0) })
      let scene = try f.store.canvasRegions().reduce(CGRect.null) { $0.union($1.frame) }
      let zoom = min((surface.bounds.width - 100) / scene.width, (surface.bounds.height - 100) / scene.height)
      let current = try #require(surface.cameraPresentation?())
      surface.magnify?(zoom / current.zoom, CGPoint(x: surface.bounds.midX, y: surface.bounds.midY))
      surface.settleCamera?()
      try await settle(window, 900)
    }
    try await frameAll()
    try capture(window, "01-多轮sync扩列后零重叠总览", environment: "ATLAS_V21_SHOTS")
    let group = try #require(groups.first)
    func grip(_ view: NSView) -> RegionHitSurface? {
      if let hit = view as? RegionHitSurface, hit.chrome?.region.id == group.id { return hit }
      return view.subviews.lazy.compactMap(grip).first
    }
    let hit = try #require(window.contentView.flatMap(grip))
    let start = hit.convert(CGPoint(x: 46, y: 12), to: nil)
    let end = CGPoint(x: start.x - 34, y: start.y)
    for (kind, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
      let event = try #require(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1))
      switch kind {
      case .leftMouseDown: hit.mouseDown(with: event)
      case .leftMouseDragged: hit.mouseDragged(with: event)
      default: hit.mouseUp(with: event)
      }
      try await settle(window, 80)
    }
    let moved = try #require(try f.store.boardSummaries().first?.regions.first)
    #expect(moved.pinned && moved.bounds.x < group.bounds.x)
    let second = try sync(updated.replacingOccurrences(of: "确认雾中路标的辨识距离", with: "复测雾中路标与灯塔的辨识距离"))
    let after = try #require(try second.fields?["regions"]?.decoded([BoardGroupGeometry].self))
    #expect(after.first == moved && after.filter(\.pinned).count == 1)
    #expect(after.map(\.title) == spatialTitles && second.fields?["layout_warnings"] == .list([]))
    try assertClear(f.store)
    try await settle(window, 460)
    try await frameAll()
    try capture(window, "02-pinned模块避让与自动重排", environment: "ATLAS_V21_SHOTS")
  }

  @Test func spatialWarningsMoveKeepOrderAndRollback() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let markdown = "# 北港 <!-- atlas:north -->\n- 航标\n# 南港 <!-- atlas:south -->\n- 归航"
    let create = try f.call(["board","create","--title","航线","--apply","--markdown","-"], input: markdown)
    let id = try #require(create.fields?["board_id"]?.text)
    func groups() throws -> [BoardGroupGeometry] {
      let response = try f.call(["board","list","--id",id])
      return try #require(response.fields?["boards"]?.decoded([BoardSummary].self).first).regions
    }
    func rollback(_ result: AgentValue) throws {
      _ = try f.call(["batch","rollback","--id",try #require(result.fields?["batch_id"]?.text)])
    }
    func move(_ key: String, _ x: Double, _ y: Double) throws -> AgentValue {
      try f.call(["board","move","--board",id,"--key",key,"--x",String(x),"--y",String(y)])
    }
    let original = try groups(), a = original[0], b = original[1]
    let cards = try f.store.atlasMap().entries
    let moved = try move(b.key, a.bounds.x + 0.5, a.bounds.y)
    let pairs = try #require(try moved.fields?["layout_warnings"]?.fields?["overlaps"]?.decoded([AgentValue].self))
    #expect(pairs.count == 1 && pairs[0].fields?["a"] == .string(a.key) && pairs[0].fields?["b"] == .string(b.key))
    #expect(try pairs[0].fields?["overlap_area"]?.decoded(Double.self) == min(a.bounds.height, b.bounds.height) * min(a.bounds.width - 0.5, b.bounds.width))
    let fixed = try groups()[1]
    #expect(fixed.pinned && fixed.bounds.x == a.bounds.x + 0.5)
    let kept = try f.call(["board","sync","--board",id,"--relayout","keep","--markdown","-","--apply"], input: markdown)
    #expect(kept.fields?["layout_warnings"]?.fields?["overlaps"] == .list([]))
    #expect(try groups()[1] == fixed)
    try rollback(kept)
    let repaired = try f.call(["board","layout","--board",id,"--mode","auto"])
    #expect(try groups()[1] == fixed)
    #expect(repaired.fields?["layout_warnings"]?.fields?["overlaps"] == .list([]))
    try rollback(repaired)
    try rollback(moved)
    #expect(try groups() == original && f.store.atlasMap().entries == cards)
    let close = try move(b.id, a.bounds.rect.maxX + 63, a.bounds.y)
    let spacing = try #require(try close.fields?["layout_warnings"]?.fields?["overlaps"]?.decoded([AgentValue].self))
    #expect(spacing.first?.fields?["overlap_area"] == .number(0))
    try rollback(close)
    let far = try move(b.id, -3000, -2000)
    let warnings = try #require(far.fields?["layout_warnings"]?.fields)
    #expect(try warnings["large_gaps"]?.decoded([AgentValue].self).count == 2)
    #expect(try warnings["order_mismatches"]?.decoded([AgentValue].self).count == 1)
    let all = try f.call(["board","layout","--board",id,"--mode","all"])
    #expect(all.fields?["layout_warnings"] == .list([]))
    #expect(try groups() == original)
    try rollback(all)
    #expect(try groups()[1].pinned)
    try rollback(far)
    try f.store.resizeMapRegion(a.id, frame: a.bounds.rect.insetBy(dx: -5, dy: -5))
    #expect(try groups()[0].pinned)
    let reordered = "# 南港 <!-- atlas:south -->\n- 归航\n# 北港 <!-- atlas:north -->\n- 航标"
    let reversed = try f.call(["board","sync","--board",id,"--relayout","all","--apply","--markdown","-"], input: reordered)
    #expect(reversed.fields?["layout_warnings"] == .list([]))
    #expect(try groups().map(\.key) == [b.key, a.key])
    #expect(try !groups().contains(where: \.pinned))
    try rollback(reversed)
    #expect(try groups().map(\.key) == [a.key, b.key] && groups()[0].pinned)
    #expect(try f.store.tidyCanvasLayout())
    #expect(try !groups().contains(where: \.pinned))
    #expect(try f.store.replayMapEdit(redo: false))
    #expect(try groups()[0].pinned)
  }

  @Test func moveWarnsAboutAnotherBoardOnTheSameCanvas() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    func create(_ title: String) throws -> (String, BoardGroupGeometry) {
      let reply = try f.call(["board","create","--title",title,"--into-current","--apply","--markdown","-"], input: "# " + title)
      let groups = try #require(try reply.fields?["regions"]?.decoded([BoardGroupGeometry].self))
      return (try #require(reply.fields?["board_id"]?.text), try #require(groups.first))
    }
    let (_, outside) = try create("近岸")
    let (board, inside) = try create("远洋")
    let moved = try f.call(["board","move","--board",board,"--key",inside.id,"--x",String(outside.bounds.x),"--y",String(outside.bounds.y)])
    let overlaps = try #require(try moved.fields?["layout_warnings"]?.fields?["overlaps"]?.decoded([AgentValue].self))
    #expect(overlaps.count == 1 && overlaps[0].fields?["b"] == .string(outside.id))
    let listed = try f.call(["board","list","--id",board])
    #expect(try listed.fields?["boards"]?.decoded([BoardSummary].self).first?.layout_warnings == moved.fields?["layout_warnings"])
    let repaired = try f.call(["board","layout","--board",board,"--mode","all"])
    #expect(repaired.fields?["layout_warnings"] == .list([]))
  }

  @Test func pinnedGroupCanGrowAndConflictingPinsRollbackAtomically() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let create = try f.call(["board","create","--title","潮汐海岸","--apply","--markdown","-"], input: spatialPlan(expanded: false))
    let id = try #require(create.fields?["board_id"]?.text)
    let before = try #require(try create.fields?["regions"]?.decoded([BoardGroupGeometry].self))
    let production = try #require(before.last)
    let x = production.bounds.x, y = production.bounds.y
    _ = try f.call(["board","move","--board",id,"--key",production.id,"--x",String(x),"--y",String(y)])
    let sync = ["board","sync","--apply","--board",id,"--markdown","-"]
    let expanded = try f.call(sync, input: spatialPlan(expanded: true))
    let after = try #require(try expanded.fields?["regions"]?.decoded([BoardGroupGeometry].self))
    let pinned = try #require(after.last)
    #expect(pinned.pinned && pinned.bounds.x == x && pinned.bounds.y == y && pinned.bounds.width > production.bounds.width)
    if let alerts = expanded.fields?["layout_warnings"]?.fields { #expect(alerts["overlaps"] == .list([])) }
    try assertClear(f.store)
    _ = try f.call(["board","move","--board",id,"--key",after[0].id,"--x",String(x),"--y",String(y)])
    let cards = try f.store.atlasMap().entries, groups = try f.store.boardSummaries()
    _ = try f.call(sync, input: spatialPlan(expanded: false), error: "PIN_CONFLICT")
    #expect(try f.store.atlasMap().entries == cards && f.store.boardSummaries() == groups)
    let reset = try f.call(sync + ["--relayout","all"], input: spatialPlan(expanded: false))
    #expect(reset.fields?["layout_warnings"] == .list([]))
    try assertSQLite(f.store)
  }

  @Test func strayChildCardIsReportedAndSnappedBackByLayoutAndSync() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let plan = spatialPlan(expanded: true) + "\n- [待定] 能力获取演出与深层叙事：待补全镜头节奏。 <!-- atlas:todo-story -->\n"
    let create = try f.call(["board","create","--title","鲸鱼体内探索","--apply","--markdown","-"], input: plan)
    let id = try #require(create.fields?["board_id"]?.text)
    let card = try f.card("todo-story")
    let originalRegion = try #require(card.regionID)

    // Case 1: Stray coordinates + drifted parent_region_id -> board list must report out_of_bounds_cards.
    try f.store.canvasDatabase.write { db in
      try db.execute(sql: "UPDATE placement SET x = -1800, y = -2200, parent_region_id = NULL WHERE id = ?", arguments: [card.id])
    }
    let listed = try f.call(["board","list","--id",id])
    guard case .list(let boards) = listed.fields?["boards"],
      let board0 = boards.first?.fields,
      case .list(let oob1) = board0["layout_warnings"]?.fields?["out_of_bounds_cards"]
    else { Issue.record("Expected out_of_bounds_cards warning"); return }
    #expect(oob1.count == 1)
    #expect(oob1[0].fields?["card_id"] == .string(card.id))
    #expect(oob1[0].fields?["expected_region_key"] == .string("id/production"))

    // Repair via `board layout --mode auto`: stray card snaps back, region_id repaired, warnings cleared, rollback restores.
    let fixed = try f.call(["board","layout","--board",id,"--mode","auto"])
    #expect(fixed.fields?["status"] == .string("applied"))
    #expect(fixed.fields?["layout_warnings"] == .list([]))
    let batchID = try #require(fixed.fields?["batch_id"]?.text)
    let snapped = try f.card("todo-story")
    #expect(snapped.regionID == originalRegion)
    let prodGroup = try #require(try fixed.fields?["regions"]?.decoded([BoardGroupGeometry].self).first { $0.key == "id/production" })
    #expect(prodGroup.bounds.rect.insetBy(dx: -4, dy: -4).contains(CanvasFootprint.reserved(snapped)))

    // Rollback brings back the stray state cleanly.
    _ = try f.call(["batch","rollback","--id",batchID])
    let rolledBack = try f.card("todo-story")
    #expect(rolledBack.x == -1800 && rolledBack.y == -2200 && rolledBack.regionID == nil)

    // Case 2: Repair via `board sync --relayout all` even when Markdown content has 0 text updates (updated == 0).
    let synced = try f.call(["board","sync","--board",id,"--relayout","all","--apply","--markdown","-"], input: plan)
    #expect(synced.fields?["updated"]?.integer == 0)
    #expect(synced.fields?["layout_warnings"] == .list([]))
    let syncedCard = try f.card("todo-story")
    #expect(syncedCard.regionID == originalRegion)
    let prodAfterSync = try #require(try synced.fields?["regions"]?.decoded([BoardGroupGeometry].self).first { $0.key == "id/production" })
    #expect(prodAfterSync.bounds.rect.insetBy(dx: -4, dy: -4).contains(CanvasFootprint.reserved(syncedCard)))

    if let shots = ProcessInfo.processInfo.environment["ATLAS_V221_SHOTS"] {
      let dir = URL(fileURLWithPath: shots)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let (png, _, _, _) = try await BoardSnapshotRenderer.render(f.store, width: 3200)
      try png.write(to: dir.appendingPathComponent("02-飞卡吸回前后对比_修复后快照.png"), options: .atomic)
    }
    try assertSQLite(f.store)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V21_SHOTS"] != nil))
  func signedAppRendersBoardSnapshotOverSocket() async throws {
    let shots = try #require(ProcessInfo.processInfo.environment["ATLAS_V21_SHOTS"])
    let root = URL(fileURLWithPath: "/private/tmp/la21-" + UUID().uuidString.prefix(10))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let project = root.appendingPathComponent("潮汐海岸"), home = root.appendingPathComponent("home")
    let defaults = try TrialPreferences.open(at: home, inheritModelFrom: nil)
    let suite = try String(contentsOf: home.appendingPathComponent("preferences-id"), encoding: .utf8)
    defer { defaults.removePersistentDomain(forName: "local.livingatlas.trial." + suite) }
    let workspaceID = try AtlasStore(directory: project).workspaceID
    defer { try? AtlasSearchIndex.removeCache(for: project, workspaceID: workspaceID) }
    defaults.set(project.path, forKey: "recentAtlas")
    defaults.synchronize()
    let paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
    let app = spatialProject.appendingPathComponent("dist/Living Atlas.app/Contents")
    let process = Process()
    process.executableURL = app.appendingPathComponent("MacOS/LivingAtlas")
    process.environment = ProcessInfo.processInfo.environment.merging(["LIVING_ATLAS_IPC_DIR": paths.directory.path, "LIVING_ATLAS_TRIAL_HOME": home.path]) { _, value in value }
    try process.run()
    defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
    for _ in 0..<100 {
      if (try? paths.readCredential()) != nil { break }
      try await Task.sleep(for: .milliseconds(120))
    }
    let cli = app.appendingPathComponent("Helpers/atlas")
    let create = try Self.runCLI(cli, paths: paths, ["board","create","--title","潮汐海岸","--apply","--focus","--markdown","-"], input: spatialPlan(expanded: false))
    let id = try #require(create.fields?["board_id"]?.text)
    let sync = try Self.runCLI(cli, paths: paths, ["board","sync","--board",id,"--apply","--markdown","-"], input: spatialPlan(expanded: true))
    #expect(sync.fields?["layout_warnings"] == .list([]))
    let directory = URL(fileURLWithPath: shots)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent("03-CLI离屏snapshot自检图.png")
    let shot = try Self.runCLI(cli, paths: paths, ["canvas","snapshot","--output",file.path,"--width","3840"])
    let report = JSONEncoder()
    report.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    print("Snapshot", String(decoding: try report.encode(shot), as: UTF8.self))
    let geometry = try #require(try sync.fields?["regions"]?.decoded([BoardGroupGeometry].self))
    print("Production", String(decoding: try report.encode(geometry.last), as: UTF8.self))
    let data = try Data(contentsOf: file)
    let image = try #require(NSBitmapImageRep(data: data))
    #expect(data.count > 100_000 && image.pixelsWide == 3840)
    #expect(shot.fields?["height"]?.integer == image.pixelsHigh && shot.fields?["canvas_id"] == sync.fields?["canvas_id"])
    #expect(shot.fields?["region_count"]?.integer == 6 && shot.fields?["card_count"] == sync.fields?["node_count"])
    process.terminate()
    process.waitUntilExit()
    try assertSQLite(AtlasStore(directory: project))
  }
}
