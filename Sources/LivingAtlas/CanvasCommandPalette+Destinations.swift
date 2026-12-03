import AtlasCore
import Foundation

extension CanvasCommandPalette {
  static func quickCopyItems(language: String? = nil, outline: @escaping () -> Void,
                             review: @escaping () -> Void, brief: @escaping () -> Void,
                             tags: (() -> Void)? = nil) -> [Item] {
    func item(_ id: String, _ title: (String?) -> String, _ icon: String, run: @escaping () -> Void) -> Item {
      .init(id: id, group: .command, title: title(language), subtitle: nil, icon: icon, shortcut: nil,
        keywords: [title("zh-Hans"), title("en"), "Markdown"].joined(separator: " "), run: run)
    }
    var items = [
      item("cmd.copy-board-outline", AtlasL10n.Share.copyBoardOutline, "list.bullet.indent", run: outline),
      item("cmd.copy-review-summary", AtlasL10n.Share.copyReviewSummary, "checklist", run: review),
      item("cmd.copy-meeting-brief", AtlasL10n.Share.copyMeetingBrief, "doc.text", run: brief),
    ]
    if let tags { items.append(item("cmd.copy-board-tags", AtlasL10n.Share.copyBoardTags, "tag", run: tags)) }
    return items
  }

  static func fullBoardMarkdownItem(language: String? = nil, copy: @escaping () -> Void) -> Item {
    .init(id: "cmd.copy-full-board-markdown", group: .command,
      title: AtlasL10n.Share.copyFullBoardMarkdown(language: language),
      subtitle: AtlasL10n.Share.copyFullBoardMarkdownDetail(language: language),
      icon: "doc.on.doc", shortcut: nil, keywords: "copy full board markdown export 复制整板 导出", run: copy)
  }

  static func boardMinimapItem(isVisible: Bool, language: String? = nil, toggle: @escaping () -> Void) -> Item {
    let titles = ["zh-Hans", "en"].map { AtlasL10n.BoardMinimap.toggle(isVisible: isVisible, language: $0) }
    return .init(id: "cmd.minimap", group: .command,
      title: AtlasL10n.BoardMinimap.toggle(isVisible: isVisible, language: language),
      subtitle: nil, icon: "map", shortcut: BoardMinimapView.shortcutLabel,
      keywords: titles.joined(separator: " ") + " toggle board minimap", run: toggle)
  }

  static func reviewHubItem(language: String? = nil, open: @escaping () -> Void) -> Item {
    .init(id: "cmd.board-review-hub", group: .command, title: AtlasL10n.ReviewHub.open(language: language),
      subtitle: nil, icon: "tray", shortcut: BoardReviewHub.shortcutLabel,
      keywords: ["zh-Hans", "en"].map { AtlasL10n.ReviewHub.open(language: $0) }.joined(separator: " "), run: open)
  }

  static func boardTemplateItems(language: String? = nil, open: @escaping () -> Void,
                                 create: @escaping (BoardTemplateCatalog.Template) -> Void) -> [Item] {
    let command = Item(id: "cmd.board-templates", group: .command,
      title: AtlasL10n.BoardTemplates.newBoard(language: language), subtitle: nil, icon: "square.grid.2x2", shortcut: "⌥⌘N",
      keywords: ["zh-Hans", "en"].map { AtlasL10n.BoardTemplates.newBoard(language: $0) }.joined(separator: " "),
      run: open)
    return [command] + BoardTemplateCatalog.templates.map { template in
      .init(id: "template." + template.id, group: .command, title: template.title(language: language),
        subtitle: template.summary(language: language), icon: template.icon, shortcut: nil,
        keywords: [template.id, template.title(language: "zh-Hans"), template.title(language: "en")].joined(separator: " "),
        searchOnly: true, run: { create(template) })
    }
  }

  static func boardTourItems(isActive: Bool, toggle: @escaping () -> Void, byRegion: @escaping () -> Void) -> [Item] {
    [
      .init(id: "cmd.tour.toggle", group: .command, title: isActive ? AtlasL10n.Tour.exit : AtlasL10n.Tour.start,
        subtitle: nil, icon: "play.rectangle", shortcut: "⇧⌘P",
        keywords: "开始画板巡演 演示 start board tour presentation", run: toggle),
      .init(id: "cmd.tour.regions", group: .command, title: AtlasL10n.Tour.byRegion,
        subtitle: nil, icon: "point.3.connected.trianglepath.dotted", shortcut: nil,
        keywords: "按大区巡演 分组 tour by region groups", run: byRegion),
    ]
  }

  static func cardStudioItems(language: String? = nil, capture: @escaping () -> Void,
                              inspect: (() -> Void)?) -> [Item] {
    var commands: [Item] = [
      .init(id: "cmd.quick-capture", group: .command, title: AtlasL10n.CardLinks.capture(language: language),
        subtitle: nil, icon: "square.and.pencil", shortcut: QuickCaptureCardSheet.shortcutLabel,
        keywords: ["zh-Hans", "en"].map { AtlasL10n.CardLinks.capture(language: $0) }.joined(separator: " "),
        run: capture),
    ]
    if let inspect {
      commands.append(.init(id: "cmd.inspect-card-links", group: .command, title: AtlasL10n.CardLinks.inspect(language: language),
        subtitle: nil, icon: "link", shortcut: nil,
        keywords: ["zh-Hans", "en"].map { AtlasL10n.CardLinks.inspect(language: $0) }.joined(separator: " "),
        run: inspect))
    }
    return commands
  }

  static func canvasItems(_ canvases: [AtlasCanvasView], current: String, open: @escaping (String) -> Void) -> [Item] {
    canvases.filter { $0.id != current }.map { canvas in
      .init(id: "canvas." + canvas.id, group: .canvas, title: canvas.title, subtitle: AtlasL10n.Boards.switchBoard,
        icon: "rectangle.on.rectangle", shortcut: nil, keywords: "画板 canvas board", searchOnly: true,
        run: { open(canvas.id) })
    }
  }

  static func markItems(_ marks: [BoardReviewMark], targetTitle: (String) -> String?,
                        open: @escaping (BoardReviewMark) -> Void) -> [Item] {
    marks.filter { !$0.resolved }.map { mark in
      let summary = mark.note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      return .init(id: "mark." + mark.id, group: .mark, title: targetTitle(mark.targetID) ?? mark.targetTitle,
        subtitle: String(summary.prefix(160)), icon: "pin", shortcut: nil,
        keywords: [summary, mark.kind.label, "批注 未解决 mark review unresolved"].joined(separator: " "),
        searchOnly: true, run: { open(mark) })
    }
  }

  static func sketchItems(_ sketches: [CanvasSketchElement], entries: [MapEntry], regions: [CanvasRegion],
                          cards: [String: BoardCard], targetTitle: (String) -> String? = { _ in nil },
                          open: @escaping (CGRect) -> Void) -> [Item] {
    let text = sketches.filter { $0.kind == .text && $0.isValid }
    let byID = Dictionary(text.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return BoardMarkdownSpecExporter.sketchAnnotations(sketches: text, entries: entries, regions: regions, cards: cards)
      .compactMap { annotation in
        guard let bounds = byID[annotation.id]?.bounds else { return nil }
        let neighbor = annotation.targetCardID.flatMap(targetTitle) ?? annotation.targetCardTitle
        return .init(id: "sketch." + annotation.id, group: .sketch, title: annotation.text,
          subtitle: neighbor ?? annotation.regionTitle, icon: "pencil.and.scribble", shortcut: nil,
          keywords: "贴纸 手绘 sketch sticker", searchOnly: true, run: { open(bounds) })
      }
  }

  static func workbenchItems(_ sidebarPlugins: [LocalPlugin], open: @escaping (LocalPlugin) -> Void) -> [Item] {
    sidebarPlugins.map { plugin in
      .init(id: "workbench." + plugin.id, group: .command, title: AtlasL10n.Spotlight.openWorkbench(plugin.sidebarLabel),
        subtitle: nil, icon: plugin.sidebarIcon, shortcut: nil,
        keywords: [plugin.name, plugin.keywords, "工作台 插件 workbench"].joined(separator: " "),
        searchOnly: true, run: { open(plugin) })
    }
  }

  static func spotlightItems(isOpen: Bool, toggle: @escaping () -> Void, clear: @escaping () -> Void,
                             apply: @escaping (BoardSpotlightFilter.Preset) -> Void) -> [Item] {
    let icon = "line.3.horizontal.decrease"
    let presets: [(BoardSpotlightFilter.Preset, String, String)] = [
      (.pending, AtlasL10n.Spotlight.filterPending, "筛选待定 未定稿 待确认 filter pending"),
      (.risk, AtlasL10n.Spotlight.filterRisk, "筛选风险 filter risk"),
      (.unresolved, AtlasL10n.Spotlight.filterUnresolved, "筛选未解决批注 filter unresolved open marks"),
    ]
    return [
      .init(id: "cmd.spotlight.toggle", group: .command, title: isOpen ? AtlasL10n.Spotlight.hide : AtlasL10n.Spotlight.show,
        subtitle: nil, icon: icon, shortcut: "⇧⌘L", keywords: "聚焦 筛选 spotlight filter", run: toggle),
      .init(id: "cmd.spotlight.clear", group: .command, title: AtlasL10n.Spotlight.clear, subtitle: nil,
        icon: icon, shortcut: nil, keywords: "清除筛选 clear filter", searchOnly: true, run: clear),
    ] + presets.map { preset, title, keywords in
      .init(id: "cmd.spotlight." + preset.rawValue, group: .command, title: title, subtitle: nil,
        icon: icon, shortcut: nil, keywords: keywords, searchOnly: true, run: { apply(preset) })
    }
  }
}
