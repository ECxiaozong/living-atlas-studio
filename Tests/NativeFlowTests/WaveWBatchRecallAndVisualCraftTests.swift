import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveWBatchRecallAndVisualCraftTests {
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

  @Test func batchLockCardsForRecallIsIdempotentAndParsesCloze() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let c1 = try f.store.quickCaptureCard(
      title: "知识锁定义",
      body: "{{知识锁}} 用认知突破替代数值钥匙。",
      status: BoardTag("核心", .slate),
      at: .zero
    )
    let c2 = try f.store.quickCaptureCard(
      title: "负反馈稳态",
      body: "控制系统通过误差信号收敛到目标。",
      status: BoardTag("已定稿", .sage),
      at: CGPoint(x: 320, y: 0)
    )
    let c3 = try f.store.quickCaptureCard(
      title: "箱庭视角",
      body: "非线性开放空间与视野引导。",
      status: BoardTag("待定", .ochre),
      at: CGPoint(x: 640, y: 0)
    )

    // Pre-lock c1, then batch-lock [c1, c2, c2, c3, "missing"]
    _ = try f.store.lockCardForRecall(placementID: c1.id)
    let added = try f.store.lockCardsForRecall(placementIDs: [c1.id, c2.id, c2.id, c3.id, "missing-id"])
    #expect(added == 2)

    // Re-running batch lock adds 0 (idempotent)
    let secondRun = try f.store.lockCardsForRecall(placementIDs: [c1.id, c2.id, c3.id])
    #expect(secondRun == 0)

    let deck = try f.store.recallCards()
    #expect(deck.count == 3)
    let lockedC1 = try #require(deck.first { $0.placementID == c1.id })
    #expect(lockedC1.clozeSource != nil)
    #expect(lockedC1.prompt.contains("[…]"))
  }

  @Test func captureWaveWArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_W_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    let stops: [BoardTourStop] = [
      BoardTourStop(id: "s1", title: "研究背景与非线性困境",
                    speakerNote: "单线程对话在复杂探究中存在上下文衰减。",
                    targetKind: .region(key: "r1")),
      BoardTourStop(id: "s2", title: "三类边数据契约与防篡改",
                    speakerNote: "29 张核心表与 12 个触发器确保历史事实不可变。",
                    targetKind: .card(id: "c1")),
      BoardTourStop(id: "s3", title: "涌现式多视角透镜",
                    speakerNote: "表格、看板、知识锁与 CoreML 桥接雷达共享底层卡片。",
                    targetKind: .region(key: "r2")),
      BoardTourStop(id: "s4", title: "60 Hz 性能与 18 题检索实测",
                    speakerNote: "Top-1 提升至 83.3%，300 对象平移 p95 为 16.73 ms。",
                    targetKind: .viewport(x: 0, y: 0, width: 1200, height: 800)),
    ]
    let tour = BoardTourPlayback(route: BoardTourRoute(stops: stops, spotlight: true), isTemporary: false)

    for mode in schemes {
      // 1. Board Template Picker Sheet
      try await ui.withWindow(
        BoardTemplatePickerSheet(canFillCurrent: true, availableHeight: 760) { _, _, _ in }
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)template-gallery.png"))
      }

      // 2. Release Notes History Folio
      let updater = AppUpdateController(currentVersion: "0.40.0")
      try await ui.withWindow(
        UpdateReleaseNotesSheet(mode: .history, updater: updater)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)release-notes.png"))
      }
    }

    // 3. Presentation Slide Overview Storyboard Grid
    try await ui.withWindow(
      BoardPresentationGridOverlay(
        tour: tour,
        focus: 1,
        columns: 2,
        preview: { $0.speakerNote },
        close: {},
        select: { _ in }
      )
      .frame(width: 820, height: 520)
      .preferredColorScheme(.dark)
    ) { window in
      window.appearance = NSAppearance(named: .darkAqua)
      try await Task.sleep(for: .milliseconds(300))
      try captureRetina(window, to: outDir.appendingPathComponent("presentation-storyboard.png"))
    }
  }
}
