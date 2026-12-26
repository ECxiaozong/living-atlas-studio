import AppKit
import SwiftUI
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct InkPreviewTests {
  // The window must remain mounted throughout. Recreating a view between
  // events would mask stale Canvas display lists.
  @Test func previewPixelsBeforeMouseUp() async throws {
    let helper = BoardOfficeTests()
    let c = CanvasSketchController()
    let marks = [40.0, 95.0].map { y in
      CanvasSketchElement(kind: .line, points: [.init(x:30,y:y), .init(x:210,y:y)], strokeWidth: 8, roughness: 0)
    }
    let size = CGSize(width: 260, height: 150)
    let layer = CanvasSketchStaticLayer(selection: c.selection, sketches: marks,
      cameraOrigin: .zero, cameraZoom: 1, worldCoverage: CGRect(origin: .zero, size: size)).equatable()
      .frame(width: size.width, height: size.height).background(.white).environment(\.colorScheme, .light)
    let window = helper.nativeWindow(layer, size: size)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    let host = try #require(window.contentView)
    func brightness(_ name: String) async throws -> [CGFloat] {
      try await helper.settle(window, 100)
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      try helper.capture(window, name, environment: "ATLAS_INK_PREVIEW")
      let values = try [40,95].map { y in
        try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh - (150-y)*Int(window.backingScaleFactor))?.usingColorSpace(.deviceRGB)).redComponent
      }
      print("INK",name, values)
      return values
    }
    var committed = Set<String>()
    let e = CanvasSketchEditor(controller: c, selection: c.selection, tool: .eraser, style: .init(),
      sketches: marks, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 },
      eraseSweep: { CanvasSketchController.eraseHits(in: marks, from: $0, to: $1, zoom: 1) },
      append: { _ in }, replace: { _,_ in }, commitErased: { committed = $0 }, passScroll: { _ in }, passMagnify: { _ in })
    let start = try await brightness("start")
    try #require(start.allSatisfy { $0 < 0.4 })
    e.down(CGPoint(x: 80,y: 40), 1)
    let first = try await brightness("first")
    #expect(first[0] > 0.65 && first[0] < 0.97 && first[1] < 0.4)
    e.drag(CGPoint(x: 80,y: 95), false)
    let both = try await brightness("both")
    #expect(both.allSatisfy { $0 > 0.65 && $0 < 0.97 })
    #expect(committed.isEmpty)
    e.up()
    #expect(committed == Set(marks.map(\.id)))
    let select = CanvasSketchEditor(controller: c, selection: c.selection, tool: .select, style: .init(),
      sketches: marks, cameraOrigin: .zero, cameraZoom: 1, worldPoint: { $0 }, eraseSweep: { _,_ in [] },
      append: { _ in }, replace: { _,_ in }, commitErased: { _ in }, passScroll: { _ in }, passMagnify: { _ in })
    c.selection.ids = Set(marks.map(\.id))
    select.down(CGPoint(x:210,y:95), 1)
    select.drag(CGPoint(x:155,y:80), false)
    #expect(c.selectionPreview?.count == 2)
    let hidden = try await brightness("resize")
    #expect(hidden.allSatisfy { $0 > 0.98 })
    c.cancelActive()
    let restored = try await brightness("cancel")
    #expect(restored.allSatisfy { $0 < 0.4 })
  }
}
