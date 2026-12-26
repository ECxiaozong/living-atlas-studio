import AppKit
import CoreText
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct StorefrontScreenshotTests {
  private let harness = BoardOfficeTests()
  private let ui = WaveQNeighborhoodJournalGridUITests()

  private func captureRetina(_ window: NSWindow, to url: URL) throws {
    guard let view = window.contentView else {
      throw NSError(domain: "StorefrontScreenshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing contentView"])
    }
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
    ) else {
      throw NSError(domain: "StorefrontScreenshot", code: 2, userInfo: [NSLocalizedDescriptionKey: "Bitmap allocation failed"])
    }
    rep.size = bounds.size
    view.cacheDisplay(in: bounds, to: rep)
    // PDFView uses CATiledLayer which AppKit's cacheDisplay leaves blank; composite visible PDFPage directly into the 2x bitmap.
    if let pdfView = harness.native(PDFView.self, in: view),
       let page = pdfView.currentPage ?? pdfView.document?.page(at: 0),
       let ctx = NSGraphicsContext(bitmapImageRep: rep) {
      let rawRect = pdfView.convert(pdfView.bounds, to: view)
      let pdfRectInView = view.isFlipped
        ? CGRect(x: rawRect.minX, y: bounds.height - rawRect.maxY, width: rawRect.width, height: rawRect.height)
        : rawRect
      let pageBounds = page.bounds(for: .mediaBox)
      let pad: CGFloat = 20
      let availW = max(1, pdfRectInView.width - pad * 2)
      let availH = max(1, pdfRectInView.height - pad * 2)
      let scale = min(availW / max(1, pageBounds.width), availH / max(1, pageBounds.height))
      let drawW = pageBounds.width * scale
      let drawH = pageBounds.height * scale
      let drawX = pdfRectInView.minX + (pdfRectInView.width - drawW) / 2
      let drawY = pdfRectInView.minY + (pdfRectInView.height - drawH) / 2
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = ctx
      let cg = ctx.cgContext
      cg.saveGState()
      cg.clip(to: pdfRectInView)
      cg.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.14).cgColor)
      cg.setFillColor(NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.95, alpha: 1).cgColor)
      cg.fill(CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
      cg.setShadow(offset: .zero, blur: 0, color: nil)
      cg.translateBy(x: drawX, y: drawY)
      cg.scaleBy(x: scale, y: scale)
      page.draw(with: .mediaBox, to: cg)
      cg.restoreGState()
      NSGraphicsContext.restoreGraphicsState()
    }
    guard let png = rep.representation(using: .png, properties: [:]) else {
      throw NSError(domain: "StorefrontScreenshot", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: url, options: .atomic)
  }

  private func buildPDF(at url: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 520, height: 700)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    let pages: [(title: String, body: [String])] = [
      ("1. Knowledge Locks & Emergent Space", [
        "Spatial design turns passive recall into active environmental inquiry.",
        "When learners traverse interconnected regions, each discovery unlocks",
        "new interpretations of previously visited landmarks without hard gates.",
        "Cross-domain analogies emerge when distant clusters share structural",
        "invariants rather than superficial lexical labels."
      ]),
      ("2. Feedback Loops in Living Systems", [
        "Second-order cybernetics demonstrates that observers remain coupled",
        "to the dynamic system they model. Local-first tools preserve epistemic",
        "agency by keeping source evidence immutable beside evolving synthesis.",
        "Active cloze retrieval anchors fragile insights directly to primary pages."
      ])
    ]
    for page in pages {
      cg.beginPDFPage(nil)
      cg.setFillColor(NSColor(calibratedRed: 0.99, green: 0.98, blue: 0.95, alpha: 1).cgColor)
      cg.fill(box)
      let inkColor = NSColor(calibratedRed: 0.14, green: 0.18, blue: 0.21, alpha: 1)
      var y: CGFloat = 620
      let header = NSAttributedString(
        string: page.title,
        attributes: [
          .font: NSFont(name: "Georgia-Bold", size: 20) ?? NSFont.boldSystemFont(ofSize: 20),
          .foregroundColor: inkColor
        ]
      )
      cg.textPosition = CGPoint(x: 52, y: y)
      CTLineDraw(CTLineCreateWithAttributedString(header), cg)
      y -= 42
      for line in page.body {
        let attr = NSAttributedString(
          string: line,
          attributes: [
            .font: NSFont(name: "Georgia", size: 14) ?? NSFont.systemFont(ofSize: 14),
            .foregroundColor: inkColor
          ]
        )
        cg.textPosition = CGPoint(x: 52, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(attr), cg)
        y -= 28
      }
      cg.endPDFPage()
    }
    cg.closePDF()
  }

  @Test func captureStorefrontArtworksWhenRequested() async throws {
    guard let outPath = ProcessInfo.processInfo.environment["ATLAS_STOREFRONT_SHOTS"],
          !outPath.isEmpty else { return }
    let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
    let captureDark = ProcessInfo.processInfo.environment["ATLAS_STOREFRONT_DARK"] == "1"

    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }

    // Configure clean keyless local Ollama profile for Settings Models shot
    let ollama = try ProviderProfile(address: "http://localhost:11434/v1", model: "qwen2.5:14b")
    f.session.profile = ollama
    f.session.settingsSection = .models

    // Build rich interdisciplinary 3-board Atlas for Kanban, Atlas Graph, Recall, and Split Studio
    let pdfURL = f.root.appendingPathComponent("EmergentSpatialSystems.pdf")
    try buildPDF(at: pdfURL)
    let pdf = try f.store.importPDF(at: pdfURL, deferPlacement: true)
    let document = try f.store.readablePDF(pdf)
    let match = try #require(document.findString("Second-order cybernetics", withOptions: []).first)
    let anchor = try PDFAnchor.capture(match, document: document, versionID: pdf.versionID)

    let rDesign = try f.store.createMapRegion(title: "箱庭与知识锁", frame: CGRect(x: 0, y: 0, width: 640, height: 420))
    let rFeedback = try f.store.createMapRegion(title: "控制论与反馈回路", frame: CGRect(x: 720, y: 0, width: 640, height: 420))

    let c1 = try f.store.captureInboxCards(
      title: "箱庭叙事中的「知识锁」机制",
      body: "玩家不是靠数值钥匙开门，而是靠{{理解环境规则的顿悟}}解锁原本早已可见的旧地标。关联 [[正负反馈与稳态]]",
      tags: ["设计哲学", "涌现"], images: [],
      status: BoardTag("已定稿", .sage), regionID: rDesign, at: CGPoint(x: 120, y: 120)
    ).first!
    let c2 = try f.store.captureInboxCards(
      title: "引力视野与三点引导构图",
      body: "通过高塔、神庙与山脊构成远中近景视线锚点，让探索动机自然涌现，无需任务列表强驱动。",
      tags: ["空间叙事", "视觉引导"], images: [],
      status: BoardTag("核心", .slate), regionID: rDesign, at: CGPoint(x: 420, y: 120)
    ).first!
    let c3 = try f.store.captureInboxCards(
      title: "正负反馈与稳态",
      body: "系统通过负反馈抑制偏差、通过正反馈放大涌现相变，维持动态平衡。",
      tags: ["系统论", "涌现"], images: [],
      status: BoardTag("待定", .ochre), regionID: rFeedback, at: CGPoint(x: 840, y: 120)
    ).first!
    let c4 = try f.store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor, at: CGPoint(x: 1120, y: 140)).entry
    _ = try f.store.replaceBoardStatusTag(placementIDs: [c4.id], status: "已定稿", exclusive: true)
    _ = try f.store.captureInboxCards(
      title: "跨界类比的幻觉边界",
      body: "警惕表面词汇相似而底层因果结构断裂的伪类比，必须对照原始 PDF 证据逐条检验。",
      tags: ["方法论", "风险核验"], images: [],
      status: BoardTag("风险", .terracotta), regionID: rFeedback, at: CGPoint(x: 980, y: 310)
    )
    try f.store.connectCards(fromCardID: c1.id, toCardID: c2.id, relation: .supports)
    try f.store.connectCards(fromCardID: c3.id, toCardID: c4.id, relation: .depends_on)
    try f.store.lockCardForRecall(placementID: c1.id)
    try f.store.lockCardForRecall(placementID: c4.id)

    // Second & Third Boards for Atlas-Wide Graph & Cross-Cluster Bridge Radar
    let archID = try f.store.createCanvasView(title: "建筑空间叙事").id
    let arch = f.store.canvas(archID)
    let a1 = try arch.captureInboxCards(
      title: "园林借景与回环路径",
      body: "苏州园林通过漏窗与曲径制造视觉悬念，让旧景在新视角下重获意义。",
      tags: ["空间叙事", "设计哲学"], images: [],
      status: BoardTag("已定稿", .sage), at: CGPoint(x: 100, y: 100)
    ).first!
    let a2 = try arch.captureInboxCards(
      title: "尺度突变与空间仪式感",
      body: "先抑后扬的入口压缩空间后豁然开朗，强化身体对秩序的感知。关联 [[园林借景与回环路径]]",
      tags: ["视觉引导"], images: [],
      at: CGPoint(x: 420, y: 120)
    ).first!
    try arch.connectCards(fromCardID: a1.id, toCardID: a2.id, relation: .supports)

    let bioID = try f.store.createCanvasView(title: "生态自组织与进化").id
    let bio = f.store.canvas(bioID)
    let b1 = try bio.captureInboxCards(
      title: "蚁群信息素与分布式涌现",
      body: "没有中央指挥官，仅靠局部信息素正负反馈与挥发衰减即可涌现全局最短路径。",
      tags: ["系统论", "涌现"], images: [],
      at: CGPoint(x: 120, y: 120)
    ).first!
    _ = try bio.quickCaptureCard(
      title: "孤立观察：潮汐节律",
      body: "待归档的海岸带周期记录。",
      at: CGPoint(x: 440, y: 260)
    )
    try bio.lockCardForRecall(placementID: b1.id)

    // Compose a trail essay for Split Studio right pane
    let essay = try f.store.composeEssayDraft(from: [c1.id, c2.id, c3.id, c4.id], title: "从箱庭知识锁到二阶控制论", isChinese: true)

    let schemes: [(prefix: String, appearance: NSAppearance.Name, scheme: ColorScheme)] = captureDark
      ? [("", .aqua, .light), ("dark-", .darkAqua, .dark)]
      : [("", .aqua, .light)]

    for mode in schemes {
      // 1. Settings Models (Keyless Local Ollama — clean, zero red banner)
      try await ui.withWindow(
        SettingsCenterView()
          .environmentObject(f.session)
          .defaultAppStorage(f.defaults)
          .frame(width: 980, height: 680)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 980, height: 680))
        try await harness.settle(window, 450)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)settings-models.png"))
      }

      // 2. Table/Kanban + Knowledge Locks + Atlas Graph Radar
      try await ui.withWindow(
        MapOverview(s: f.session, store: f.store)
          .defaultAppStorage(f.defaults)
          .frame(width: 1280, height: 800)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 1280, height: 800))
        try await harness.settle(window, 400)
        let board = try #require(f.session.mountedCanvas(f.store))

        // 2a. Kanban Board View
        board.toggleTableKanban()
        try await harness.settle(window, 350)
        if let picker = harness.native(NSSegmentedControl.self, in: window.contentView!) {
          picker.selectedSegment = 1
          _ = picker.sendAction(picker.action, to: picker.target)
          try await harness.settle(window, 350)
        }
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)board-kanban.png"))
        board.toggleTableKanban()
        try await harness.settle(window, 200)

        // 2b. Knowledge Locks (Revealed Folio)
        board.openLens(.recall, startingAt: c1.id)
        try await harness.settle(window, 350)
        board.recallRevealed = true
        try await harness.settle(window, 350)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)knowledge-locks.png"))
        board.closeLens()
        try await harness.settle(window, 200)

        // 2c. Atlas-Wide Graph & Cross-Cluster Bridge Radar
        board.openLens(.graph)
        for _ in 0..<25 {
          try await harness.settle(window, 120)
          if ui.element("atlas.graph.sparkBridge", in: window) != nil { break }
        }
        if let crossCard = ui.element("atlas.graph.bridgeCard.1", in: window) ?? ui.element("atlas.graph.bridgeCard.0", in: window) {
          _ = crossCard.accessibilityPerformPress?()
        }
        try await harness.settle(window, 450)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)atlas-graph-radar.png"))
        board.closeLens()
      }

      // 3. Split-View PDF + Trail Essay Studio
      f.session.openDocument(pdf)
      f.session.openWritingDraft(essay.writing)
      f.session.readingSplitNotes = true
      try await ui.withWindow(
        Workspace()
          .environmentObject(f.session)
          .defaultAppStorage(f.defaults)
          .frame(width: 1360, height: 840)
          .preferredColorScheme(mode.scheme)
      ) { window in
        window.appearance = NSAppearance(named: mode.appearance)
        window.setContentSize(NSSize(width: 1360, height: 840))
        try await harness.settle(window, 500)
        try captureRetina(window, to: outDir.appendingPathComponent("\(mode.prefix)split-reading-studio.png"))
      }
      f.session.readingSplitNotes = false
    }
  }
}
