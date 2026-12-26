import AppKit
import CoreText
import PDFKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveP2ReadingStudioAndZenUITests {
  private let harness = BoardOfficeTests()
  private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent(".build/" + UUID().uuidString)

  init() { _ = NSApplication.shared }

  private func makePDF() throws -> URL {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("Mechanisms.pdf")
    var bounds = CGRect(x: 0, y: 0, width: 500, height: 760)
    let context = try #require(CGContext(url as CFURL, mediaBox: &bounds, nil))
    for text in ["Introduction", "Transformer Self-Attention", "Transformer Self-Attention"] {
      context.beginPDFPage(nil)
      context.textPosition = CGPoint(x: 44, y: 540)
      CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text,
        attributes: [.font: NSFont.systemFont(ofSize: 18)])), context)
      context.endPDFPage()
    }
    context.closePDF()
    // Saving an unmodified, file-backed page tree can drop a newly added outline.
    let pages = try #require(PDFDocument(url: url))
    let doc = PDFDocument()
    for index in 0..<pages.pageCount { doc.insert(try #require(pages.page(at: index)), at: index) }
    let outline = PDFOutline()
    doc.outlineRoot = outline
    for (index, title) in ["Introduction", "Transformers"].enumerated() {
      let chapter = PDFOutline()
      chapter.label = title
      chapter.destination = PDFDestination(page: try #require(doc.page(at: index)), at: CGPoint(x: 0, y: 760))
      outline.insertChild(chapter, at: index)
    }
    let result = root.appendingPathComponent("Chapters.pdf")
    try #require(doc.write(to: result))
    return result
  }

  @Test func outlinePageNavigationAndFindPreserveSelectionAndCitation() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let document = try #require(PDFDocument(url: makePDF()))
    let view = PDFView(frame: CGRect(x: 0, y: 0, width: 480, height: 490))
    view.displayMode = .singlePageContinuous
    view.document = document
    view.layoutSubtreeIfNeeded()
    let citation = try #require(document.findString("Introduction", withOptions: []).first)
    view.highlightedSelections = [citation]
    view.setCurrentSelection(citation, animate: false)
    let reader = PDFReaderController()
    reader.attach(view: view, document: document)
    #expect(reader.pageCount == 3)
    #expect(reader.currentPageIndex == 0)
    #expect(reader.outlineItems.map(\.title) == ["Introduction", "Transformers"])
    #expect(reader.outlineItems.map(\.pageIndex) == [0, 1])
    reader.goToPage(3)
    #expect(reader.currentPageIndex == 2)
    #expect(view.currentPage === document.page(at: 2))
    reader.goToOutline(try #require(reader.outlineItems.last))
    #expect(reader.currentPageIndex == 1)
    #expect(view.currentPage === document.page(at: 1))
    reader.goToPage(-1)
    #expect(reader.currentPageIndex == 0)
    reader.search(" self-attention ")
    for _ in 0..<200 where reader.searching { try await Task.sleep(for: .milliseconds(15)) }
    #expect(reader.findMatches.count == 2)
    #expect(view.highlightedSelections?.count == 2)
    #expect(reader.activeMatchIndex == 0)
    reader.nextMatch()
    #expect(reader.activeMatchIndex == 1)
    reader.nextMatch()
    #expect(reader.activeMatchIndex == 0)
    reader.previousMatch()
    #expect(reader.activeMatchIndex == 1)
    #expect(view.currentSelection?.string == "Introduction")
    reader.clearSearch()
    #expect(reader.findQuery.isEmpty && reader.findMatches.isEmpty && reader.activeMatchIndex == 0)
    #expect(view.highlightedSelections?.first?.string == "Introduction")
    reader.detach()
    #expect(reader.pageCount == 0 && reader.outlineItems.isEmpty)
  }

  @Test func boundsNestedAndOversizedOutlines() {
    let document = PDFDocument()
    document.insert(PDFPage(), at: 0)
    let root = PDFOutline()
    document.outlineRoot = root
    var parent = root
    for depth in 0..<12 {
      let child = PDFOutline()
      child.label = "Level \(depth)"
      parent.insertChild(child, at: 0)
      parent = child
    }
    for index in 1...510 {
      let node = PDFOutline()
      node.label = "Section \(index)"
      root.insertChild(node, at: index)
    }
    let reader = PDFReaderController()
    let view = PDFView(frame: CGRect(x: 0, y: 0, width: 480, height: 490))
    reader.attach(view: view, document: document)
    #expect(reader.outlineItems.count == 500)
    #expect(reader.outlineItems.prefix(7).map(\.depth) == [0, 1, 2, 3, 4, 5, 0])
    reader.detach()
  }

  private func element(_ id: String, in window: NSWindow) -> AnyObject? {
    var seen = Set<ObjectIdentifier>()
    func find(_ node: AnyObject) -> AnyObject? {
      guard seen.insert(ObjectIdentifier(node)).inserted else { return nil }
      if node.accessibilityIdentifier?() == id { return node }
      for child in node.accessibilityChildren?() ?? [] {
        if let match = find(child as AnyObject) { return match }
      }
      return nil
    }
    return find(window)
  }

  private func withWorkspace(_ test: (Session, AtlasStore, NSWindow) async throws -> Void) async throws {
    let domain = "LivingAtlas.P2." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
    defaults.set(true, forKey: CanvasHint.skipKey)
    let session = Session(defaults: defaults, atlasParent: root) { _ in nil }
    let store = try AtlasStore(directory: root)
    session.store = store
    session.area = .library
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(key) as? Bool ?? false
    NSApp.accessibilitySetValue(true, forAttribute: key)
    let window = harness.nativeWindow(Workspace().environmentObject(session)
      .defaultAppStorage(defaults).environment(\.accessibilityEnabled, true))
    defer {
      window.orderOut(nil); window.contentView = nil; window.close()
      NSApp.accessibilitySetValue(previous, forAttribute: key)
    }
    try await harness.settle(window, 550)
    try await test(session, store, window)
  }

  @Test func splitCreatesNoteAndAppendsCitations() async throws {
    try await withWorkspace { session, store, window in
      let pdf = try store.importPDF(at: makePDF(), deferPlacement: true)
      session.openDocument(pdf)
      session.toggleReadingSplitNotes()
      try await harness.settle(window, 600)
      #expect(element("library.splitStudio", in: window) != nil)
      #expect(element("pdf.page.pill", in: window) != nil)
      for (toggle, panel) in [("pdf.toc.toggle", "pdf.toc.panel"), ("pdf.find.toggle", "pdf.find.bar")] {
        let button = try #require(element(toggle, in: window))
        try #require(button.accessibilityPerformPress?() == true)
        try await harness.settle(window)
        #expect(element(panel, in: window) != nil)
        try #require(element(toggle, in: window)?.accessibilityPerformPress?() == true)
        try await harness.settle(window)
      }
      let view = try #require(harness.native(PDFView.self, in: window.contentView!))
      let hits = try #require(view.document?.findString("Self-Attention", withOptions: []))
      try #require(hits.count == 2)
      for (index, hit) in hits.enumerated() {
        view.go(to: hit)
        view.setCurrentSelection(hit, animate: false)
        try await harness.settle(window)
        let button = try #require(element("pdf.excerpt.toNote", in: window))
        try #require(button.accessibilityPerformPress?() == true)
        try await harness.settle(window)
        let notes = try store.writings()
        try #require(notes.count == 1)
        #expect(notes[0].kind == .markdown && notes[0].title == pdf.title)
        let body = try #require(notes[0].draft)
        #expect(body.contains("> Self-Attention\n> — *\(pdf.title)*, p. \(index + 2)"))
        #expect(body.contains("p. 2"))
        #expect(harness.native(BoardWikiLinkTextView.self, in: window.contentView!)?.string == body)
      }
      session.toggleReadingSplitNotes()
      try await harness.settle(window)
      #expect(element("library.splitStudio", in: window) == nil)
      let shortcut = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
      _ = window.performKeyEquivalent(with: shortcut)
      try await harness.settle(window)
      #expect(element("pdf.find.input", in: window) != nil)
    }
  }

  @Test func insertFromHistoryUsesLiveDraft() async throws {
    try await withWorkspace { session, store, window in
      let pdf = try store.importPDF(at: makePDF(), deferPlacement: true)
      let note = try store.createWriting(.markdown, initialText: "First note")
      let published = try store.publishWriting(note, blocks: WrittenMarkdown.parse("First note").blocks.map(\.content))
      let version = try #require(published.currentVersionID)
      let reference = try store.captureWritingSource(versionID: version, selection: [
        WritingSelection(block: 0, start: 0, end: 5, quote: "First")
      ])
      _ = try store.saveWritingDraft(published, body: "Live draft")
      session.openDocument(pdf)
      session.area = .notes
      session.writingReference = reference
      session.toggleReadingSplitNotes()
      try await harness.settle(window, 650)
      let view = try #require(harness.native(PDFView.self, in: window.contentView!))
      let hit = try #require(view.document?.findString("Introduction", withOptions: []).first)
      view.setCurrentSelection(hit, animate: false)
      try await harness.settle(window)
      let button = try #require(element("pdf.excerpt.toNote", in: window))
      try #require(button.accessibilityPerformPress?() == true)
      try await harness.settle(window)
      let updated = try store.writing(id: note.id)
      #expect(updated.currentVersionID == version)
      #expect(try store.writingVersions(updated).map(\.body) == ["First note"])
      #expect(updated.draft == "Live draft\n\n> Introduction\n> — *\(pdf.title)*, p. 1\n")
      #expect(harness.native(BoardWikiLinkTextView.self, in: window.contentView!)?.string == updated.draft)
    }
  }

  @Test func focusPillAndWorkspaceResets() async throws {
    try await withWorkspace { session, store, window in
      session.area = .notes
      session.toggleZenFocusMode()
      try await harness.settle(window)
      #expect(session.zenFocusMode)
      #expect(element("library.splitNotes.toggle", in: window) == nil)
      let exit = try #require(element("workspace.zen.exit", in: window))
      try #require(exit.accessibilityPerformPress?() == true)
      try await harness.settle(window)
      #expect(!session.zenFocusMode)
      #expect(element("library.splitNotes.toggle", in: window) != nil)
      session.toggleZenFocusMode()
      session.area = .inbox
      #expect(!session.zenFocusMode)
      session.toggleReadingSplitNotes()
      #expect(session.area == .library && session.readingSplitNotes)
      session.toggleZenFocusMode()
      session.area = .workbench
      #expect(!session.zenFocusMode)
      session.area = .overview
      session.toggleZenFocusMode()
      session.store = nil
      #expect(!session.zenFocusMode)
    }
  }

  @Test func analogyPaletteAndResynthesis() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let domain = "LivingAtlas.P2." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let session = Session(defaults: defaults, atlasParent: root) { _ in nil }
    session.store = store
    let ids = try ["Tides", "Oscillators"].map { try store.quickCaptureCard(title: $0, body: "Cycles", at: .zero).id }
    let single = MapOverview(s: session, store: store, selection: [ids[0]])
    #expect(!single.commandPaletteItems().contains { $0.id == "cmd.synthesize-analogy" })
    let overview = MapOverview(s: session, store: store, map: try store.atlasMap(), selection: ids)
    let commands = overview.commandPaletteItems()
    #expect(commands.contains { $0.id == "cmd.zen-focus" })
    #expect(commands.contains { $0.id == "cmd.synthesize-analogy" && $0.keywords.contains("isomorphism") })
    let body = BoardSynthesisBuilder.offlineMarkdown(sources: try store.synthesisSources(for: ids),
      intent: .analogy, isChinese: false)
    let card = try store.createSynthesisCard(sourceIDs: ids, intent: .analogy, title: "Bridge", body: body)
    #expect(try store.listCardLinks(cardID: card.id).count == 2)
    let revised = try store.resynthesizeCard(cardID: card.id, intent: .analogy, body: "Revised")
    #expect(revised.id == card.id)
    #expect(revised.board?.synthesisMeta == BoardSynthesisMeta(sourceIDs: ids, intent: .analogy))
    #expect(try store.boardCard(target: card.target)?.body == "Revised")
  }
}
