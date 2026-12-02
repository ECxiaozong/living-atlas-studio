import Foundation

/// World-space sizes. Zoom and overview change display only; placement always reserves the reader.
public enum CanvasFootprint {
  public static let preview = CGSize(width: 286, height: 116)
  public static let question = CGSize(width: 448, height: 400)
  public static let columnGap: CGFloat = 52
  public static let rowGap: CGFloat = 28

  public static func reserved(_ entry: MapEntry, measuredHeight: CGFloat? = nil) -> CGRect {
    if let page = entry.page { return CGRect(x: entry.x, y: entry.y, width: page.width, height: page.height + CanvasPDFPage.header) }
    if let board = entry.board {
      // Measured board sizes are stored with the placement. Use legacy defaults for missing dimensions.
      let size = board.media?.preferredSize ?? (board.role ?? .outline).size
      return CGRect(x: entry.x, y: entry.y, width: entry.readingWidth ?? size.width, height: entry.readingHeight ?? size.height)
    }
    let legacyHeight: CGFloat = entry.kind == "turn" ? max(240, (measuredHeight ?? 200) + 168) : 340
    return CGRect(x: entry.x, y: entry.y, width: max(320, entry.readingWidth ?? 400),
                  height: max(220, entry.readingHeight ?? legacyHeight))
  }

  public static func displayed(_ entry: MapEntry, measuredHeight: CGFloat? = nil) -> CGRect {
    if entry.expanded || entry.page != nil || entry.board != nil {
      return reserved(entry, measuredHeight: measuredHeight)
    }
    return CGRect(origin: CGPoint(x: entry.x, y: entry.y), size: preview)
  }

  /// Keep every child on the same vertical column, appending after existing siblings.
  public static func nearSource(_ source: CGRect, size: CGSize, siblings: [CGRect] = [],
                                obstacles: [CGRect]) -> CGPoint {
    let y = max(source.minY, siblings.map(\.maxY).max().map { $0 + rowGap } ?? source.minY)
    let origin = CGPoint(x: source.maxX + columnGap, y: y)
    return belowObstacles(CGRect(origin: origin, size: size), obstacles: obstacles).origin
  }

  static func collides(_ a: CGRect, _ b: CGRect) -> Bool {
    let overlap = a.insetBy(dx: -rowGap, dy: -rowGap).intersection(b)
    return overlap.width > 0 && overlap.height > 0
  }

  static func belowObstacles(_ frame: CGRect, obstacles: [CGRect]) -> CGRect {
    var next = frame
    // Each step clears at least one obstacle permanently.
    while let bottom = obstacles.lazy.filter({ collides(next, $0) }).map(\.maxY).max() {
      next.origin.y = bottom + rowGap
    }
    return next
  }

  /// Move only items hit by an anchor or the resulting chain. Unrelated pre-existing
  /// overlaps can be handled explicitly with Tidy Layout.
  static func nudge(_ frames: [String: CGRect], anchors: Set<String>, fixed: Set<String> = []) -> [String: CGRect] {
    let order = frames.keys.sorted {
      let l = frames[$0]!, r = frames[$1]!
      if l.minY != r.minY { return l.minY < r.minY }
      if l.minX != r.minX { return l.minX < r.minX }
      return $0 < $1
    }
    var occupied = order.filter(fixed.contains).compactMap { frames[$0] }
    var moves = [String: CGRect]()
    for id in order where anchors.contains(id) && !fixed.contains(id) {
      guard let frame = frames[id] else { continue }
      let next = belowObstacles(frame, obstacles: occupied)
      if next != frame { moves[id] = next }
      occupied.append(next)
    }
    var remaining = order.filter { !anchors.contains($0) && !fixed.contains($0) }
    while let index = remaining.firstIndex(where: { id in
      frames[id].map { frame in occupied.contains { collides(frame, $0) } } ?? false
    }) {
      let id = remaining.remove(at: index)
      guard let frame = frames[id] else { continue }
      let below = belowObstacles(frame, obstacles: occupied)
      var right = frame
      while let edge = occupied.lazy.filter({ collides(right, $0) }).map(\.maxX).max() {
        right.origin.x = edge + rowGap
      }
      // Keep stacked cards in their column and adjacent cards in their row.
      let hits = occupied.filter { collides(frame, $0) }
      let sameColumn = hits.contains { frame.minX < $0.maxX && frame.maxX > $0.minX && frame.midY >= $0.midY }
      let sameRow = hits.contains { frame.minY < $0.maxY && frame.maxY > $0.minY && frame.midX >= $0.midX }
      let next = sameColumn || !sameRow ? below : right
      moves[id] = next
      occupied.append(next)
    }
    return moves
  }

  public static func available(near origin: CGPoint, size: CGSize, obstacles: [CGRect],
                               viewport: CGSize) -> CGPoint {
    let maxY = origin.y + max(viewport.height * 3, size.height)
    let maxX = origin.x + max(viewport.width * 2, size.width)
    for column in 0..<3 {
      let x = origin.x + CGFloat(column) * (size.width + columnGap)
      guard x <= maxX else { break }
      var y = origin.y
      for _ in 0..<8 {
        let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let bottom = obstacles.lazy.filter { collides(rect, $0) }.map(\.maxY).max()
        guard let bottom else { return rect.origin }
        y = bottom + rowGap
        if y > maxY { break }
      }
    }
    return CGPoint(x: max(origin.x, (obstacles.map(\.maxX).max() ?? origin.x) + columnGap), y: origin.y)
  }
}
