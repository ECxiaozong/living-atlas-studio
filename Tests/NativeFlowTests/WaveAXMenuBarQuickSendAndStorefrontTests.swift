import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAXMenuBarQuickSendAndStorefrontTests {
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

  @Test func menuBarPopoverQuickSendPromotesClozeNoteAndArmsKnowledgeLock() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let inboxDir = f.root.appendingPathComponent("menubar-inbox", isDirectory: true)
    let inboxStore = GlobalInboxStore(directory: inboxDir)
    let clozeNote = try inboxStore.add(
      body: "认知脚手架：将复杂问题拆解为 {{可验证的最小子目标}} #学习法"
    )
    let plainNote = try inboxStore.add(
      body: "整理下周答辩演示案例 #计划"
    )
    let controller = GlobalInboxController(store: inboxStore)
    controller.reload()

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_AX_SHOTS"]
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    for mode in schemes {
      try await ui.withWindow(
        GlobalInboxPopoverView(
          controller: controller,
          draft: "记录一个 {{新灵感}} #涌现",
          sendToBoard: { note in
            controller.send(note, into: f.store, at: CGPoint(x: 120, y: 80))
          },
          openInbox: Button(AtlasL10n.Inbox.openInbox) {}
        )
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        if let outDir {
          try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)menubar-quick-send.png"))
        }
        if mode.prefix.isEmpty {
          #expect(ui.element("inbox.menubar.cloze.\(clozeNote.id)", in: window) != nil)
          #expect(ui.element("inbox.menubar.cloze.\(plainNote.id)", in: window) == nil)
          #expect(ui.element("inbox.menubar.send.\(clozeNote.id)", in: window) != nil)

          try await ui.press("inbox.menubar.send.\(clozeNote.id)", in: window)
          try await Task.sleep(for: .milliseconds(200))
          let deck = try f.store.recallCards()
          #expect(deck.count == 1)
          #expect(deck.first?.clozeSource != nil)
        }
      }
    }
  }
}
