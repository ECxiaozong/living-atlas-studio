import AppKit
import AtlasCore
import PDFKit
import SwiftUI
import Testing
@testable import LivingAtlas

/// Opt-in Retina visual capture for inspecting full workspace aesthetics across core scenes.
@MainActor struct VisualReviewSnapshotTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_VISUAL_SNAPSHOTS"] != nil))
  func captureVisualScenes() async throws {
    let env = ProcessInfo.processInfo.environment
    let out = URL(fileURLWithPath: try #require(env["ATLAS_VISUAL_SNAPSHOTS"]), isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-vis-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }

    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let samplePDF = project.deletingLastPathComponent().appendingPathComponent("首版设计原型/资料/样本/进程恢复实验手册.pdf")

    func saveSnapshot(of view: some View, size: CGSize = CGSize(width: 1440, height: 860), name: String, settleMs: Int = 900) async throws {
      let host = NSHostingView(rootView: view.preferredColorScheme(.light))
      host.frame = CGRect(origin: .zero, size: size)
      let win = NSWindow(
        contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
      )
      win.isReleasedWhenClosed = false
      win.titlebarAppearsTransparent = true
      win.titleVisibility = .hidden
      win.backgroundColor = NSColor(red: 0.106, green: 0.153, blue: 0.208, alpha: 1)
      win.contentView = host
      win.makeKeyAndOrderFront(nil)
      defer {
        win.orderOut(nil)
        win.contentView = nil
        win.close()
      }
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(settleMs))
      host.layoutSubtreeIfNeeded()
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      let data = try #require(rep.representation(using: .png, properties: [:]))
      try data.write(to: out.appendingPathComponent(name))
    }

    func makeSession(for atlasDir: URL, tag: String) throws -> Session {
      let suite = scratch.appendingPathComponent("prefs-" + tag).path
      let defaults = try #require(UserDefaults(suiteName: suite))
      let session = Session(defaults: defaults)
      try session.open(atlasDir)
      return session
    }

    // 1. Empty canvas (world landmarks + welcome card)
    let emptyDir = scratch.appendingPathComponent("空白图谱 Atlas")
    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    _ = try AtlasStore(directory: emptyDir)
    let emptySession = try makeSession(for: emptyDir, tag: "empty")
    try await saveSnapshot(
      of: Workspace().environmentObject(emptySession).defaultAppStorage(emptySession.defaults),
      name: "01-empty-canvas.png"
    )

    // 2. Rich reading canvas (full-proportion PDF page + Q&A + follow-up + region + world ground)
    let richDir = scratch.appendingPathComponent("状态恢复图谱")
    try FileManager.default.createDirectory(at: richDir, withIntermediateDirectories: true)
    var importedPDF: AtlasPDF?
    do {
      let store = try AtlasStore(directory: richDir)
      if FileManager.default.fileExists(atPath: samplePDF.path) {
        let pdf = try store.importPDF(at: samplePDF, deferPlacement: true)
        importedPDF = pdf
        let pageEntry = try store.canvasPage(pdf, index: 0, at: CGPoint(x: 40, y: 44))
        try store.putCanvasEntries([pageEntry])
      }
      let noteBody = "# 状态恢复边界\n\n未提交的输入属于草稿。已提交的查询可以重新执行。\n\n在配置变更后，ViewModel 仍保留在内存中；而在系统回收后台进程后，需要依靠 SavedStateHandle 恢复关键查询键。"
      let noteItem = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 680, y: 44), initialText: noteBody)
      let publishedNote = try store.publishWriting(noteItem, blocks: WrittenMarkdown.parse(noteBody).blocks.map(\.content))
      let quote = "未提交的输入属于草稿。已提交的查询可以重新执行。"
      let parsed = try WrittenMarkdown.parse(noteBody)
      let blockIdx = parsed.blocks.firstIndex { $0.content.text == quote } ?? 1
      let sel = WritingSelection(block: blockIdx, start: 0, end: quote.unicodeScalars.count, quote: quote)
      let q1Draft = try store.editCanvasQuestion(
        store.beginCanvasQuestion(
          x: 1130, y: 44,
          sourcePlacementID: "map.document." + publishedNote.id,
          markdown: (try #require(publishedNote.currentVersionID), [sel])
        ),
        text: "进程回收后，草稿输入和已提交查询为何要分开恢复？"
      )
      let profile = try ProviderProfile(address: "http://localhost:8765", model: "review")
      let run1 = try store.start(question: q1Draft.text, referenceID: q1Draft.referenceID,
        requestProfile: profile, canvas: q1Draft)
      let answer1 = "两者语义不同：\n\n- **未提交草稿**只恢复输入框文字，绝不自动触发请求。\n- **已提交查询**保存轻量查询键 `queryKey`，重建后重新拉取数据源，避免将大型列表塞进 `Bundle`。"
      try store.append(answer1, to: run1.id)
      _ = try store.finish(run1.id, status: .completed)

      let regionID = try store.createMapRegion(
        title: "重建与边界",
        frame: CGRect(x: 656, y: 12, width: 920, height: 480)
      )
      try store.joinMapRegion(placementID: "map.document." + publishedNote.id, regionID: regionID, x: 680, y: 54)
      try store.joinMapRegion(placementID: "map.turn." + run1.turnID, regionID: regionID, x: 1130, y: 54)

      struct CamState: Codable { var x = 24.0, y = 36.0, zoom = 0.80, overview = false }
      try store.saveViewState(CamState(), key: "map.camera")
    }

    let richSession = try makeSession(for: richDir, tag: "rich")
    try await saveSnapshot(
      of: Workspace().environmentObject(richSession).defaultAppStorage(richSession.defaults),
      name: "02-rich-canvas.png",
      settleMs: 1400
    )

    // 3. CanvasHintNote floating over canvas ground
    let hintPreview = ZStack(alignment: .bottomLeading) {
      CanvasWorldGround(
        projection: WorldGroundProjection(origin: CGPoint(x: 32, y: 24), zoom: 0.82),
        prominent: true
      )
      CanvasHintNote(hint: .move, dismiss: {}, skip: {})
        .padding(24)
    }
    try await saveSnapshot(
      of: hintPreview,
      size: CGSize(width: 440, height: 220),
      name: "03-hint-note.png",
      settleMs: 400
    )

    // 4. CanvasGuide help sheet (with keyboard shortcuts reference)
    try await saveSnapshot(
      of: CanvasGuide(),
      size: CGSize(width: 492, height: 590),
      name: "04-canvas-guide.png",
      settleMs: 400
    )

    // 5. The same project with a whole PDF card placed for reading.
    if let pdf = importedPDF, let store = richSession.store {
      try store.putCanvasEntries([store.canvasBook(pdf, at: CGPoint(x: 40, y: 580))])
      struct ReadingCamera: Codable { var x = 30.0, y = -430.0, zoom = 0.9, overview = false }
      try store.saveViewState(ReadingCamera(), key: "map.camera")
      try await saveSnapshot(
        of: Workspace().environmentObject(richSession).defaultAppStorage(richSession.defaults),
        name: "05-whole-pdf.png", settleMs: 500)
    }

    // 6. ⌘K CanvasCommandPalette floating over map ground
    let paletteItems: [CanvasCommandPalette.Item] = [
      .init(id: "c1", group: .command, title: "新建独立提问", subtitle: "在当前画布空白处展开问题面板", icon: "sparkles", shortcut: nil, keywords: "", run: {}),
      .init(id: "c2", group: .command, title: "适合全图", subtitle: nil, icon: "arrow.up.left.and.down.right.magnifyingglass", shortcut: "⌘0", keywords: "", run: {}),
      .init(id: "c3", group: .command, title: "将所选卡片移出画布", subtitle: "保留原资料，按 ⌘Z 撤销", icon: "minus.circle", shortcut: "⌫", keywords: "", run: {}),
      .init(id: "r1", group: .region, title: "重建与边界", subtitle: "分组 · 定位分组", icon: "map", shortcut: nil, keywords: "", run: {}),
      .init(id: "e1", group: .entry, title: "进程回收后，草稿输入和已提交查询为何要分开恢复？", subtitle: "追问分支", icon: "arrow.turn.down.right", shortcut: nil, keywords: "", run: {}),
      .init(id: "e2", group: .entry, title: "进程恢复实验手册.pdf · 第 1 页", subtitle: "PDF · 第 1 页", icon: "doc.text", shortcut: nil, keywords: "", run: {}),
    ]
    let palettePreview = ZStack(alignment: .top) {
      CanvasWorldGround(
        projection: WorldGroundProjection(origin: CGPoint(x: 16, y: 24), zoom: 0.82),
        prominent: true
      )
      Color(red: 0.14, green: 0.12, blue: 0.09).opacity(0.14)
      CanvasCommandPalette(items: paletteItems, close: {})
        .padding(.top, 36)
    }
    try await saveSnapshot(
      of: palettePreview,
      size: CGSize(width: 660, height: 490),
      name: "06-command-palette.png",
      settleMs: 400
    )

    // 7. Live In-Canvas Visual Joint Diff Preview (moves + warm-gold semantic relation + dock)
    let diffDir = scratch.appendingPathComponent("整理联合对照")
    try FileManager.default.createDirectory(at: diffDir, withIntermediateDirectories: true)
    let diffStore = try AtlasStore(directory: diffDir)
    let docA = try diffStore.publishWriting(
      diffStore.createWriting(.markdown, canvasOrigin: CGPoint(x: 80, y: 90), initialText: "# 未提交草稿\n\n仅保留输入文字，不自动触发网络查询。"),
      blocks: WrittenMarkdown.parse("# 未提交草稿\n\n仅保留输入文字，不自动触发网络查询。").blocks.map(\.content)
    )
    let docB = try diffStore.publishWriting(
      diffStore.createWriting(.markdown, canvasOrigin: CGPoint(x: 420, y: 110), initialText: "# 已提交查询\n\n保存轻量查询键 queryKey，进程重建后重新读取数据源。"),
      blocks: WrittenMarkdown.parse("# 已提交查询\n\n保存轻量查询键 queryKey，进程重建后重新读取数据源。").blocks.map(\.content)
    )
    let diffEntries = try diffStore.atlasMap().entries
    let eA = try #require(diffEntries.first { $0.target == docA.id })
    let eB = try #require(diffEntries.first { $0.target == docB.id })
    let diffScope = try diffStore.organizationScope(placements: [eA.id, eB.id], allowed: [.move, .relate])
    let mEdit = OrganizationEdit(id: "m1", action: .move, target: eB.id, reason: "向右下方展开，拉开对照组呼吸空间。", x: 520, y: 210)
    let rEdit = OrganizationEdit(id: "r1", action: .relate, target: eA.id, reason: "两种状态恢复边界互为对照。", peer: eB.id, relation: MapRelation.compares.rawValue)
    let diffPlan = try diffStore.previewOrganization(diffScope, edits: [mEdit, rEdit], title: "按状态恢复边界归位与对照")
    let diffPreview = CanvasOrganizationPreview(plan: diffPlan, selectedEditIDs: [mEdit.id, rEdit.id], showingAfter: true, focusedEditID: rEdit.id)

    let diffScene = ZStack(alignment: .topLeading) {
      CanvasWorldGround(projection: WorldGroundProjection(origin: CGPoint(x: 40, y: 20), zoom: 0.9), prominent: true)
      ForEach(diffEntries) { e in
        let baseRect = CGRect(x: 40 + e.x * 0.9, y: 20 + e.y * 0.9, width: 250 * 0.9, height: 118 * 0.9)
        let delta = diffPreview.offset(for: e, zoom: 0.9)
        VStack(alignment: .leading, spacing: 5) {
          AtlasKindBadge(kind: .markdown)
          Text(e.target == docA.id ? "未提交草稿" : "已提交查询")
            .font(AtlasTypeface.reading.font(15).weight(.medium))
          Text(e.target == docA.id ? "仅保留输入文字，不自动触发查询。" : "保存轻量查询键 queryKey 重建读取。")
            .font(AtlasTypeface.reading.font(12))
            .foregroundStyle(AtlasPalette.umber)
        }
        .padding(12)
        .frame(width: baseRect.width, height: baseRect.height, alignment: .topLeading)
        .paperSheet(cornerRadius: 11, elevated: true)
        .offset(x: baseRect.minX + delta.width, y: baseRect.minY + delta.height)
      }
      CanvasOrganizationOverlay(
        preview: diffPreview,
        entries: diffEntries,
        zoom: 0.9,
        origin: CGPoint(x: 40, y: 20),
        frameForEntry: { e in CGRect(x: 40 + e.x * 0.9, y: 20 + e.y * 0.9, width: 250 * 0.9, height: 118 * 0.9) },
        onFocusEdit: { _ in }
      )
    }
    .overlay(alignment: .bottom) {
      CanvasOrganizationControlBar(
        preview: .constant(diffPreview),
        onReturnToDesk: {},
        onAbandon: {},
        onApply: {}
      )
      .padding(18)
    }
    try await saveSnapshot(
      of: diffScene,
      size: CGSize(width: 980, height: 520),
      name: "07-canvas-org-diff.png",
      settleMs: 400
    )

    // 8. Drag between cards, with the reading-scale minimap visible.
    let connecting = CanvasDirectConnectDrag(sourceEntryID: eA.id, anchorSide: .trailing,
      currentPoint: CGPoint(x: 684, y: 199), hoveredTargetEntryID: eB.id)
    let p4Frames: [String: CGRect] = [
      eA.id: CGRect(x: 72, y: 126, width: 224, height: 106),
      eB.id: CGRect(x: 684, y: 146, width: 224, height: 106),
    ]
    let p4FrameOf: (MapEntry) -> CGRect = { p4Frames[$0.id] ?? .zero }
    let miniMapNodes: [CanvasMiniMap.Node] = [
      .init(id: "n1", worldRect: CGRect(x: 60, y: 80, width: 248, height: 116), tone: .question, selected: true, focused: true),
      .init(id: "n2", worldRect: CGRect(x: 420, y: 110, width: 248, height: 116), tone: .writing, selected: false, focused: false),
      .init(id: "n3", worldRect: CGRect(x: 240, y: 310, width: 248, height: 116), tone: .pdf, selected: false, focused: false),
      .init(id: "n4", worldRect: CGRect(x: 920, y: 160, width: 248, height: 116), tone: .question, selected: false, focused: false),
      .init(id: "n5", worldRect: CGRect(x: 960, y: 380, width: 248, height: 116), tone: .writing, selected: false, focused: false),
    ]
    let miniMapEdges: [CanvasMiniMap.Edge] = [
      .init(id: "me1", from: CGPoint(x: 184, y: 138), to: CGPoint(x: 544, y: 168)),
      .init(id: "me2", from: CGPoint(x: 184, y: 138), to: CGPoint(x: 364, y: 368)),
      .init(id: "me3", from: CGPoint(x: 544, y: 168), to: CGPoint(x: 1044, y: 218)),
      .init(id: "me4", from: CGPoint(x: 1044, y: 218), to: CGPoint(x: 1084, y: 438)),
    ]
    let p4Scene = ZStack(alignment: .topLeading) {
      CanvasWorldGround(projection: WorldGroundProjection(origin: CGPoint(x: 32, y: 18), zoom: 0.92), prominent: true)
      ForEach(diffEntries) { e in
        let r = p4FrameOf(e)
        VStack(alignment: .leading, spacing: 5) {
          AtlasKindBadge(kind: .markdown)
          Text(e.target == docA.id ? "未提交草稿" : "已提交查询")
            .font(AtlasTypeface.reading.font(15).weight(.medium))
          Text(e.target == docA.id ? "仅保留输入文字，不自动触发查询。" : "保存轻量查询键 queryKey 重建读取。")
            .font(AtlasTypeface.reading.font(12))
            .foregroundStyle(AtlasPalette.umber)
        }
        .padding(12)
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .paperSheet(cornerRadius: 11, elevated: true)
        .offset(x: r.minX, y: r.minY)
      }
      CanvasDirectConnectHandles(
        entry: eA,
        rect: p4FrameOf(eA),
        drag: nil,
        onHandleHover: { _ in },
        onDragChanged: { _, _ in },
        onDragEnded: { _, _ in }
      )
      CanvasDirectConnectOverlay(drag: connecting, entries: diffEntries, frameForEntry: p4FrameOf)
    }
    .overlay(alignment: .bottomTrailing) {
      CanvasMiniMap(
        nodes: miniMapNodes,
        regions: [
          CGRect(x: 30, y: 50, width: 670, height: 410),
          CGRect(x: 880, y: 120, width: 370, height: 410),
        ],
        edges: miniMapEdges,
        viewportWorldRect: CGRect(x: 10, y: 20, width: 760, height: 460),
        onPanToWorldPoint: { _, _ in },
        onFitAll: {},
        onCollapse: {}
      )
      .padding(16)
    }
    try await saveSnapshot(
      of: p4Scene,
      size: CGSize(width: 980, height: 540),
      name: "08-spatial-interactions.png",
      settleMs: 400
    )

    // 9. Overhauled Pupu Assistant sheet (replaces raw macOS controls in F07/F09)
    let assistantSession = richSession
    let assistantStore = try #require(assistantSession.store)
    try await saveSnapshot(
      of: AtlasAssistant(session: assistantSession, store: assistantStore),
      size: CGSize(width: 532, height: 278),
      name: "09-pupu-assistant.png",
      settleMs: 350
    )

    // 10. Styled Historical Answer Source Panel (replaces raw Markdown symbols in F03)
    let sampleAnswer = """
      材料原文：
      > 进程结束后，ViewModel 中的对象也随之释放。

      延伸解释：所以如果搜索词只存在普通 ViewModel 字段里，系统结束进程后就会丢失。搜索词这类**用户输入/查询条件**应放到可恢复的状态里，例如 `SavedStateHandle`；如果需要跨冷启动长期保留，可再持久化到 `DataStore`/`Room`。但搜索结果列表通常不应塞进 `saved state`，而应在恢复后重新查询。
      """
    let nsSample = sampleAnswer as NSString
    let highlightRange = nsSample.range(of: "搜索结果列表通常不应塞进 `saved state`，而应在恢复后重新查询。")
    try await saveSnapshot(
      of: AnswerSourcePanel(
        page: AnswerSourcePage(
          runID: "preview",
          body: sampleAnswer,
          title: "历史回答",
          initial: highlightRange.location != NSNotFound ? highlightRange : nil,
          historical: true
        ),
        ask: { _ in }
      ),
      size: CGSize(width: 580, height: 420),
      name: "10-answer-source-styled.png",
      settleMs: 450
    )

    // 11. Unified Archival Search Panel (replaces bare Picker/Toggle/white TextField in F16)
    try await saveSnapshot(
      of: AtlasSearchPanel(
        store: diffStore,
        profile: nil,
        onOpen: { _ in },
        onAsk: { _ in }
      ).environmentObject(assistantSession),
      size: CGSize(width: 780, height: 520),
      name: "11-search-panel.png",
      settleMs: 450
    )

    // Inspect the disclosure before a model search, without issuing any network requests.
    let searchProfile = try ProviderProfile(address: "https://api.deepseek.com", model: "review")
    try await saveSnapshot(
      of: AtlasSearchPanel(store: assistantStore, profile: searchProfile, onOpen: { _ in }, onAsk: { _ in })
        .environmentObject(assistantSession),
      size: CGSize(width: 740, height: 480), name: "12-search-disclosure.png"
    )
    let research = try assistantStore.createResearch()
    _ = try assistantStore.cancelResearch(research.id)
    try await saveSnapshot(
      of: ResearchDesk(store: assistantStore, ask: { _ in }),
      size: CGSize(width: 610, height: 520), name: "13-cancelled-research.png"
    )
    let richStore = try #require(richSession.store)
    let question = try #require(richSession.runs.first)
    try await saveSnapshot(
      of: MaterialSettings(store: richStore, run: question),
      size: CGSize(width: 490, height: 570), name: "14-question-materials.png"
    )
  }
}
