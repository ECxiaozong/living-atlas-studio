import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAVTableAndGraphRadarCraftTests {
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

  @Test func tableSelectAllBatchBarAndGraphSegmentedRail() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let c1 = try f.store.quickCaptureCard(
      title: "箱庭知识锁机制",
      body: "利用 {{认知突破}} 替代数值钥匙 #设计 #架构",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let c2 = try f.store.quickCaptureCard(
      title: "拓扑路径成文",
      body: "沿有向因果边自动组装长文草稿 #写作 #架构",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 260, y: 0)
    )
    let c3 = try f.store.quickCaptureCard(
      title: "离线语义检索",
      body: "FTS5 与 CoreML 句向量融合排序 #检索",
      status: BoardTag("待定", .ochre),
      at: CGPoint(x: 520, y: 0)
    )
    try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    try f.store.lockCardForRecall(placementID: c1.id)

    let board2 = try f.store.createCanvasView(title: "跨学科类比板")
    let store2 = f.store.canvas(board2.id)
    _ = try store2.quickCaptureCard(
      title: "生物稳态反馈环",
      body: "通过负反馈调节维持系统平衡，与 #架构 同构。",
      status: BoardTag("核心", .sage),
      at: .zero
    )

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_AV_SHOTS"]
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    try await ui.withWindow(
      MapOverview(s: f.session, store: f.store)
        .defaultAppStorage(f.defaults)
        .frame(width: 1120, height: 700)
    ) { window in
      // 1. Table view: Select All Visible -> batch bar with brass top hairline & clearSelection
      try harness.key(window, "b", code: 11, mods: [.command, .option])
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.selectAll", in: window) != nil)
      #expect(ui.element("board.tableKanban.clearSelection", in: window) == nil)

      try await ui.press("board.tableKanban.selectAll", in: window)
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.clearSelection", in: window) != nil)
      #expect(ui.element("board.tableKanban.composeEssay", in: window) != nil)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("table-select-all.png"))

        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("dark-table-select-all.png"))
        window.appearance = NSAppearance(named: .aqua)
      }

      // Clear selection via inline xmark
      try await ui.press("board.tableKanban.clearSelection", in: window)
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.clearSelection", in: window) == nil)

      // Toggle dueFilter -> resetFilters chip appears -> press resetFilters
      try await ui.press("board.tableKanban.dueFilter", in: window)
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.resetFilters", in: window) != nil)
      #expect(ui.element("board.tableKanban.title." + c3.id, in: window) == nil)
      try await ui.press("board.tableKanban.resetFilters", in: window)
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.resetFilters", in: window) == nil)
      #expect(ui.element("board.tableKanban.title." + c3.id, in: window) != nil)

      // 2. Graph Radar: verify AtlasSegmentedControl rail tabs & capture Retina Light & Dark
      try harness.key(window, "g", code: 5, mods: [.command, .shift])
      try await harness.settle(window, 450)
      #expect(ui.element("atlas.graph.tab.bridges", in: window) != nil)
      #expect(ui.element("atlas.graph.tab.hubs", in: window) != nil)
      #expect(ui.element("atlas.graph.tab.orphans", in: window) != nil)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("graph-radar-segmented.png"))

        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("dark-graph-radar-segmented.png"))
        window.appearance = NSAppearance(named: .aqua)
      }

      try await ui.press("atlas.graph.tab.hubs", in: window)
      try await harness.settle(window)
      try await ui.press("atlas.graph.tab.orphans", in: window)
      try await harness.settle(window)
    }
  }
}
