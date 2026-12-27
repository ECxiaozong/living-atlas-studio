import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

extension Session {
  var githubSyncCommand: CanvasCommandPalette.Item? {
    guard store != nil, githubPlugin != nil, githubSync.ready else { return nil }
    return .init(id: "cmd.github.sync", group: .command, title: AtlasL10n.GitHubSync.command,
      subtitle: nil, icon: "arrow.triangle.2.circlepath", shortcut: nil, keywords: "github",
      run: { Task { await self.syncGitHubNow() } })
  }
}

extension MapOverview {
  // MARK: - Command palette

  func openBoardOutline() {
    guard canOpenOutline else { return }
    if s.commandPalette { closePalette() }
    outlineOpen = true
  }

  func copyMarkdown(_ text: String, notice: String) throws {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    guard pasteboard.setString(text, forType: .string) else {
      throw AtlasStoreError.invalid(AtlasL10n.Canvas.无法写入剪贴板)
    }
    actionNotice = notice
  }

  func commandPaletteItems(onMarkdownCopy: ((String, String) throws -> Void)? = nil) -> [CanvasCommandPalette.Item] {
    let deliverMarkdown = onMarkdownCopy ?? copyMarkdown
    func copyBoardMarkdown(notice: String, render: @escaping @Sendable (AtlasStore) throws -> String) {
      Task { @MainActor in
        do {
          let markdown = try await Task.detached(priority: .userInitiated) { [store] in try render(store) }.value
          try deliverMarkdown(markdown, notice)
        } catch { s.error = error.localizedDescription }
      }
    }

    let hasSelection = !selection.isEmpty || !selectedRegions.isEmpty
    var items: [CanvasCommandPalette.Item] = [
      .init(
        id: "cmd.ask", group: .command, title: AtlasL10n.Canvas.提问, subtitle: AtlasL10n.Canvas.在当前画布空白处展开问题面板,
        icon: "sparkles", shortcut: nil, keywords: "提问 ask question 新建",
        run: { if entries.isEmpty && regions.isEmpty { questionFocus = UUID() } else { compose() } }
      ),
      .init(id: "cmd.zen-focus", group: .command, title: AtlasL10n.Studio.zen, subtitle: nil,
        icon: "viewfinder", shortcut: "⇧⌘\\", keywords: "专注 zen focus", run: s.toggleZenFocusMode),
      .init(id: "cmd.assistant", group: .command, title: s.assistantShown ? AtlasL10n.Collaborator.close : AtlasL10n.Collaborator.open, subtitle: nil,
        icon: "sparkles", shortcut: "⌘L", keywords: "AI 助手 自然语言 噗噗 画板", run: { s.toggleAssistant() }),
      .init(
        id: "cmd.material", group: .command, title: AtlasL10n.Canvas.导入文件, subtitle: nil,
        icon: "doc.badge.plus", shortcut: nil, keywords: "导入 资料 pdf markdown material",
        run: { chooseMaterial() }
      ),
      .init(
        id: "cmd.markdown", group: .command, title: AtlasL10n.Canvas.新卡片2, subtitle: nil,
        icon: "doc.richtext", shortcut: nil, keywords: "markdown 文档 笔记 note",
        run: { createWriting(.markdown) }
      ),
      .init(
        id: "cmd.idea", group: .command, title: AtlasL10n.Canvas.新建灵感卡片, subtitle: AtlasL10n.Canvas.随时记录一个未成形的念头,
        icon: "lightbulb", shortcut: nil, keywords: "灵感 idea 想法",
        run: { createWriting(.idea) }
      ),
      .init(id: "cmd.board-note", group: .command, title: AtlasL10n.Canvas.贴便签, subtitle: nil,
        icon: "note.text", shortcut: "N", keywords: "便签 note", run: { createBoardNote() }),
      .init(
        id: "cmd.region", group: .command, title: AtlasL10n.Groups.新建分组, subtitle: nil,
        icon: "map", shortcut: "⌘G", keywords: "主题 地域 区域 region 分组",
        run: { createGroup() }
      ),
      .init(
        id: "cmd.organize", group: .command, title: hasSelection ? AtlasL10n.Canvas.整理所选材料 : AtlasL10n.Canvas.整理材料, subtitle: nil,
        icon: "wand.and.stars", shortcut: nil, keywords: "整理 organize diff 布局",
        run: { canvasOrganization.wrappedValue = true }
      ),
      .init(id: "cmd.chats", group: .command, title: AtlasL10n.Canvas.导入旧聊天, subtitle: nil,
        icon: "tray.and.arrow.down", shortcut: nil, keywords: "原档 chat", run: importChat),
      .init(
        id: "cmd.search", group: .command, title: AtlasL10n.Canvas.搜索本图谱, subtitle: AtlasL10n.Canvas.全文检索问题,
        icon: "magnifyingglass", shortcut: "⇧⌘F", keywords: "搜索 检索 search find",
        run: { canvasSearch.wrappedValue = true }
      ),
    ]
    if allowsCardStudio {
      items.append(.init(id: "cmd.daily-journal", group: .command, title: AtlasL10n.Exploration.journal,
        subtitle: nil, icon: "calendar", shortcut: "⇧⌘D", keywords: "日志 每日 今天 journal daily today inbox",
        run: s.requestDailyJournal))
      items.append(.init(id: "cmd.knowledge-locks", group: .command, title: AtlasL10n.Lens.recall,
        subtitle: nil, icon: "lock", shortcut: "⌥⌘R", keywords: "复习 记忆 闪卡 知识锁 间隔 recall spaced repetition flashcard lock",
        run: { openLens(.recall) }))
      items.append(.init(id: "cmd.lock-board-clozes", group: .command, title: AtlasL10n.Lens.lockBoardClozes,
        subtitle: nil, icon: "lock.shield.fill", shortcut: nil,
        keywords: "填空 知识锁 批量 一键锁定 画板 cloze lock recall board all",
        run: lockAllBoardClozes))
      items.append(.init(id: "cmd.atlas-graph", group: .command, title: AtlasL10n.Lens.graph,
        subtitle: nil, icon: "network", shortcut: "⇧⌘G", keywords: "全局图谱 桥接 孤岛 枢纽 跨界 graph bridges hubs orphans radar analogy",
        run: { openLens(.graph) }))
      items.append(.init(id: "cmd.table-kanban", group: .command, title: AtlasL10n.Table.view,
        subtitle: nil, icon: "tablecells", shortcut: "⌥⌘B",
        keywords: "表格 看板 数据库 状态 列表 table kanban board database view", run: toggleTableKanban))
      if selection.count == 1 || neighborhoodRootID != nil {
        items.append(.init(id: "cmd.neighborhood-spotlight", group: .command, title: AtlasL10n.Exploration.neighborhood,
          subtitle: nil, icon: "point.3.connected.trianglepath.dotted", shortcut: "⇧⌘H",
          keywords: "邻域 图谱 关系 跳 neighborhood graph hops focus", run: toggleNeighborhood))
      }
    }
    if canOpenOutline {
      items.append(.init(id: "cmd.board-outline", group: .command, title: AtlasL10n.Outline.title,
        subtitle: nil, icon: "list.bullet.indent", shortcut: "⇧⌘O", keywords: "画板大纲 board outline",
        run: openBoardOutline))
    }
    if !selection.isEmpty && allowsCardStudio {
      items.append(.init(id: "cmd.lock-selected-recall", group: .command, title: AtlasL10n.Lens.lock,
        subtitle: nil, icon: "lock.shield", shortcut: nil,
        keywords: "知识锁 锁定 记忆 复习 填空 lock recall srs cloze",
        run: { lockCardsForRecall(selection) }))
    }
    if selection.count >= 2 {
      items.append(.init(id: "cmd.synthesize", group: .command, title: AtlasL10n.Synthesis.command, subtitle: nil,
        icon: "sparkles", shortcut: nil, keywords: "综合 对比 综述 synthesize compare merge",
        run: { synthesizeSelection(.consensus) }))
      items.append(.init(id: "cmd.synthesize-analogy", group: .command, title: AtlasL10n.Studio.analogy,
        subtitle: nil, icon: "arrow.triangle.branch", shortcut: nil,
        keywords: "类比 跨界 迁移 同构 发现 analogy transfer isomorphism bridge spark",
        run: { synthesizeSelection(.analogy) }))
      items.append(.init(id: "cmd.compose-essay", group: .command, title: AtlasL10n.Lens.composeEssay,
        subtitle: nil, icon: "doc.text.magnifyingglass", shortcut: nil,
        keywords: "路径成文 长文 草稿 论文 拓扑 组装 essay draft trail compose manuscript",
        run: { composeEssayDraft(from: selection) }))
      items.append(.init(id: "cmd.synthesize-custom", group: .command, title: AtlasL10n.Synthesis.custom,
        subtitle: nil, icon: "text.bubble", shortcut: nil, keywords: "自定义问题 提问 ask custom question", run: askSelection))
      for action in [CanvasAlignment.arrangeGrid, .arrangeFlowTree] {
        let grid = action == .arrangeGrid
        items.append(.init(id: grid ? "cmd.arrange-grid" : "cmd.arrange-tree", group: .command,
          title: action.control.1, subtitle: nil, icon: action.control.0, shortcut: nil,
          keywords: grid ? "网格 排列 tidy grid layout" : "脉络 树 排列 flow tree layout",
          run: { alignSelectedCards(action) }))
      }
    }
    items.append(.init(id: "cmd.tidy", group: .command, title: AtlasL10n.Canvas.整理排版, subtitle: nil,
      icon: "square.grid.2x2", shortcut: nil, keywords: "对齐 重叠 布局 tidy layout",
      run: { tidyLayout() }))
    items += CanvasCommandPalette.quickCopyItems(outline: {
      copyBoardMarkdown(notice: AtlasL10n.Outline.copied) { store in
        let title = try store.canvasViews().first { $0.id == store.canvasID }?.title
        return try store.boardOutline().markdown(boardTitle: title)
      }
    }, review: {
      copyBoardMarkdown(notice: AtlasL10n.ReviewHub.copiedSummary) { store in
        try BoardReviewSummaryMarkdown.render(BoardDoctor.inspect(store, boardID: store.canvasID))
      }
    }, brief: {
      copyBoardMarkdown(notice: AtlasL10n.Share.copiedActionBrief) { store in
        try BoardMarkdownSpecExporter.render(store: store, actionItemsOnly: true).markdown
      }
    }, tags: BoardTagsReport.hasTags(in: entries) ? {
      copyBoardMarkdown(notice: AtlasL10n.Share.copiedBoardTags) { store in
        let (report, title) = try store.boardTags(boardID: store.canvasID)
        return report.markdown(boardTitle: title)
      }
    } : nil)
    items.append(CanvasCommandPalette.fullBoardMarkdownItem {
      copyBoardMarkdown(notice: AtlasL10n.Share.copiedFullBoardMarkdown) { store in
        try BoardMarkdownSpecExporter.render(store: store).markdown
      }
    })
    if allowsCardStudio {
      let entry = chosen.count == 1 && selectedRegions.isEmpty ? chosen.first : nil
      items += CanvasCommandPalette.cardStudioItems(capture: openQuickCapture,
        inspect: entry.map { card in { openCardLinks(card) } })
    }
    items += CanvasCommandPalette.boardTemplateItems(open: s.openBoardTemplatePicker) { template in
      s.perform { try createTemplateBoard(template, title: template.title, inCurrent: false) }
    }
    items.append(CanvasCommandPalette.reviewHubItem(open: s.openBoardReviewHub))
    if canStartBoardTour && !blackboard.enabled {
      items += CanvasCommandPalette.boardTourItems(
        isActive: boardTour != nil, toggle: toggleBoardTour, byRegion: { startBoardTour(byRegion: true) })
    }
    let disabled = LocalPluginRegistry.disabledIDs(in: s.defaults)
    for plugin in LocalPluginRegistry.discoverCommands() where !disabled.contains(plugin.id) {
      items.append(.init(
        id: "plugin." + plugin.id,
        group: .command,
        title: AtlasL10n.Plugins.commandPrefix(plugin.name),
        subtitle: plugin.description.isEmpty ? nil : plugin.description,
        icon: plugin.icon,
        shortcut: nil,
        keywords: plugin.keywords,
        run: {
          guard LocalPluginRegistry.isEnabled(plugin.id, defaults: s.defaults) else {
            s.openSettings(.plugins)
            return
          }
          let cliPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/atlas").path
          let ctx = LocalPluginContext(
            workspaceID: store.workspaceID,
            workspaceDirectory: store.directory,
            canvasID: store.canvasID,
            selectedCardIDs: selection,
            atlasCLIPath: cliPath,
            ipcDirectory: ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"]
          )
          Task { @MainActor in
            do {
              let result = try await LocalPluginRegistry.run(plugin, context: ctx)
              actionNotice = result.displayMessage
              update()
            } catch {
              actionNotice = error.localizedDescription
            }
          }
        }
      ))
    }
    items.append(contentsOf: [
      .init(id: "cmd.review", group: .command, title: AtlasL10n.Canvas.评审待办, subtitle: nil,
        icon: "pin", shortcut: nil, keywords: "疑问 会议 纪要 review", run: { openMeetingReview() }),
      .init(id: "cmd.presentation", group: .command, title: presentationMode.wrappedValue ? AtlasL10n.Review.退出投屏 : AtlasL10n.Review.投屏演示, subtitle: nil,
        icon: "play.rectangle", shortcut: "⌥⌘P", keywords: "演示 分组 presentation pitch", run: { togglePresentation() }),
      .init(id: "cmd.sketch", group: .command, title: AtlasL10n.Craft.sketchCommand, subtitle: nil,
        icon: "pencil.and.scribble", shortcut: "P", keywords: "手绘 草图 画笔 excalidraw sketch draw", run: { selectClassroomTool(.pen, source: .palette) }),
      .init(id: "cmd.laser", group: .command, title: AtlasL10n.Craft.laserCommand, subtitle: nil,
        icon: "laser.burst", shortcut: "K", keywords: "激光笔 演示 教鞭 laser pointer", run: { selectClassroomTool(.laser, source: .palette) }),
      .init(id: "cmd.board-image", group: .command, title: AtlasL10n.Canvas.插入图片, subtitle: nil,
        icon: "photo", shortcut: nil, keywords: "图版 图片 截图", run: { chooseMaterial(imagesOnly: true) }),
      .init(id: "cmd.board-expand", group: .command, title: AtlasL10n.Canvas.从文档生成画板, subtitle: nil,
        icon: "point.3.connected.trianglepath.dotted", shortcut: nil, keywords: "策划 画板 展开",
        run: { chooseBoardSource() }),
      .init(
        id: "cmd.toggleOverview", group: .command,
        title: camera.overview ? AtlasL10n.Canvas.切换到阅读视图 : AtlasL10n.Canvas.切换到概览视图,
        subtitle: nil,
        icon: camera.overview ? "text.book.closed" : "rectangle.3.group",
        shortcut: nil, keywords: "概览 阅读 视图 overview reading",
        run: { changePresentation(hiding: { _ in !camera.overview }, apply: toggleOverview) }
      ),
      .init(
        id: "cmd.fit", group: .command, title: focusedThread == nil ? AtlasL10n.Canvas.全图 : AtlasL10n.Canvas.定位当前脉络, subtitle: nil,
        icon: "arrow.up.left.and.down.right.magnifyingglass", shortcut: "⌘0", keywords: "全图 适配 fit zoom",
        run: { fit(canvasSize, overview: focusedThread == nil) }
      ),
      .init(id: "cmd.research", group: .command, title: AtlasL10n.Canvas.外部研究, subtitle: nil,
        icon: "globe", shortcut: nil, keywords: "网页 research", run: externalResearch),
      .init(id: "cmd.board-shortcuts", group: .command, title: AtlasL10n.Shortcuts.title, subtitle: nil,
        icon: "keyboard", shortcut: "⌘/", keywords: "快捷键与手势 键盘 数位板 shortcuts & gestures keyboard tablet",
        run: s.openBoardShortcuts),
      .init(id: "cmd.share", group: .command, title: AtlasL10n.Share.title, subtitle: nil,
        icon: "square.and.arrow.up", shortcut: "⇧⌘E", keywords: "share export PNG PDF HTML Markdown", run: { s.openBoardShare() }),
      .init(id: "cmd.phone-preview", group: .command, title: AtlasL10n.LAN.entry, subtitle: nil,
        icon: "qrcode", shortcut: nil, keywords: "phone LAN QR Wi-Fi Tailscale 手机 扫码 速记", run: { phoneShare = true }),
      .init(id: "cmd.obsidian-vault", group: .command, title: AtlasL10n.Share.vault, subtitle: nil,
        icon: "folder", shortcut: nil, keywords: "Obsidian Markdown vault export", run: {
          Task { @MainActor in
            do {
              if let report = try await ObsidianVaultPanel.export(store: store) {
                pasteNotice = AtlasL10n.Share.vaultDone(report.boardCount, report.cardNoteCount, report.assetCount)
              }
            } catch { s.error = error.localizedDescription }
          }
        }),
      .init(id: "cmd.settings", group: .command, title: AtlasL10n.Canvas.设置, subtitle: nil,
        icon: "gearshape", shortcut: "⌘,", keywords: "API 模型 CLI 授权", run: { s.openSettings() }),
    ])
    if chosen.count == 1, let entry = chosen.first, canBranch(entry) {
      items.append(.init(id: "cmd.branch", group: .command, title: AtlasL10n.Canvas.从当前卡片追问, subtitle: nil,
        icon: "arrow.branch", shortcut: nil, keywords: "分支 follow up", run: {
          _ = coordinates.surface?.branchSelection?()
        }))
    }
    if focusedThread != nil || selection.count == 1 || focusedReader != nil {
      let entering = focusedThread == nil
      items.append(.init(id: "cmd.thread", group: .command,
        title: entering ? AtlasL10n.Canvas.聚焦当前脉络 : AtlasL10n.Canvas.退出脉络聚焦, subtitle: nil,
        icon: "scope", shortcut: "⌥⌘F", keywords: "脉络 分支 focus", run: toggleThreadFocus))
    }
    if !chosen.isEmpty {
      items.append(.init(
        id: "cmd.remove", group: .command, title: AtlasL10n.Canvas.将所选卡片移出画布, subtitle: AtlasL10n.Feedback.仅移出当前画布,
        icon: "minus.circle", shortcut: "⌫", keywords: "移除 删除 remove delete",
        run: { _ = coordinates.surface?.removeSelected?() }
      ))
    }
    items.append(.init(
      id: "cmd.help", group: .command, title: AtlasL10n.Canvas.画布操作帮助, subtitle: AtlasL10n.Canvas.查看基础手势与常用快捷键,
      icon: "questionmark.circle", shortcut: nil, keywords: "帮助 help 快捷键 指南",
      run: { s.canvasHelp = true }
    ))
    if ProcessInfo.processInfo.environment["LIVING_ATLAS_DIAGNOSTICS"] == "1" {
      items.append(.init(id: "cmd.trial", group: .command,
        title: trial.active ? AtlasL10n.Canvas.停止试用诊断 : AtlasL10n.Canvas.开启试用诊断, subtitle: nil,
        icon: "waveform.path.ecg", shortcut: nil, keywords: "诊断",
        run: {
          if trial.active { trial.stop() }
          else if let surface = coordinates.surface { trial.start(on: surface) }
        }))
      if let file = trial.file {
        items.append(.init(id: "cmd.trial.log", group: .command, title: AtlasL10n.Canvas.显示诊断日志, subtitle: nil,
          icon: "folder", shortcut: nil, keywords: "诊断", run: { NSWorkspace.shared.activateFileViewerSelecting([file]) }))
      }
    }
    for draft in drafts {
      items.append(.init(id: "draft." + draft.id, group: .command,
        title: draft.text.isEmpty ? AtlasL10n.Canvas.空白问题 : draft.text, subtitle: AtlasL10n.Canvas.草稿,
        icon: "doc.text", shortcut: nil, keywords: "草稿 draft", run: { question = draft; questionFocus = UUID() }))
    }
    for proposal in boardProposals {
      items.append(.init(id: "proposal." + proposal.id, group: .command, title: proposal.title, subtitle: AtlasL10n.Canvas.画板提案,
        icon: "rectangle.3.group", shortcut: nil, keywords: "画板提案", run: {
          closeBoardReview()
          s.perform { showBoardReview(try store.previewBoardProposal(proposal)); reviewedProposalID = proposal.id }
        }))
    }
    if let entry = chosen.first, chosen.count > 1 || entries.contains(where: { $0.id != entry.id && reserved($0).intersects(reserved(entry)) }) {
      items.append(.init(id: "cmd.overlap", group: .command, title: AtlasL10n.Canvas.排开重叠, subtitle: nil,
        icon: "square.2.layers.3d", shortcut: nil, keywords: "排开 布局", run: {
          arrangeOverlap(entry, selected: chosen.count > 1 ? chosen : nil)
        }))
    }

    var directory = [CanvasCommandPalette.Item]()
    let currentCanvasTitle = s.canvasViews.count > 1 ? s.canvasViews.first { $0.id == store.canvasID }?.title : nil
    for row in directoryRows(writingItems: Array(writings.values)) {
      let id: String
      let group: CanvasCommandPalette.Item.Group
      switch row.id {
      case .entry(let key): id = "entry." + key; group = .entry
      case .region(let key): id = "region." + key; group = .region
      }
      directory.append(.init(id: id, group: group, title: row.title, subtitle: [row.detail, row.path, currentCanvasTitle].compactMap { $0 }.joined(separator: " · "),
                         icon: row.icon, shortcut: nil, keywords: row.label,
                         run: { locateDirectoryDestination(row.id) }))
    }
    typealias C = AtlasL10n.Classroom
    let classroomExposed = BlackboardSettings.shouldExposeClassroomControls(
      pluginEnabled: s.lectureStudioPlugin != nil,
      blackboardEnabled: blackboard.enabled
    )
    if blackboard.enabled {
      items.removeAll { $0.id == "cmd.presentation" }
    } else if classroomExposed {
      items.append(.init(id: "cmd.canvas.blackboard", group: .command, title: AtlasL10n.Blackboard.mode,
        subtitle: nil, icon: "square.grid.3x3", shortcut: nil, keywords: "blackboard lecture", run: { toggleBlackboard(source: .palette) }))
      items.append(.init(id: "cmd.blackboard.oneClickClass", group: .command,
        title: C.startClass, subtitle: C.menu, icon: "pencil.and.outline", shortcut: nil,
        keywords: "teach class blackboard", run: { startOneClickClass(source: .palette) }))
    }
    if classroomExposed {
      func classroom(_ commandID: String, _ title: String, _ icon: String, _ action: BlackboardClassroom.Action) {
        items.append(.init(id: commandID, group: .command, title: title, subtitle: C.menu,
          icon: icon, shortcut: nil, keywords: "blackboard classroom lecture " + (commandID.split(separator: ".").last ?? ""), run: { classroomAction(action, source: .palette) }))
      }
      classroom("cmd.blackboard.import", C.importCommand, "photo.stack", .load)
      if blackboard.enabled {
        classroom("cmd.blackboard.space", C.space, "arrow.down.to.line", .space)
        classroom("cmd.blackboard-plot-function", AtlasL10n.Plot.menu, "function", .plotFunction)
      }
      classroom("cmd.blackboard.pdf", C.pdf, "doc.richtext", .pdf)
      classroom("cmd.blackboard.completePDF", C.completePDF, "doc.on.doc", .completePDF)
      classroom("cmd.blackboard.inkPDF", C.inkPDF, "pencil.tip", .inkPDF)
      classroom("cmd.blackboard.html", C.html, "safari", .html)
      classroom("cmd.blackboard.guide", C.guideCommand, "questionmark.circle", .guide)
      let stage = s.studentStage
      classroom("cmd.blackboard.studentStage", stage.isOpen ? C.closeStage : C.openStage, "display", stage.isOpen ? .closeStage : .openStage)
      if stage.isOpen {
        classroom("cmd.blackboard.freezeStage", stage.isFrozen ? C.resumeStage : C.freezeStage,
          stage.isFrozen ? "play.fill" : "pause.fill", .toggleFreeze)
      }
    }
    items.append(.init(id: "cmd.canvas.create", group: .command, title: AtlasL10n.Boards.create,
      subtitle: nil, icon: "rectangle.badge.plus", shortcut: "⇧⌘N", keywords: "canvas", run: { s.canvasEditor = .create }))
    let canvases = CanvasCommandPalette.canvasItems(s.canvasViews, current: store.canvasID) { id in
      s.perform { try s.switchCanvas(id) }
    }
    for canvas in s.canvasViews where canvas.id != store.canvasID {
      for row in (try? store.canvasDirectory(viewID: canvas.id)) ?? [] {
        directory.append(.init(id: (row.isRegion ? "region." : "entry.") + row.id,
          group: row.isRegion ? .region : .entry, title: row.title, subtitle: canvas.title,
          icon: row.isRegion ? "square.dashed" : "doc.text", shortcut: nil, keywords: canvas.title, searchOnly: true,
          run: { s.perform { try s.switchCanvas(canvas.id, jump: row.isRegion ? .region(row.id) : .entry(row.id)) } }))
      }
    }

    let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    func targetTitle(_ id: String) -> String? {
      entriesByID[id].map(title) ?? regionTree.regions[id]?.title
    }
    let marks = CanvasCommandPalette.markItems(reviewMarks, targetTitle: targetTitle, open: jumpToReviewMark)
    let stickers = CanvasCommandPalette.sketchItems(sketches, entries: entries, regions: regions,
      cards: boardCards, targetTitle: targetTitle, open: jumpToSketch)
    if let sync = s.githubSyncCommand { items.append(sync) }
    items += CanvasCommandPalette.workbenchItems(s.sidebarPlugins, open: s.openSidebarPlugin)
    if canUseSpotlight {
      items += CanvasCommandPalette.spotlightItems(isOpen: showsSpotlight, toggle: toggleSpotlight,
        clear: resetSpotlight, apply: applySpotlight)
    }
    if !presentationMode.wrappedValue, boardTour == nil {
      items.append(CanvasCommandPalette.boardMinimapItem(isVisible: s.boardMinimapVisible, toggle: s.toggleBoardMinimap))
    }
    return canvases + marks + stickers + directory + items
  }

  func jumpToSketch(_ bounds: CGRect) {
    returnFromSearch()
    if sourceReturn != nil { returnFromSource() }
    guard let target = framedCamera(bounds, inset: 48, maxZoom: 1.15) else { return }
    rememberLocation()
    glideCamera(to: target)
  }

  @ViewBuilder var paletteOverlay: some View {
    if s.commandPalette {
      ZStack(alignment: .top) {
        AtlasPalette.shadowInk.opacity(0.16)
          .contentShape(Rectangle()).onTapGesture(perform: closePalette)
        CanvasCommandPalette(items: paletteItems, close: closePalette, store: store, openHit: { hit in
          s.perform {
            searchAction = .read(try store.searchSource(hit, scope: .init()))
            finishSearch()
          }
        }, openFullSearch: { query in
          fullSearchSeed = query
          canvasSearch.wrappedValue = true
        })
        .onAppear { paletteItems = commandPaletteItems() }
        .onReceive(NotificationCenter.default.publisher(for: .atlasLocalPluginsChanged)) { _ in
          paletteItems = commandPaletteItems()
        }
        .onChange(of: BoardTagsReport.hasTags(in: entries)) { _, _ in paletteItems = commandPaletteItems() }
        .onChange(of: s.sidebarPlugins) { _, _ in paletteItems = commandPaletteItems() }
        .onDisappear { paletteItems = [] }
        .padding(.top, 64)
        .transition(AtlasMotion.surfaceTransition(reduceMotion, offsetY: -6))
      }
    }
  }

  private func closePalette() {
    withAnimation(AtlasMotion.surface(reduceMotion)) { s.commandPalette = false }
  }

  // MARK: - Surface input

  @discardableResult func classroomZoom(_ key: String, source: ClassroomTelemetry.Source) -> Bool {
    switch key {
    case "1": actualWritingSize(); track(.actual, source)
    case "0": fit(canvasSize, overview: focusedThread == nil)
    case "-": adjustZoom(0.8, available: canvasSize); track(.zoomOut, source)
    case "+", "=": adjustZoom(1.25, available: canvasSize); track(.zoomIn, source)
    default: return false
    }
    return true
  }

  func lockClassroomZoom(_ locked: Bool) {
    var next = blackboard
    next.zoomLocked = locked
    s.perform {
      try changeBlackboard(next)
      track(.lock, .menu, locked ? .on : .off)
    }
  }

  private func classroomShortcut(_ event: NSEvent) -> Bool {
    let previous = boardTour?.current?.id
    let covered = boardTour?.covered == true
    guard handleBoardTourShortcut(event) else { return false }
    guard !event.isARepeat else { return true }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let key = event.canvasShortcut ?? ""
    if previous != nil, let current = boardTour?.current?.id, current != previous {
      track(.jump, .shortcut)
    } else if covered, boardTour?.covered == false, key == "u" {
      track(.reveal, .shortcut)
    } else if (modifiers == .option && [18, 19, 20, 21, 23].contains(event.keyCode)) ||
                (modifiers.isEmpty && (key == "c" || CanvasSketchTool.excalidraw(for: key) != nil)) {
      track(.tool, .shortcut, activePenPreset.map(ClassroomTelemetry.Detail.pen) ?? .tool(sketchTool))
    }
    return true
  }

  func replayClassroomEdit(redo: Bool, source: ClassroomTelemetry.Source) {
    if lecturing {
      replayScratch(redo: redo, source: source)
      return
    }
    withAnimation(AtlasMotion.layout(reduceMotion)) {
      s.perform {
        guard try store.replayMapEdit(redo: redo) else { return }
        track(redo ? .redo : .undo, source)
        s.canvasViews = try store.canvasViews()
        if !s.canvasViews.contains(where: { $0.id == store.canvasID }) {
          try s.switchCanvas(store.activeCanvasID())
          return
        }
        foldedThreads = Set(try store.readViewState([String].self, key: "map.folded-follow-ups") ?? [])
        try reloadReviewMarks()
        if framePreview != nil { try refreshClassroomLayout() }
        else { update() }
      }
    }
  }

  func inputSurface(area: @escaping (CGPoint) -> String) -> some View {
    MapInput { v in configureSurface(v, area: area) }
  }

  private func configureSurface(_ v: MapSurface, area: @escaping (CGPoint) -> String) {
      coordinates.surface = v
      v.zoomLocked = blackboard.zoomLocked
      #if DEBUG
      v.navigationTilesReady = { navigationTiles.covers(gestureCamera.target ?? camera, viewport: canvasSize) }
      v.replayHover = trackHover
      v.replayBoardInlineLink = { openBoardInlineLink($0) }
      v.boardBackLabel = { backStack.last?.label }
      #endif
      v.participatesInCanvasCommands = isVisible
      v.tableShortcut = lens != nil ? handleLensShortcut : (tableKanbanOpen ? handleTableShortcut : nil)
      v.canvasOverlayOpen = s.commandPalette || quickCaptureOpen || tableKanbanOpen || lens != nil
      v.allowsHistoryUndo = !(s.commandPalette || quickCaptureOpen || lens != nil)
      v.settleCamera = {
        interruptCameraGlide()
        settleGestureCamera()
      }
      v.interruptFlight = { interruptCameraGlide() }
      v.cameraPresentation = { cameraPose(gestureCamera.target ?? camera) }
      v.holdCameraPresentation = cameraGlide.holdPresentation
      v.entranceFrame = { id in entries.first { $0.id == id }.map(frame) }
      v.trialArea = area
      if trial.active { v.observeWheel = { event in trial.observeWheel(event) } } else { v.observeWheel = nil }
      v.temporaryPan = { held in
        if held { clearHover() }
        holdingSpace = held
      }
      v.duplicateObjects = duplicateSelection
      v.copyObjects = copySelectedEntrances
      v.pasteObjects = pasteOnCanvas
      v.addOutline = { child in
        guard let entry = chosen.first, chosen.count == 1, entry.board?.presentation == .compactNode else { return false }
        addOutline(entry, child: child)
        return true
      }
      v.newGroup = { createGroup() }
      v.goBack = { isVisible && s.area == .overview && hasReturn && goBack() }
      v.branchSelection = {
        guard chosen.count == 1, let entry = chosen.first, canBranch(entry) else { return false }
        branchFromCard(entry)
        return true
      }
      v.focusThread = {
        guard focusedThread != nil || selection.count == 1 || focusedReader != nil else { return false }
        toggleThreadFocus()
        return true
      }
      v.zoomFromKey = { classroomZoom($0, source: .shortcut) }
      v.isPresenting = presentationMode.wrappedValue
      v.spaceAdvancesTour = spaceAdvancesTour
      v.meetingShortcut = handleMeetingShortcut
      v.eraserKeyUp = { eraserKeyUp($0) }
      v.cancelEraserHold = { _ = eraserKeyUp(nil) }
      v.spotlightShortcut = { event in
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if allowsCardStudio, !CanvasHistoryRoute.isEditingText(in: event.window),
           (modifiers == [.option, .command] && event.canvasShortcut == "r") ||
           (modifiers == [.shift, .command] && event.canvasShortcut == "g") {
          if !event.isARepeat { openLens(event.canvasShortcut == "r" ? .recall : .graph) }
          return true
        }
        if modifiers == [.option, .command], event.canvasShortcut == "b", allowsCardStudio,
           !CanvasHistoryRoute.isEditingText(in: event.window) {
          if !event.isARepeat { toggleTableKanban() }
          return true
        }
        if modifiers == [.shift, .command], event.canvasShortcut == "h", allowsCardStudio,
           !CanvasHistoryRoute.isEditingText(in: event.window), selection.count == 1 || neighborhoodRootID != nil {
          if !event.isARepeat { toggleNeighborhood() }
          return true
        }
        if event.keyCode == 53, neighborhoodRootID != nil, modifiers.isEmpty,
           !CanvasHistoryRoute.isEditingText(in: event.window) {
          clearNeighborhood()
          return true
        }
        return handleSpotlightShortcut(event)
      }
      v.tourShortcut = (lecturing || blackboard.enabled) ? classroomShortcut : nil
      v.boardCanvasMenu = { [weak v] point in
        let menu = NSMenu()
        guard let v else { return menu }
        let action = #selector(MapSurface.runBoardMenu(_:))
        func add(_ title: String, _ handler: @escaping () -> Void) {
          let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
          item.target = v
          item.representedObject = handler
        }
        if !lecturing {
          add(AtlasL10n.Lecture.preview) { toggleFramePreview() }
          add(AtlasL10n.Lecture.frame) { appendLectureFrame() }
        }
        add(AtlasL10n.Canvas.提问) { compose(at: point) }
        add(AtlasL10n.Canvas.新卡片2) { createWriting(.markdown, at: worldPoint(point)) }
        add(AtlasL10n.Groups.新建分组) { createGroup(at: point) }
        add(AtlasL10n.Canvas.贴便签) { createBoardNote(at: worldPoint(point)) }
        if !blackboard.enabled {
          add(presentationMode.wrappedValue ? AtlasL10n.Review.退出投屏 : AtlasL10n.Review.投屏演示) { togglePresentation() }
        }
        if !entries.isEmpty || !regions.isEmpty { add(AtlasL10n.Canvas.整理排版) { tidyLayout() } }
        add(AtlasL10n.Canvas.导入文件) { chooseMaterial() }
        if !selection.isEmpty || !selectedRegions.isEmpty { add(AtlasL10n.Canvas.整理所选) { canvasOrganization.wrappedValue = true } }
        return menu
      }
      v.replayLayout = { replayClassroomEdit(redo: $0, source: .shortcut) }
      v.nudge = { dx, dy in
        guard !selection.isEmpty || !selectedRegions.isEmpty else { return false }
        recordMove { batch in
          try store.moveCanvasSelection(regionIDs: selectedRegions, placementIDs: Set(selection), dx: dx, dy: dy, batchID: batch)
        }
        return true
      }
      v.removeSelected = {
        guard !chosen.isEmpty else { return false }
        let removedCount = chosen.count
        withAnimation(AtlasMotion.surface(reduceMotion)) {
          update { try store.removeMapEntries(chosen) }
          pasteNotice = removedCount == 1 ? AtlasL10n.Feedback.已移出1张卡片 : AtlasL10n.Feedback.removedCards(removedCount)
        }
        return true
      }
      v.escapeReturn = {
        if s.commandPalette {
          withAnimation(AtlasMotion.surface(reduceMotion)) { s.commandPalette = false }
          return true
        }
        if s.boardReviewHubOpen { closeReviewHub(); return true }
        if blackboard.enabled {
          selection.removeAll()
          selectedRegions.removeAll()
          return true
        }
        if presentationMode.wrappedValue {
          escapePresentation()
          return true
        }
        if sketchTool != .select || sketchBarOpen {
          sketchTool = .select
          sketchBarOpen = false
          sketchController.cancelActive()
          sketchController.stopLaser()
          return true
        }
        if reviewTarget != nil { closeReviewBubble(); return true }
        if meetingReview { closeMeetingReview(); return true }
        if boardReview != nil { closeBoardReview(); return true }
        if canvasDiffPreview != nil {
          abandonCanvasDiffPreview()
          return true
        }
        if connectFrom != nil || directConnectDrag != nil {
          withAnimation(AtlasMotion.surface(reduceMotion)) {
            connectFrom = nil
            directConnectDrag = nil
          }
          return true
        }
        if inspected != nil {
          withAnimation(AtlasMotion.surface(reduceMotion)) { inspected = nil }
          return true
        }
        if editingRegion != nil { finishRegionRename(commit: false); return true }
        if showsBoardBatchToolbar { clearBoardBatchSelection(); return true }
        if goBack() { return true }
        if focusedThread != nil { setThreadFocus(nil); return true }
        return false
      }
      v.pan = { dx, dy in
        if holdingSpace { offer(.gestures) }
        panFromGesture(dx, dy)
      }
      v.magnify = { factor, p in
        zoomFromGesture(factor, at: p)
      }
      v.askAt = { point in
        if camera.distant {
          let world = CGPoint(x: (point.x-camera.x)/camera.zoom, y: (point.y-camera.y)/camera.zoom)
          let dots = DistantCanvas.materials(threadMap?.entries ?? entries, tree: regionTree, zoom: camera.zoom)
          let hits = dots.values.compactMap { dot -> (DistantCanvas.Dot, Double)? in
            let distance = hypot(dot.center.x-world.x, dot.center.y-world.y) * camera.zoom
            return distance <= 7 ? (dot, distance) : nil
          }
          if let dot = hits.min(by: { $0.1 < $1.1 })?.0 {
            rememberLocation()
            if dot.count == 1 {
              focusEntry(dot.first)
            } else {
              if let next = framedCamera(dot.bounds, inset: 32, maxZoom: 1) {
                glideCamera(to: next, duration: 0.42)
              }
            }
            persist()
            return
          }
        }
        compose(at: point)
      }
      v.persist = queueSave
      v.box = { rect, shift, done in
        if let rect, max(rect.width, rect.height) > 2 { trial.action("marquee") }
        marquee = done ? nil : rect
        if done, let rect {
          if rect.width <= 2, rect.height <= 2, !presentationMode.wrappedValue, !holdingSpace,
            !camera.distant, camera.zoom > 0.42
          {
            let point = CGPoint(x: rect.midX, y: rect.midY)
            let coverage = CGRect(origin: .zero, size: canvasSize)
              .insetBy(dx: -CanvasHydration.gestureMargin, dy: -CanvasHydration.gestureMargin)
            let onScreen = visible(coverage, margin: 0)
            let papers = onScreen.map { (id: $0.id, rect: displayedEndpoint($0)) }
            let hitLines = visibleLines(coverage, papers: EdgePapers(papers))
            if let hit = hitLines.last(where: { $0.path.strokedPath(StrokeStyle(lineWidth: 14)).contains(point) }) {
              withAnimation(AtlasMotion.surface(reduceMotion)) { inspected = hit.edge }
              return
            }
          }
          if rect.width > 2 || rect.height > 2 { offer(.gestures) }
          let hits = entries.filter {
            rect.width > 2 && rect.height > 2 && showsEntrance($0.id) && regionTree.collapsedOwner(of: $0.regionID) == nil
              && frame($0).intersects(rect)
          }.map(\.id)
          selection =
            shift
            ? selection.filter { !hits.contains($0) }
              + hits.filter { !selection.contains($0) } : hits
          if !shift { selectedRegions.removeAll() }
          inspected = nil
        }
      }

  }

  func focusLayout() {
    guard isVisible, let surface = coordinates.surface, let window = surface.window,
      (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return }
    window.reclaimCanvasKey()
    if window.firstResponder !== surface { window.makeFirstResponder(surface) }
  }

  var emptyCanvas: some View {
    let draftText = s.canvasQuestionBuffer.text ?? question?.text ?? ""
    let hasInput = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let hasModel = s.profile != nil
    return VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center, spacing: 12) {
        TaskCompanion(pose: draftText.isEmpty ? .calm : .exploring, size: 42)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(AtlasL10n.Canvas.你想先弄清什么)
            .font(AtlasTypeface.reading.font(22).weight(.medium))
            .foregroundStyle(AtlasPalette.ink)
          Text(AtlasL10n.Canvas.也可以拖入文件)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
        }
        Spacer(minLength: 0)
      }
      ZStack(alignment: .topLeading) {
        if draftText.isEmpty {
          Text(AtlasL10n.Canvas.写下问题)
            .font(AtlasTypeface.reading.font(15))
            .foregroundStyle(AtlasPalette.umber.opacity(0.52))
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .allowsHitTesting(false)
        }
        Composer(value: draftText, focusRequest: questionFocus, blur: flushQuestion,
          changed: stageQuestion, send: {
            if hasModel {
              withSavedQuestion { s.send(canvas: $0) }
            } else {
              withSavedQuestion(keepQuestion)
            }
          })
      }
      .frame(height: 102)
      .background(AtlasPalette.titlePaper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AtlasPalette.cardLine, lineWidth: 0.7) }
      if !hasModel && hasInput {
        Text(AtlasL10n.Canvas.草稿已保存)
          .opacity(pendingInput == nil ? 1 : 0)
          .font(.system(size: 11.5))
          .foregroundStyle(AtlasPalette.umber)
      }
      HStack(spacing: 8) {
        if hasModel {
          Button(AtlasL10n.Canvas.只保存问题) { withSavedQuestion(keepQuestion) }
            .buttonStyle(PaperButton(compact: true))
            .disabled(!hasInput)
          Spacer()
          Button { withSavedQuestion { s.send(canvas: $0) } } label: {
            HStack(spacing: 6) {
              Text(AtlasL10n.Canvas.提交问题)
              Text("⌘↵")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1.5)
                .background(.foreground.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
          }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(!hasInput)
        } else {
          Button(AtlasL10n.Canvas.连接模型) { s.openSettings(.models) }
            .buttonStyle(PaperButton(primary: !hasInput, compact: true))
          Spacer()
          Button { withSavedQuestion(keepQuestion) } label: {
            HStack(spacing: 6) {
              Text(AtlasL10n.Canvas.只保存问题)
              if hasInput {
                Text("⌘↵")
                  .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                  .padding(.horizontal, 4.5)
                  .padding(.vertical, 1.5)
                  .background(.foreground.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
              }
            }
          }
          .buttonStyle(PaperButton(primary: hasInput, compact: true))
          .disabled(!hasInput)
        }
      }
      PaperRule(opacity: 0.25)
      Button(action: s.exploreStarterAtlas) {
        Label(AtlasL10n.Navigation.exploreStarter, systemImage: "map")
      }.buttonStyle(PaperButton(compact: true))
      HStack(spacing: 6) {
        Button(action: { chooseMaterial() }) {
          Label(AtlasL10n.Canvas.导入文件, systemImage: "doc.badge.plus")
        }
        Button(action: importChat) {
          Label(AtlasL10n.Canvas.导入旧聊天, systemImage: "tray.and.arrow.down")
        }
        Button(action: { createWriting(.markdown) }) {
          Label(AtlasL10n.Navigation.新卡片, systemImage: "square.and.pencil")
        }
        Spacer(minLength: 4)
        Button(AtlasL10n.BoardTemplates.start, action: s.openBoardTemplatePicker)
          .foregroundStyle(AtlasPalette.umber)
      }
      .buttonStyle(AtlasChipButtonStyle())
    }
    .padding(24)
    .frame(width: min(560, max(320, canvasSize.width - 36)))
    .atlasGlassCard(cornerRadius: 22)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  @ViewBuilder var canvasNotice: some View {
    if awaitingComposition {
      Text(AtlasL10n.Canvas.结束输入后再收起).font(.caption)
        .padding(8).paperSheet(cornerRadius: 8).padding(12)
    } else if let atlasJumpNotice {
      Text(atlasJumpNotice).font(.caption).lineLimit(2)
        .padding(8).paperSheet(cornerRadius: 8, elevated: true).padding(12)
        .accessibilityIdentifier("canvas.atlas-jump.notice")
        .task(id: atlasJumpNotice) {
          try? await Task.sleep(for: .seconds(4))
          if !Task.isCancelled { self.atlasJumpNotice = nil }
        }
    } else if let actionNotice {
      Text(actionNotice).font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 6)
        .paperSheet(cornerRadius: 9, elevated: true).padding(12)
        .task(id: actionNotice) {
          try? await Task.sleep(for: .seconds(4))
          if !Task.isCancelled { self.actionNotice = nil }
        }
    } else if let undoNotice {
      HStack(spacing: 8) {
        Text(undoNotice.title)
        Button(AtlasL10n.Canvas.撤销Z) {
          withAnimation(AtlasMotion.layout(reduceMotion)) {
            update { try store.replayMapEdit(redo: false, expectedBatchID: undoNotice.batch) }
            self.undoNotice = nil
          }
        }.buttonStyle(AtlasChipButtonStyle()).fixedSize()
      }
      .fixedSize().font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 6)
      .paperSheet(cornerRadius: 9, elevated: true).padding(12)
      .task(id: undoNotice.batch) {
        try? await Task.sleep(for: .seconds(3))
        if !Task.isCancelled { self.undoNotice = nil }
      }
    } else if let movedBatch {
      HStack(spacing: 8) {
        Circle().fill(AtlasPalette.gold.opacity(0.85)).frame(width: 5.5, height: 5.5)
        Text(AtlasL10n.Canvas.已移动卡片).font(.system(size: 12)).foregroundStyle(AtlasPalette.ink)
        Button(AtlasL10n.Canvas.撤销移动Z) {
          withAnimation(AtlasMotion.layout(reduceMotion)) {
            update { try store.replayMapEdit(redo: false, expectedBatchID: movedBatch) }
          }
        }.buttonStyle(PaperButton(compact: true))
      }
      .padding(.horizontal, 12).padding(.vertical, 7).paperSheet(cornerRadius: 9, elevated: true).padding(12)
      .transition(AtlasMotion.surfaceTransition(reduceMotion))
      .task(id: movedBatch) {
        try? await Task.sleep(for: .seconds(8))
        if !Task.isCancelled && self.movedBatch == movedBatch {
          withAnimation(AtlasMotion.surface(reduceMotion)) { self.movedBatch = nil }
        }
      }
    } else if let id = appliedLayout {
      Button(AtlasL10n.Canvas.撤回这次排布) {
        withAnimation(AtlasMotion.layout(reduceMotion)) {
          s.perform { _ = try store.undoOrganization(id); appliedLayout = nil; update() }
        }
      }
        .buttonStyle(PaperButton(compact: true))
        .padding(12)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
    } else if let back = changedOrigin {
      Button(entries.contains { $0.id == back.entry.id } ? AtlasL10n.Canvas.查看提问的新位置 : AtlasL10n.Canvas.查看当时的问答) {
        changedOrigin = nil
        if let entrance = entries.first(where: { $0.id == back.entry.id }) {
          openOnMap(entrance.target, preferred: entrance.id, center: true)
        } else {
          openReader(.task(back.runID))
        }
      }
      .buttonStyle(PaperButton(compact: true)).padding(12)
    } else if let pasteNotice {
      Text(pasteNotice).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 12).padding(.vertical, 7).paperSheet(cornerRadius: 8).padding(12).allowsHitTesting(false)
        .transition(AtlasMotion.surfaceTransition(reduceMotion))
        .task(id: pasteNotice) {
          try? await Task.sleep(for: .seconds(2))
          if !Task.isCancelled {
            withAnimation(AtlasMotion.surface(reduceMotion)) { self.pasteNotice = nil }
          }
        }
    }
  }

  // MARK: - Clipboard and dropped materials

  struct UndoNotice {
    let title: String
    let batch: String
  }

  func showUndoNotice(_ title: String) {
    if let batch = try? store.latestCanvasEditID() { undoNotice = .init(title: title, batch: batch) }
  }

  func recordMove(_ move: (String) throws -> Void) {
    let batch = UUID().uuidString
    update {
      try move(batch)
      withAnimation(AtlasMotion.surface(reduceMotion)) {
        movedBatch = batch
      }
    }
  }

  func entranceReference(_ entry: MapEntry) throws -> CanvasReference {
    let pin: String?
    if entry.kind == "turn" {
      pin = entry.id == locatedEntryID ? taskRunID ?? shownRuns[entry.id] : shownRuns[entry.id]
    } else if item(entry) != nil {
      pin = try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(entry.id))?.pinnedVersion
    } else { pin = pinnedPDFs[entry.id]?.versionID }
    return CanvasReference(entry: entry, pin: pin)
  }

  private func copiedGroup() throws -> CanvasPasteboard? {
    guard selectedRegions.count == 1, let id = selectedRegions.first, let root = regionTree.regions[id] else { return nil }
    var subtree = [root], cursor = 0
    while cursor < subtree.count {
      subtree += regions.filter { $0.parentID == subtree[cursor].id }
      cursor += 1
    }
    let ids = Set(subtree.map(\.id))
    let members = entries.filter { $0.regionID.map(ids.contains) == true }
    return try CanvasPasteboard(workspace: store.workspaceID, references: members.map(entranceReference), regions: subtree)
  }

  private func duplicateSelection() -> Bool {
    if hasSketchSelection { duplicateClassroomSelection(source: .shortcut); return true }
    guard !chosen.isEmpty && selectedRegions.isEmpty || selectedRegions.count == 1 else { return false }
    s.perform {
      let objects = try copiedGroup() ?? CanvasPasteboard(workspace: store.workspaceID, references: chosen.map(entranceReference))
      let origin = objects.regions?.first?.frame.origin ?? CGPoint(x: chosen.first?.x ?? 0, y: chosen.first?.y ?? 0)
      try installObjects(objects, at: CGPoint(x: origin.x + 28, y: origin.y + 28), duplicate: true)
    }
    return true
  }

  private func copySelectedEntrances() {
    if hasSketchSelection {
      if copySketchSelection() { track(.copy, .shortcut) }
      return
    }
    if !selectedRegions.isEmpty {
      s.perform { if let group = try copiedGroup() { try group.write(text: group.regions?.first?.title ?? "", to: clipboard) } }
      return
    }
    guard selectedRegions.isEmpty, !chosen.isEmpty else { return }
    s.perform {
      var references: [CanvasReference] = []
      var texts: [String] = []
      for entry in chosen {
        let reference = try entranceReference(entry)
        let text: String
        if let run = run(entry) {
          text = [run.question, run.answer].filter { !$0.isEmpty }.joined(separator: "\n\n")
        } else if let file = file(entry) {
          let pdf = try? store.readablePDF(store.pdf(versionID: file.versionID))
          let body = pdf?.allowsCopying == true ? pdf?.string : nil
          text = [file.title, body].compactMap { $0 }.joined(separator: "\n\n")
        } else if let writing = item(entry) {
          let live = try store.writing(id: writing.id)
          if reference.pin == nil, let draft = live.draft {
            text = draft
          } else if let version = reference.pin ?? live.currentVersionID {
            guard let source = try store.writingVersions(live).first(where: { $0.id == version }) else {
              throw AtlasStoreError.invalid(AtlasL10n.Canvas.找不到要复制的正文版本)
            }
            text = source.body
          } else { text = live.displayTitle }
        } else {
          text = webPages[entry.target]?.body ?? projections[entry.target]?.body ?? title(entry)
        }
        references.append(reference)
        texts.append(text.isEmpty ? title(entry) : text)
      }
      try CanvasPasteboard(workspace: store.workspaceID, references: references)
        .write(text: texts.joined(separator: "\n\n"), to: clipboard)
    }
  }

  func installObjects(_ objects: CanvasPasteboard, at origin: CGPoint, duplicate: Bool = false, exact: Bool = false) throws {
    let result = try store.pasteCanvasObjects(objects.references, regions: objects.regions ?? [], at: origin, duplicate: duplicate, exact: exact)
    let pins = try store.readViewState([String: String].self, key: "map.pdf-versions") ?? [:]
    pinnedPDFs = pins.compactMapValues { try? store.pdfInfo(versionID: $0) }
    shownRuns = try store.readViewState([String: String].self, key: "map.shown-runs") ?? [:]
    update()
    selection = result.regions.isEmpty ? result.cards : []
    selectedRegions = Set(result.regions)
    if !duplicate { pasteNotice = AtlasL10n.Canvas.已添加引用卡片 }
  }

  private func pasteOnCanvas() {
    if clipboard.availableType(from: [SketchClipboard.type]) != nil {
      if pasteSketchSelection() { track(.paste, .shortcut) }
      return
    }
    guard let input = CanvasPasteboard.input(from: clipboard, workspace: store.workspaceID) else { return }
    let surface = coordinates.surface
    let pointer = surface.flatMap { view in
      view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    }
    let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
    let anchor = worldPoint(pointer.flatMap { CGRect(origin: .zero, size: canvasSize).contains($0) ? $0 : nil } ?? center)
    pasteStep = lastPasteAnchor == anchor ? pasteStep + 1 : 0
    lastPasteAnchor = anchor
    let offset = CGFloat(pasteStep) * 22
    let origin = CGPoint(x: anchor.x + offset, y: anchor.y + offset)
    s.perform {
      switch input {
      case .objects(let payload): try installObjects(payload, at: origin, exact: true)
      case .image(let data): try installBoardImage(BoardImage.decode(data), at: origin, exact: true)
      case .file(let url): addFile(url, at: origin)
      case .mediaFiles(let urls): try installBoardMedia(urls, at: origin, exact: true)
      case .bookmark(let url): try installBookmark(url, at: origin)
      case .text(let text):
        let entry = try store.addBoardNote(at: origin, body: text, exact: true)
        update()
        select(entry)
        focusLayout()
      case .foreignText(let text):
        let writing = try store.createWriting(.markdown, canvasOrigin: origin, initialText: text)
        openOnMap(writing.id)
      }
    }
  }

  func materialOrigin() -> CGPoint {
    // Pick a visible spot with the smallest overlap. Existing objects keep their world coordinates.
    let width = 400 * camera.zoom, height = 340 * camera.zoom
    let xs = [0.0, 0.5, 1.0].map { 16 + $0 * max(0, canvasSize.width - width - 32) }
    let ys = [0.0, 0.5, 1.0].map { 62 + $0 * max(0, canvasSize.height - height - 78) }
    let occupied = entries.filter { regionTree.collapsedOwner(of: $0.regionID) == nil }.map(frame)
      + regions.filter { $0.parentID == nil }.map(regionFrame)
    var best = CGPoint(x: xs[0], y: ys[0])
    var leastOverlap = CGFloat.infinity
    for y in ys {
      for x in xs {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let overlap = occupied.reduce(CGFloat.zero) { sum, other in
          let covered = rect.intersection(other)
          return sum + (covered.isNull ? 0 : covered.width * covered.height)
        }
        if overlap < leastOverlap { best = rect.origin; leastOverlap = overlap }
      }
    }
    return available(at: CGPoint(x: (best.x - camera.x) / camera.zoom, y: (best.y - camera.y) / camera.zoom), size: CGSize(width: 400, height: 340))
  }

  private func installBookmark(_ url: URL, at point: CGPoint) throws {
    let project = store
    let bookmark = try project.addBookmark(url, at: point)
    update()
    select(bookmark.entry)
    focusLayout()
    let session = bookmarkSession
    Task {
      let saved = await Task.detached(priority: .utility) {
        guard let metadata = await BoardBookmark.metadata(for: url, session: session) else { return false }
        do { try project.finishBookmark(bookmark, metadata: metadata); return true } catch { return false }
      }.value
      if saved { await refreshBoardCardWhenIdle(bookmark.entry, in: project) }
    }
  }

  func chooseMaterial(imagesOnly: Bool = false) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = (imagesOnly ? BoardImage.extensions : BoardImportedDocument.extensions.union(BoardImage.extensions).union(BoardMediaDescriptor.extensions))
      .sorted().compactMap { UTType(filenameExtension: $0) }
    panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    addFiles(panel.urls)
  }

  func addFiles(_ urls: [URL], at origin: CGPoint? = nil) {
    let media = urls.filter(CanvasPasteboard.isMediaFile)
    if !media.isEmpty {
      s.perform { try installBoardMedia(media, at: origin ?? materialOrigin(), exact: origin != nil) }
    }
    for (index, url) in urls.filter({ !CanvasPasteboard.isMediaFile($0) }).enumerated() {
      let offset = CGFloat(index + (media.isEmpty ? 0 : 1)) * 22
      addFile(url, at: origin.map { CGPoint(x: $0.x + offset, y: $0.y + offset) })
    }
  }

  private func installBoardMedia(_ urls: [URL], at origin: CGPoint, exact: Bool) throws {
    let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
    let added = try store.addBoardMediaFiles(urls, at: origin, exact: exact)
    update()
    if let entry = added.last { select(entry) }
    focusLayout()
    showUndoNotice(AtlasL10n.Media.imported)
  }

  func addFile(_ url: URL, at dropPoint: CGPoint? = nil) {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let ext = url.pathExtension.lowercased()
    let origin = dropPoint ?? materialOrigin()
    if !url.isFileURL || ext == "webloc" {
      s.perform {
        var address = url.absoluteString
        if url.isFileURL {
          let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
          address = (plist as? [String: Any])?["URL"] as? String ?? ""
        }
        guard let web = BoardBookmark.address(address) else {
          throw AtlasStoreError.invalid(AtlasL10n.Craft.invalidBookmark)
        }
        try installBookmark(web, at: origin)
      }
    } else if ext == "pdf" {
      s.importPDF(at: url, canvasOrigin: nil, canvasPlacement: { file, pdf in
        if pdf.pageCount == 1 {
          var page = try store.canvasPage(file, document: pdf, index: 0, at: origin)
          let position = available(at: origin, size: reserved(page).size)
          page.x = position.x
          page.y = position.y
          return page
        }
        return store.canvasBook(file, at: available(at: origin, size: CGSize(width: 400, height: 340)))
      }) { file in
        update()
        if let entrance = entries.first(where: { $0.target == file.id }) {
          select(entrance)
          focusedReader = entrance.id
          revealModule(reserved(entrance))
        }
        showUndoNotice(AtlasL10n.Canvas.已导入PDF)
      }
    } else {
      s.perform {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if BoardImage.extensions.contains(ext) {
          try installBoardImage(BoardImage.decode(data, extensionHint: ext), at: origin, exact: dropPoint != nil)
        } else {
          let document = try BoardImportedDocument.decode(data, filename: url.lastPathComponent)
          if ["mmd", "mermaid"].contains(ext) {
            let entry = try store.addBoardDiagram(document.markdown, at: origin)
            update()
            select(entry)
          } else {
            let page = try WrittenMarkdown.parse(document.markdown)
            let item = try store.importBoardDocument(from: url, original: data, document: document,
              blocks: page.blocks.map(\.content), canvasOrigin: origin)
            update()
            if let entrance = entries.first(where: { $0.target == item.id }) {
              select(entrance)
              focusedReader = entrance.id
              revealModule(reserved(entrance))
            }
          }
        }
      }
    }
  }

  func consumePageRequest() {
    guard let request = s.pageToPlace, canvasSize.width > 0, map != nil else { return }
    s.pageToPlace = nil
    if let index = request.index { putPages(request.file, indices: [index]) }
    else { placePDF(request.file) }
  }

  private func placePDF(_ file: AtlasPDF, near: CGPoint? = nil) {
    s.perform {
      let document = try store.readablePDF(file)
      putPages(file, indices: document.pageCount == 1 ? [0] : [], near: near)
    }
  }

  func putPages(_ file: AtlasPDF, indices: [Int], near: CGPoint? = nil) {
    s.perform {
      var point = near ?? materialOrigin()
      var result = [MapEntry]()
      var obstacles = entries.map(reserved) + drafts.map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: CanvasFootprint.question) }
      for index in indices {
        var entry = try store.canvasPage(file, index: index, at: point)
        let size = reserved(entry).size
        point = CanvasFootprint.available(near: point, size: size, obstacles: obstacles, viewport: canvasSize)
        entry.x = point.x; entry.y = point.y
        obstacles.append(reserved(entry)); result.append(entry)
        point.x += size.width + CanvasFootprint.columnGap
      }
      if indices.isEmpty { result = [store.canvasBook(file, at: available(at: point, size: CGSize(width: 400, height: 340)))] }
      try store.putCanvasEntries(result)
      update()
      if let first = result.first {
        select(first)
        focusedReader = first.id
        revealModule(result.reduce(.null) { $0.union(reserved($1)) })
      }
    }
  }

  func createWriting(_ kind: WritingKind, at origin: CGPoint? = nil) {
    s.perform {
      let point = available(at: origin ?? materialOrigin(), size: CGSize(width: 400, height: 340))
      let item = try store.createWriting(kind, canvasOrigin: point)
      openOnMap(item.id)
      if let entry = entries.first(where: { $0.target == item.id }) { editorFocus.returningTo = entry.id }
    }
  }

  private func installBoardImage(_ image: BoardImage, at point: CGPoint, exact: Bool = false) throws {
    let entry = try store.addBoardImage(image, at: point, exact: exact)
    update()
    select(entry)
    if !exact && !blackboard.zoomLocked { revealWork(reserved(entry)) }
    focusLayout()
    recognizeBoardImage(entry, supplied: image)
  }

  /// Metadata and OCR may arrive during a trackpad gesture. Publish just the changed
  /// card after the presentation camera settles, keeping the mounted scene intact.
  @MainActor private func refreshBoardCardWhenIdle(_ entry: MapEntry, in project: AtlasStore) async {
    while project.sharesWorkspace(with: s.store), s.store?.canvasID == project.canvasID {
      if !gestureCamera.moving && !gestureCamera.needsSave && gestureCamera.frozenReaders == nil
          && !cameraGlide.isRunning && drag == .zero && regionDrag == .zero && !holdingSpace {
        if let card = try? project.boardCard(target: entry.target), boardCards[entry.target] != card {
          boardCards[entry.target] = card
        }
        return
      }
      do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
    }
  }

  func recognizeBoardImage(_ entry: MapEntry, supplied: BoardImage? = nil) {
    Task { @MainActor in
      do {
        let project = store
        let text = try await BoardOCRQueue.shared.recognize(entry, image: supplied, store: project)
        guard !text.isEmpty else { return }
        try project.saveBoardOCR(text, for: entry)
        await refreshBoardCardWhenIdle(entry, in: project)
      } catch {
        // Recognition does not affect the imported image.
      }
    }
  }

  private func addOutline(_ entry: MapEntry, child: Bool) {
    s.perform {
      let next = try store.addBoardChild(of: entry, asChild: child)
      update()
      revealThreadEntrance(next.id)
      select(next)
      focusedReader = next.id
      revealWork(reserved(next))
      boardDetail = .init(entry: next, editing: true)
    }
  }

  @ViewBuilder func boardActions(_ entry: MapEntry) -> some View {
    if boardSourceChoice(entry) != nil {
      Button(entry.board?.presentation == .imageCard ? AtlasL10n.Canvas.从截图展开画板 : AtlasL10n.Canvas.展开为设计画板) { chooseBoardSource(entry) }
      Button(AtlasL10n.Canvas.同步更新画板) { chooseBoardSource(entry, sync: true) }
    }
    if let meta = entry.board, let content = boardCards[entry.target] {
      if meta.presentation == .imageCard {
        if meta.imageAsset != nil {
          Button(AtlasL10n.Lightbox.open) { openBoardImage(entry, title: content.title) }
        }
        Button(AtlasL10n.Lightbox.editDetail) { boardDetail = .init(entry: entry, editing: true) }
      } else {
        Button(AtlasL10n.Canvas.编辑2(AtlasL10n.Canvas.条目)) { boardDetail = .init(entry: entry, editing: true) }
      }
      if meta.anchor != nil { Button(AtlasL10n.Canvas.查看原文) { openBoardSource(entry) } }
      if meta.presentation == .imageCard && content.ocr == nil {
        Button(AtlasL10n.Canvas.识别图片文字) { recognizeBoardImage(entry) }
      }
      Menu(AtlasL10n.Canvas.标签) {
        ForEach(BoardTag.presets, id: \.name) { tag in
          let applied = meta.tags.contains { $0.name == tag.name }
          Button(applied ? AtlasL10n.Canvas.移除2(tag.displayName) : tag.displayName) {
            let next = applied ? meta.tags.filter { $0.name != tag.name } : meta.tags + [tag]
            update { try store.editBoardCard(entry, title: content.title, body: content.body, tags: next) }
          }.disabled(!applied && meta.tags.count >= 12)
        }
        Button(AtlasL10n.Canvas.编辑标签) { boardDetail = .init(entry: entry, editing: true) }
      }
      if meta.presentation == .compactNode {
        Button(AtlasL10n.Canvas.添加子条目) { addOutline(entry, child: true) }
        Button(AtlasL10n.Canvas.添加同级条目) { addOutline(entry, child: false) }
        Button(AtlasL10n.Canvas.聚焦当前脉络) { setThreadFocus(entry.id) }
        if threads.hasChildren(entry.id) {
          Button(foldedThreads.contains(entry.id) ? AtlasL10n.Canvas.展开子树 : AtlasL10n.Canvas.折叠子树) { toggleBranchFold(entry) }
        }
      }
      if canBranch(entry) { Button(AtlasL10n.Canvas.追问2) { branchFromCard(entry) } }
    }
  }

  // MARK: - Questions

  struct DraftMarkdownSource {
    let label: String
    let version: String
    let selection: [WritingSelection]?
  }

  enum InputState { case empty, whitespace, content }

  var collecting: Bool { collectingFor != nil && collectingFor == question?.id }

  func addMaterial(_ material: CanvasMaterial) {
    guard collecting else { return }
    withSavedQuestion { current in
      question = try store.addCanvasMaterial(material, to: current)
      collectingFor = nil
      questionFocus = UUID()
      drafts = try store.canvasDrafts()
    }
  }

  func compose(
    at point: CGPoint? = nil, from entry: MapEntry? = nil, anchor: PDFAnchor? = nil,
    excerpt: AnswerExcerpt? = nil, reference: String? = nil, relationVersion: String? = nil,
    markdown: (version: String, selection: [WritingSelection])? = nil, wholeAnswer: String? = nil,
    wholeCard: Bool = false, initialText: String = "", regionOverride: String? = nil
  ) {
    returnToFocusedAnswer = nil
    if collecting {
      if let anchor { addMaterial(.pdf(anchor)) }
      else if let excerpt { addMaterial(.answer(excerpt)) }
      else if let markdown { addMaterial(.markdown(version: markdown.version, selection: markdown.selection)) }
      else { s.error = AtlasL10n.Canvas.请在PDF }
      return
    }
    let viewPoint = point ?? CGPoint(x: canvasSize.width * 0.40, y: canvasSize.height * 0.28)
    let world = CGPoint(x: (viewPoint.x - camera.x) / camera.zoom, y: (viewPoint.y - camera.y) / camera.zoom)
    let start = world
    let next: CGPoint
    if let entry {
      let source = reserved(entry)
      next = CanvasFootprint.nearSource(source, size: CanvasFootprint.question,
        obstacles: entries.map(reserved) + drafts.map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: CanvasFootprint.question) })
    } else {
      next = available(at: start, size: CanvasFootprint.question)
    }
    inspected = nil
    s.perform {
      try s.canvasQuestionBuffer.flush()
      let selectedRegion = regionOverride ?? (selectedRegions.count == 1 ? selectedRegions.first : nil)
      let destination: String?
      if let entry {
        destination = entry.regionID ?? selectedRegion
      } else if let point {
        // Region interiors pass through to MapSurface. Use the visible drawing order at the click.
        destination = regions.reversed().first {
          !$0.collapsed && !regionTree.hides($0) && regionFrame($0).contains(point)
        }?.id
      } else {
        destination = selectedRegion
      }
      let new = try store.beginCanvasQuestion(
        x: next.x, y: next.y, text: initialText, sourcePlacementID: entry?.id, regionID: destination, anchor: anchor,
        excerpt: excerpt, reference: reference, relationVersion: relationVersion, wholeAnswer: wholeAnswer, markdown: markdown,
        automaticBranchPlacement: entry != nil)
      var destinationCamera = camera
      if camera.overview { destinationCamera.zoom = max(0.85, camera.zoom) }
      destinationCamera.overview = false
      let pose = CameraPose(x: camera.x, y: camera.y, zoom: camera.zoom)
        .revealingComposer(at: next, in: canvasSize, height: wholeCard ? max(composerHeight, 300) : composerHeight, zoom: destinationCamera.zoom)
      destinationCamera.x = pose.x
      destinationCamera.y = pose.y
      if let entry {
        twoShot(from: entry, to: CGRect(origin: next, size: CanvasFootprint.question), composer: true)
      } else {
        glideCamera(to: destinationCamera)
      }
      wholeCardDraftID = wholeCard ? new.id : nil
      question = new
      questionFocus = UUID()
      drafts = try store.canvasDrafts()
    }
  }

  private func changeTopic(_ draft: CanvasQuestionDraft, _ topic: String?) {
    withSavedQuestion { current in
      question = try store.setCanvasTopic(current, topicID: topic)
      drafts = try store.canvasDrafts()
    }
  }

  func flushQuestion() { s.perform { try s.canvasQuestionBuffer.flush() } }

  private func stageQuestion(_ text: String) {
    if question == nil, pendingInput == nil {
      camera.overview = false
      camera.zoom = max(1, camera.zoom)
    }
    let state: InputState = text.isEmpty ? .empty :
      (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .whitespace : .content)
    if pendingInput != state { pendingInput = state }
    s.canvasQuestionBuffer.stage(text, write: { value in
      let saved: CanvasQuestionDraft
      if let base = question {
        saved = try store.editCanvasQuestion(base, text: value)
      } else {
        let origin = CGPoint(x: ((canvasSize.width-CanvasFootprint.question.width)/2-camera.x)/camera.zoom,
          y: ((canvasSize.height-CanvasFootprint.question.height)/2-camera.y)/camera.zoom)
        saved = try store.beginCanvasQuestion(x: origin.x, y: origin.y, text: value)
      }
      recordQuestion(saved)
      pendingInput = nil
    }, failure: { s.error = $0.localizedDescription })
  }

  func withSavedQuestion(_ action: (CanvasQuestionDraft) throws -> Void) {
    s.perform {
      try s.canvasQuestionBuffer.flush()
      if let question { try action(question) }
    }
  }

  private func recordQuestion(_ saved: CanvasQuestionDraft) {
    question = saved
    // Only this draft changed. Keep it at the front of the menu without fetching every draft.
    if drafts.first?.id == saved.id { drafts[0] = saved }
    else {
      drafts.removeAll { $0.id == saved.id }
      drafts.insert(saved, at: 0)
    }
  }

  private func keepQuestion(_ draft: CanvasQuestionDraft) {
    var placement: String?
    update {
      let saved = try store.keepCanvasQuestion(draft)
      question = nil
      collectingFor = nil
      drafts = try store.canvasDrafts()
      placement = "map.content." + saved.id
      selection = ["map.content." + saved.id]
    }
    if let placement {
      followUpLaunched(from: draft.sourcePlacementID, to: placement)
      selection = [placement]
      focusedReader = placement
      if let source = entries.first(where: { $0.id == draft.sourcePlacementID }),
        let child = entries.first(where: { $0.id == placement }) {
        twoShot(from: source, to: reserved(child))
        triggerBranchDrawIn(targetID: child.id)
      }
    }
  }

  func composerOrigin(_ draft: CanvasQuestionDraft, in pane: CGSize) -> CGPoint {
    let view = pendingGlideTarget ?? camera
    let origin = CGPoint(x: view.x + draft.x * view.zoom, y: view.y + draft.y * view.zoom)
    let width = CameraPose.composerWidth(in: pane)
    let paper = CGRect(origin: origin, size: CGSize(width: width, height: composerHeight))
    guard paper.intersects(CGRect(origin: .zero, size: pane)) else { return origin }
    return CGPoint(x: min(max(12, origin.x), max(12, pane.width - width - 12)),
                   y: min(max(12, origin.y), max(12, pane.height - composerHeight - 52)))
  }

  private func draftSourceLabel(_ text: String) -> some View {
    Label(text, systemImage: "text.quote")
      .font(.system(size: 11.5))
      .foregroundStyle(AtlasPalette.umber)
      .lineLimit(1)
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(AtlasPalette.paperInset.opacity(0.78), in: RoundedRectangle(cornerRadius: 6))
      .help(text)
  }

  func questionPanel(_ draft: CanvasQuestionDraft) -> some View {
    let input = s.canvasQuestionBuffer.text ?? draft.text
    let topicTitle = draft.topicID.flatMap { id in map?.topics.first { $0.id == id }?.title } ?? AtlasL10n.Canvas.未归类
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        TaskCompanion(pose: .exploring)
        VStack(alignment: .leading, spacing: 2) {
          Text(draft.citations.isEmpty ? (draft.referenceID == nil ? AtlasL10n.Canvas.独立提问 : AtlasL10n.Canvas.继续探索) : AtlasL10n.Canvas.结合材料提问)
            .font(AtlasTypeface.reading.font(17).weight(.medium))
          Menu {
            Button(AtlasL10n.Canvas.未归类) { changeTopic(draft, nil) }
            ForEach(map?.topics ?? []) { topic in
              Button(topic.title) { changeTopic(draft, topic.id) }
            }
          } label: {
            HStack(spacing: 4) {
              Text(AtlasL10n.Groups.分组).foregroundStyle(AtlasPalette.umber)
              Text(topicTitle).lineLimit(1)
              Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium))
            }
            .font(.system(size: 11))
          }
          .menuStyle(.button)
          .menuIndicator(.hidden)
          .buttonStyle(.plain)
          .accessibilityLabel(topicTitle)
          .help(AtlasL10n.Groups.放入分组)
        }
        Spacer()
        Button(AtlasL10n.Canvas.收起) { withSavedQuestion { _ in question = nil } }
          .buttonStyle(AtlasChipButtonStyle())
          .keyboardShortcut(.cancelAction)
      }
      if let pdf = draftWholePDF {
        let detail = draft.quote?.isEmpty == false ? AtlasL10n.Canvas.整份文档2 : AtlasL10n.Canvas.仅引用版本
        draftSourceLabel(AtlasL10n.Canvas.引自(pdf.title, String(pdf.ordinal), detail))
      }
      if let draftMarkdownSource {
        draftSourceLabel(draftMarkdownSource.label)
      }
      if wholeCardDraftID == draft.id, let sourceID = draft.sourcePlacementID,
        let source = entries.first(where: { $0.id == sourceID })
      {
        draftSourceLabel(AtlasL10n.Canvas.quotedFrom(title(source)))
      } else if let quote = draft.quote, !quote.isEmpty {
        AtlasQuoteCallout(text: quote)
          .textSelection(.enabled)
      }
      if let draftRelation {
        Button(AtlasL10n.Canvas.本次引用) { s.relationSource = draftRelation }
          .buttonStyle(AtlasChipButtonStyle(emphasized: true))
      }
      HStack(spacing: 6) {
        let citationAction = waitingForQuestionInput ? AtlasL10n.Canvas.确认候选文字后添加 : AtlasL10n.Canvas.添加引用材料
        Button {
          if let field = coordinates.surface?.window?.firstResponder as? QuestionText, field.hasMarkedText() {
            waitingForQuestionInput = true
            field.afterComposition = { text in
              waitingForQuestionInput = false
              withSavedQuestion { current in
                guard current.id == draft.id else { return }
                if current.text != text { question = try store.editCanvasQuestion(current, text: text) }
                collectingFor = draft.id
              }
            }
          } else { collectingFor = draft.id }
        } label: {
          Label(citationAction, systemImage: "paperclip")
        }
        .buttonStyle(PaperButton(compact: true))
        if !draft.citations.isEmpty {
          Button(AtlasL10n.Canvas.查看材料(String(draft.citations.count))) { showsDraftCitations = true }
            .buttonStyle(AtlasChipButtonStyle(emphasized: true))
        }
      }
      if draft.sourcePlacementID != nil {
        CanvasFollowUpChips(defaults: s.defaults) { word in
          let append: (String) -> Void = { current in
            guard question?.id == draft.id else { return }
            stageQuestion(QuickFollowUps.appending(word, to: current))
            questionFocus = UUID()
          }
          if let field = coordinates.surface?.window?.firstResponder as? QuestionText, field.hasMarkedText() {
            field.afterComposition = append
          } else { append(s.canvasQuestionBuffer.text ?? question?.text ?? input) }
        }
      }
      ZStack(alignment: .topLeading) {
        if input.isEmpty {
          Text(AtlasL10n.Canvas.写下你的追问)
            .font(.system(size: 14.5))
            .foregroundStyle(AtlasPalette.umber.opacity(0.55))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .allowsHitTesting(false)
        }
        Composer(
          value: input, focusRequest: questionFocus, blur: flushQuestion,
          changed: stageQuestion, send: { withSavedQuestion { s.send(canvas: $0) } }
        ).id(draft.id)
      }
      .frame(height: 76)
      .background(AtlasPalette.paperInset.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.8)
      }
      if s.profile == nil && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Text(AtlasL10n.Canvas.草稿已保存)
          .opacity(pendingInput == nil ? 1 : 0)
          .font(.system(size: 11))
          .foregroundStyle(AtlasPalette.umber)
      }
      HStack {
        Button(AtlasL10n.Canvas.丢弃草稿) {
          let hasContent = !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !draft.citations.isEmpty
            || draft.quote?.isEmpty == false
          if hasContent {
            withSavedQuestion { confirmingDiscardDraft = $0 }
          } else {
            withSavedQuestion { saved in
              try store.discardCanvasDraft(saved)
              question = nil
              drafts = try store.canvasDrafts()
            }
          }
        }
        .buttonStyle(AtlasChipButtonStyle())
        Spacer()
        Button(AtlasL10n.Canvas.只保存问题) { withSavedQuestion(keepQuestion) }
          .buttonStyle(AtlasChipButtonStyle()).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button(s.profile == nil ? AtlasL10n.Canvas.连接模型 : AtlasL10n.Canvas.提交问题) { withSavedQuestion { s.send(canvas: $0) } }
          .buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(16)
    .frame(width: CameraPose.composerWidth(in: canvasSize))
    .paperSheet(cornerRadius: 14, elevated: true)
    .alert(
      AtlasL10n.Canvas.丢弃这条草稿,
      isPresented: Binding(get: { confirmingDiscardDraft != nil }, set: { if !$0 { confirmingDiscardDraft = nil } }),
      presenting: confirmingDiscardDraft
    ) { target in
      Button(AtlasL10n.Canvas.丢弃草稿, role: .destructive) {
        s.perform {
          try store.discardCanvasDraft(target)
          if question?.id == target.id { question = nil }
          drafts = try store.canvasDrafts()
        }
      }
      Button(AtlasL10n.Canvas.继续编辑, role: .cancel) {}
    } message: { _ in
      Text(AtlasL10n.Feedback.放弃后将清空当前问题和引用)
    }
  }
}

extension MapOverview {
  func consumeDailyJournal() {
    guard isVisible, s.dailyJournalRequest != nil, s.store === store else { return }
    s.dailyJournalRequest = nil
    s.perform {
      let now = Date.now
      let notes = try GlobalInboxTimeline.notes(in: s.inbox.store.list(), onDayKey: DailyJournalBuilder.title(for: now))
      let center = worldPoint(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
      let journal = try store.openOrCreateDailyJournal(date: now, captures: notes,
        isChinese: !AtlasL10n.language.hasPrefix("en"), at: center)
      clearNeighborhood()
      update()
      focusStudioCard(journal.entry.id)
    }
  }

  func clearNeighborhood() {
    neighborhoodRootID = nil
    neighborhood = nil
  }

  func toggleNeighborhood() {
    guard selection.count == 1, let id = selection.first, id != neighborhoodRootID else {
      clearNeighborhood()
      return
    }
    focusNeighborhood(id)
  }

  func focusNeighborhood(_ id: String) {
    guard allowsCardStudio, canUseSpotlight else { return }
    closeSpotlight()
    if gestureCamera.usingBoardTiles { settleGestureCamera() }
    neighborhoodRootID = id
    neighborhoodDepth = 1
    refreshNeighborhood()
    focusLayout()
  }

  func refreshNeighborhood() {
    guard let root = neighborhoodRootID else { return }
    guard let map, entries.contains(where: { $0.id == root }) else { clearNeighborhood(); return }
    neighborhood = BoardNeighborhood.compute(rootID: root, depth: neighborhoodDepth, entries: entries,
      edges: map.edges.filter { $0.relationKind != nil }, endpoints: endpoint, titles: title,
      wikiLinksByCard: connections?.wikiLinksByCard ?? [:], canvasID: store.canvasID)
  }

  func neighborhoodPill(_ result: BoardNeighborhoodResult) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(AtlasPalette.gold)
      Text(result.nodes.first?.title ?? "").lineLimit(1).frame(maxWidth: 180, alignment: .leading)
      Text("\(result.includedIDs.count - 1)").monospacedDigit().foregroundStyle(AtlasPalette.umber)
      Button(neighborhoodDepth == 1 ? AtlasL10n.Exploration.one : AtlasL10n.Exploration.two) {
        neighborhoodDepth = neighborhoodDepth == 1 ? 2 : 1
        refreshNeighborhood()
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: true))
      .accessibilityIdentifier("canvas.neighborhood.depth")
      if result.includedIDs.count >= 2 {
        Button {
          clearNeighborhood()
          synthesize(.analogy, sourceIDs: result.nodes.map(\.id))
        } label: { Label(AtlasL10n.Exploration.analogy, systemImage: "sparkles") }
        .accessibilityIdentifier("canvas.neighborhood.analogy")
        Button {
          let ids = result.nodes.map(\.id)
          clearNeighborhood()
          composeEssayDraft(from: ids)
        } label: { Label(AtlasL10n.Lens.composeEssay, systemImage: "doc.text.magnifyingglass") }
        .accessibilityIdentifier("canvas.neighborhood.composeEssay")
      }
      Button(AtlasL10n.Exploration.exit, action: clearNeighborhood)
        .help("Esc").accessibilityIdentifier("canvas.neighborhood.close")
    }
    .font(.callout.weight(.medium)).buttonStyle(AtlasChipButtonStyle())
    .foregroundStyle(AtlasPalette.ink).padding(7).paperSheet(cornerRadius: 14, elevated: true)
    .accessibilityElement(children: .contain).accessibilityIdentifier("canvas.neighborhood.pill")
  }

  func composeEssayDraft(from cardIDs: [String]) {
    guard cardIDs.count >= 2 else { return }
    s.perform {
      let result = try store.composeEssayDraft(
        from: cardIDs,
        isChinese: !AtlasL10n.language.hasPrefix("en")
      )
      update()
      actionNotice = AtlasL10n.Lens.essayCreated(result.title)
      s.openWritingDraft(result.writing)
    }
  }
}
