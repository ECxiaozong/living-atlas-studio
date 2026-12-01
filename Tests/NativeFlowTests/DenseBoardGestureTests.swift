import AppKit
@testable import AtlasCore
import QuartzCore
import SwiftUI
import Testing

@testable import LivingAtlas

extension BoardOfficeTests {
  private struct DensePose: Codable {
    let x, y, zoom: Double
    var overview = false
  }

  // Build through the board command so the replay includes normal layout, branches,
  // source anchors, tags, contour art and the production card renderers.
  @Test func denseBoardCameraReplay() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let groups = ["潮汐观测", "航向选择", "船员协作", "靠港补给", "风暴预报", "珊瑚测绘", "灯塔接力", "归航记录"]
    let markdown = groups.map { group in
      (["# " + group] + (1...3).flatMap { lane in
        ["## \(group) · 方案\(lane)"] + (1...4).map { item in
          "- [联动][待定] \(group)记录\(lane)-\(item)：对照前一轮的观测值，共同确认下一步行动。"
        }
      }).joined(separator: "\n")
    }.joined(separator: "\n\n")
    _ = try f.call(["board", "create", "--title", "远航推演", "--markdown", "-", "--apply"], input: markdown)
    let entries = try f.store.atlasMap().entries, regions = try f.store.canvasRegions()
    try #require(entries.count >= 120 && regions.count == 8)
    try #require(entries.filter { $0.board?.parent != nil }.count >= 100)
    let first = try #require(regions.first)
    let zoom = 0.68
    try f.store.saveViewState(DensePose(x: 32 - first.frame.minX * zoom, y: 45 - first.frame.minY * zoom, zoom: zoom), key: "map.camera")
    f.session.area = .overview
    let window = nativeWindow(Workspace().environmentObject(f.session).defaultAppStorage(f.defaults)
      .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top), size: CGSize(width: 1440, height: 900))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await settle(window, 900)
    let host = try #require(window.contentView), surface = try #require(native(MapSurface.self, in: host))
    let start = try #require(surface.cameraPresentation?())
    #if DEBUG
    var scenes = 0, hovers = 0
    surface.sceneEvaluated = { scenes += 1 }
    surface.hoverChanged = { hovers += 1 }
    #endif
    var ms = [Double]()
    for tick in 0..<96 {
      let before = CACurrentMediaTime()
      surface.pan?(tick % 32 < 16 ? -5 : 5, 0.7)
      surface.magnify?(tick < 48 ? 1.001 : 1/1.001, CGPoint(x: 410, y: 260))
      #if DEBUG
      // Reproduce enter events as successive papers cross a stationary pointer.
      surface.replayHover?(entries[tick % entries.count].id, true)
      #endif
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      CATransaction.flush()
      ms.append((CACurrentMediaTime() - before) * 1000)
      try await Task.sleep(for: .milliseconds(tick % 16 == 15 ? 145 : 8))
    }
    let end = try #require(surface.cameraPresentation?())
    #expect(abs(end.zoom - start.zoom) < 0.001 && abs(end.y - start.y) > 30)
    if let output = ProcessInfo.processInfo.environment["ATLAS_V19_TICKS"] {
      try JSONEncoder().encode(ms).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
    let sorted = ms.sorted()
    print("V19 dense \(entries.count) cards, \(regions.count) groups; main tick ms p50=\(sorted[47]) p95=\(sorted[91]) max=\(sorted[95])")
    #if DEBUG
    #expect(hovers == 0 && scenes <= 3)
    print("V19 scene evaluations=\(scenes) hover updates=\(hovers)")
    #endif
    try await settle(window, 500)
    let saved = try #require(try f.store.readViewState(DensePose.self, key: "map.camera"))
    #expect(abs(saved.x - end.x) < 0.001 && abs(saved.y - end.y) < 0.001)
    #if DEBUG
    surface.replayHover?(entries[0].id, true)
    #expect(hovers > 0)
    surface.replayHover?(entries[0].id, false)
    #endif
    try capture(window, "03-v19缩放与高密度画板性能视图", environment: "ATLAS_V19_SHOTS")
  }
}

extension BoardOfficeTests {
  @Test func mixedBoardRetinaReview() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    try f.authorize()
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let art = f.root.appendingPathComponent("潮汐观测台.png")
    try FileManager.default.copyItem(at: project.appendingPathComponent("Sources/LivingAtlas/Art/motif-observatory.png"), to: art)
    let story = """
      退潮时，海面下的旧城会露出一条石阶。阿澜第一次走下去，在门槛上摸到一道比她更小的手印。祖母说，城里的人迁走时，把回家的路画在了灯塔的玻璃上。

      她带着河豚钻过礁洞，让手枪虾敲响锈蚀的闸门。第三盏灯亮起，石阶已经没入水中。远处的渔船却一艘接一艘转了向。那张图记下的，是每一次有人为别人点灯的位置。
      """
    let markdown = """
      # 三项能力与去重
      ## 河豚 · 浮力
      - [核心][已确认] 上浮：穿过竖井的潮流。
      - [知识锁] 深潜：在水下寻找换气点。
      - [砍项] 横冲：移动职责与虾拳重复。
      ## 手枪虾 · 冲击
      - [核心][联动] 破障：打开钙化的闸门。
      - [风险] 后拳：避开落点附近的刺池。
      - [待定] 连击：保留一次空中修正。
      ## 灯鱼 · 导航
      - [核心] 照明：找到水下的石阶。
      - [联动] 引航：标记队友的换气点。
      - [已确认] 定位：返回最近的灯塔。

      # 潮下旧城
      ## 最后一盏灯
      \(story)
      - [已确认][联动] 三盏灯都亮起时，远处的船改变航向。
      - [知识锁] 让灯塔上的玻璃保存航线。
      ## 接力顺序
      - [核心] 三种能力在同一次退潮中接力。
      - [风险] 闸门升起时，退潮窗口只剩半刻。
      ```mermaid
      %% title: 潮门接力
      flowchart LR
        A[河豚上浮] --> B[虾拳破障]
        B --> C[灯鱼引航]
      ```
      ## 潮汐观测台
      - [已确认] 观测员在圆顶下记录每次潮汐。
      - [待定] 天光消失后点亮港口信标。
      ![潮汐观测台](潮汐观测台.png)
      | 能力 | 作用 | 触发条件 |
      | --- | --- | --- |
      | 上浮 | 垂直移动 | 潮流竖井 |
      | 破障 | 打开闸门 | 钙化外壳 |
      | 引航 | 揭示路线 | 灯塔点亮 |

      # 海岸踏查
      ## 退潮观察
      - 清晨记录水线的位置。
      - [联动] 潮池露出时放下标尺。
      - 对照昨日的水位刻痕。
      ## 入城路线
      - 标出通往东门的石阶。
      - [风险] 检查退路上的急流。
      - 在珊瑚丛外系好缆绳。
      ## 夜航补给
      - 准备三小时的灯油。
      - 为下一班观测员留信。
      - [待定] 在礁盘上设置信号点。

      # 首航验证
      ## 能力接力
      - 第一次上浮能否看见闸门？
      - 虾拳击中后，灯鱼是否及时响应？
      - [待定] 确认换气点的最远距离。
      ## 港口信号
      - [核心] 远处也能看清灯色变化。
      - 听见汽笛后记录船的位置。
      - [已确认] 回程保留航线标记。
      """
    let file = f.root.appendingPathComponent("潮下旧城.md")
    try markdown.write(to: file, atomically: true, encoding: .utf8)
    _ = try f.call(["board", "create", "--title", "潮下旧城", "--markdown", file.path, "--apply"])
    let map = try f.store.atlasMap(), cards = try f.store.boardCards()
    try #require(cards.values.contains { $0.body.contains("祖母说") && $0.body.contains("点灯的位置。") })
    for role in [BoardNode.Role.diagram, .table, .image] {
      try #require(map.entries.contains { $0.board?.role == role })
    }
    try assertClear(f.store)
    let diagram = try #require(map.entries.first { $0.board?.role == .diagram }.flatMap { cards[$0.target] })
    try #require(await BoardDiagramRenderer.shared.image(for: diagram.body) != nil)
    f.session.area = .overview
    let window = nativeWindow(Workspace().environmentObject(f.session).defaultAppStorage(f.defaults)
      .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top), size: CGSize(width: 1720, height: 1040))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await settle(window, 700)
    let host = try #require(window.contentView), surface = try #require(native(MapSurface.self, in: host))
    let regions = try f.store.canvasRegions()
    let all = regions.reduce(CGRect.null) { $0.union($1.frame) }
    let storyGroup = try #require(regions.first { $0.title == "潮下旧城" })
    let detail = map.entries.filter { entry in
      entry.regionID == storyGroup.id && (entry.board?.role?.isFigure == true || cards[entry.target]?.title == "最后一盏灯")
    }.reduce(CGRect.null) { $0.union(CanvasFootprint.reserved($1)) }
    for (rect, filename) in [(all, "01-v18高密度多列画板总览"), (detail, "02-v18叙事长文与图表卡片近景")] {
      let pane = surface.bounds.insetBy(dx: 34, dy: 36)
      let zoom = min(pane.width / rect.width, pane.height / rect.height, 1.25)
      let before = try #require(surface.cameraPresentation?())
      surface.magnify?(zoom / before.zoom, .zero)
      let scaled = try #require(surface.cameraPresentation?())
      surface.pan?(pane.midX - rect.midX * zoom - scaled.x, pane.midY - rect.midY * zoom - scaled.y)
      try await settle(window, 750)
      let actual = try #require(surface.cameraPresentation?())
      #expect(abs(actual.zoom - zoom) < 0.0001)
      try capture(window, filename, environment: "ATLAS_V19_SHOTS")
    }
  }

  /// Phase-1 reproducer: real continuous pan across a wide board + real pinch-zoom
  /// sweeping across detail/overview/rebase thresholds on a rich board (images + tables + inline Markdown).
  @Test func richBoardPanAndZoomReplay() async throws {
    let customPath = ProcessInfo.processInfo.environment["ATLAS_BENCH_WORKSPACE"]
    let f = try Fixture()
    defer { f.cleanUp() }
    if let customPath {
      let copy = f.root.appendingPathComponent("bench-copy")
      try FileManager.default.copyItem(at: URL(fileURLWithPath: customPath), to: copy)
      try f.session.open(copy)
      let views = f.session.canvasViews.filter { $0.id != "atlas" }
      let id = ProcessInfo.processInfo.environment["ATLAS_BENCH_CANVAS_ID"]
      let view = try #require(id.flatMap { id in views.first { $0.id == id } } ?? (views.count == 1 ? views.first : nil))
      try f.session.switchCanvas(view.id)
    } else {
      try f.authorize()
      // Use the production PNG fixtures so the replay exercises real image decoding.
      let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
      let art = project.appendingPathComponent("Sources/LivingAtlas/Art")
      let imageNames = ["motif-observatory", "motif-armillary", "motif-peaks", "motif-pines", "coast-left", "world-cape"]
      for name in imageNames {
        let file = name + ".png"
        try FileManager.default.copyItem(at: art.appendingPathComponent(file), to: f.root.appendingPathComponent(file))
      }
      let groups = ["核心定位", "三项能力", "世界结构", "生态机关", "叙事演出", "推进追踪"]
      let markdown = groups.enumerated().map { gi, group in
        var lines = ["# \(group)"]
        for lane in 1...3 {
          lines.append("## \(group) · 泳道\(lane)")
          for item in 1...5 {
            lines.append("- [核心][已定稿] **\(group)要点\(lane)-\(item)**：支持 `行内代码` 与**中文标点粗体**「测试长文案换行排版表现」，用于验证真实策划画板高密度缩放与平移帧率。")
          }
          if lane == 1 {
            lines.append("| 指标 | 数值 | 说明 |")
            lines.append("| --- | --- | --- |")
            lines.append("| 高度标尺 | `3格 / 6格` | **核心跳跃**与反冲阶梯 |")
            lines.append("| 触发条件 | 观测解锁 | 非手速考验，支持快速重试 |")
            lines.append("| 风险项 | 待实测 | 需结合关卡白盒微调 |")
          }
          if lane == 2 {
            lines.append("![概念图\(gi)](\(imageNames[gi]).png)")
          }
        }
        return lines.joined(separator: "\n")
      }.joined(separator: "\n\n")
      let mdURL = f.root.appendingPathComponent("rich-board.md")
      try markdown.write(to: mdURL, atomically: true, encoding: .utf8)
      _ = try f.call(["board", "create", "--title", "策划总板", "--markdown", mdURL.path, "--apply"])
    }

    let activeStore = try #require(f.session.store)
    let entries = try activeStore.atlasMap().entries
    let regions = try activeStore.canvasRegions()
    let imagesCount = entries.filter { $0.board?.imageAsset != nil }.count
    let tablesCount = entries.filter { $0.board?.role == .table }.count
    try #require(imagesCount > 0 && tablesCount > 0 && entries.count >= 100)
    print("BENCH board: entries=\(entries.count) regions=\(regions.count) images=\(imagesCount) tables=\(tablesCount)")

    f.session.area = .overview
    let window = nativeWindow(Workspace().environmentObject(f.session).defaultAppStorage(f.defaults)
      .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top), size: CGSize(width: 1440, height: 900))
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await settle(window, 1200)

    let host = try #require(window.contentView), surface = try #require(native(MapSurface.self, in: host))

    // Position camera near first region at readable zoom ~0.78
    if let first = regions.first {
      let z = 0.78
      let cur = try #require(surface.cameraPresentation?())
      surface.magnify?(z / cur.zoom, .zero)
      let afterZ = try #require(surface.cameraPresentation?())
      surface.pan?(60 - first.frame.minX * z - afterZ.x, 60 - first.frame.minY * z - afterZ.y)
      try await settle(window, 600)
    }

    func measure(_ label: String, ticks: Int, step: (Int) -> Void) async throws -> (p50: Double, p95: Double, max: Double, spikes: Int, scenes: Int) {
      #if DEBUG
      var scenes = 0
      surface.sceneEvaluated = { scenes += 1 }
      #else
      let scenes = 0
      #endif
      var ms = [Double]()
      var spikeDetails = [String]()
      for i in 0..<ticks {
        let t0 = CACurrentMediaTime()
        step(i)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let dt = (CACurrentMediaTime() - t0) * 1000
        ms.append(dt)
        if dt > 16.6 { spikeDetails.append("#\(i):\(String(format: "%.1f", dt))ms") }
        try await Task.sleep(for: .milliseconds(8))
      }
      let s = ms.sorted()
      let p50 = s[s.count / 2]
      let p95 = s[min(s.count - 1, Int(Double(s.count) * 0.95))]
      let mx = s.last ?? 0
      let spikes = ms.filter { $0 > 16.6 }.count
      print("BENCH [\(label)] p50=\(String(format: "%.2f", p50))ms p95=\(String(format: "%.2f", p95))ms max=\(String(format: "%.2f", mx))ms >16.6ms=\(spikes)/\(ticks) scenes=\(scenes) spikes=[\(spikeDetails.prefix(12).joined(separator: ", "))]")
      return (p50, p95, mx, spikes, scenes)
    }

    // Report initial interaction separately from repeat browsing. Include all cold
    // ticks, even when artwork is still decoding or native layout has to rebase.
    let cold = try await measure("first-pan-after-open", ticks: 32) { i in
      surface.pan?(i < 16 ? -24 : 24, 0)
    }
    #expect(cold.p50 < 33)
    try await settle(window, 500)
    #if DEBUG
    let deadline = ContinuousClock.now + .seconds(12)
    while surface.navigationTilesReady?() != true && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(surface.navigationTilesReady?() == true)
    #endif

    // Pan 1,440 points away and back, beyond the normal overscan.
    let panResult = try await measure("long-pan", ticks: 120) { i in
      surface.pan?(i < 60 ? -24 : 24, i < 60 ? -12 : 12)
    }
    try await settle(window, 500)

    // Pinch across both detail thresholds, then return to reading scale.
    let zoomResult = try await measure("pinch-zoom-sweep", ticks: 120) { i in
      let factor: CGFloat = i < 40 ? 0.972 : (i < 95 ? 1.030 : 0.981)
      surface.magnify?(factor, CGPoint(x: 720, y: 450))
    }
    try await settle(window, 500)

    // 3. Diagonal pan + gentle zoom combined (realistic trackpad browse)
    let mixedResult = try await measure("browse-pan-and-zoom", ticks: 90) { i in
      surface.pan?(i % 30 < 15 ? -18 : 16, i % 40 < 20 ? -10 : 10)
      if i % 3 == 0 {
        surface.magnify?(i < 45 ? 0.985 : 1.016, CGPoint(x: 680, y: 420))
      }
    }

    let last = try #require(surface.cameraPresentation?())
    try capture(window, "moving", environment: "ATLAS_BENCH_SHOTS")
    try await settle(window, 550)
    try capture(window, "settled", environment: "ATLAS_BENCH_SHOTS")
    let saved = try #require(try activeStore.readViewState(DensePose.self, key: "map.camera"))
    #expect(abs(last.x - saved.x) < 0.01 && abs(last.y - saved.y) < 0.01 && abs(last.zoom - saved.zoom) < 0.001)

    // Main-thread work per input tick, including layout, display and CA flush.
    #expect(panResult.max < 35.0, "Long pan max frame spike too high: \(panResult.max) ms")
    #expect(zoomResult.max < 35.0, "Pinch zoom max frame spike too high: \(zoomResult.max) ms")
    #expect(mixedResult.p95 < 16.6, "Mixed browse P95 exceeded 16.6ms: \(mixedResult.p95) ms")
  }
}
