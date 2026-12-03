import Foundation
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardSpotlightPaletteTests {
  private func card(_ id: String, y: Double, tags: String...) -> MapEntry {
    var board = BoardPlacement(presentation: .standard)
    board.tags = tags.map { BoardTag($0, .ochre) }
    return MapEntry(id: id, kind: "content", target: "content." + id, x: 20, y: y, expanded: false, board: board)
  }

  private func mark(_ id: String, target: String, note: String = "核对回合数", resolved: Bool = false,
                    anchor: [String: String]? = nil) -> BoardReviewMark {
    .init(id: id, targetID: target, targetTitle: "旧卡片标题", regionTitle: nil, kind: .question,
      note: note, resolution: nil, resolved: resolved, createdAt: "2026-01-01", resolvedAt: nil, anchor: anchor)
  }

  @Test func findsShortcutsSheetInBothLanguages() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let items = MapOverview(s: f.session, store: f.store).commandPaletteItems()
    for query in ["快捷键与手势", "shortcuts & gestures"] {
      let item = try #require(CanvasCommandPalette.matchingItems(items, query: query)
        .first { $0.id == "cmd.board-shortcuts" })
      #expect(item.title == AtlasL10n.Shortcuts.title && item.shortcut == "⌘/")
      f.session.openCanvasPalette()
      item.run()
      #expect(f.session.boardShortcutsOpen && !f.session.commandPalette)
      f.session.boardShortcutsOpen = false
    }
  }

  @Test func findsAndRunsQuickCopyCommandsInBothLanguages() throws {
    let fixture = try BoardOfficeTests.Fixture()
    defer { fixture.cleanUp() }
    let registered = MapOverview(s: fixture.session, store: fixture.store).commandPaletteItems()
    #expect(!registered.contains { $0.id == "cmd.copy-board-tags" })
    let commands = [
      ("cmd.copy-board-outline", "Copy Board Outline (Markdown)", "复制画板大纲（Markdown）"),
      ("cmd.copy-review-summary", "Copy Review Summary (Markdown)", "复制评审摘要（Markdown）"),
      ("cmd.copy-meeting-brief", "Copy Meeting Action Brief", "复制会议行动纪要"),
    ]
    for (id, english, chinese) in commands {
      for query in [english, chinese] {
        #expect(CanvasCommandPalette.matchingItems(registered, query: query).contains { $0.id == id })
      }
    }
    for language in ["en", "zh-Hans"] {
      var invoked: [String] = []
      let items = CanvasCommandPalette.quickCopyItems(language: language,
        outline: { invoked.append("outline") }, review: { invoked.append("review") }, brief: { invoked.append("brief") },
        tags: { invoked.append("tags") })
      for (id, english, chinese) in commands + [("cmd.copy-board-tags", "Copy Board Tags", "复制画板标签清单")] {
        for query in [english, chinese] {
          let matches = CanvasCommandPalette.matchingItems(items, query: query)
          #expect(matches.map(\.id) == [id])
          let item = try #require(matches.first)
          #expect(item.title == (language == "en" ? english : chinese))
          item.run()
        }
      }
      #expect(invoked == ["outline", "outline", "review", "review", "brief", "brief", "tags", "tags"])
    }
  }

  @Test func presetsAndKeywordsMatchCurrentCardMetadata() {
    let entries = [
      card("cut", y: 360, tags: "砍项"),
      card("legacy", y: 120, tags: "未定稿"),
      card("finalized", y: 260, tags: "已定稿"),
      card("pending", y: 20, tags: "待定", "核心"),
      card("risk", y: 310, tags: "风险"),
      card("confirmed", y: 275, tags: "已确认"),
      card("review", y: 420),
      card("confirmation", y: 160, tags: "待确认", "风险"),
      card("lookalike", y: 465, tags: "风险提示", "核心机制"),
    ]
    let titles = ["pending": "潮汐回合", "legacy": "潮汐预报", "risk": "浪涌", "review": "风暴"]
    let bodies = ["pending": "耗费一枚令牌", "risk": "等待两轮", "review": "等待一轮"]
    let marks = [
      mark("open-1", target: "pending"), mark("open-2", target: "pending"),
      mark("open-3", target: "review"), mark("closed", target: "risk", resolved: true),
      mark("group", target: "unrelated-region"),
    ]
    func hits(_ preset: BoardSpotlightFilter.Preset, _ query: String = "") -> [String] {
      BoardSpotlightFilter(preset: preset, query: query).matchingIDs(in: entries, marks: marks,
        title: { titles[$0.id] ?? "" }, body: { bodies[$0.id] ?? "" })
    }
    #expect(hits(.all) == ["pending", "legacy", "confirmation", "finalized", "confirmed", "risk", "cut", "review", "lookalike"])
    #expect(hits(.pending) == ["pending", "legacy", "confirmation"])
    #expect(hits(.risk) == ["confirmation", "risk"])
    #expect(hits(.finalized) == ["finalized", "confirmed"])
    #expect(hits(.core) == ["pending"])
    #expect(hits(.cut) == ["cut"])
    #expect(hits(.unresolved) == ["pending", "review"])
    #expect(hits(.pending, "  潮汐  ") == ["pending", "legacy"])
    #expect(hits(.pending, "潮汐 令牌") == ["pending"])
    #expect(hits(.unresolved, "等待") == ["review"])
    #expect(hits(.risk, "令牌").isEmpty)
    #expect(!BoardSpotlightFilter(preset: .all, query: " \t").isActive)
    #expect(BoardSpotlightFilter(preset: .all, query: "等待").isActive)
  }

  @Test func inspectionWrapsInBothDirectionsAndHandlesEmptyResults() {
    typealias Filter = BoardSpotlightFilter
    #expect(Filter.nextIndex(count: 0, current: nil, step: .next) == nil)
    #expect(Filter.nextIndex(count: 0, current: 0, step: .previous) == nil)
    #expect(Filter.nextIndex(count: 3, current: nil, step: .next) == 0)
    #expect(Filter.nextIndex(count: 3, current: nil, step: .previous) == 2)
    #expect(Filter.nextIndex(count: 3, current: 1, step: .next) == 2)
    #expect(Filter.nextIndex(count: 3, current: 1, step: .previous) == 0)
    #expect(Filter.nextIndex(count: 3, current: 2, step: .next) == 0)
    #expect(Filter.nextIndex(count: 3, current: 0, step: .previous) == 2)
    #expect(Filter.nextIndex(count: 1, current: 0, step: .next) == 0)
    #expect(Filter.nextIndex(count: 2, current: 4, step: .previous) == 1)
  }

  @Test func searchesForOtherCanvasesMarksAndSketchesAndRunsDestinations() throws {
    let active = AtlasCanvasView(id: "atlas", title: "当前画板", cardCount: 1, regionCount: 0, order: 0)
    let other = AtlasCanvasView(id: "notes", title: "探索地图", cardCount: 0, regionCount: 0, order: 1)
    let entry = card("tide", y: 70)
    let open = mark("open", target: entry.id, note: "风暴预报\n需要平衡", anchor: ["room": "storm"])
    let closed = mark("closed", target: entry.id, note: "已核对数值", resolved: true)
    let sticker = CanvasSketchElement(id: "sticker", kind: .text, points: [.init(x: 34.37, y: 91.72)],
      ink: .red, text: "潮水夜间上涨")
    let stroke = CanvasSketchElement(id: "stroke", kind: .freehand,
      points: [.init(x: 12, y: 40), .init(x: 32, y: 80)], ink: .red, text: "普通线条")
    var canvasID: String?
    var openedMark: BoardReviewMark?
    var stickerBounds: CGRect?
    var items = CanvasCommandPalette.canvasItems([active, other], current: active.id) { canvasID = $0 }
    items += CanvasCommandPalette.markItems([open, closed], targetTitle: { _ in "潮汐回合" }) { openedMark = $0 }
    items += CanvasCommandPalette.sketchItems([sticker, stroke], entries: [entry], regions: [],
      cards: [entry.target: BoardCard(title: "潮汐回合", body: "", ocr: nil)]) { stickerBounds = $0 }

    let canvas = try #require(CanvasCommandPalette.matchingItems(items, query: "探索 地图").first)
    #expect(canvas.group == .canvas)
    canvas.run()
    #expect(canvasID == other.id)

    let review = try #require(CanvasCommandPalette.matchingItems(items, query: "潮汐回合 风暴预报").first)
    #expect(review.group == .mark)
    #expect(review.subtitle == "风暴预报 需要平衡")
    review.run()
    #expect(openedMark == open)
    #expect(openedMark?.anchor == ["room": "storm"])

    let sketch = try #require(CanvasCommandPalette.matchingItems(items, query: "夜间上涨").first)
    #expect(sketch.group == .sketch)
    #expect(sketch.subtitle == "潮汐回合")
    sketch.run()
    #expect(stickerBounds == sticker.bounds)
    #expect(stickerBounds?.origin == CGPoint(x: 34.37, y: 91.72))

    for query in ["当前画板", "已核对数值", "普通线条", " \n"] {
      #expect(CanvasCommandPalette.matchingItems(items, query: query).isEmpty)
    }
  }

  @Test func searchFindsEnabledWorkbenchesAndSpotlightCommands() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-spotlight-" + UUID().uuidString)
    let suite = "atlas-spotlight." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    for (id, name) in [("level-editor", "关卡编辑器"), ("disabled-editor", "停用工具")] {
      let directory = root.appendingPathComponent(id)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let manifest = """
        {"schemaVersion":2,"id":"\(id)","name":"\(name)",
        "widget":{"entry":"index.html","sidebar":{"supported":true}}}
        """
      try Data(manifest.utf8).write(to: directory.appendingPathComponent("manifest.json"))
      try Data("<title>Editor</title>".utf8).write(to: directory.appendingPathComponent("index.html"))
    }
    LocalPluginRegistry.setEnabled(false, pluginID: "disabled-editor", defaults: defaults)
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root.appendingPathComponent("project"), creating: true)
    session.refreshSidebarPlugins(in: root)
    var selected: BoardSpotlightFilter.Preset?
    var cleared = false
    var toggled = false
    let items = CanvasCommandPalette.workbenchItems(session.sidebarPlugins, open: session.openSidebarPlugin)
      + CanvasCommandPalette.spotlightItems(isOpen: false, toggle: { toggled = true }, clear: { cleared = true },
          apply: { selected = $0 })

    let workbench = try #require(CanvasCommandPalette.matchingItems(items, query: "关卡 工作台").first)
    #expect(workbench.group == .command)
    workbench.run()
    #expect(session.area == .workbench)
    #expect(session.workbenches.first?.card.plugin.id == "level-editor")
    #expect(CanvasCommandPalette.matchingItems(items, query: "停用工具").isEmpty)

    let presets: [(String, BoardSpotlightFilter.Preset)] = [
      ("筛选待定", .pending), ("筛选风险", .risk), ("筛选未解决批注", .unresolved),
    ]
    for (query, preset) in presets {
      let item = try #require(CanvasCommandPalette.matchingItems(items, query: query).first)
      item.run()
      #expect(selected == preset)
    }
    try #require(CanvasCommandPalette.matchingItems(items, query: "清除筛选").first).run()
    #expect(cleared)
    let initial = CanvasCommandPalette.matchingItems(items, query: "")
    #expect(initial.map(\.id) == ["cmd.spotlight.toggle"])
    initial.first?.run()
    #expect(toggled)
  }

  @Test func fuzzyTitleAndBoardSynonymsFindTheSameDestinations() {
    let board = AtlasCanvasView(id: "archive", title: "旧白板资料", cardCount: 0, regionCount: 0, order: 1)
    let items = CanvasCommandPalette.canvasItems([board], current: "atlas") { _ in }
    for query in ["画布资料", "白板资料", "画板资料", "旧资"] {
      #expect(CanvasCommandPalette.matchingItems(items, query: query).map(\.id) == ["canvas.archive"])
    }
  }
}
