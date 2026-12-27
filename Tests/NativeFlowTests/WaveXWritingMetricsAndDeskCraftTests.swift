import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveXWritingMetricsAndDeskCraftTests {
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

  @Test func writingDocumentMetricsCountsSignalsAndSkipsCodeAndMath() {
    let markdown = """
    # 箱庭与知识锁机制

    核心洞见：{{知识锁}} 用认知突破替代数值钥匙，关联 [[正负反馈]] 与 [[园林借景|借景]]。
    讲座录音见 [04:12] 和 [1:02:15]，公式 $\\frac{{1}}{{2}}$ 不应误计为填空。

    ## 架构设计

    ```swift
    // # 注释不是标题，[[假链接]]、{{假填空}}、[00:30] 全部跳过
    let x = "{{ignored}}"
    ```

    ### 实验结论 ###

    行内代码 `{{ignored}}` 与 `[01:00]` 同样被跳过，但正文里的 {{涌现式乘法设计}} 会被统计。
    """

    let metrics = WritingDocumentMetrics(markdown)
    #expect(metrics.reading.totalUnits > 40)
    #expect(metrics.reading.estimatedMinutes >= 1)
    #expect(metrics.wikiLinkCount == 2)
    #expect(metrics.clozeCount == 2)
    #expect(metrics.timestampCount == 2)
    #expect(metrics.headings.map(\.level) == [1, 2, 3])
    #expect(metrics.headings.map(\.title) == ["箱庭与知识锁机制", "架构设计", "实验结论"])
    let ns = markdown as NSString
    #expect(metrics.headings[0].utf16Offset == ns.range(of: "# 箱庭与知识锁机制").location)
    #expect(metrics.headings[1].utf16Offset == ns.range(of: "## 架构设计").location)
    #expect(metrics.headings[2].utf16Offset == ns.range(of: "### 实验结论").location)
  }

  @Test func captureWaveXArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_X_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let essay = try f.store.createWriting(
      .markdown,
      initialText: """
      # 箱庭视角与非线性探究工作空间

      在复杂知识探索中，{{知识锁}} 用认知突破替代数值门槛，与 [[正负反馈]] 和 [[园林借景]] 形成跨界结构同构。
      参见讲座关键段落 [04:12] 与 [12:45]。

      ## 涌现式乘法设计

      所有多视角透镜（表格、看板、知识锁、CoreML 语义桥接雷达与拓扑路径成文）均直接投影自同一份版本化空间卡片，单步撤销且零数据孤岛。

      ## 实验与实测结论

      在 18 题独立留出中文语义检索测试中，Top-1 命中率达 83.3%，300 对象画布平移 p95 为 16.73 ms。
      """,
      title: "箱庭视角与非线性探究工作空间"
    )
    _ = try f.store.createWriting(.markdown, initialText: "稳态回路与负反馈调节。", title: "文献阅读笔记 · 控制论导论")

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. Standalone WritingDesk with Archival Colophon Bar & Compass Sidebar
      try await ui.withWindow(
        WritingDesk(store: f.store, initialItemID: essay.id)
          .padding(14)
          .frame(width: 860, height: 560)
          .background(AtlasPalette.cream)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(450))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)writing-desk.png"))
      }

      // 2. ResearchDesk
      try await ui.withWindow(
        ResearchDesk(store: f.store, ask: { _ in })
          .frame(width: 620, height: 520)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)research-desk.png"))
      }
    }
  }
}
