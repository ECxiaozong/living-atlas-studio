import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveTArchivalCraftAndTimestampUITests {
  private let harness = BoardOfficeTests()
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

  @Test func timestampLinkEncodingAndPinTimestampCreatesLinkedCard() async throws {
    let encoded = try #require(BoardInlineLink.encoded("#atlas-time:252"))
    #expect(BoardInlineLink.timestamp(in: encoded) == 252)
    #expect(BoardInlineLink.destination(for: encoded, workspaceRoot: URL(fileURLWithPath: "/tmp")) == .mediaTimestamp(252))

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let host = try f.store.quickCaptureCard(title: "Lecture Video", body: "Overview", at: .zero)

    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.pinMediaTimestampNote(mediaTitle: "Lecture Video", seconds: 252, mediaEntryID: host.id)
      try await harness.settle(window)

      let created = try #require(f.store.atlasMap().entries.first { $0.id != host.id })
      let card = try #require(try f.store.boardCards()[created.target])
      #expect(card.title.contains("04:12"))
      #expect(card.body.contains("[04:12]"))
      let summary = try f.store.cardGraphSummary(cardID: created.id)
      #expect(summary.links.contains { $0.toCardID == host.id && $0.relation == .depends_on })
    }
  }

  @Test func captureWaveTEverydayArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_T_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let inbox = f.session.inbox
    try inbox.save(title: "箱庭探索与知识锁灵感", body: "海拉鲁的「知识锁」让玩家在 [04:12] 顿悟后无需数值钥匙即可重访旧地标。#设计哲学 #涌现", images: [])
    try inbox.save(title: "控制论二阶反馈摘录", body: "观察者本身嵌入系统回路之中，笔记工具同样塑造使用者的思维结构。#控制论 #系统论", images: [])
    try inbox.save(title: "字体与光学字号微调", body: "霞鹜文楷正文 +0.5pt 与暖羊皮纸基底形成最舒适的长文阅读节奏。#审美打磨", images: [])

    let r1 = try f.store.createMapRegion(title: "核心论证", frame: CGRect(x: 0, y: 0, width: 520, height: 340))
    let c1 = try f.store.quickCaptureCard(title: "知识锁机制", body: "关联 [[正负反馈]] 与 [04:12] 讲座片段", status: BoardTag("已定稿", .sage), regionID: r1, at: .zero)
    let c2 = try f.store.quickCaptureCard(title: "正负反馈", body: "维持动态稳态，参见 [[知识锁机制]]", status: BoardTag("核心", .slate), regionID: r1, at: CGPoint(x: 320, y: 0))
    let c3 = try f.store.quickCaptureCard(title: "园林借景", body: "空间悬念与回环路径", status: BoardTag("待定", .ochre), at: CGPoint(x: 160, y: 240))
    try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    try f.store.connectCards(fromCardID: c1.id, toCardID: c3.id, relation: .analogous_to)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. Global Inbox
      try await ui.withWindow(
        GlobalInboxView(controller: inbox, board: f.store)
          .frame(width: 980, height: 740)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 980, height: 740))
        try await harness.settle(window, 400)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)global-inbox.png"))
      }

      // 2. Quick Capture Sheet
      let regions = try f.store.canvasRegions()
      try await ui.withWindow(
        ZStack {
          AtlasPalette.cream.ignoresSafeArea()
          QuickCaptureCardSheet(regions: regions, defaultRegionID: r1, inbox: inbox, close: {}) { _, _, _, _, _ in }
        }
        .frame(width: 620, height: 480)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 620, height: 480))
        try await harness.settle(window, 350)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)quick-capture.png"))
      }

      // 3. Card Relations Mini-Graph Popover
      try await ui.withWindow(
        ZStack {
          AtlasPalette.cream.ignoresSafeArea()
          CardRelationsPopover(
            card: c1,
            title: "知识锁机制",
            candidates: [.init(id: c2.id, title: "正负反馈", region: "核心论证"), .init(id: c3.id, title: "园林借景", region: nil)],
            load: { try f.store.cardGraphSummary(cardID: c1.id) },
            connect: { _, _ in }, remove: { _ in }, open: { _ in }, jump: { _, _ in }, close: {},
            onFocusNeighborhood: {}
          )
          .paperSheet(cornerRadius: 14, elevated: true)
        }
        .frame(width: 480, height: 640)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 480, height: 640))
        try await harness.settle(window, 350)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)relations-minigraph.png"))
      }
    }
  }
}
