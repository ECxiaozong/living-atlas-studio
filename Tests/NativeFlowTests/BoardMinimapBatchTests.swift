import AppKit
import AtlasIPC
import GRDB
import SwiftUI
import Testing

@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardMinimapBatchTests {
  private let panel = CGSize(width: 204, height: 136)

  @Test func projectionRoundTripsPointsRectsAndCameraAtDifferentZooms() throws {
    let card = CGRect(x: -212.75, y: 160.5, width: 248, height: 116)
    let region = CGRect(x: 200, y: -180, width: 710, height: 640)
    let projection = BoardMinimapProjection(entryRects: [card], regionRects: [region], canvasSize: panel)
    #expect(projection.worldBounds.contains(card) && projection.worldBounds.contains(region))
    let mapped = projection.miniRect(for: card)
    let restored = projection.worldRect(for: mapped)
    expectPoint(restored.origin, card.origin)
    #expect(abs(restored.width - card.width) < 0.000001)
    #expect(abs(restored.height - card.height) < 0.000001)

    let viewport = CGSize(width: 1000, height: 700)
    for point in [CGPoint(x: -91.25, y: 212.5), CGPoint(x: 731.75, y: -58.25)] {
      let local = projection.miniPoint(for: point)
      expectPoint(projection.worldPoint(for: local), point)
      for zoom in [0.00000001, 0.8, 2.0, 50.0] {
        let offset = try #require(projection.cameraOrigin(at: local, viewportSize: viewport, zoom: zoom))
        expectPoint(CGPoint(x: offset.x + point.x * zoom, y: offset.y + point.y * zoom),
          CGPoint(x: viewport.width / 2, y: viewport.height / 2))
        let world = BoardMinimapProjection.viewportWorldRect(origin: offset, viewportSize: viewport, zoom: zoom)
        #expect(!world.isNull)
        expectPoint(CGPoint(x: world.midX, y: world.midY), point, tolerance: 0.0001)
      }
    }
  }

  @Test func projectionHandlesEmptyInvalidAndExtremelyWideBoards() throws {
    let invalid = CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 20)
    let empty = BoardMinimapProjection(entryRects: [.null, invalid, .zero], regionRects: [], canvasSize: panel)
    #expect(!empty.worldBounds.isEmpty)
    expectPoint(empty.navigationPoint(at: CGPoint(x: CGFloat.nan, y: CGFloat.infinity)), .zero)
    #expect(empty.cameraOrigin(at: .zero, viewportSize: panel, zoom: 0) == nil)
    #expect(empty.cameraOrigin(at: .zero, viewportSize: panel, zoom: .infinity) == nil)
    #expect(BoardMinimapProjection.viewportWorldRect(origin: .zero, viewportSize: panel, zoom: .nan).isNull)
    let collapsedPanel = BoardMinimapProjection(entryRects: [], regionRects: [],
      canvasSize: CGSize(width: CGFloat.nan, height: 0))
    #expect(!collapsedPanel.minimapBounds.isEmpty)

    let hugeRegion = CGRect(x: -2e12, y: -15, width: 4e12, height: 30)
    let wide = BoardMinimapProjection(entryRects: [invalid], regionRects: [hugeRegion], canvasSize: panel)
    let point = CGPoint(x: 1.2e12, y: 10)
    expectPoint(wide.worldPoint(for: wide.miniPoint(for: point)), point, tolerance: 0.01)
    let drag = wide.navigationPoint(at: CGPoint(x: 900, y: -50))
    expectPoint(drag, CGPoint(x: wide.worldBounds.maxX, y: wide.worldBounds.minY), tolerance: 0.01)
    let origin = try #require(wide.cameraOrigin(at: CGPoint(x: 900, y: -50), viewportSize: panel, zoom: 1e-11))
    expectPoint(CGPoint(x: origin.x + drag.x * 1e-11, y: origin.y + drag.y * 1e-11),
      CGPoint(x: panel.width / 2, y: panel.height / 2))
  }

  @Test func batchUpdatesFourCardsAndSupportsUndoRedoAndBatchRollback() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let originalTags = [
      [BoardTag("待定", .ochre), BoardTag("核心", .slate)],
      [BoardTag("未定稿", .ochre), BoardTag("风险", .terracotta)],
      [BoardTag("已确认", .sage), BoardTag("核心", .plum), BoardTag("风险", .terracotta)],
      [BoardTag("砍项", .plum)],
    ]
    let cards = try originalTags.enumerated().map { i, tags in
      let card = try store.quickCaptureCard(title: "Card \(i + 1)", body: "Body \(i + 1)\n\n- Source text",
        status: nil, at: CGPoint(x: 150 + 370 * i, y: 300))
      try store.editBoardCard(card, title: "Card \(i + 1)", body: "Body \(i + 1)\n\n- Source text", tags: tags)
      return card
    }
    let ids = cards.map(\.id)
    let before = try store.atlasMap().entries
    let content = try store.boardCards().mapValues(\.body)
    let batchCount = try await store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM change_batch") }
    let versionCount = try await store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM content_version") }

    let batch = try #require(try store.replaceBoardStatusTag(placementIDs: ids + [ids[0]], status: "已定稿"))
    let revised = try store.atlasMap().entries
    for (entry, oldTags) in zip(revised, originalTags) {
      #expect(entry.board?.tags == [BoardTag("已定稿", .sage)] + oldTags.dropFirst())
      #expect(entry.statusTags.filter(\.isLifecycleStatus).map(\.name) == ["已定稿"])
    }
    #expect(try store.boardCards().mapValues(\.body) == content)
    let recorded = try await store.database.read { db in
      (schema: try Int.fetchOne(db, sql: "SELECT schema_version FROM schema_meta"),
        batches: try Int.fetchOne(db, sql: "SELECT count(*) FROM change_batch"),
        operations: try Int.fetchOne(db, sql: "SELECT count(*) FROM change_operation WHERE batch_id=?", arguments: [batch]),
        versions: try Int.fetchOne(db, sql: "SELECT count(*) FROM content_version"))
    }
    #expect(recorded.schema == 1)
    #expect(recorded.batches == (batchCount ?? 0) + 1)
    #expect(recorded.operations == 4)
    #expect(recorded.versions == versionCount)
    #expect(try store.replaceBoardStatusTag(placementIDs: ids, status: "已定稿") == nil)
    #expect(try store.latestCanvasEditID() == batch)
    try await undoFromBoard(store)
    #expect(try store.atlasMap().entries == before)
    #expect(try store.replayMapEdit(redo: true, expectedBatchID: batch))
    #expect(try store.atlasMap().entries == revised)

    let service = AtlasAgentService()
    let request = AgentRequest(method: "batch.rollback", workspace: store.workspaceID, params: ["id": .string(batch)], capability: "")
    var scoped = AtlasAgentGrant()
    scoped.rollback = true
    scoped.objects = Set(cards.dropLast().map(\.target))
    #expect(throws: AgentFault.denied) { try service.dispatch(request, store: store, grant: scoped) }
    #expect(try store.atlasMap().entries == revised)

    let later = try #require(try store.replaceBoardStatusTag(placementIDs: [ids[0]], status: "待定"))
    let changed = try store.atlasMap().entries
    #expect(throws: AgentFault.self) { try service.dispatch(request, store: store, grant: .full) }
    #expect(try store.atlasMap().entries == changed)
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: later))

    let reply = try service.dispatch(request, store: store, grant: .full)
    #expect(reply.fields?["status"]?.text == "rolled_back")
    #expect(try store.atlasMap().entries == before)
    #expect(try store.boardCards().mapValues(\.body) == content)
  }

  @Test func invalidSelectionDoesNotPartiallyApplyAndRiskIsAdditiveOnOrdinaryCards() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let note = try store.quickCaptureCard(title: "Note", body: "Draft", status: .init("待定", .ochre), at: .zero)
    let writing = try store.createWriting(.markdown, canvasOrigin: CGPoint(x: 500, y: 250), initialText: "Markdown")
    let before = try store.atlasMap().entries
    let ordinary = try #require(before.first { $0.target == writing.id })
    let currentBatch = try store.latestCanvasEditID()
    #expect(throws: AtlasStoreError.self) {
      try store.replaceBoardStatusTag(placementIDs: [note.id, "removed", ordinary.id], status: "风险")
    }
    #expect(try store.atlasMap().entries == before)
    #expect(try store.latestCanvasEditID() == currentBatch)
    let id = try #require(try store.replaceBoardStatusTag(placementIDs: [note.id, ordinary.id], status: "风险"))
    let tagged = try store.atlasMap().entries
    #expect(tagged.first { $0.id == note.id }?.statusTags.map(\.name) == ["待定", "风险"])
    #expect(tagged.first { $0.id == ordinary.id }?.statusTags.map(\.name) == ["风险"])
    #expect(tagged.first { $0.id == ordinary.id }?.board == nil)
    let matches = BoardSpotlightFilter(preset: .risk).matchingIDs(in: tagged, marks: [], title: { _ in "" }, body: { _ in "" })
    #expect(Set(matches) == [note.id, ordinary.id])
    #expect(try store.replayMapEdit(redo: false, expectedBatchID: id))
    #expect(try store.atlasMap().entries == before)
  }

  @Test func preferenceDefaultsOffAndBilingualPaletteCommandsToggleIt() throws {
    let suite = "atlas.test.minimap." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    #expect(!session.boardMinimapVisible)

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let overview = MapOverview(s: session, store: try AtlasStore(directory: root))
    let match = try #require(CanvasCommandPalette.matchingItems(overview.commandPaletteItems(), query: "显示画板小地图")
      .first { $0.id == "cmd.minimap" })
    #expect(match.shortcut == "⇧⌘M")
    match.run()
    let reloaded = Session(defaults: try #require(UserDefaults(suiteName: suite))) { _ in nil }
    #expect(reloaded.boardMinimapVisible)

    for language in ["zh-Hans", "en"] {
      for (visible, chinese, english) in [(false, "显示画板小地图", "Show Board Minimap"),
                                         (true, "隐藏画板小地图", "Hide Board Minimap")] {
        let item = CanvasCommandPalette.boardMinimapItem(isVisible: visible, language: language, toggle: {})
        #expect(item.title == (language == "en" ? english : chinese))
        for query in [chinese, english, "toggle minimap"] {
          #expect(CanvasCommandPalette.matchingItems([item], query: query).map(\.id) == ["cmd.minimap"])
        }
      }
    }
    let hide = try #require(CanvasCommandPalette.matchingItems(overview.commandPaletteItems(), query: "Hide Board Minimap")
      .first { $0.id == "cmd.minimap" })
    hide.run()
    #expect(!Session(defaults: try #require(UserDefaults(suiteName: suite))).boardMinimapVisible)
  }

  private func expectPoint(_ actual: CGPoint, _ expected: CGPoint, tolerance: CGFloat = 0.000001) {
    #expect(abs(actual.x - expected.x) < tolerance)
    #expect(abs(actual.y - expected.y) < tolerance)
  }

  private func undoFromBoard(_ store: AtlasStore) async throws {
    let suite = "atlas.test.minimap.undo." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: CanvasHint.skipKey)
    let session = Session(defaults: defaults) { _ in nil }
    _ = NSApplication.shared
    let bounds = NSRect(x: 0, y: 0, width: 920, height: 670)
    let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: MapOverview(s: session, store: store).defaultAppStorage(defaults))
    window.orderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    for _ in 0..<20 {
      window.contentView?.layoutSubtreeIfNeeded()
      if CanvasHistoryRoute.canvas(in: window)?.replayLayout != nil { break }
      try await Task.sleep(for: .milliseconds(25))
    }
    let surface = try #require(CanvasHistoryRoute.canvas(in: window))
    #expect(window.makeFirstResponder(surface))
    let shortcut = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "z",
      charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
    #expect(surface.performKeyEquivalent(with: shortcut))
  }
}
