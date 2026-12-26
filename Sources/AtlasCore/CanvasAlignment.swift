import Foundation
import GRDB

public enum CanvasAlignment: CaseIterable, Sendable {
  case alignLeft, alignCenterX, alignRight, alignTop, alignCenterY, alignBottom
  case distributeHorizontally, distributeVertically
  case arrangeGrid, arrangeFlowTree

  public var distribution: Bool { self == .distributeHorizontally || self == .distributeVertically }

  /// Keeps the outside edges fixed when distributing objects of unequal sizes.
  public func align(_ rects: [String: CGRect]) -> [String: CGPoint] {
    var origins = rects.mapValues(\.origin)
    guard rects.count >= (distribution ? 3 : 2) else { return origins }
    let bounds = rects.values.reduce(CGRect.null) { $0.union($1) }
    if self == .arrangeGrid { return Self.grid(rects, anchor: bounds.origin) }
    if self == .arrangeFlowTree { return Self.flow(rects, parents: [:]) }
    if distribution {
      let horizontal = self == .distributeHorizontally
      func start(_ r: CGRect) -> CGFloat { horizontal ? r.minX : r.minY }
      func length(_ r: CGRect) -> CGFloat { horizontal ? r.width : r.height }
      let sorted = rects.sorted { (start($0.value), $0.key) < (start($1.value), $1.key) }
      let span = start(sorted.last!.value) + length(sorted.last!.value) - start(sorted[0].value)
      let gap = (span - sorted.reduce(0) { $0 + length($1.value) }) / CGFloat(sorted.count - 1)
      var next = start(sorted[0].value) + length(sorted[0].value) + gap
      for (id, rect) in sorted.dropFirst().dropLast() {
        if horizontal { origins[id]?.x = next } else { origins[id]?.y = next }
        next += length(rect) + gap
      }
    } else {
      for (id, r) in rects {
        switch self {
        case .alignLeft: origins[id]?.x = bounds.minX
        case .alignCenterX: origins[id]?.x = bounds.midX - r.width / 2
        case .alignRight: origins[id]?.x = bounds.maxX - r.width
        case .alignTop: origins[id]?.y = bounds.minY
        case .alignCenterY: origins[id]?.y = bounds.midY - r.height / 2
        case .alignBottom: origins[id]?.y = bounds.maxY - r.height
        default: break
        }
      }
    }
    return origins
  }

  private static func grid(_ frames: [String: CGRect], anchor: CGPoint) -> [String: CGPoint] {
    let ordered = frames.sorted {
      ($0.value.minY, $0.value.minX, $0.key) < ($1.value.minY, $1.value.minX, $1.key)
    }
    let columns = min(4, max(2, Int(ceil(sqrt(Double(frames.count))))))
    var widths = Array(repeating: CGFloat.zero, count: columns)
    var heights = Array(repeating: CGFloat.zero, count: (frames.count + columns - 1) / columns)
    for (i, item) in ordered.enumerated() {
      widths[i % columns] = max(widths[i % columns], item.value.width)
      heights[i / columns] = max(heights[i / columns], item.value.height)
    }
    var point = anchor
    var result = [String: CGPoint]()
    for (i, item) in ordered.enumerated() {
      result[item.key] = point
      point.x += widths[i % columns] + 28
      if i % columns == columns - 1 {
        point.x = anchor.x
        point.y += heights[i / columns] + 28
      }
    }
    return result
  }

  /// Cycle-safe topological ordering with left-to-right, top-to-bottom spatial tie-breaking.
  public static func topologicalOrder(frames: [String: CGRect], parents: [String: Set<String>]) -> [String] {
    let layers = topologicalLayers(frames: frames, parents: parents)
    return layers.keys.sorted().flatMap { depth in
      (layers[depth] ?? []).sorted { a, b in
        let l = frames[a]!, r = frames[b]!
        return (l.minY, l.minX, a) < (r.minY, r.minX, b)
      }
    }
  }

  private static func topologicalLayers(frames: [String: CGRect], parents: [String: Set<String>]) -> [Int: [String]] {
    func precedes(_ a: String, _ b: String) -> Bool {
      let l = frames[a]!, r = frames[b]!
      return (l.minX, l.minY, a) < (r.minX, r.minY, b)
    }
    var remaining = Set(frames.keys)
    var depths = [String: Int]()
    var layers = [Int: [String]]()
    while !remaining.isEmpty {
      var ready = remaining.filter { parents[$0]?.isDisjoint(with: remaining) != false }
      if ready.isEmpty {
        // Follow unresolved dependencies into a cycle. Cut only a cycle member's
        // incoming edges, never a downstream leaf that happens to be farther left.
        var path = [String](), seen = Set<String>()
        var cursor = remaining.min(by: precedes)!
        while seen.insert(cursor).inserted {
          path.append(cursor)
          cursor = parents[cursor]!.intersection(remaining).min(by: precedes)!
        }
        ready = [path[path.firstIndex(of: cursor)!...].min(by: precedes)!]
      }
      for id in ready {
        let depth = (parents[id]?.compactMap { depths[$0] }.max() ?? -1) + 1
        depths[id] = depth
        layers[depth, default: []].append(id)
      }
      remaining.subtract(ready)
    }
    return layers
  }

  fileprivate static func flow(_ frames: [String: CGRect], parents: [String: Set<String>]) -> [String: CGPoint] {
    let bounds = frames.values.reduce(CGRect.null) { $0.union($1) }
    let layers = topologicalLayers(frames: frames, parents: parents)
    var result = [String: CGPoint]()
    var centers = [String: CGFloat]()
    var x = bounds.minX
    for depth in layers.keys.sorted() {
      let layer = layers[depth]!
      var desired = [String: CGFloat]()
      for id in layer {
        let ys = (parents[id] ?? []).compactMap { centers[$0] }.sorted()
        if !ys.isEmpty { desired[id] = ys.reduce(0, +) / CGFloat(ys.count) }
      }
      let ordered = layer.sorted { a, b in
        let l = frames[a]!, r = frames[b]!
        return (desired[a] ?? l.minY, l.minY, l.minX, a) < (desired[b] ?? r.minY, r.minY, r.minX, b)
      }
      var y = bounds.minY, width: CGFloat = 0
      for id in ordered {
        let frame = frames[id]!
        if let center = desired[id] { y = max(y, center - frame.height / 2) }
        result[id] = CGPoint(x: x, y: y)
        centers[id] = y + frame.height / 2
        width = max(width, frame.width)
        y += frame.height + 28
      }
      x += width + 64
    }
    return result
  }
}

extension AtlasStore {
  public func alignCanvas(_ action: CanvasAlignment, frames: [String: CGRect], groups: Bool) throws {
    guard frames.count >= (action.distribution ? 3 : 2) else { return }
    try canvasDatabase.write { db in
      let edits = try Self.alignmentEdits(db, action, frames: frames, groups: groups)
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.align)
    }
  }

  static func alignmentEdits(_ db: Database, _ action: CanvasAlignment, frames: [String: CGRect], groups: Bool) throws -> [RegionEdit] {
    let regions = try Self.canvasRegions(db, viewID: CanvasScope.id)
    let byID = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) })
    let cards = try Self.mapEntries(db)
    let origins = groups ? byID.mapValues { $0.frame.origin } :
      Dictionary(uniqueKeysWithValues: cards.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    guard frames.allSatisfy({ id, frame in
      origins[id] == frame.origin && frame.width.isFinite && frame.height.isFinite && !frame.isEmpty
    }) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.选中的分组或卡片已改变)
    }
    let positions: [String: CGPoint]
    if action == .arrangeFlowTree && !groups {
      // assembleMap resolves semanticMapEdges plus inquiry triggers and manual follow-ups.
      let map = try Self.assembleMap(db, entries: cards)
      let defaults = Dictionary(cards.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
      var parents = [String: Set<String>]()
      for edge in map.edges where edge.directed {
        guard let (from, to) = edge.entrances(defaults: defaults), frames[from.id] != nil,
          frames[to.id] != nil, from.id != to.id else { continue }
        parents[to.id, default: []].insert(from.id)
      }
      for card in cards where frames[card.id] != nil {
        if let parent = card.board?.parent, frames[parent] != nil, parent != card.id {
          parents[card.id, default: []].insert(parent)
        }
      }
      positions = CanvasAlignment.flow(frames, parents: parents)
    } else {
      positions = action.align(frames)
    }
    func displacement(_ id: String?) -> CGPoint? {
      guard let id, let point = positions[id], let rect = frames[id] else { return nil }
      return CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
    }
    func inherited(_ id: String?) -> CGPoint? {
      var cursor = id
      while let id = cursor {
        if let delta = displacement(id) { return delta }
        cursor = byID[id]?.parentID
      }
      return nil
    }
    var edits = [RegionEdit]()
    if groups {
      for r in regions {
        guard let d = inherited(r.id), d != .zero else { continue }
        edits.append(try .patch(db, .region, r.id, ["x": r.frame.minX + d.x, "y": r.frame.minY + d.y]))
        edits += try BoardSpatialLayout.setting(db, key: "region.pin." + r.id, value: "true")
      }
    }
    for card in cards {
      guard let d = groups ? inherited(card.regionID) : displacement(card.id), d != .zero else { continue }
      var fields: Fields = ["x": card.x + d.x, "y": card.y + d.y]
      let state = try Self.placementState(db, card.id)
      let raw = state["reader_state_json"] as? String ?? "{}"
      if var board = card.board {
        board.pinLayout()
        fields["reader_state_json"] = try Self.mergedBoardState(raw, board)
      } else {
        fields["reader_state_json"] = try String.fetchOne(db, sql: "SELECT json_set(?, '$.pinned_by_user', json('true'))", arguments: [raw])
      }
      edits.append(try .patch(db, .placement, card.id, fields))
    }
    return edits
  }
}
