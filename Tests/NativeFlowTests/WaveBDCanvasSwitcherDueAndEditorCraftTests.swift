import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveBDCanvasSwitcherDueAndEditorCraftTests {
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

  private func waitForElement(_ id: String, in window: NSWindow, attempts: Int = 50) async throws -> AnyObject {
    for _ in 0..<attempts {
      if let found = ui.element(id, in: window) { return found }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw NSError(domain: "WaveBD", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing element \(id)"])
  }

  @Test func canvasSwitcherShowsDueRecallBadgesAndEditorSheetRendersArchivalCraft() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let board1ID = f.store.canvasID
    let c1 = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "箱庭用 {{认知突破}} 替代数值钥匙。",
      status: BoardTag("核心", .sage),
      at: .zero
    )
    _ = try f.store.lockCardForRecall(placementID: c1.id)

    let board2 = try f.store.createCanvasView(title: "跨界类比实验板")
    let store2 = f.store.canvas(board2.id)
    let c2 = try store2.quickCaptureCard(
      title: "物理相变与顿悟",
      body: "利用 {{结构同构}} 连接远距知识域。",
      status: BoardTag("核心", .sage),
      at: .zero
    )
    let c3 = try store2.quickCaptureCard(
      title: "拓扑长文草稿",
      body: "沿着有向边汇入 {{长文初稿}}。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 280, y: 0)
    )
    _ = try store2.lockCardForRecall(placementID: c2.id)
    _ = try store2.lockCardForRecall(placementID: c3.id)

    try f.session.refreshAfterLifecycle(f.store)
    f.session.canvasViews = try f.store.canvasViews()
    #expect(f.session.canvasViews.count == 2)
    let counts = CanvasSwitcher.dueCounts(for: f.store)
    #expect(counts[board1ID] == 1)
    #expect(counts[board2.id] == 2)

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_BD_SHOTS"].flatMap {
      $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
    }

    let switcherStage = VStack(spacing: 16) {
      CanvasSwitcher(session: f.session, active: board1ID)
    }
    .padding(24)
    .frame(width: 480, height: 84)
    .background(AtlasPalette.cream)

    try await ui.withWindow(switcherStage) { window in
      let tab1 = try await waitForElement("canvas-switcher.tab." + board1ID, in: window)
      let tab2 = try await waitForElement("canvas-switcher.tab." + board2.id, in: window)
      try await Task.sleep(for: .milliseconds(150))
      let label1 = tab1.accessibilityTitle?() ?? tab1.accessibilityLabel?() ?? ""
      let label2 = tab2.accessibilityTitle?() ?? tab2.accessibilityLabel?() ?? ""
      #expect(label1.contains("1"))
      #expect(label2.contains("2"))
      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("switcher-due-light.png"))
      }
    }

    if let outDir {
      try await ui.withWindow(switcherStage.preferredColorScheme(.dark)) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        _ = try await waitForElement("canvas-switcher.tab." + board2.id, in: window)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("switcher-due-dark.png"))
      }
    }

    let editorSheet = CanvasEditorSheet(session: f.session, request: .rename(board2))
    try await ui.withWindow(editorSheet) { window in
      _ = try await waitForElement("canvas.editor.sheet", in: window)
      _ = try await waitForElement("canvas.editor.title", in: window)
      _ = try await waitForElement("canvas.editor.confirm", in: window)
      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("board-editor-light.png"))
      }
    }

    if let outDir {
      try await ui.withWindow(CanvasEditorSheet(session: f.session, request: .delete(board2)).preferredColorScheme(.dark)) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        _ = try await waitForElement("canvas.editor.confirm", in: window)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("board-delete-dark.png"))
      }
    }
  }
}
