import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveADQuickCaptureRecallAndFloatingCraftTests {
  private let ui = WaveQNeighborhoodJournalGridUITests()

  private func captureRetina(_ window: NSWindow, to url: URL) throws {
    guard let view = window.contentView else { return }
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    let width = max(1, Int(bounds.width.rounded()))
    let height = max(1, Int(bounds.height.rounded()))
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width * 2,
      pixelsHigh: height * 2,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return }
    rep.size = bounds.size
    view.cacheDisplay(in: bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: url, options: .atomic)
  }

  @Test func quickCaptureRecallPolicyAutoArmsOnClozeAndRespectsManualOverride() {
    #expect(QuickCaptureRecallPolicy.effectiveLock(manualChoice: nil, clozeCount: 0) == false)
    #expect(QuickCaptureRecallPolicy.effectiveLock(manualChoice: nil, clozeCount: 2) == true)
    #expect(QuickCaptureRecallPolicy.effectiveLock(manualChoice: false, clozeCount: 3) == false)
    #expect(QuickCaptureRecallPolicy.effectiveLock(manualChoice: true, clozeCount: 0) == true)
  }

  @Test func captureWaveADArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AD_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let r1 = try f.store.createMapRegion(title: "核心机制", frame: CGRect(x: 0, y: 0, width: 420, height: 300))
    let c1 = try f.store.quickCaptureCard(title: "箱庭知识锁", body: "核心原理：{{认知突破}} 替代数值钥匙。", status: BoardTag("已定稿", .sage), at: .zero)
    let c2 = try f.store.quickCaptureCard(title: "正负反馈稳态", body: "探索动机与失败代价平衡。", status: BoardTag("待定", .ochre), at: CGPoint(x: 320, y: 0))
    let c3 = try f.store.quickCaptureCard(title: "大类比迁移", body: "跨簇隐喻发现结构同构。", status: BoardTag("核心", .slate), at: CGPoint(x: 640, y: 0))
    let entries = try f.store.atlasMap().entries.filter { [c1.id, c2.id, c3.id].contains($0.id) }
    let regions = try f.store.canvasRegions()
    let inboxDir = FileManager.default.temporaryDirectory.appendingPathComponent("WaveADInbox-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: inboxDir) }
    let inbox = GlobalInboxController(store: GlobalInboxStore(directory: inboxDir))
    try inbox.save(title: "开题复盘灵感", body: "用箱庭知识锁解释非线性图谱探索。", images: [])
    try inbox.save(title: "园林借景摘录", body: "框景与对景让有限空间产生无限纵深。", images: [])

    let paletteItems: [CanvasCommandPalette.Item] = [
      .init(id: "cmd.lock-selected-recall", group: .command, title: "加入知识锁", subtitle: "将选中卡片登记为主动回忆填空卡", icon: "lock.shield", shortcut: "⌘L", keywords: "recall", run: {}),
      .init(id: "cmd.compose-essay", group: .command, title: "路径成文", subtitle: "沿有向语义连线将所选卡片无损拼装为长文草稿", icon: "doc.text.magnifyingglass", shortcut: "⇧⌘E", keywords: "essay", run: {}),
      .init(id: "cmd.atlas-graph", group: .command, title: "知识图谱与桥接雷达", subtitle: "发现跨板结构同构与隐喻桥梁", icon: "point.3.connected.trianglepath.dotted", shortcut: "⇧⌘G", keywords: "graph", run: {}),
      .init(id: "entry.1", group: .entry, title: "箱庭知识锁", subtitle: "核心机制", icon: "rectangle.portrait.and.arrow.right", shortcut: nil, keywords: "", run: {}),
    ]

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. QuickCaptureCardSheet with auto-armed {{cloze}} Knowledge Lock
      try await ui.withWindow(
        QuickCaptureCardSheet(
          regions: regions,
          defaultRegionID: r1,
          inbox: inbox,
          close: {},
          initialBody: "核心洞见：{{知识锁}} 用认知突破替代数值钥匙，与 [[园林借景]] 形成跨领域同构。",
          saveWithRecall: { _, _, _, _, _, _ in }
        )
        .padding(22)
        .background(AtlasPalette.cream)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)quick-capture-recall.png"))
      }

      // 2. BoardBatchToolbar
      try await ui.withWindow(
        BoardBatchToolbar(
          cards: entries,
          setStatus: { _ in },
          align: { _ in },
          synthesize: { _ in },
          composeEssay: {},
          lockRecall: {},
          ask: {},
          clear: {}
        )
        .padding(24)
        .frame(width: 780, height: 108)
        .background(AtlasPalette.cream)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)batch-toolbar.png"))
      }

      // 3. CanvasCommandPalette
      try await ui.withWindow(
        CanvasCommandPalette(items: paletteItems, close: {}, openFullSearch: { _ in })
          .padding(22)
          .background(AtlasPalette.cream)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)command-palette.png"))
      }

      // 4. GlobalInboxPopoverView
      try await ui.withWindow(
        GlobalInboxPopoverView(controller: inbox, openInbox: Button("打开收件箱") {})
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)menubar-inbox.png"))
      }
    }
  }
}
