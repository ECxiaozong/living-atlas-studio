import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveBBSpatialStudySpotlightAndRelationsLockTests {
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
      if let found = ui.element(id, in: window) { return found }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw NSError(domain: "WaveBB", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing element \(id)"])
  }

  @Test func spotlightFilterMatchesClozeAndLockedCardsAccurately() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let clozeOnly = try f.store.quickCaptureCard(
      title: "填空卡",
      body: "用 {{认知突破}} 替代数值钥匙。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let lockedPlain = try f.store.quickCaptureCard(
      title: "普通锁卡",
      body: "不含填空但已手动加入知识锁的卡片。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 280, y: 0)
    )
    let codeFenceFakeCloze = try f.store.quickCaptureCard(
      title: "代码卡",
      body: "```swift\nlet x = \"{{not_cloze}}\"\n```",
      status: BoardTag("待定", .ochre),
      at: CGPoint(x: 560, y: 0)
    )

    _ = try f.store.lockCardForRecall(placementID: lockedPlain.id)
    let snapshot = try f.store.boardSnapshotScene(fullText: true)
    let entries = snapshot.map.entries
    let bodies: (MapEntry) -> String = { snapshot.cards[$0.target]?.body ?? "" }
    let titles: (MapEntry) -> String = { snapshot.cards[$0.target]?.title ?? "" }
    let lockedIDs: Set<String> = [lockedPlain.id]

    // Cloze filter skips code fences and matches only real cloze card!
    var clozeFilter = BoardSpotlightFilter()
    clozeFilter.onlyCloze = true
    #expect(clozeFilter.isActive)
    let clozeMatches = clozeFilter.matchingIDs(in: entries, marks: [], lockedIDs: lockedIDs, title: titles, body: bodies)
    #expect(clozeMatches == [clozeOnly.id])
    #expect(!clozeMatches.contains(codeFenceFakeCloze.id))

    // Locked filter matches only lockedPlain!
    var lockedFilter = BoardSpotlightFilter()
    lockedFilter.onlyLocked = true
    #expect(lockedFilter.isActive)
    let lockedMatches = lockedFilter.matchingIDs(in: entries, marks: [], lockedIDs: lockedIDs, title: titles, body: bodies)
    #expect(lockedMatches == [lockedPlain.id])

    // Combined filter requires both!
    var bothFilter = BoardSpotlightFilter()
    bothFilter.onlyCloze = true
    bothFilter.onlyLocked = true
    #expect(bothFilter.matchingIDs(in: entries, marks: [], lockedIDs: lockedIDs, title: titles, body: bodies).isEmpty)
  }

  @Test func spotlightBarStudyPillsAndRelationsPopoverToggleLockAndRetinaRender() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let c1 = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "箱庭探索用 {{认知突破}} 替代数值钥匙，关联 [[探索稳态回路]]。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let c2 = try f.store.quickCaptureCard(
      title: "探索稳态回路",
      body: "观察、假设与验证构成正反馈，呼应 知识锁机制 的核心洞见。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 340, y: 0)
    )
    _ = try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    _ = try f.store.lockCardForRecall(placementID: c1.id)
    try f.session.refreshAfterLifecycle(f.store)

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_BB_SHOTS"].flatMap {
      $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
    }

    // 1. Live BoardSpotlightBar on MapOverview: toggles Cloze and Locked pills!
    try await ui.withWindow(
      MapOverview(s: f.session, store: f.store, spotlightOpen: .constant(true))
        .defaultAppStorage(f.defaults)
        .frame(width: 1120, height: 680)
    ) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      try await harness.settle(window)

      _ = try await waitForElement("board.spotlight.cloze", in: window)
      _ = try await waitForElement("board.spotlight.locked", in: window)

      try await ui.press("board.spotlight.cloze", in: window)
      try await Task.sleep(for: .milliseconds(180))
      #expect(board.spotlightMatches == [c1.id])

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("spotlight-study-light.png"))
      }

      try await ui.press("board.spotlight.clear", in: window)
      try await Task.sleep(for: .milliseconds(150))
      #expect(board.spotlightMatches.count == 2)

      try await ui.press("board.spotlight.locked", in: window)
      try await Task.sleep(for: .milliseconds(180))
      #expect(board.spotlightMatches == [c1.id])
    }

    // 2. CardRelationsPopover: 1-click Knowledge Lock toggle + compact vertical craft in Light & Dark!
    var toggled = 0
    let popoverView = CardRelationsPopover(
      card: c1,
      title: "知识锁机制",
      candidates: [.init(id: c2.id, title: "探索稳态回路", region: nil)],
      load: { try f.store.cardGraphSummary(cardID: c1.id) },
      connect: { _, _ in },
      remove: { _ in },
      open: { _ in },
      jump: { _, _ in },
      close: {},
      onFocusNeighborhood: {},
      isRecallLocked: true,
      onToggleRecall: { toggled += 1 }
    )

    try await ui.withWindow(popoverView) { window in
      _ = try await waitForElement("card.relations.toggleRecall", in: window)
      try await Task.sleep(for: .milliseconds(200))
      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(180))
        try captureRetina(window, to: outDir.appendingPathComponent("relations-lock-light.png"))
      }
      try await ui.press("card.relations.toggleRecall", in: window)
      try await Task.sleep(for: .milliseconds(120))
      #expect(toggled == 1)
    }

    if let outDir {
      try await ui.withWindow(popoverView.preferredColorScheme(.dark)) { window in
        window.appearance = NSAppearance(named: .darkAqua)
        _ = try await waitForElement("card.relations.toggleRecall", in: window)
        try await Task.sleep(for: .milliseconds(200))
        try captureRetina(window, to: outDir.appendingPathComponent("relations-lock-dark.png"))
      }
    }
  }
}
