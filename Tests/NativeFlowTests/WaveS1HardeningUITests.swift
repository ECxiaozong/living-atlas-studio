import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveS1HardeningUITests {
  private let harness = BoardOfficeTests()
  private let ui = WaveQNeighborhoodJournalGridUITests()

  @Test func overlayGatesCanvasDuplicateAndUndoAndQuickCaptureDismissesLens() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Alpha", body: "Remember {{core}}", at: .zero)
    try f.store.lockCardForRecall(placementID: a.id)

    try await ui.withWindow(MapOverview(s: f.session, store: f.store, selection: [a.id]).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      // Open Recall lens via ⌥⌘R
      try harness.key(window, "r", code: 15, mods: [.command, .option])
      try await harness.settle(window)
      #expect(board.lens == .recall)
      // Canvas history / duplicate routes must NOT reach the hidden canvas while Recall lens is open
      #expect(CanvasHistoryRoute.canvas(in: window, forHistory: false) == nil)
      #expect(CanvasHistoryRoute.canvas(in: window, forHistory: true) == nil)

      // Pressing ⌥⌘R again toggles Recall closed cleanly
      try harness.key(window, "r", code: 15, mods: [.command, .option])
      try await harness.settle(window)
      #expect(board.lens == nil)

      // Open Graph via ⇧⌘G, then trigger Quick Capture — Quick Capture must dismiss Graph cleanly
      try harness.key(window, "g", code: 5, mods: [.command, .shift])
      try await harness.settle(window)
      #expect(board.lens == .graph)
      board.openQuickCapture()
      try await harness.settle(window)
      #expect(board.lens == nil && board.quickCaptureOpen)
      board.closeQuickCapture()
      try await harness.settle(window)

      // Table/Kanban blocks duplicate (⌘D) while keeping undo (⌘Z) available
      try harness.key(window, "b", code: 11, mods: [.command, .option])
      try await harness.settle(window)
      #expect(board.tableKanbanOpen)
      #expect(CanvasHistoryRoute.canvas(in: window, forHistory: false) == nil)
      #expect(CanvasHistoryRoute.canvas(in: window, forHistory: true) != nil)
    }
  }

  @Test func sparkBridgeStaysOnCurrentBoardWhenRightEndpointIsLocal() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let remoteID = try f.store.createCanvasView(title: "Botany").id
    let remote = f.store.canvas(remoteID)
    let remoteCard = try remote.quickCaptureCard(title: "Canopy", body: "branching", at: .zero)
    let localCard = try f.store.quickCaptureCard(title: "River", body: "branching", at: .zero)

    let leftNode = AtlasGraphNode(
      canvasID: remoteID, canvasTitle: "Botany",
      cardID: remoteCard.id, target: remoteCard.target, title: "Canopy",
      regionID: nil, regionTitle: nil, degree: 0, isRecallDue: false,
      clusterIndex: 0, tags: [], pdfDocumentID: nil
    )
    let rightNode = AtlasGraphNode(
      canvasID: f.store.canvasID, canvasTitle: "Main",
      cardID: localCard.id, target: localCard.target, title: "River",
      regionID: nil, regionTitle: nil, degree: 0, isRecallDue: false,
      clusterIndex: 1, tags: [], pdfDocumentID: nil
    )
    let pair = AtlasBridgePair(left: leftNode, right: rightNode, sharedSignals: ["branching"], graphDistance: nil, score: 1.5)

    try await ui.withWindow(MapOverview(s: f.session, store: f.store).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      board.sparkBridge(pair)
      try await harness.settle(window)
      // Must remain on main board and create the analogy synthesis card right here
      #expect(board.store.canvasID == f.store.canvasID)
      let synth = try #require(f.store.atlasMap().entries.first { $0.board?.synthesisMeta?.intent == .analogy })
      #expect(Set(synth.board?.synthesisMeta?.sourceIDs ?? []) == [localCard.id, remoteCard.id])
    }
  }
}
