import Foundation
import GRDB
import Testing
@testable import AtlasCore

struct CanvasViewTests {
  @Test func legacyCameraAndHistorySurviveIndependentEditingAndReopen() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let id: String = try {
      let store = try AtlasStore(directory: url)
      try store.setCanvasZoom(1.2) // Creates the historical private reading view.
      let original = try store.addBoardNote(at: .zero, body: "主画板便签")
      try store.saveViewState(["x": 98.0, "zoom": 0.78], key: "map.camera")
      #expect(try store.canvasViews().map(\.id) == ["atlas"])

      let id = try store.createCanvasView(title: "观察记录").id
      let remote = store.canvas(id)
      #expect(try remote.readViewState([String: Double].self, key: "map.camera") == nil)
      #expect(try store.atlasMap(viewID: id).entries.isEmpty)
      #expect(try remote.latestCanvasEditID() == nil)
      let note = try remote.addBoardNote(at: .zero, body: "另一张画板")
      let region = try remote.createMapRegion(title: "来源", frame: CGRect(x: 430, y: 20, width: 360, height: 210))
      #expect(throws: AtlasStoreError.self) { try store.setRegionCollapsed(region, collapsed: true) }
      #expect(throws: AtlasStoreError.self) { try store.removeMapEntries([note]) }
      try remote.moveMapEntries([note], dx: 15, dy: 20)
      #expect(try remote.replayMapEdit(redo: false))
      #expect(try remote.atlasMap().entries == [note])
      try remote.deleteMapRegion(region)
      #expect(try remote.canvasRegions().isEmpty)
      #expect(try remote.replayMapEdit(redo: false))
      #expect(try store.atlasMap().entries == [original])
      try remote.saveViewState(["x": -430.0, "zoom": 1.4], key: "map.camera")
      try store.activateCanvas(id)
      return id
    }()
    let reopened = try AtlasStore(directory: url)
    #expect(try reopened.activeCanvasID() == id)
    #expect(try reopened.readViewState([String: Double].self, key: "map.camera")?["x"] == 98)
    #expect(try reopened.canvas(id).readViewState([String: Double].self, key: "map.camera")?["x"] == -430)
    #expect(try reopened.canvasRegions(viewID: id).count == 1)
    let before = try reopened.writings()
    try reopened.deleteCanvasView(id: id)
    #expect(try reopened.activeCanvasID() == "atlas")
    #expect(try reopened.writings() == before)
    #expect(throws: AtlasStoreError.self) { try reopened.deleteCanvasView(id: "atlas") }
  }
}
