import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveATWritingBacklinksAndFolioCraftTests {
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

  @Test func writingBacklinksResolvesAcrossBoardsIncludingUnplacedNotes() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    // Create an unplaced Markdown note in WritingDesk
    let note = try f.store.createWriting(
      .markdown,
      initialText: "# 涌现式设计\n\n让每一项核心功能都以乘法互相放大，零孤岛。\n\n## 关键案例\n\n参考 {{知识锁}} 与 [04:12]。",
      title: "涌现式设计"
    )

    // Board 1 (default): card referencing the note via [[涌现式设计]]
    let c1 = try f.store.quickCaptureCard(
      title: "箱庭知识锁机制",
      body: "这一机制是 [[涌现式设计]] 在自主探索学习中的典型落点。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    // Board 1: unrelated card
    _ = try f.store.quickCaptureCard(
      title: "无关卡片",
      body: "普通记录，没有提及该笔记。",
      status: nil,
      at: CGPoint(x: 240, y: 0)
    )

    // Board 2: second board also referencing the same note
    let board2 = try f.store.createCanvasView(title: "跨学科类比实验")
    let store2 = f.store.canvas(board2.id)
    let c2 = try store2.quickCaptureCard(
      title: "塞尔达箱庭结构同构",
      body: "对比海拉鲁与知识图谱，均体现 [[涌现式设计|涌现乘法原则]] 的力量。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 0, y: 0)
    )

    let links = try f.store.writingBacklinks(documentID: note.id, title: note.displayTitle)
    #expect(links.count == 2)
    // Current board backlink comes first
    #expect(links[0].sourceCardID == c1.id)
    #expect(links[0].isCurrentCanvas == true)
    #expect(links[0].snippet.contains("涌现式设计"))
    #expect(links[1].sourceCardID == c2.id)
    #expect(links[1].sourceCanvasID == board2.id)
    #expect(links[1].sourceCanvasTitle == "跨学科类比实验")
    #expect(links[1].isCurrentCanvas == false)
  }

  @Test func writingDeskColophonBacklinksPillAndPopoverRender() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let note = try f.store.createWriting(
      .markdown,
      initialText: "# 涌现式设计\n\n核心理念：每一项新能力都与版本化原文、三层图谱、零冗余视图和 {{知识锁}} 产生乘法效应。\n\n## 结构同构\n\n参见 [[箱庭知识锁机制]]，并在 [04:12] 处复盘关键转折。",
      title: "涌现式设计"
    )
    let c1 = try f.store.quickCaptureCard(
      title: "箱庭知识锁机制",
      body: "这是 [[涌现式设计]] 在空间笔记中最直接的工程落点，用认知突破替代机械重复。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let board2 = try f.store.createCanvasView(title: "论文写作台")
    let store2 = f.store.canvas(board2.id)
    _ = try store2.quickCaptureCard(
      title: "第 3 章架构总览",
      body: "本章系统论证 [[涌现式设计]] 如何消除工具割裂与数据孤岛。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 0, y: 0)
    )

    let backlinks = try f.store.writingBacklinks(documentID: note.id, title: note.displayTitle)
    #expect(backlinks.count == 2)

    var openedTarget: (String, String)?
    try await ui.withWindow(
      WritingDesk(
        store: f.store,
        initialItemID: note.id,
        onOpenCard: { canvasID, cardID in openedTarget = (canvasID, cardID) }
      )
      .frame(width: 980, height: 620)
      .background(AtlasPalette.paperInset)
    ) { window in
      try await Task.sleep(for: .milliseconds(450))
      #expect(ui.element("writing.colophon.backlinks", in: window) != nil)

      if let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AT_SHOTS"], !outPath.isEmpty {
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("writing-desk-folio.png"))

        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("dark-writing-desk-folio.png"))
        window.appearance = NSAppearance(named: .aqua)
      }
    }

    // Verify popover view + callback directly and capture 2x Retina Light & Dark
    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]
    for mode in schemes {
      try await ui.withWindow(
        WritingBacklinksPopoverView(title: note.displayTitle, backlinks: backlinks) { item in
          openedTarget = (item.sourceCanvasID, item.sourceCardID)
        }
        .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        if mode.prefix.isEmpty {
          try await ui.press("writing.colophon.backlink.\(c1.id)", in: window)
          #expect(openedTarget?.0 == f.store.canvasID)
          #expect(openedTarget?.1 == c1.id)
        }
        if let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AT_SHOTS"], !outPath.isEmpty {
          let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
          try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)backlinks-popover.png"))
        }
      }
    }
  }
}
