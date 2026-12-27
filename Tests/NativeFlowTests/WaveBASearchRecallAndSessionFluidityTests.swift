import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveBASearchRecallAndSessionFluidityTests {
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

  private func waitForElement(_ id: String, in window: NSWindow, attempts: Int = 50) async throws -> AnyObject {
    for _ in 0..<attempts {
      if let found = ui.element(id, in: window) {
        return found
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw NSError(domain: "WaveBA", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing element \(id)"])
  }

  @Test func searchHitRecallTargetResolvesCrossBoardAndTogglesKnowledgeLock() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let primaryBoard = f.store.canvasID
    let card1 = try f.store.quickCaptureCard(
      title: "知识锁与箱庭探索",
      body: "用 {{认知突破}} 替代数值钥匙，通过 {{结构同构}} 连接远距领域。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )

    // Create a second board and place another card there
    let secondBoard = try f.store.createCanvasView(title: "跨学科类比板")
    let secondStore = f.store.canvas(secondBoard.id)
    let card2 = try secondStore.quickCaptureCard(
      title: "拓扑成文路径",
      body: "从因果起点沿有向边汇入 {{长文草稿}}，保持版本化证据链完整。",
      status: BoardTag("方法", .ochre),
      at: CGPoint(x: 120, y: 80)
    )

    let index = try AtlasSearchIndex(store: f.store)
    let hitsPrimary = try index.matches("认知突破", scope: AtlasSearchScope())
    let hit1 = try #require(hitsPrimary.first { $0.kind == .content })
    let target1 = try #require(try f.store.recallTarget(for: hit1))
    #expect(target1.canvasID == primaryBoard)
    #expect(target1.placementID == card1.id)
    #expect(target1.isLocked == false)

    // Cross-board hit queried from primaryBoard resolves to secondBoard!
    let hitsSecond = try index.matches("长文草稿", scope: AtlasSearchScope())
    let hit2 = try #require(hitsSecond.first { $0.kind == .content })
    let target2 = try #require(try f.store.recallTarget(for: hit2))
    #expect(target2.canvasID == secondBoard.id)
    #expect(target2.placementID == card2.id)
    #expect(target2.isLocked == false)

    // Lock cross-board card directly from primary store!
    let locked2 = try f.store.lockCardForRecall(canvasID: target2.canvasID, placementID: target2.placementID)
    #expect(locked2.canvasID == secondBoard.id)
    #expect(locked2.placementID == card2.id)
    #expect(locked2.clozeSource != nil)
    #expect(try f.store.recallTarget(for: hit2)?.isLocked == true)

    // Unlock cleanly
    try f.store.unlockRecallCard(id: target2.recallID)
    #expect(try f.store.recallTarget(for: hit2)?.isLocked == false)
  }

  @Test func searchPanelLockToggleAndRecallSessionSkipUnlockAndRetinaRender() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let c1 = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "用 {{认知突破}} 替代数值钥匙，并借助 {{探索稳态回路}} 实现主动回忆。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let c2 = try f.store.quickCaptureCard(
      title: "跨界结构同构",
      body: "将物理相变与 {{认知跃迁}} 映射在同一张非线性空间图谱上。",
      status: BoardTag("类比", .ochre),
      at: CGPoint(x: 340, y: 0)
    )

    try f.session.refreshAfterLifecycle(f.store)

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_BA_SHOTS"].flatMap {
      $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
    }

    // 1. Live AtlasSearchPanel: auto-runs initialQuery, displays cloze badge + Knowledge Lock button, toggles lock!
    try await ui.withWindow(
      AtlasSearchPanel(
        store: f.store,
        profile: nil,
        onOpen: { _ in },
        onAsk: { _ in },
        initialQuery: "认知突破"
      )
      .environmentObject(f.session)
    ) { window in
      _ = try await waitForElement("atlas.search.toggleRecallLock", in: window)
      _ = try await waitForElement("atlas.search.clozeBadge", in: window)
      #expect(try f.store.recallCards().isEmpty)

      // Click toggle -> locks card1!
      try await ui.press("atlas.search.toggleRecallLock", in: window)
      try await Task.sleep(for: .milliseconds(250))
      #expect(try f.store.recallCards().count == 1)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("search-recall-lock-light.png"))
      }
    }

    if let outDir {
      try await ui.withWindow(
        AtlasSearchPanel(
          store: f.store,
          profile: nil,
          onOpen: { _ in },
          onAsk: { _ in },
          initialQuery: "认知突破"
        )
        .environmentObject(f.session)
        .preferredColorScheme(.dark)
      ) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        _ = try await waitForElement("atlas.search.toggleRecallLock", in: window)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("search-recall-lock-dark.png"))
      }
    }

    // 2. Lock second card too, then test KnowledgeRecallSheet: remaining pill, Skip rotation, Unlock!
    _ = try f.store.lockCardForRecall(placementID: c2.id)
    #expect(try f.store.recallCards().count == 2)

    try await ui.withWindow(
      MapOverview(s: f.session, store: f.store)
        .defaultAppStorage(f.defaults)
        .frame(width: 1120, height: 740)
    ) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.openLens(.recall, startingAt: c1.id)
      try await harness.settle(window)
      _ = try await waitForElement("recall.remaining", in: window)
      _ = try await waitForElement("recall.skip", in: window)
      _ = try await waitForElement("recall.unlockCard", in: window)

      #expect(board.recallQueue.first?.placementID == c1.id)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(220))
        try captureRetina(window, to: outDir.appendingPathComponent("recall-session-light.png"))
      }

      // Skip rotates c1 -> back, c2 -> front without mutating SRS!
      try await ui.press("recall.skip", in: window)
      try await Task.sleep(for: .milliseconds(200))
      #expect(board.recallQueue.first?.placementID == c2.id)
      #expect(board.recallQueue.count == 2)
      let allAfterSkip = try f.store.recallCards()
      #expect(allAfterSkip.allSatisfy { $0.repetitions == 0 && $0.lastReviewedAt == nil })

      // Also verify keyboard 'S' skips back to c1!
      try harness.key(window, "s", code: 1, mods: [])
      try await Task.sleep(for: .milliseconds(200))
      #expect(board.recallQueue.first?.placementID == c1.id)

      // Unlock current card (c1) removes it cleanly -> only c2 remains!
      try await ui.press("recall.unlockCard", in: window)
      try await Task.sleep(for: .milliseconds(220))
      #expect(try f.store.recallCards().count == 1)
      #expect(board.recallQueue.first?.placementID == c2.id)
    }

    if let outDir {
      _ = try f.store.lockCardForRecall(placementID: c1.id)
      try await ui.withWindow(
        MapOverview(s: f.session, store: f.store)
          .defaultAppStorage(f.defaults)
          .frame(width: 1120, height: 740)
          .preferredColorScheme(.dark)
      ) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        let board = try #require(f.session.mountedCanvas(f.store))
        board.openLens(.recall, startingAt: c1.id)
        try await harness.settle(window)
        _ = try await waitForElement("recall.skip", in: window)
        try await Task.sleep(for: .milliseconds(220))
        try captureRetina(window, to: outDir.appendingPathComponent("recall-session-dark.png"))
      }
    }
  }
}
