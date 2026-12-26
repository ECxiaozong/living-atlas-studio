import AppKit
import CoreText
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveR2EmergentLensUITests {
  private let harness = BoardOfficeTests()
  private let ui = WaveQNeighborhoodJournalGridUITests()

  @Test func studyAndSourceShortcuts() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let note = try f.store.quickCaptureCard(title: "Moon", body: "Lunar {{gravity}}", at: .zero)
    let url = f.root.appendingPathComponent("Moon.pdf")
    var box = CGRect(x: 0, y: 0, width: 420, height: 320)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
    for line in ["Moon", "Tides"] {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 44, y: 120)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line,
        attributes: [.font: NSFont.systemFont(ofSize: 16)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try f.store.importPDF(at: url, deferPlacement: true)
    let document = try f.store.readablePDF(pdf)
    let text = try #require(document.findString("Tides", withOptions: []).first)
    let anchor = try PDFAnchor.capture(text, document: document, versionID: pdf.versionID)
    let excerpt = try f.store.createPDFExcerptCard(documentID: pdf.id, anchor: anchor,
      at: CGPoint(x: 410, y: 0)).entry
    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      let commands = board.commandPaletteItems()
      #expect(commands.contains { $0.id == "cmd.knowledge-locks" && $0.shortcut == "⌥⌘R" })
      #expect(commands.contains { $0.id == "cmd.atlas-graph" && $0.shortcut == "⇧⌘G" })
      board.toggleRecall(note)
      board.toggleRecall(excerpt)
      try await harness.settle(window)
      #expect(board.dueRecallCardIDs == [note.id, excerpt.id])
      try harness.key(window, "r", code: 15, mods: [.command, .option])
      try await harness.settle(window)
      try #require(ui.element("recall.sheet", in: window) != nil)
      #expect(board.recallQueue.first?.prompt == "Lunar […]")
      #expect(ui.element("recall.reveal", in: window) != nil)
      try harness.key(window, " ", code: 49)
      try await harness.settle(window)
      for r in RecallRating.allCases {
        #expect(ui.element("recall.rate." + r.id, in: window) != nil)
      }
      try await ui.press("recall.rate.good", in: window)
      let reviewed = try #require(f.store.recallCards().first { $0.placementID == note.id })
      #expect(reviewed.dueAt > Date.now && reviewed.intervalDays == 1)
      #expect(board.dueRecallCardIDs == [excerpt.id])
      try harness.key(window, "o", code: 31, mods: .command)
      try await harness.settle(window)
      #expect(board.lens == nil && board.selection == [excerpt.id])
      try await ui.press("card.recall.due." + excerpt.id, in: window)
      try await ui.press("recall.openPDF", in: window)
      guard case .pdf(let source) = board.quickReader else { Issue.record("Missing PDF reader"); return }
      #expect(source.anchor == anchor && source.anchor?.segments.first?.pageIndex == 1)
    }
  }

  @Test func tableDueFilter() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Locked", body: "First", at: .zero)
    let b = try f.store.quickCaptureCard(title: "Ordinary", body: "Second", at: .zero)
    try f.store.lockCardForRecall(placementID: a.id)
    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      try harness.key(window, "b", code: 11, mods: [.command, .option])
      try await harness.settle(window)
      let title = "board.tableKanban.title."
      #expect(ui.element(title + b.id, in: window) != nil)
      try await ui.press("board.tableKanban.dueFilter", in: window)
      #expect(ui.element(title + a.id, in: window) != nil)
      #expect(ui.element(title + b.id, in: window) == nil)
      try await ui.press("board.tableKanban.dueFilter", in: window)
      #expect(ui.element(title + b.id, in: window) != nil)
    }
  }

  @Test func graphTabsAndSpark() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Leaves", body: "diffusion", at: .zero)
    _ = try f.store.quickCaptureCard(title: "Branch", body: "[[Leaves]]", at: .zero)
    let remote = f.store.canvas(try f.store.createCanvasView(title: "Ocean").id)
    let b = try remote.quickCaptureCard(title: "Reef", body: "diffusion", at: .zero)
    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      try harness.key(window, "g", code: 5, mods: [.command, .shift])
      for _ in 0..<30 {
        try await harness.settle(window, 100)
        if ui.element("atlas.graph.sparkBridge", in: window) != nil { break }
      }
      for name in ["explorer", "canvas", "rail", "search"] {
        #expect(ui.element("atlas.graph." + name, in: window) != nil, "\(name)")
      }
      try await ui.press("atlas.graph.tab.hubs", in: window)
      try await ui.press("atlas.graph.tab.orphans", in: window)
      try await ui.press("atlas.graph.lock." + b.id, in: window)
      #expect(try f.store.dueRecallCards().first?.canvasID == remote.canvasID)
      try await ui.press("atlas.graph.tab.bridges", in: window)
      try await ui.press("atlas.graph.sparkBridge", in: window)
      let card = try #require(f.store.atlasMap().entries.first { $0.board?.synthesisMeta != nil })
      let meta = try #require(card.board?.synthesisMeta)
      #expect(meta.intent == .analogy && Set(meta.sourceIDs) == [a.id, b.id])
      #expect(try f.store.boardCards()[card.target]?.body.contains("[[Ocean/Reef]]") == true)
      #expect(ui.element("atlas.graph.explorer", in: window) == nil)
      let sources = try f.store.crossBoardSynthesisSources(pairs: [(f.store.canvasID, a.id), (remote.canvasID, b.id)])
      let controller = BoardSynthesisController(cardID: card.id, crossBoardSources: sources)
      let notice = await controller.receive(store: f.store) { emit in
        try await emit("Partial mapping")
        throw CancellationError()
      }
      #expect(notice == AtlasL10n.Synthesis.partial)
      let body = try #require(f.store.boardCards()[card.target]?.body)
      #expect(body.hasPrefix("Partial mapping") && body.contains("[[Ocean/Reef]]") && body.contains("/Leaves]]"))
    }
  }
}
