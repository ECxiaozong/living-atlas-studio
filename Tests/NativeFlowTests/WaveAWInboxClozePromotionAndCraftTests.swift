import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAWInboxClozePromotionAndCraftTests {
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

  @Test func promotingClozeInboxNoteAutoArmsKnowledgeLock() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let inboxDir = f.root.appendingPathComponent("inbox", isDirectory: true)
    let inbox = GlobalInboxStore(directory: inboxDir)

    let clozeNote = try inbox.add(
      body: "认知失调理论：当信念与行为冲突时，个体往往通过 {{合理化}} 降低心理不适 #心理学"
    )
    let plainNote = try inbox.add(
      body: "普通灵感：下周整理文献对比表 #研究"
    )

    let promotedCloze = try inbox.sendToBoard(noteID: clozeNote.id, into: f.store, at: CGPoint(x: 0, y: 0))
    let promotedPlain = try inbox.sendToBoard(noteID: plainNote.id, into: f.store, at: CGPoint(x: 240, y: 0))

    let deck = try f.store.recallCards()
    #expect(deck.count == 1)
    #expect(deck.first?.placementID == promotedCloze.entry.id)
    #expect(deck.first?.clozeSource != nil)
    #expect(deck.first?.prompt.contains("[…]") == true)
    #expect(!deck.contains { $0.placementID == promotedPlain.entry.id })
  }

  @Test func renderInboxAndQuickCaptureSegmentedCraftWhenRequested() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let inboxDir = f.root.appendingPathComponent("inbox-ui", isDirectory: true)
    let inboxStore = GlobalInboxStore(directory: inboxDir)
    let note = try inboxStore.add(
      body: "箱庭知识锁：用 {{认知突破}} 替代数值钥匙，让探索本身成为奖励 #游戏设计 #架构"
    )
    let controller = GlobalInboxController(store: inboxStore)
    controller.reload()

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_AW_SHOTS"]
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      // 1. GlobalInboxView with AtlasSegmentedControl filters + brass composer + cloze badge
      try await ui.withWindow(
        GlobalInboxView(
          controller: controller,
          board: f.store,
          draft: "涌现式设计：所有视角共享同一份 {{版本化卡片}} #涌现"
        )
        .frame(width: 820, height: 680)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        if mode.prefix.isEmpty {
          #expect(ui.element("inbox.filter.all", in: window) != nil)
          #expect(ui.element("inbox.filter.images", in: window) != nil)
          #expect(ui.element("inbox.filter.pinned", in: window) != nil)
          #expect(ui.element("inbox.composer.clozeBadge", in: window) != nil)
          #expect(ui.element("inbox.card.cloze.\(note.id)", in: window) != nil)
        }
        if let outDir {
          try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)global-inbox.png"))
        }
      }

      // 2. QuickCaptureCardSheet with AtlasSegmentedControl destination switcher
      try await ui.withWindow(
        QuickCaptureCardSheet(
          regions: [],
          defaultRegionID: nil,
          inbox: controller,
          close: {},
          initialBody: "用 {{结构同构}} 连接两个看似无关的领域 #类比",
          saveWithRecall: { _, _, _, _, _, _ in }
        )
        .padding(24)
        .background(AtlasPalette.paperInset)
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        if mode.prefix.isEmpty {
          #expect(ui.element("board.capture.dest.board", in: window) != nil)
          #expect(ui.element("board.capture.dest.inbox", in: window) != nil)
        }
        if let outDir {
          try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)quick-capture.png"))
        }
      }
    }
  }
}
