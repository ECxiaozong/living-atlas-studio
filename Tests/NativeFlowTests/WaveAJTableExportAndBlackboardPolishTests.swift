import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAJTableExportAndBlackboardPolishTests {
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

  @Test func boardTableProjectionExportsEscapedMarkdownAndCSV() {
    let rows = [
      BoardTableRow(
        id: "1", target: "t1", title: "箱庭 | 知识锁", kindLabel: "卡片",
        regionID: "r1", regionTitle: "核心机制", primaryStatus: "已定稿",
        customTags: ["涌现", "主动回忆"], linkCount: 4, unresolvedReviewCount: 0,
        wordCount: 128, isSynthesis: false, hasPDFSource: true, isRecallDue: true
      ),
      BoardTableRow(
        id: "2", target: "t2", title: "Notes, \"Quotes\"\nLine2", kindLabel: "卡片",
        regionID: nil, regionTitle: nil, primaryStatus: "风险",
        customTags: [], linkCount: 1, unresolvedReviewCount: 2,
        wordCount: 64, isSynthesis: true, hasPDFSource: false, isRecallDue: false
      )
    ]

    let md = BoardTableProjection.markdownTable(rows, isChinese: true)
    #expect(md.contains("| 标题 | 分组 | 状态 | 标签 | 连接 | 批注 | 字数 |"))
    #expect(md.contains("| [[箱庭 \\| 知识锁]] | 核心机制 |"))
    #expect(md.contains("#涌现 #主动回忆"))
    #expect(md.contains("| 4 | 0 | 128 |"))
    #expect(md.contains("[[Notes, \"Quotes\" Line2]]"))

    let csv = BoardTableProjection.csv(rows, isChinese: false)
    #expect(csv.hasPrefix("Title,Region,Status,Tags,Links,Reviews,Words,RecallDue\n"))
    #expect(csv.contains("箱庭 | 知识锁,核心机制,"))
    #expect(csv.contains(",true\n"))
    #expect(csv.contains("\"Notes, \"\"Quotes\"\"\nLine2\""))
    #expect(csv.contains(",false\n"))
  }

  @Test func captureWaveAKRelationsPopoverWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AK_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let c1 = try f.store.quickCaptureCard(title: "箱庭知识锁机制", body: "用 {{认知突破}} 替代数值钥匙。", status: BoardTag("核心", .slate), at: .zero)
    let c2 = try f.store.quickCaptureCard(title: "探索稳态回路", body: "正负反馈维持探索平衡。", status: BoardTag("已定稿", .sage), at: CGPoint(x: 320, y: 0))
    let c3 = try f.store.quickCaptureCard(title: "园林借景结构", body: "框景与对景带来无限纵深，参见 [[箱庭知识锁机制]]。", status: BoardTag("待定", .ochre), at: CGPoint(x: 160, y: 220))
    _ = try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    _ = try f.store.connectCards(fromCardID: c3.id, toCardID: c1.id, relation: .compares)
    let entry = try #require(try f.store.atlasMap().entries.first { $0.id == c1.id })

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      try await ui.withWindow(
        CardRelationsPopover(
          card: entry,
          title: "箱庭知识锁机制",
          candidates: [
            .init(id: c2.id, title: "探索稳态回路", region: "核心机制"),
            .init(id: c3.id, title: "园林借景结构", region: "跨界隐喻")
          ],
          load: { try f.store.cardGraphSummary(cardID: c1.id) },
          connect: { _, _ in },
          remove: { _ in },
          open: { _ in },
          jump: { _, _ in },
          close: {},
          onFocusNeighborhood: {}
        )
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)card-relations.png"))
      }
    }
  }
}
