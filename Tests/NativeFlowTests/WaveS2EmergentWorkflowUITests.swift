import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveS2EmergentWorkflowUITests {
  private let harness = BoardOfficeTests()
  private let ui = WaveQNeighborhoodJournalGridUITests()

  @Test func composeEssayFromTableHandsOffToWritingDesk() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let a = try f.store.quickCaptureCard(title: "Premise", body: "First principle.", at: CGPoint(x: 400, y: 0))
    let b = try f.store.quickCaptureCard(title: "Synthesis", body: "Follows [[Premise]].", at: CGPoint(x: 0, y: 0))
    try f.store.connectCards(fromCardID: a.id, toCardID: b.id, relation: .supports)

    try await ui.withWindow(MapOverview(s: f.session, store: f.store, selection: [a.id, b.id]).defaultAppStorage(f.defaults)) { window in
      let board = try #require(f.session.mountedCanvas(f.store))
      #expect(board.commandPaletteItems().contains { $0.id == "cmd.compose-essay" })

      // Trigger from Table/Kanban batch bar
      try harness.key(window, "b", code: 11, mods: [.command, .option])
      try await harness.settle(window)
      for id in [a.id, b.id] {
        try await ui.press("board.tableKanban.select." + id, in: window)
      }
      try await ui.press("board.tableKanban.composeEssay", in: window)
      try await harness.settle(window)

      #expect(!board.tableKanbanOpen)
      #expect(f.session.area == .notes)
      let writingID = try #require(f.session.pendingWritingItemID)
      let writing = try f.store.writing(id: writingID)
      let body = try #require(writing.draft)
      let pIndex = try #require(body.range(of: "## Premise")?.lowerBound)
      let sIndex = try #require(body.range(of: "## Synthesis")?.lowerBound)
      #expect(pIndex < sIndex)
      #expect(body.contains("[[Premise]]"))
    }
  }
}
