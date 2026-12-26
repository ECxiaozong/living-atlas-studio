import AppKit
import AtlasCore
import ImageIO
import SwiftUI

/// Render just the strokes, never the window, notes, desktop or student journal.
struct LectureBoardInput {
  let marks: [CanvasSketchElement]
  let selected: Bool

  static func capture(strokes: [CanvasSketchElement], ids: Set<String>, viewport: CGRect, region: CGRect?) -> Self {
    if !ids.isEmpty {
      return Self(marks: strokes.filter { ids.contains($0.id) }, selected: true)
    }
    let area = region.map { viewport.intersection($0) } ?? viewport
    // Don't include the invisible portion of a stroke or an adjacent question.
    return Self(marks: strokes.filter { mark in
      let box = mark.hasLabel ? mark.geometryBounds.union(mark.labelBounds) : mark.geometryBounds
      return !area.isNull && area.minX <= box.minX && box.maxX <= area.maxX &&
        area.minY <= box.minY && box.maxY <= area.maxY
    }, selected: false)
  }

  @MainActor func png(preserveInk: Bool = false) throws -> Data {
    let box = marks.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -8, dy: -8)
    let length = max(box.width, box.height)
    guard !marks.isEmpty, marks.count <= 800, length.isFinite, length > 0, length <= 5000 else {
      throw AtlasStoreError.invalid(AtlasL10n.LectureAI.narrow)
    }
    let scale = min(4, 1800 / length)
    let view = Canvas { context, _ in
      context.scaleBy(x: scale, y: scale)
      context.translateBy(x: -box.minX, y: -box.minY)
      for var mark in marks {
        // Darken white or pastel ink for legibility on the plain paper.
        if !preserveInk {
          mark.strokeHex = "#161616"
          mark.strokeOpacity = 1
        }
        CanvasSketchPathCache.draw(mark, in: &context, cached: false)
      }
    }.frame(width: ceil(box.width * scale), height: ceil(box.height * scale)).background(preserveInk ? Color.clear : Color.white)
    let renderer = ImageRenderer(content: view)
    guard let image = renderer.cgImage else { throw AtlasStoreError.invalid(AtlasL10n.LectureAI.narrow) }
    return try Self.encode(image)
  }

  static func problemPNG(_ board: BoardImage) throws -> Data {
    try encode(problemImage(board, limit: 1600))
  }

  static func problemImage(_ board: BoardImage, limit: Int) throws -> CGImage {
    guard let source = CGImageSourceCreateWithData(board.bytes as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: limit
      ] as CFDictionary) else { throw AtlasStoreError.invalid(AtlasL10n.LectureAI.missing) }
    return image
  }

  static func encode(_ image: CGImage) throws -> Data {
    guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
      bytes.count <= 6_000_000 else { throw AtlasStoreError.invalid(AtlasL10n.LectureAI.narrow) }
    return bytes
  }
}

extension MapOverview {
  func lectureInput(for stop: BoardTourStop) -> LectureBoardInput {
    let visible = cameraPose(gestureCamera.target ?? camera).worldRect(in: canvasSize)
    var bounds = tourBounds(for: stop.targetKind)
    if stop.fixedZoom == 1, let start = bounds?.minY {
      // Long sheets reserve the writing space below this card until the next problem.
      let bottom = pinnedItems.map(\.frame.minY).filter { $0 > start }.min() ?? visible.maxY
      bounds = CGRect(x: visible.minX, y: start, width: visible.width, height: max(0, bottom - start))
    } else if case .card = stop.targetKind {
      bounds = nil
    }
    return .capture(strokes: scratch, ids: sketchController.selection.ids, viewport: visible, region: bounds)
  }
}
