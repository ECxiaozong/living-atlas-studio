import PDFKit
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveB2CoreWorkflowTests {
  @Test func placementLabelsAndIntentActions() {
    func choice(_ id: String, _ title: String) -> AtlasStore.OrganizationChoice {
      .init(id: id, title: title, kind: "content", regionID: nil, materialKind: "idea",
        targetID: id, versionID: nil, versionOrdinal: nil)
    }
    let labels = OrganizationDesk.placementLabels([
      choice("card-123abc", "One"), choice("card-aaaaaa", "Two"),
      choice("card-bbbbbb", "Two"), choice("card-cccccc", ""),
    ])
    #expect(labels["card-123abc"] == "One")
    #expect(labels["card-aaaaaa"] == "Two · aaaaaa")
    #expect(labels["card-bbbbbb"] == "Two · bbbbbb")
    #expect(labels["card-cccccc"] == AtlasL10n.Organize.无标题)
    #expect(OrganizationDesk.Intent.layout.actions == [.move])
    #expect(OrganizationDesk.Intent.group.actions == [.move, .relate, .addEntrance])
    #expect(OrganizationDesk.Intent.deep.actions == [.move, .rewrite, .addEntrance, .relate])
  }

  @Test func timestampsUseUTCForSQLite() throws {
    for raw in ["2026-12-26T00:00:00Z", "2026-12-26 00:00:00",
                "2026-12-26T08:00:00.125+08:00", "2026-12-26 00:00:00.125"] {
      let date = try #require(BoardRevisionDateParser.parse(raw))
      let expected = 1_798_243_200.0 + (raw.contains(".125") ? 0.125 : 0)
      #expect(abs(date.timeIntervalSince1970 - expected) < 0.001)
    }
    #expect(BoardRevisionDateParser.parse("unknown") == nil)
  }

  private func projection(_ store: AtlasStore) throws -> ChatProjectionPlan {
    let input = try ChatArchiveParser.pasted("An original message", namespace: "Wave B2")
    let receipt = try store.saveChatImport(input, selected: [input.conversations[0].id])
    let source = try #require(store.chatSources(archiveID: receipt.archiveID, selected: Set(receipt.completed)).first)
    let excerpt = try ChatArchiveExcerpt.capture(source, range: NSRange(location: 0, length: source.body.utf16.count))
    let plan = try store.proposeChatProjection(
      [.init(kind: .excerpt, title: "Original", body: excerpt.exact, sources: [excerpt])],
      permittedVersionIDs: [source.id])
    return try store.applyChatProjection(plan.id)
  }

  @Test func organizationRollbackRestoresPositionAndRejectsRepeatAndCompensation() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let chat = try projection(store)
    let entry = try #require(store.atlasMap().entries.first { $0.target == chat.changes[0].nodeID })
    let scope = try store.organizationScope(placements: [entry.id], allowed: [.move])
    let edit = OrganizationEdit(action: .move, target: entry.id, reason: "Move beside the source",
      x: entry.x + 256, y: entry.y + 128)
    let plan = try store.previewOrganization(scope, edits: [edit], title: "Rearrange")
    #expect(try !store.canRollbackRevisionBatch(batchID: plan.id))
    _ = try store.applyOrganization(plan.id)
    #expect(try store.canRollbackRevisionBatch(batchID: plan.id))
    #expect(try store.atlasMap().entries.first { $0.id == entry.id }?.x == edit.x)
    try store.rollbackRevisionBatch(batchID: plan.id)
    let restored = try #require(store.atlasMap().entries.first { $0.id == entry.id })
    #expect(restored.x == entry.x && restored.y == entry.y)
    #expect(try store.batchDiff(batchID: plan.id).batch.status == "rolled_back")
    let undo = try #require(store.boardRevisionBatches(limit: 1).first)
    #expect(undo.id != plan.id && undo.status == "applied")
    for id in [plan.id, undo.id, "missing"] {
      #expect(try !store.canRollbackRevisionBatch(batchID: id))
      #expect(throws: AtlasStoreError.self) { try store.rollbackRevisionBatch(batchID: id) }
    }
    // The chat projection now has a later layout revision. Its conflict must preserve the card.
    #expect(throws: ChatImportError.self) { try store.rollbackRevisionBatch(batchID: chat.id) }
    #expect(try store.chatProjection(nodeID: chat.changes[0].nodeID) != nil)
    #expect(try store.batchDiff(batchID: chat.id).batch.status == "applied")
  }

  @Test func chatAndTemplateBatchesUseTheirOwnRollbackPaths() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let chat = try projection(store)
    #expect(try store.canRollbackRevisionBatch(batchID: chat.id))
    try store.rollbackRevisionBatch(batchID: chat.id)
    #expect(try store.chatProjection(nodeID: chat.changes[0].nodeID) == nil)
    let template = try #require(BoardTemplateCatalog.templates.first)
    let board = try store.createBoard(from: template, title: "New board", inCurrentCanvas: false)
    #expect(try store.canRollbackRevisionBatch(batchID: board.batchID))
    try store.rollbackRevisionBatch(batchID: board.batchID)
    #expect(try !store.canRollbackRevisionBatch(batchID: board.batchID))
    #expect(try !store.canvasViews().contains { $0.id == board.canvasID })
  }

  @Test func dailyCommandsLeadAndModalSurfacesHideHints() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    f.defaults.set(false, forKey: CanvasHint.skipKey)
    let view = MapOverview(s: f.session, store: f.store)
    let ids = view.commandPaletteItems().map(\.id)
    var expected = ["cmd.ask", "cmd.assistant", "cmd.material", "cmd.markdown", "cmd.idea", "cmd.board-note",
                    "cmd.region", "cmd.organize", "cmd.chats", "cmd.search"]
    if view.canOpenOutline { expected.append("cmd.board-outline") }
    expected.append("cmd.tidy")
    #expect(Array(ids.prefix(expected.count)) == expected)
    for id in ["cmd.obsidian-vault", "cmd.phone-preview", "cmd.board-shortcuts", "cmd.share"] {
      #expect(ids.dropFirst(expected.count).contains(id))
    }
    #expect(view.showsFloatingHint)
    f.session.commandPalette = true
    #expect(!view.showsFloatingHint)
    f.session.commandPalette = false
    f.session.openSettings(.models)
    #expect(!view.showsFloatingHint)
  }

  private func click(_ window: NSWindow, x: CGFloat, y: CGFloat) throws {
    let view = try #require(window.contentView)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: view.bounds.height - y),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
      window.sendEvent(event)
    }
  }

  private func withWindow<Content: View, Result>(_ content: Content,
    check: (NSWindow) async throws -> Result) async throws -> Result {
    let host = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: .init(x: 40, y: 40, width: 990, height: 580),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(160))
    return try await check(window)
  }

  @Test func emptySelectionUsesVisibleMaterialsAndConnectOpensSettings() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let desk = OrganizationDesk.workspace(f.session, store: f.store) { _, _ in }
    try await withWindow(desk) { window in
      try click(window, x: 90, y: 258) // Connect a model
      #expect(f.session.settings)
    }
    let chat = try projection(f.store)
    var captured: OrganizationScope?
    let picker = OrganizationDesk(store: f.store, generate: { captured = $0; return [] })
    try await withWindow(picker) { window in
      try click(window, x: 52, y: 236) // Layout only
      try await Task.sleep(for: .milliseconds(80))
      try click(window, x: 68, y: 275) // Analyze selection
      for _ in 0..<50 where captured == nil { try await Task.sleep(for: .milliseconds(20)) }
      #expect(captured?.objects.map(\.target) == [chat.changes[0].nodeID])
      #expect(captured?.allowed == [.move])
    }
  }

  @Test func librarySwitchesBetweenPDFsWithoutOpeningAMenu() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let file = f.root.appendingPathComponent("article.pdf")
    let pdf = PDFDocument()
    pdf.insert(PDFPage(), at: 0)
    try #require(pdf.write(to: file))
    let first = try f.store.importPDF(at: file, title: "First PDF")
    pdf.insert(PDFPage(), at: 1)
    try #require(pdf.write(to: file))
    let second = try f.store.importPDF(at: file, title: "Second PDF")
    f.session.docs = try f.store.pdfs()
    f.session.openDocument(first)
    try await withWindow(ReadingPaper(s: f.session, store: f.store, selection: .constant(nil))) { window in
      try click(window, x: 80, y: 91) // Most recent document
      #expect(f.session.shownPDF == second)
    }
  }

  private func preview(_ item: WritingItem, store: AtlasStore) async throws -> String? {
    var visible: String?
    let desk = WritingDesk(store: store, onQuestion: { _ in },
      onVisibleVersion: { _, version in visible = version })
    return try await withWindow(desk) { window in
      #expect(try store.writing(id: item.id).draft == item.draft)
      try click(window, x: 264, y: 81) // Preview
      let deadline = ContinuousClock.now + .seconds(3)
      repeat {
        try await Task.sleep(for: .milliseconds(40))
      } while visible == nil && item.draft?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        && ContinuousClock.now < deadline
      return visible
    }
  }

  @Test func previewPublishesOnlyNonemptyMarkdownAndSupportsImmediateCitations() async throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let store = f.store
    let empty = try store.saveWritingDraft(store.createWriting(.markdown), body: "  \n")
    #expect(try await preview(empty, store: store) == nil)
    #expect(try store.writingVersions(empty).isEmpty)
    let draft = try store.saveWritingDraft(empty, body: "First note")
    let version = try #require(try await preview(draft, store: store))
    let saved = try store.writing(id: draft.id)
    #expect(saved.currentVersionID == version && saved.draft == nil)
    let selection = [WritingSelection(block: 0, start: 0, end: 5, quote: "First")]
    try store.markWriting(versionID: version, selection: selection, kind: .highlight)
    let reference = try store.captureWritingSource(versionID: version, selection: selection)
    let next = try store.saveWritingDraft(saved, body: "Second note")
    let latest = try #require(try await preview(next, store: store))
    #expect(latest != version)
    #expect(try store.writingVersions(next).map(\.body) == ["Second note", "First note"])
    #expect(try store.resolveWritingSource(reference, in: version) == selection)
  }
}
