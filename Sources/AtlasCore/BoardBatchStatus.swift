import Foundation
import GRDB

extension AtlasStore {
  /// Changes the selected placements in one history entry without creating content versions.
  @discardableResult
  public func replaceBoardStatusTag(placementIDs: [String], status: String?, exclusive: Bool = false) throws -> String? {
    let tag = status.flatMap { BoardTag.statusPill(forCell: $0) }
    if status != nil && tag?.isStatus != true { throw AtlasStoreError.invalid(CoreL10n.Boards.invalidStatus) }
    let ids = Set(placementIDs)
    guard !ids.isEmpty else { return nil }
    return try canvasDatabase.write { db in
      let current = try Self.mapEntries(db).filter { ids.contains($0.id) }
      guard current.count == ids.count else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.条目已移除)
      }
      let edits = try current.compactMap { entry -> RegionEdit? in
        let raw = try Self.placementState(db, entry.id)["reader_state_json"] as? String ?? "{}"
        let tagsJSON = try String.fetchOne(db, sql: "SELECT json_extract(?, '$.tags')", arguments: [raw])
        let tags = try tagsJSON.map { try JSONDecoder().decode([BoardTag].self, from: Data($0.utf8)) } ?? []
        // A Kanban column represents one status. Other callers can still stack additive badges.
        let base = exclusive || tag == nil ? tags.filter { !$0.isStatus } : tags
        let next = tag.map { BoardTag.applying($0, to: base) } ?? base
        guard next != tags else { return nil }
        guard next.count <= 12 else { throw AtlasStoreError.invalid(CoreL10n.Boards.batchTagLimit) }
        let sql = entry.board == nil ? "SELECT json_set(?, '$.tags', json(?))" : """
          SELECT json_remove(json_set(?, '$.tags', json(?), '$.pinned_by_user', json('true')), '$.layout_pin_only')
          """
        guard let value = try String.fetchOne(db, sql: sql, arguments: [raw, try writingJSON(next)]), value != raw else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.卡片引用无效)
        }
        // Use the same key ordering as other placement edits for history comparisons.
        let object = try JSONSerialization.jsonObject(with: Data(value.utf8))
        let updated = String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        return RegionEdit(.placement, entry.id, ["reader_state_json": raw], ["reader_state_json": updated])
      }
      guard !edits.isEmpty else { return nil }
      let batch = writingID()
      try saveRegionBatch(db, edits, title: CoreL10n.Boards.editStatus, id: batch)
      try DirectAgentBatch(kind: .cardStatus, target: CanvasScope.id, canvas: CanvasScope.id, cards: edits.map(\.id))
        .save(db, id: batch)
      return batch
    }
  }
}
