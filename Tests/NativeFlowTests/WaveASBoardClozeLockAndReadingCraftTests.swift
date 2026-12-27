import AppKit
import CoreText
import Foundation
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveASBoardClozeLockAndReadingCraftTests {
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

  private func makeSamplePDF(at url: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 520, height: 680)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for page in ["Living Atlas Archival Study: Knowledge Locks and Spatial Inquiry", "Chapter 2: Emergent Multiplicative Design"] {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 48, y: 580)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: page,
        attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
  }

  @Test func boardClozeDiscoveryAndIdempotentLockAll() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let cloze1 = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "箱庭探索用 {{认知突破}} 替代数值钥匙，形成探索闭环。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    let cloze2 = try f.store.quickCaptureCard(
      title: "拓扑成文",
      body: "按 {{有向因果拓扑序}} 把卡片串联成带脚注的长文草稿。",
      status: BoardTag("进行中", .ochre),
      at: CGPoint(x: 240, y: 0)
    )
    // Should be ignored: braces only inside code span and LaTeX math
    _ = try f.store.quickCaptureCard(
      title: "代码与公式豁免",
      body: "行内代码 `{{not_a_cloze}}` 与公式 $\\frac{{1}}{{2}}$ 不应误判为填空。",
      status: BoardTag("草案", .slate),
      at: CGPoint(x: 480, y: 0)
    )
    // Should be ignored: plain card without cloze
    _ = try f.store.quickCaptureCard(
      title: "普通卡片",
      body: "没有任何填空标记的常规说明。",
      status: nil,
      at: CGPoint(x: 720, y: 0)
    )

    let discovered = try f.store.boardClozePlacementIDs(unlockedOnly: true)
    #expect(Set(discovered) == Set([cloze1.id, cloze2.id]))

    // Lock one manually first; unlocked discovery should shrink to 1
    _ = try f.store.lockCardForRecall(placementID: cloze1.id)
    #expect(try f.store.boardClozePlacementIDs(unlockedOnly: true) == [cloze2.id])
    #expect(Set(try f.store.boardClozePlacementIDs(unlockedOnly: false)) == Set([cloze1.id, cloze2.id]))

    // Lock remaining cloze cards on board
    let added = try f.store.lockAllClozeCardsOnBoard()
    #expect(added == 1)
    #expect(try f.store.boardClozePlacementIDs(unlockedOnly: true).isEmpty)

    // Idempotent second run adds 0
    #expect(try f.store.lockAllClozeCardsOnBoard() == 0)
    let deck = try f.store.recallCards()
    #expect(deck.count == 2)
    #expect(deck.allSatisfy { $0.clozeSource != nil })
  }

  @Test func commandPaletteAndRecallEmptyStateOneClickLockFlow() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    _ = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "箱庭设计利用 {{认知突破}} 替代数值钥匙，让观察直接转化为可达路径。",
      status: BoardTag("核心", .sage),
      at: CGPoint(x: 0, y: 0)
    )
    _ = try f.store.quickCaptureCard(
      title: "三层图谱解耦",
      body: "严格区分 {{原文追问来源}}、主题归属与后验语义关系。",
      status: BoardTag("已定稿", .slate),
      at: CGPoint(x: 260, y: 0)
    )

    #expect(CanvasCommandPalette.cliCommandMap["cmd.lock-board-clozes"] == "ui.command")

    let outDir = ProcessInfo.processInfo.environment["ATLAS_WAVE_AS_SHOTS"]
      .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    try await ui.withWindow(
      MapOverview(s: f.session, store: f.store)
        .defaultAppStorage(f.defaults)
        .frame(width: 1020, height: 680)
    ) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      #expect(board.commandPaletteItems().contains { $0.id == "cmd.lock-board-clozes" })

      try harness.key(window, "r", code: 15, mods: [.command, .option])
      try await harness.settle(window)
      #expect(board.unlockedBoardClozeCount == 2)
      #expect(ui.element("recall.lockBoardClozes", in: window) != nil)
      #expect(ui.element("recall.emptyLockBoardClozes", in: window) != nil)

      if let outDir {
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("recall-lock-clozes.png"))

        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(250))
        try captureRetina(window, to: outDir.appendingPathComponent("dark-recall-lock-clozes.png"))
        window.appearance = NSAppearance(named: .aqua)
      }

      // Click 1-click CTA in empty state → deck immediately populates and jumps straight to active recall!
      try await ui.press("recall.emptyLockBoardClozes", in: window)
      try await harness.settle(window)
      #expect(board.unlockedBoardClozeCount == 0)
      #expect(board.recallQueue.count == 2)
      #expect(ui.element("recall.reveal", in: window) != nil)
      #expect(ui.element("recall.lockBoardClozes", in: window) == nil)
    }
  }

  @Test func renderReadingPaperCraftRetinaWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_WAVE_AS_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = [
      ("", .aqua, .light),
      ("dark-", .darkAqua, .dark)
    ]

    // 1. Empty ReadingPaper archival compass drop zone
    f.session.area = .library
    for mode in schemes {
      try await ui.withWindow(
        ReadingPaper(s: f.session, store: f.store, selection: .constant(nil))
          .frame(width: 960, height: 600)
          .background(AtlasPalette.paperInset)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)reading-paper-empty.png"))
      }
    }

    // 2. Populated ReadingPaper with source sidebar + open PDF Find Bar
    let pdfURL = f.root.appendingPathComponent("Archival_Study_Paper.pdf")
    try makeSamplePDF(at: pdfURL)
    let pdf = try f.store.importPDF(at: pdfURL, deferPlacement: true)
    try f.session.refreshAfterLifecycle(f.store)
    f.session.openDocument(pdf)
    f.session.area = .library

    for mode in schemes {
      try await ui.withWindow(
        ReadingPaper(s: f.session, store: f.store, selection: .constant(nil))
          .frame(width: 1080, height: 640)
          .background(AtlasPalette.paperInset)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        try await Task.sleep(for: .milliseconds(300))
        try await ui.press("pdf.find.toggle", in: window)
        try await Task.sleep(for: .milliseconds(350))
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)reading-paper-findbar.png"))
      }
    }
  }
}
