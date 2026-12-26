import AtlasCore
import CoreGraphics

/// Long teaching sheets are mainly vertical. Keep drawing order across band
/// boundaries and retain oversized objects separately instead of indexing an
/// unbounded range of rows. This cache never owns the source of truth.
@MainActor final class InkStripIndex {
  private var marks: [CanvasSketchElement] = []
  private var bounds: [CGRect] = []
  private var buckets: [Int: [Int]] = [:]
  private var tall: [Int] = []
  private let band: CGFloat = 512

  private func rows(_ rect: CGRect) -> ClosedRange<Int>? {
    let a = floor(rect.minY / band), b = floor(rect.maxY / band)
    guard let first = Int(exactly: a), let last = Int(exactly: b), first <= last, b - a <= 128 else { return nil }
    return first...last
  }

  private func sync(_ input: [CanvasSketchElement]) {
    if marks == input { return }
    let appending = input.count > marks.count && input.prefix(marks.count).elementsEqual(marks)
    if !appending {
      bounds.removeAll(keepingCapacity: true)
      buckets.removeAll(keepingCapacity: true)
      tall.removeAll(keepingCapacity: true)
    }
    for i in bounds.count..<input.count {
      let box = input[i].bounds
      bounds.append(box)
      if let range = rows(box) {
        for row in range { buckets[row, default: []].append(i) }
      } else { tall.append(i) }
    }
    marks = input
  }


  func visible(_ input: [CanvasSketchElement], in rect: CGRect) -> [CanvasSketchElement] {
    guard input.count > 96 else { return input }
    sync(input)
    guard let range = rows(rect) else { return input.indices.compactMap { bounds[$0].intersects(rect) ? input[$0] : nil } }
    var indexes = Set(tall)
    for row in range {
      if let entries = buckets[row] { indexes.formUnion(entries) }
    }
    return indexes.sorted().compactMap { bounds[$0].intersects(rect) ? input[$0] : nil }
  }
}
