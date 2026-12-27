import AppKit
import AtlasIPC
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveACBoardEssayColophonSpotlightTests {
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

  @Test func writingDocumentMetricsExtractsExactUTF16TokenSpans() {
    let markdown = """
    # 箱庭与知识锁机制

    核心洞见：{{知识锁}} 用认知突破替代数值钥匙，关联 [[正负反馈]] 与 [[园林借景|借景]]。
    讲座录音见 [04:12] 和 [1:02:15]，公式 $\\frac{{1}}{{2}}$ 与 `$[[math]]$` 跳过。

    ```swift
    // [[code]] {{code}} [00:30]
    ```

    行内代码 `[[inline]]` `{{inline}}` `[01:00]` 跳过，但 {{涌现式乘法设计}} 保留。
    """

    let metrics = WritingDocumentMetrics(markdown)
    let ns = markdown as NSString
    func slice(_ span: WritingDocumentMetrics.Span) -> String {
      ns.substring(with: NSRange(location: span.location, length: span.length))
    }

    #expect(metrics.wikiLinkSpans.map(slice) == ["[[正负反馈]]", "[[园林借景|借景]]"])
    #expect(metrics.clozeSpans.map(slice) == ["{{知识锁}}", "{{涌现式乘法设计}}"])
    #expect(metrics.timestampSpans.map(slice) == ["[04:12]", "[1:02:15]"])
    #expect(metrics.wikiLinkCount == 2)
    #expect(metrics.clozeCount == 2)
    #expect(metrics.timestampCount == 2)
  }

  @Test func headlessBoardEssayCLIAndMCPAssembleTopologicalMarkdown() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    let c1ID: String
    let c2ID: String
    let c3ID: String
    let writingsBefore: Int
    do {
      let store = try AtlasStore(directory: f.project)
      let c1 = try store.quickCaptureCard(
        title: "箱庭知识锁",
        body: "通过 {{知识锁}} 触发认知跃迁，参考 [[园林借景]]。",
        status: BoardTag("核心", .slate),
        at: CGPoint(x: 400, y: 0)
      )
      let c2 = try store.quickCaptureCard(
        title: "探索稳态回路",
        body: "正负反馈维持玩家好奇心与挫败感的动态平衡。",
        status: BoardTag("已定稿", .sage),
        at: CGPoint(x: 0, y: 0)
      )
      let c3 = try store.quickCaptureCard(
        title: "大类比迁移",
        body: "跨领域结构同构是创意涌现的核心来源。",
        status: BoardTag("待定", .ochre),
        at: CGPoint(x: 800, y: 0)
      )
      try store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
      try store.connectCards(fromCardID: c2.id, toCardID: c3.id, relation: .supports)
      c1ID = c1.id
      c2ID = c2.id
      c3ID = c3.id
      writingsBefore = try store.writings().count
    }

    // 1. Whole-canvas read-only CLI call
    let full = try f.call(["board", "essay", "--title", "非线性探究长文"])
    #expect(full["title"] == .string("非线性探究长文"))
    #expect(full["card_count"] == .number(3))
    let ordered = try #require(try full["ordered_card_ids"]?.decoded([String].self))
    #expect(ordered == [c1ID, c2ID, c3ID])
    let md = try #require(full["markdown"]?.text)
    #expect(md.contains("# 非线性探究长文"))
    #expect(md.contains("{{知识锁}}"))
    #expect(md.contains("[[园林借景]]"))
    let i1 = try #require(md.range(of: "## 箱庭知识锁")?.lowerBound)
    let i2 = try #require(md.range(of: "## 探索稳态回路")?.lowerBound)
    let i3 = try #require(md.range(of: "## 大类比迁移")?.lowerBound)
    #expect(i1 < i2 && i2 < i3)

    // 2. Subset call via --cards
    let subset = try f.call(["board", "essay", "--cards", "\(c1ID),\(c2ID)"])
    #expect(subset["card_count"] == .number(2))
    let subsetOrder = try #require(try subset["ordered_card_ids"]?.decoded([String].self))
    #expect(subsetOrder == [c1ID, c2ID])

    // 3. Verify read-only: no writing items were mutated/created in the store
    do {
      let store = try AtlasStore(directory: f.project)
      #expect(try store.writings().count == writingsBefore)
    }

    // 4. MCP tools/call board_essay
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let essayReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_essay","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","title":"MCP Essay"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + essayReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 2)
    let resp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(resp.fields?["result"]?.fields?["isError"] == .bool(false))
  }

  @Test func captureWaveACArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AC_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    struct SpotlightHarness: View {
      @State var filter = BoardSpotlightFilter(preset: .risk, query: "知识锁")
      @FocusState var focused: Bool
      var body: some View {
        VStack(spacing: 16) {
          BoardSpotlightBar(
            filter: $filter,
            keywordFocused: $focused,
            count: 4,
            tags: [
              .init(id: "架构", label: "架构", count: 5),
              .init(id: "实验", label: "实验", count: 3)
            ],
            step: { _ in }
          )
        }
        .padding(24)
        .frame(width: 920, height: 120)
        .background(AtlasPalette.cream)
      }
    }

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      try await ui.withWindow(
        SpotlightHarness()
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)spotlight-bar.png"))
      }
    }
  }
}
