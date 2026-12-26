import Foundation
import GRDB

public enum CanvasAlignment: CaseIterable, Sendable {
  case alignLeft, alignCenterX, alignRight, alignTop, alignCenterY, alignBottom
  case distributeHorizontally, distributeVertically

  public var distribution: Bool { self == .distributeHorizontally || self == .distributeVertically }

  /// Keeps the outside edges fixed when distributing objects of unequal sizes.
  public func align(_ rects: [String: CGRect]) -> [String: CGPoint] {
    var origins = rects.mapValues(\.origin)
    guard rects.count >= (distribution ? 3 : 2) else { return origins }
    let bounds = rects.values.reduce(CGRect.null) { $0.union($1) }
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
    let positions = action.align(frames)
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
