import AppKit
@testable import AtlasCore
import AtlasIPC
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import LivingAtlas

/// Capture live, composited Mac windows with disposable data and local-only interactions.
@MainActor struct SecondarySurfaceRetinaTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_V12_SHOTS"] != nil))
  func captureSecondarySurfaces() async throws {
    let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["ATLAS_V12_SHOTS"]))
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-v12-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let domain = "LivingAtlas.visual.v12." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(255, forKey: CanvasHint.seenKey)
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(scratch.appendingPathComponent("远航手册"), creating: true)
    let store = try #require(session.store)
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }

    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("验证/活设计画板_v11/样本")
    func importDocument(_ name: String) throws -> WritingItem {
      let file = samples.appendingPathComponent(name)
      let bytes = try Data(contentsOf: file)
      let doc = try BoardImportedDocument.decode(bytes, filename: name)
      return try store.importBoardDocument(from: file, original: bytes, document: doc,
        blocks: WrittenMarkdown.parse(doc.markdown).blocks.map(\.content))
    }
    let v1 = try importDocument("徽章与奖励体系-v1.md")
    let v2 = try importDocument("徽章与奖励体系-v2.md")
    let original = try store.boardSource(id: v1.id)
    let revised = try store.boardSource(id: v2.id)
    let initial = try store.planBoard(source: original)
    func selected(_ plan: BoardSyncPlan) -> Set<String> {
      Set(plan.changes.filter(\.selectedByDefault).map(\.id))
    }
    _ = try store.applyBoard(initial, selected: selected(initial), at: CGPoint(x: 35, y: 110))
    let review = try store.planBoard(source: revised, updating: initial.boardID)
    let anchor = try #require(review.structure.nodes.first { $0.key == "id/daily-stardust" }?.anchor)

    let imageBytes = try Data(contentsOf: samples.appendingPathComponent("徽章二级页.png"))
    let imagePlacement = try store.addBoardImage(BoardImage.decode(imageBytes), caption: "青铜档领取状态", at: CGPoint(x: 800, y: 100))
    try store.editBoardCard(imagePlacement, title: "徽章奖励 · 二级页图版", body: "青铜档领取状态",
      tags: [.init("核心机制", .slate), .init("美术复核", .plum)])
    let placements = try store.atlasMap().entries
    let imageEntry = try #require(placements.first { $0.id == imagePlacement.id })
    let imageCard = try #require(try store.boardCards()[imageEntry.target])

    let docs = [
      BoardReviewChoices.Source(id: v2.id, title: revised.title, version: revised.version, ordinal: 1, format: "MD"),
      .init(id: v1.id, title: original.title, version: original.version, ordinal: 1, format: "MD"),
    ]
    try await capture("02-画板条目编辑与矿彩标签", size: CGSize(width: 560, height: 640), in: output,
      view: BoardCardDetail(entry: imageEntry, card: imageCard, image: NSImage(data: imageBytes), startsEditing: true,
        close: {}) { _, _, _ in })
    let options = BoardReviewOptions(request: .init(sources: docs, boards: try store.boardSummaries()),
      source: v2.id, board: initial.boardID, enhanced: false,
      sourceChanged: { _ in }, boardChanged: { _ in }, enhance: {})
    let expansion = try store.planBoard(source: revised)
    try await capture("03-从文档生成画板预览", size: CGSize(width: 390, height: 690), in: output,
      view: BoardReviewPanel(plan: expansion, selected: .constant(selected(expansion)), focus: { _ in },
        cancel: {}, apply: {}, error: nil, options: options))
    try await capture("03b-同步设计画板预览", size: CGSize(width: 390, height: 690), in: output,
      view: BoardReviewPanel(plan: review, selected: .constant(selected(review)), focus: { _ in },
        cancel: {}, apply: {}, error: nil, options: options))
    try await capture("04-画板原文回源窗", size: CGSize(width: 665, height: 590), in: output,
      view: BoardSourceSheet(source: revised, anchor: anchor, store: store, close: {}))
    try await capture("05-画板同步Diff面板", size: CGSize(width: 1040, height: 640), in: output,
      view: ZStack(alignment: .topTrailing) {
        MapOverview(s: session, store: store)
        BoardReviewPanel(plan: review, selected: .constant(selected(review)), focus: { _ in },
          cancel: {}, apply: {}, error: nil).padding(.top, 52).padding(.trailing, 18)
      }.defaultAppStorage(defaults))

    let passage = "每日星砂：每次结算发放 20 颗星砂，每日可领取 4 次。"
    let page = try WrittenMarkdown.parse(revised.body)
    let block = try #require(page.blocks.firstIndex { $0.content.text.contains(passage) })
    let blockText = page.blocks[block].content.text
    let span = try #require(blockText.range(of: passage))
    let start = blockText[..<span.lowerBound].unicodeScalars.count
    let selection = WritingSelection(block: block, start: start, end: start + passage.unicodeScalars.count, quote: passage)
    try await capture("06-笔记文字批注弹窗", size: CGSize(width: 440, height: 283), in: output,
      view: AtlasCommentSheet(title: "文字批注", quote: passage,
        text: .constant("和青铜档的领取门槛一起核对。确认同一条航行记录只结算一次。"), cancel: {}, save: {}))
    try store.markWriting(versionID: revised.version, selection: [selection], kind: .text, text: "确认每日领取上限。")
    let savedMark = try #require(store.textMarks(documentID: v2.id).first)
    try await capture("06b-修改文字批注", size: CGSize(width: 440, height: 280), in: output,
      view: EditWrittenComment(mark: savedMark, save: { _ in }))

    let answer = "首次远航与连续远航分别记入不同的徽章进度。"
    let parent = try store.start(question: "首次远航和连续远航怎么计入进度？")
    try store.append(answer, to: parent.id)
    let completed = try store.finish(parent.id, status: .completed)
    var draft = try store.beginCanvasQuestion(x: 15, y: 80, text: "每日星砂与远航徽章如何分别结算？")
    draft = try store.addCanvasMaterial(.markdown(version: revised.version, selection: [selection]), to: draft)
    let excerpt = try AnswerExcerpt(runID: completed.id, body: answer, start: 0, end: answer.unicodeScalars.count)
    draft = try store.addCanvasMaterial(.answer(excerpt), to: draft)
    try await capture("07-附加引用材料弹窗", size: CGSize(width: 550, height: 365), in: output,
      view: CanvasCitationPanel(store: store, citations: draft.citations, remove: { _ in }))

    let first = "map.document." + v2.id
    let second = "map.turn." + completed.turnID
    _ = try store.atlasMap()
    try store.relate(.markdown(documentID: v2.id, versionID: revised.version, selection: [selection]),
      .answer(completed), as: .related_to, reason: "", entrances: (first, second))
    let edge = try #require(try store.atlasMap().edges.first { $0.from == v2.id && $0.to == completed.turnID })
    try await capture("08-关系气泡", size: CGSize(width: 370, height: 164), in: output,
      view: CanvasRelationFields(edge: edge, save: { _, _, _ in }).padding(14))

    let rows: [CanvasCommandPalette.Item] = [
      .init(id: "1", group: .region, title: "二级页奖励", subtitle: nil, icon: "map", shortcut: nil, keywords: "", run: {}),
      .init(id: "2", group: .entry, title: "徽章与奖励体系-v2.md", subtitle: "二级页奖励", icon: "pencil", shortcut: nil, keywords: "", run: {}),
      .init(id: "3", group: .entry, title: completed.question, subtitle: "二级页奖励", icon: "bubble.left", shortcut: nil, keywords: "", run: {}),
    ]
    try await capture("09-指挥棒目录", size: CGSize(width: 550, height: 402), in: output,
      view: CanvasCommandPalette(items: rows, close: {}))

    let region = try #require(try store.canvasRegions().first { $0.title == "二级页奖励" })
    try await capture("10-分组边界", size: CGSize(width: 478, height: 328), in: output,
      view: CanvasRegionChrome(region: region, size: CGSize(width: 440, height: 270), selected: true,
        accepting: false, canAccept: false, externalEdges: 0, select: {}, track: { _ in },
        finish: { _ in }, toggle: {}, edit: {}).padding(14))

    let request = try ProviderProfile(address: "http://localhost:8765", model: "visual-review")
    let materialRun = try store.start(question: draft.text, referenceID: draft.referenceID, requestProfile: request, canvas: draft)
    try store.recordUsage(RunUsage(chat: ["prompt_tokens": 1482, "completion_tokens": 318, "prompt_cache_hit_tokens": 512]),
      for: materialRun.id)
    try store.append("星砂按日结算，徽章保留航线累计进度。", to: materialRun.id)
    let done = try store.finish(materialRun.id, status: .completed)
    try await capture("11-材料范围与用量弹窗", size: CGSize(width: 460, height: 705), in: output,
      view: MaterialSettings(store: store, run: done))
    try await capture("12-外部研究弹窗", size: CGSize(width: 590, height: 500), in: output,
      view: ResearchDesk(store: store, ask: { _ in })) { window in
        try click(window, 110, 222)
      }

    let chat = try savedChat(in: store)
    try await capture("13-聊天原档导入弹窗", size: CGSize(width: 630, height: 504), in: output,
      view: ChatArchiveImportView(store: store)) { window in
        try click(window, 210, 296)
      }
    try await capture("13b-已保存聊天原档与粘贴输入", size: CGSize(width: 630, height: 570), in: output,
      view: ChatArchiveImportView(store: store)) { window in
        try click(window, 390, 348) // Paste Text inside the drop zone.
      }
    let chatSources = try store.chatSources(archiveID: chat.id, selected: Set(chat.selection))
    let origins = try chatSources.prefix(2).map {
      try ChatArchiveExcerpt.capture($0, range: NSRange(location: 0, length: ($0.body as NSString).length))
    }
    try await capture("13c-多来源聊天原文", size: CGSize(width: 630, height: 570), in: output,
      view: ChatOriginSheet(store: store, list: .init(origins: origins), onQuestion: { _ in }))

    let service = AtlasAgentService(paths: AgentPaths(directory: scratch.appendingPathComponent("ipc")), preferences: defaults)
    try await capture("14-本机CLI授权与任务浮层", size: CGSize(width: 540, height: 704), in: output,
      view: AgentAccessPanel(store: store, service: service))
    let failed = try store.start(question: "风暴航线的徽章积分如何追溯？")
    _ = try store.finish(failed.id, status: .failed, reason: "未连接模型")
    let running = try store.start(question: "如何检查奖励重复发放？", requestProfile: request)
    try store.append("核对同一次航行的记录。", to: running.id)
    try session.refresh(store)
    session.area = .history
    try await capture("14b-生成记录", size: CGSize(width: 1100, height: 630), in: output,
      view: Workspace().environmentObject(session).defaultAppStorage(defaults), includingPopover: true) { window in
        try click(window, 1050, 24)
      }
    let scope = try store.organizationScope(placements: Set([imageEntry.id, first, second]),
      allowed: [.move, .relate])
    try await capture("15-手动整理提案", size: CGSize(width: 560, height: 377), in: output,
      view: OrganizationComposer(scope: scope, edits: .constant([]))
        .padding(20).background(AtlasPalette.paper))
  }

  private func savedChat(in store: AtlasStore) throws -> SavedChatArchive {
    func conversation(_ id: String, title: String, _ question: String, _ answer: String) -> [String: Any] {
      let first = id + "-1"
      let second = id + "-2"
      func message(_ id: String, _ role: String, _ text: String) -> [String: Any] {
        ["id": id, "author": ["role": role], "content": ["content_type": "text", "parts": [text]],
          "create_time": 1_792_037_400]
      }
      return ["id": id, "title": title, "current_node": second, "mapping": [
        first: ["id": first, "message": message(first, "user", question), "children": [second]],
        second: ["id": second, "parent": first, "message": message(second, "assistant", answer), "children": []],
      ]]
    }
    let bytes = try JSONSerialization.data(withJSONObject: [
      conversation("sailing", title: "远航任务的恢复条件", "回到地图后，哪些进度应该保留？", "已提交的航行记录应能恢复。"),
      conversation("rewards", title: "徽章档位与星砂结算", "星砂每天可以领几次？", "领取次数由当日任务上限决定。"),
    ])
    let preview = try ChatArchiveParser.preview(bytes: bytes, filename: "远航手册对话.json", namespace: "设计工作记录")
    let first = try #require(preview.conversations.first)
    let receipt = try store.saveChatImport(preview, selected: [first.id])
    return try #require(try store.chatArchives().first { $0.id == receipt.archiveID })
  }

  private func capture(_ name: String, size: CGSize, in output: URL, view: some View, includingPopover: Bool = false,
                       prepare: ((NSWindow) throws -> Void)? = nil) async throws {
    let host = NSHostingView(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(AtlasPalette.paper).preferredColorScheme(.light))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 30, y: 50), size: size),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Living Atlas"
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(420))
    host.layoutSubtreeIfNeeded()
    try prepare?(window)
    try await Task.sleep(for: .milliseconds(650))
    host.layoutSubtreeIfNeeded()
    try #require(window.backingScaleFactor == 2)
    let destination = output.appendingPathComponent(name + ".png")
    let config = SCStreamConfiguration()
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = name.hasPrefix("09-")
    if #available(macOS 14.2, *) { config.includeChildWindows = includingPopover }
    config.width = Int(window.frame.width * window.backingScaleFactor)
    config.height = Int(window.frame.height * window.backingScaleFactor)
    if let shareable = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
       let selected = shareable.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }),
       let image = try? await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(desktopIndependentWindow: selected), configuration: config) {
      try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: destination)
    } else {
      let screenshot = Process()
      screenshot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      screenshot.arguments = ["-x", "-o", "-l" + String(window.windowNumber), destination.path]
      try screenshot.run()
      screenshot.waitUntilExit()
      try #require(screenshot.terminationStatus == 0, "窗口截图失败：\(name)")
    }
    let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: destination)))
    try #require(abs(bitmap.pixelsWide - config.width) <= 2 && abs(bitmap.pixelsHigh - config.height) <= 2,
      "需要 2× 窗口截图：\(name)")
  }

  private func click(_ window: NSWindow, _ x: Double, _ y: Double) throws {
    let bounds = try #require(window.contentView).bounds
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(with: kind, location: CGPoint(x: x, y: bounds.height - y),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1))
      window.sendEvent(event)
    }
  }
}
