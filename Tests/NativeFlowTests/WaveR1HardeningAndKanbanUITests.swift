import AppKit
import CoreText
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveR1HardeningAndKanbanUITests {
  private let harness = BoardOfficeTests()
  private let ui = WaveQNeighborhoodJournalGridUITests()

  @Test func imeNeighborhoodRefocusAndSynchronousBadges() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Root", body: "", at: .zero)
    let b = try f.store.quickCaptureCard(title: "Leaf", body: "[[Root]]", at: .zero)
    try await ui.withWindow(MapOverview(s: f.session, store: f.store, selection: [a.id]).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      try #require(board.cardLinkCounts[a.id] == 1)
      for _ in 0..<3 {
        board.update()
        #expect(board.cardLinkCounts[a.id] == 1)
      }
      for id in [a.id, b.id, b.id] {
        let expected = board.neighborhoodRootID == id ? nil : id
        board.selection = [id]
        try harness.key(window, "Ｈ", code: 4, mods: [.command, .shift])
        try await harness.settle(window, 100)
        #expect(board.neighborhoodRootID == expected)
      }
    }
  }

  @Test func gridOwnsNavigationAndPreview() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let card = try f.store.quickCaptureCard(title: "Tides", body: "Lunar cycle", at: .zero)
    let stops = (0..<12).map { BoardTourStop(title: "Stop \($0)", targetKind: .card(id: card.id)) }
    try f.store.saveBoardTourRoute(.init(stops: stops))
    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.startBoardTour(byRegion: false)
      try await harness.settle(window)
      #expect(board.tourPreview(stops[0]) == "Lunar cycle")
      board.tourPopoverOpen = true
      try harness.key(window, "g", code: 5)
      #expect(!board.showsTourGrid)
      board.tourPopoverOpen = false
      try harness.key(window, "Ｇ", code: 5)
      try await harness.settle(window)
      try #require(board.showsTourGrid)
      try harness.key(window, "\u{f701}", code: 125)
      #expect(board.tourGridFocus == board.tourGridColumns)
      try harness.key(window, "\u{f700}", code: 126)
      try harness.key(window, "\u{f703}", code: 124)
      for code: UInt16 in [49, 121, 116, 32] {
        try harness.key(window, code == 32 ? "u" : " ", code: code)
        #expect(board.boardTour?.index == 0 && board.tourGridFocus == 1)
      }
      try harness.key(window, "\r", code: 36)
      #expect(!board.showsTourGrid && board.boardTour?.index == 1)
      try harness.key(window, "g", code: 5)
      try harness.key(window, "\u{f702}", code: 123)
      try harness.key(window, "\u{1b}", code: 53)
      #expect(!board.showsTourGrid && board.boardTour?.index == 1)
    }
  }

  @Test func inlineContextRetryAndResign() async throws {
    let left = String(repeating: "🌊", count: 500), right = String(repeating: "风", count: 500)
    let text = "EXCLUDED" + left + "edit" + right + "EXCLUDED"
    let profile = try ProviderProfile(address: "http://localhost:11434/v1", model: "test")
    var calls = 0
    try await ui.withWindow(BoardTextEditor(text: .constant(text), placeholder: "", focus: false)) { window in
      let editor = try #require(harness.native(BoardWikiLinkTextView.self, in: window.contentView!))
      editor.inlineAIProvider = {
        (profile, nil, { request, _, emit in
          #expect(request.question.contains(left) && request.question.contains(right))
          #expect(!request.question.contains("EXCLUDED"))
          calls += 1
          if calls == 1 { throw NSError(domain: "test", code: 429, userInfo: [NSLocalizedDescriptionKey: "HTTP 429"]) }
          try await Task.sleep(for: .milliseconds(240))
          try await emit("revision")
        })
      }
      try #require(window.makeFirstResponder(editor))
      editor.setSelectedRange((text as NSString).range(of: "edit"))
      editor.openInlineAI()
      let panel = try #require(editor.inlineAIPanel)
      defer { panel.dismiss() }
      try await harness.settle(panel, 180)
      try await ui.press("editor.inlineAI.polish", in: panel)
      let message = try #require(ui.element("editor.inlineAI.error", in: panel))
      let displayed: String? = message.accessibilityValue?()
      #expect(displayed == "HTTP 429" || message.accessibilityLabel?() == "HTTP 429")
      try harness.key(panel, "\r", code: 36)
      try await harness.settle(panel, 60)
      #expect(calls == 2)
      panel.resignKey()
      try await harness.settle(panel, 340)
      panel.resignKey()
      #expect(editor.inlineAIPanel === panel && ui.element("editor.inlineAI.replace", in: panel) != nil)
      #expect(editor.string == text)
    }
  }

  @Test func splitFromNotesFindAndNativeEditorKeys() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let url = f.root.appendingPathComponent("chapter.pdf")
    var rect = CGRect(x: 0, y: 0, width: 400, height: 600)
    let cg = try #require(CGContext(url as CFURL, mediaBox: &rect, nil))
    for _ in 0..<5 {
      cg.beginPDFPage(nil)
      cg.textPosition = CGPoint(x: 50, y: 300)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Evidence",
        attributes: [.font: NSFont.systemFont(ofSize: 15)])), cg)
      cg.endPDFPage()
    }
    cg.closePDF()
    let pdf = try f.store.importPDF(at: url, deferPlacement: true)
    let controller = PDFReaderController()
    let document = try f.store.readablePDF(pdf)
    let standalone = PDFView(frame: rect)
    controller.attach(view: standalone, document: document)
    controller.search("Evidence")
    #expect(controller.searching && controller.findMatches.isEmpty)
    await Task.yield()
    controller.search("Absent")
    for _ in 0..<100 where controller.searching { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!controller.searching && controller.findMatches.isEmpty)
    controller.search("Evidence")
    await Task.yield()
    controller.detach()
    try await Task.sleep(for: .milliseconds(50))
    #expect(!controller.searching && controller.findMatches.isEmpty && controller.view == nil)
    _ = try f.store.createWriting(.markdown, initialText: "First note")
    f.session.openDocument(pdf)
    f.session.area = .notes
    f.session.toggleReadingSplitNotes()
    try await ui.withWindow(Workspace().environmentObject(f.session).defaultAppStorage(f.defaults)) { window in
      let view = try #require(harness.native(PDFView.self, in: window.contentView!))
      let editor = try #require(harness.native(BoardWikiLinkTextView.self, in: window.contentView!))
      let find = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
        timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "f", charactersIgnoringModifiers: "f",
        isARepeat: false, keyCode: 3))
      try #require(window.makeFirstResponder(editor))
      _ = window.performKeyEquivalent(with: find)
      try await harness.settle(window, 100)
      #expect(ui.element("pdf.find.bar", in: window) == nil)
      window.makeFirstResponder(view)
      _ = window.performKeyEquivalent(with: find)
      try await harness.settle(window)
      try #require(ui.element("pdf.find.input", in: window) != nil)
      let field = try #require(window.firstResponder as? NSTextView)
      field.insertText("Evidence", replacementRange: NSRange(location: NSNotFound, length: 0))
      for _ in 0..<60 {
        if view.highlightedSelections?.count == 5 { break }
        try await harness.settle(window, 30)
      }
      #expect(view.highlightedSelections?.count == 5)
      try #require(window.makeFirstResponder(editor))
      let initial = editor.string
      try harness.key(window, "\r", code: 36, mods: .shift)
      #expect(editor.string != initial && window.firstResponder === editor)
      CanvasHistoryRoute.perform(redo: false, in: window)
      #expect(editor.string == initial)
      #expect(view.currentPage === view.document?.page(at: 0))
    }
  }

  @Test func liveTableKanbanUndoAndAnalogy() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "A", body: "First", at: .zero)
    let b = try f.store.quickCaptureCard(title: "B", body: "Second", at: .zero)
    let region = try f.store.createMapRegion(title: "Research", frame: CGRect(x: 900, y: 0, width: 500, height: 500))
    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      #expect(board.commandPaletteItems().contains { $0.id == "cmd.table-kanban" && $0.shortcut == "⌥⌘B" })
      try harness.key(window, "b", code: 11, mods: [.command, .option])
      try await harness.settle(window)
      for name in ["view", "mode", "search", "table", "status." + a.id] {
        #expect(ui.element("board.tableKanban." + name, in: window) != nil, "\(name)")
      }
      board.setTableStatus([a.id], "风险")
      #expect(try f.store.atlasMap().entries.first { $0.id == a.id }?.primaryStatusTag?.name == "风险")
      try harness.key(window, "z", code: 6, mods: .command)
      try await harness.settle(window)
      #expect(try f.store.atlasMap().entries.allSatisfy { $0.primaryStatusTag == nil })
      let picker = try #require(harness.native(NSSegmentedControl.self, in: window.contentView!))
      picker.selectedSegment = 1
      try #require(picker.sendAction(picker.action, to: picker.target))
      try await harness.settle(window)
      #expect(ui.element("board.tableKanban.kanban", in: window) != nil)
      let statuses = BoardTableProjection.kanbanColumns(from: board.tableKanbanView.rows, regions: board.regions,
        grouping: .byStatus, unclassifiedLabel: "-")
      let pending = try #require(statuses.first)
      try await ui.press("board.tableKanban.add." + pending.id, in: window)
      let inserted = try #require(try f.store.atlasMap().entries.first { $0.id != a.id && $0.id != b.id })
      #expect(inserted.primaryStatusTag?.name == pending.statusName)
      #expect(ui.element("board.tableKanban.move." + inserted.id, in: window) != nil)
      try harness.key(window, "z", code: 6, mods: .command)
      try await harness.settle(window)
      #expect(try f.store.atlasMap().entries.count == 2)
      board.moveRow(a.id, to: pending)
      #expect(try f.store.atlasMap().entries.first { $0.id == a.id }?.primaryStatusTag?.name == pending.statusName)
      try harness.key(window, "z", code: 6, mods: .command)
      try await harness.settle(window)
      #expect(try f.store.atlasMap().entries.allSatisfy { $0.primaryStatusTag == nil })
      let columns = BoardTableProjection.kanbanColumns(from: board.tableKanbanView.rows, regions: board.regions,
        grouping: .byRegion, unclassifiedLabel: "-")
      board.moveRow(a.id, to: try #require(columns.first { $0.regionID == region }))
      #expect(try f.store.atlasMap().entries.first { $0.id == a.id }?.regionID == region)
      try harness.key(window, "z", code: 6, mods: .command)
      try await harness.settle(window)
      #expect(try f.store.atlasMap().entries.allSatisfy { $0.regionID == nil })
      picker.selectedSegment = 0
      try #require(picker.sendAction(picker.action, to: picker.target))
      try await harness.settle(window)
      for id in [a.id, b.id] { try await ui.press("board.tableKanban.select." + id, in: window) }
      try await ui.press("board.tableKanban.analogy", in: window)
      #expect(!board.tableKanbanOpen)
      let meta = try #require(try f.store.atlasMap().entries.compactMap { $0.board?.synthesisMeta }.first)
      #expect(meta.intent == .analogy && Set(meta.sourceIDs) == [a.id, b.id])
    }
  }
}
