import AppKit
import AtlasCore
import SwiftUI

/// A self-contained snapshot. Never follow a board reference or include nearby ink.
struct SketchClipboard {
  static let type = NSPasteboard.PasteboardType("local.livingatlas.sketch.v1")
  let marks: [CanvasSketchElement]

  var bounds: CGRect { marks.reduce(.null) { $0.union($1.geometryBounds) } }

  @MainActor func write(to board: NSPasteboard) throws {
    let item = NSPasteboardItem()
    let data = try JSONEncoder().encode(marks)
    guard !marks.isEmpty, data.count <= 32_000_000, item.setData(data, forType: Self.type) else {
      throw AtlasStoreError.invalid(AtlasL10n.Canvas.未能准备剪贴板内容)
    }
    // Very large selections remain editable even when an image would be too expensive.
    if let png = try? LectureBoardInput(marks: marks, selected: true).png(preserveInk: true) {
      item.setData(png, forType: .png)
    }
    board.clearContents()
    guard board.writeObjects([item]) else { throw AtlasStoreError.invalid(AtlasL10n.Canvas.无法写入剪贴板) }
  }

  @MainActor static func read(from board: NSPasteboard) -> Self? {
    guard let data = board.data(forType: type), data.count <= 32_000_000,
      let marks = try? JSONDecoder().decode([CanvasSketchElement].self, from: data),
      !marks.isEmpty, marks.allSatisfy({ mark in
        mark.isValid && mark.strokeWidth <= 4096 && (0...100_000).contains(mark.fontSize ?? 1)
          && abs(mark.roughness ?? 0) <= 100 && abs(mark.thinning ?? 0) <= 100
          && mark.points.allSatisfy { abs($0.x) < 1e8 && abs($0.y) < 1e8 && abs($0.p ?? 0) <= 100 }
      }) else { return nil }
    return Self(marks: marks)
  }

  // Work in world coordinates but keep offsets and the top toolbar clearance in screen points.
  func placed(in visible: CGRect, zoom: CGFloat, pointer: CGPoint? = nil, step: Int = 0) -> [CanvasSketchElement] {
    let box = bounds
    let safe = visible.insetBy(dx: min(36 / zoom, visible.width / 5), dy: min(70 / zoom, visible.height / 5))
    func position(_ point: CGFloat?, _ mid: CGFloat, _ span: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ n: Int) -> CGFloat {
      let minCenter = lo + span / 2, maxCenter = hi - span / 2
      if minCenter > maxCenter { return (lo + hi) / 2 }
      let start = min(maxCenter, max(minCenter, point ?? mid))
      let offset = 24 / zoom * CGFloat(n)
      let target = start + offset <= maxCenter ? start + offset : start - offset
      return max(minCenter, target)
    }
    func offset(_ n: Int) -> CGSize {
      let x = position(pointer?.x, box.midX, box.width, safe.minX, safe.maxX, n)
      let y = position(pointer?.y, box.midY, box.height, safe.minY, safe.maxY, n)
      return CGSize(width: x - box.midX, height: y - box.midY)
    }
    let initial = offset(0)
    let skipOrigin = hypot(initial.width, initial.height) * zoom < 2
    let n = pointer == nil ? 1 : step + (skipOrigin ? 1 : 0)
    var delta = offset(n)
    if hypot(delta.width, delta.height) * zoom < 2 {
      let shift = 24 * CGFloat(max(1, n)) / zoom
      delta = CGSize(width: shift, height: shift)
    }
    return marks.map { $0.translated(by: delta) }
  }
}

extension MapOverview {
  var hasSketchSelection: Bool {
    sketchBarOpen && sketchTool == .select && !sketchController.selection.ids.isEmpty
  }

  private var selectedInk: SketchClipboard? {
    guard hasSketchSelection, sketchController.contactTool == nil, sketchController.draft == nil else { return nil }
    let ids = sketchController.selection.ids
    let marks = editableSketches.filter { ids.contains($0.id) }
    return marks.count == ids.count ? SketchClipboard(marks: marks) : nil
  }

  @discardableResult func copySketchSelection() -> Bool {
    guard let selectedInk else { return false }
    var copied = false
    s.perform {
      try selectedInk.write(to: clipboard)
      lastPasteAnchor = nil
      pasteNotice = AtlasL10n.Board.已复制
      copied = true
    }
    return copied
  }

  @discardableResult func duplicateSketchSelection() -> Bool {
    guard let selectedInk else { return false }
    let pose = gestureCamera.target ?? camera
    return insertSketchCopies(selectedInk.placed(in: cameraPose(pose).worldRect(in: canvasSize), zoom: pose.zoom))
  }

  @discardableResult func pasteSketchSelection() -> Bool {
    guard sketchController.contactTool == nil, sketchController.draft == nil,
      let payload = SketchClipboard.read(from: clipboard) else { return false }
    let pose = gestureCamera.target ?? camera
    let visible = cameraPose(pose).worldRect(in: canvasSize)
    let surface = coordinates.surface
    let pointer = surface.flatMap { view in
      view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
    }
    let anchor = pointer.flatMap { p -> CGPoint? in
      guard CGRect(origin: .zero, size: canvasSize).contains(p) else { return nil }
      return CGPoint(x: (p.x - pose.x) / pose.zoom, y: (p.y - pose.y) / pose.zoom)
    } ?? CGPoint(x: visible.midX, y: visible.midY)
    let step = lastPasteAnchor == anchor ? pasteStep + 1 : 0
    guard insertSketchCopies(payload.placed(in: visible, zoom: pose.zoom, pointer: anchor, step: step)) else { return false }
    lastPasteAnchor = anchor
    pasteStep = step
    return true
  }

  @discardableResult func insertSketchCopies(_ positioned: [CanvasSketchElement]) -> Bool {
    guard !positioned.isEmpty, positioned.allSatisfy(\.isValid) else { return false }
    let copies = positioned.map { mark in
      var copy = mark
      copy.id = UUID().uuidString
      copy.revision = 1
      return copy
    }
    appendClassroomMarks(copies, diagram: copies.first?.diagramID != nil)
    guard editableSketches.last?.id == copies.last?.id else { return false }
    activateSketchTool(.select)
    sketchController.selection.ids = Set(copies.map(\.id))
    return true
  }
}

struct SketchDuplicateButton: View {
  @ObservedObject var selection: CanvasSketchSelection
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: "plus.square.on.square").font(.system(size: 13))
        .frame(width: 24, height: 24)
    }
    .buttonStyle(AtlasChipButtonStyle(emphasized: false, horizontalPadding: 2))
    .disabled(selection.ids.isEmpty)
    .help(AtlasL10n.Craft.duplicateInk)
    .accessibilityLabel(AtlasL10n.Craft.duplicateInk)
    .accessibilityIdentifier("canvas.sketch.duplicate")
  }
}
