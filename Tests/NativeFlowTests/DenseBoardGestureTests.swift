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
}
