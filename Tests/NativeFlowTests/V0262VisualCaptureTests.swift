import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

extension BoardOfficeTests {
  @Test func captureRedesignedSurfacesIfRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_V262_SHOTS"], !outPath.isEmpty else {
      return
    }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize()
    let session = fixture.session, store = fixture.store
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let draft = try String(
      contentsOf: root.appendingPathComponent("验证/白板双列与清晰阅读_v16_1/云潮商队-演练原稿.md"),
      encoding: .utf8
    )
    _ = try fixture.call(["board", "create", "--title", "云潮商队", "--markdown", "-", "--apply"], input: draft)
    session.area = .overview
    session.assistantShown = true
    session.assistantWidth = 380

    func renderPNG<V: View>(_ view: V, size: CGSize, name: String, settleMs: Int = 550) async throws {
      let window = nativeWindow(
        view.environmentObject(session).defaultAppStorage(session.defaults).preferredColorScheme(.light),
        size: size
      )
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      try await settle(window, settleMs)
      let content = try #require(window.contentView)
      let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
      content.cacheDisplay(in: content.bounds, to: rep)
      let data = try #require(rep.representation(using: .png, properties: [:]))
      try data.write(to: outDir.appendingPathComponent(name), options: .atomic)
    }

    // 1. Pupu empty welcome state on full workspace
    try await renderPNG(
      Workspace().ignoresSafeArea(.container, edges: .top),
      size: CGSize(width: 1360, height: 840),
      name: "01_pupu_empty.png",
      settleMs: 700
    )

    // 2. Pupu offline native Markdown export card
    let thread = session.conversation(for: store)
    thread.draft = "导出成 markdown"
    thread.send(session: session, store: store)
    try await renderPNG(
      AtlasAssistant(session: session, store: store),
      size: CGSize(width: 380, height: 760),
      name: "02_pupu_markdown_export_card.png",
      settleMs: 500
    )

    // 3. Unified timeline: long code block (wrapped cleanly) + board edit proposal in same conversation
    let context = try store.collaboratorContext(cards: [], group: nil)
    let firstCard = try #require(context.cards.first)
    let proposalEdits = [
      CollaboratorEdit(op: .update, target: firstCard.id, title: "顺风减费（已复核）", body: "顺风时移动与闪避各减 2 点风压。"),
      CollaboratorEdit(op: .note, target: firstCard.id, title: "首局节奏风险", body: "待评审：连续闪避是否会让首回合压迫感不足？"),
    ]
    thread.messages.append(.init(user: true, text: "帮我检查一下导出结构，再给顺风机制补一条风险便签"))
    thread.messages.append(.init(
      user: false,
      text: """
      整张画板的无损 Markdown 结构已包含完整分组和元信息，例如：

      ```markdown
      - [核心][已定稿] **玩法定位**：二维云海商队航行与风压博弈系统，确保在窄侧栏里也能完整自动换行、绝不裁切右边缘文字
      ```

      下面是顺风机制的修改与风险便签方案，确认后可直接应用（支持 `⌘Z` 撤销）：
      """,
      sources: [BoardConversation.Source(firstCard)],
      proposal: .init(context: context, edits: proposalEdits, selected: Set(proposalEdits.indices))
    ))
    try await renderPNG(
      Workspace().ignoresSafeArea(.container, edges: .top),
      size: CGSize(width: 1360, height: 840),
      name: "03_pupu_code_and_proposal.png",
      settleMs: 800
    )

    // 4. Redesigned BoardShareSheet (Markdown 文档 selected)
    try await renderPNG(
      BoardShareSheet(store: store, selectedRegions: [], initialFormat: "markdown", viewport: CGRect(x: 0, y: 0, width: 1200, height: 800), zoom: 1),
      size: CGSize(width: 566, height: 600),
      name: "04_share_sheet_markdown.png",
      settleMs: 450
    )

    // 5. Post-update What's New dialog for v0.26.2
    let notice = InstalledUpdateNotice(
      version: "0.26.2",
      notes: ReleaseNotesCatalog.formattedNotes(for: "0.26.2"),
      automatic: true
    )
    try await renderPNG(
      UpdateReleaseNotesSheet(mode: .installed(notice), updater: session.updater),
      size: CGSize(width: 560, height: 452),
      name: "05_whats_new_v0262.png",
      settleMs: 400
    )
  }
}
