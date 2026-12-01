import AtlasIPC
import Foundation
import GRDB

enum BoardRelayout: String, Codable { case auto, all, keep }

public struct BoardGroupGeometry: Codable, Equatable, Sendable {
  public struct Bounds: Codable, Equatable, Sendable {
    public let x, y, width, height: Double
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
  }
  public let id, key, title: String
  public let bounds: Bounds
  public let pinned: Bool
}

enum BoardSpatialLayout {
  static let gap: CGFloat = 68
  static let gapThreshold = gap * 3
  static let origin = CGPoint(x: 80, y: 100)

  static func groups(_ db: Database, board: String) throws -> [BoardGroupGeometry] {
    try Row.fetchAll(db, sql: """
      SELECT r.id,r.x,r.y,r.width,r.height,coalesce(json_extract(title.value_json,'$'),n.title) AS title,
        coalesce(json_extract(p.reader_state_json,'$.source_key'),r.id) AS source_key,pin.key IS NOT NULL AS pinned
      FROM placement p JOIN region r ON r.id=p.parent_region_id JOIN content_node n ON n.id=p.content_id
      LEFT JOIN workspace_settings title ON title.key='region.title.' || r.id
      LEFT JOIN workspace_settings pin ON pin.key='region.pin.' || r.id
      LEFT JOIN json_each((SELECT value_json FROM workspace_settings WHERE key=?)) ord
        ON ord.value=json_extract(p.reader_state_json,'$.source_key')
      WHERE r.view_id=atlas_canvas_id() AND json_extract(p.reader_state_json,'$.board_id')=?
        AND json_extract(p.reader_state_json,'$.role')='module' AND n.deleted_at IS NULL
      ORDER BY coalesce(ord.key,2147483647),json_extract(p.reader_state_json,'$.anchor.line'),p.rowid
      """, arguments: ["board.order." + board, board]).map { row in
        .init(id: row["id"], key: row["source_key"], title: row["title"],
          bounds: .init(x: row["x"], y: row["y"], width: row["width"], height: row["height"]), pinned: row["pinned"])
      }
  }

  static func setting(_ db: Database, key: String, value: String?) throws -> [RegionEdit] {
    let old = try RegionTable.workspace_settings.image(db, id: key, keys: RegionTable.workspace_settings.columns)
    guard (old?["value_json"] as? String) != value else { return [] }
    guard let value else { return [.init(.workspace_settings, key, old, nil)] }
    if old != nil { return [try .patch(db, .workspace_settings, key, ["value_json": value])] }
    return [.init(.workspace_settings, key, nil, ["key": key, "value_json": value, "updated_at": writingDate()])]
  }

  static func conflicts(_ a: CGRect, _ b: CGRect, clearance gap: CGFloat = gap) -> Bool {
    a.minX < b.maxX + gap && b.minX < a.maxX + gap && a.minY < b.maxY + gap && b.minY < a.maxY + gap
  }

  /// Other top-level groups share this canvas even if created by another board import.
  static func neighbours(_ db: Database, of groups: [BoardGroupGeometry]) throws -> [CanvasRegion] {
    guard !groups.isEmpty else { return [] }
    let owned = Set(groups.map(\.id))
    return try AtlasStore.canvasRegions(db, viewID: CanvasScope.id).filter { $0.parentID == nil && !owned.contains($0.id) }
  }

  static func boundsValue(_ rect: CGRect) -> AgentValue {
    .object(["x": .number(rect.minX), "y": .number(rect.minY), "width": .number(rect.width), "height": .number(rect.height)])
  }

  private static func expectedGroup(for entry: MapEntry, byID: [String: MapEntry],
                                    groupsByID: [String: BoardGroupGeometry],
                                    groupsByKey: [String: BoardGroupGeometry]) -> BoardGroupGeometry? {
    var current = entry
    var visited: Set<String> = [entry.id]
    while let parentID = current.board?.parent, visited.insert(parentID).inserted, let parent = byID[parentID] {
      current = parent
    }
    if let regionID = current.regionID, let group = groupsByID[regionID] { return group }
    if let moduleKey = entry.board?.moduleKey, let group = groupsByKey[moduleKey] { return group }
    if let sourceKey = current.board?.sourceKey, let group = groupsByKey[sourceKey] { return group }
    return nil
  }

  static func outOfBoundsCards(_ db: Database, board: String, groups: [BoardGroupGeometry]) throws -> [AgentValue] {
    guard !groups.isEmpty else { return [] }
    let entries = try AtlasStore.mapEntries(db).filter { $0.board?.boardID == board }
    guard !entries.isEmpty else { return [] }
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    let groupsByID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
    let groupsByKey = Dictionary(uniqueKeysWithValues: groups.map { ($0.key, $0) })
    let titles = Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: """
      SELECT p.id, coalesce(n.title, '') AS title
      FROM placement p LEFT JOIN content_node n ON n.id = p.content_id
      WHERE p.view_id = atlas_canvas_id() AND json_extract(p.reader_state_json, '$.board_id') = ?
      """, arguments: [board]).map { ($0["id"] as String, $0["title"] as String) })
    var alerts = [AgentValue]()
    for entry in entries {
      guard let expected = expectedGroup(for: entry, byID: byID, groupsByID: groupsByID, groupsByKey: groupsByKey) else { continue }
      let cardRect = CanvasFootprint.reserved(entry)
      let regionRect = expected.bounds.rect
      let wrongRegion = entry.regionID != expected.id
      let escaped = !regionRect.insetBy(dx: -4, dy: -4).contains(cardRect)
      guard wrongRegion || escaped else { continue }
      alerts.append(.object([
        "card_id": .string(entry.id),
        "card_key": .string(entry.board?.sourceKey ?? entry.id),
        "title": .string(titles[entry.id] ?? ""),
        "expected_region_key": .string(expected.key),
        "actual_region_id": entry.regionID.map(AgentValue.string) ?? .null,
        "card_bounds": boundsValue(cardRect),
        "region_bounds": boundsValue(regionRect),
      ]))
    }
    return alerts
  }

  static func warnings(_ groups: [BoardGroupGeometry], neighbours: [CanvasRegion] = [],
                       outOfBounds: [AgentValue] = []) -> AgentValue {
    var overlaps = [AgentValue](), gaps = [AgentValue](), order = [AgentValue]()
    for (i, group) in groups.enumerated() {
      let a = group.bounds.rect
      func check(_ id: String, _ frame: CGRect) {
        guard conflicts(a, frame, clearance: 64) else { return }
        let intersection = a.intersection(frame)
        overlaps.append(.object(["a": .string(group.key), "b": .string(id),
          "overlap_area": .number(intersection.isNull ? 0 : intersection.width * intersection.height)]))
      }
      for other in groups.dropFirst(i + 1) { check(other.key, other.bounds.rect) }
      for other in neighbours { check(other.id, other.frame) }
      if i > 0 {
        let before = groups[i - 1], b = before.bounds
        if group.bounds.y < b.y - 32 || (group.bounds.y == b.y && group.bounds.x < b.x) {
          order.append(.object(["a": .string(before.key), "b": .string(group.key)]))
        }
      }
    }
    // Project occupied intervals onto each axis. Only a completely empty strip counts.
    for axis in ["x", "y"] {
      let intervals = groups.map { g in axis == "x" ? (g.bounds.x, g.bounds.rect.maxX) : (g.bounds.y, g.bounds.rect.maxY) }
        .sorted { $0.0 < $1.0 }
      var end = intervals.first?.1 ?? 0
      for (start, next) in intervals.dropFirst() {
        if start - end > gapThreshold { gaps.append(.object(["axis": .string(axis), "from": .number(end), "to": .number(start)])) }
        end = max(end, next)
      }
    }
    if overlaps.isEmpty && gaps.isEmpty && order.isEmpty && outOfBounds.isEmpty { return .list([]) }
    var result: [String: AgentValue] = [
      "overlaps": .list(overlaps),
      "large_gaps": .list(gaps),
      "order_mismatches": .list(order),
    ]
    if !outOfBounds.isEmpty { result["out_of_bounds_cards"] = .list(outOfBounds) }
    return .object(result)
  }

  /// Translate the entire containment subtree (including hand-added and hidden placements).
  static func translate(_ db: Database, group: BoardGroupGeometry, to point: CGPoint) throws -> [RegionEdit] {
    let dx = point.x - group.bounds.x, dy = point.y - group.bounds.y
    guard dx != 0 || dy != 0 else { return [] }
    let rows = try Row.fetchAll(db, sql: """
      WITH RECURSIVE owned(id) AS (SELECT ? UNION SELECT r.id FROM region r JOIN owned ON r.parent_region_id=owned.id)
      SELECT 'region' AS kind,r.id,r.x,r.y FROM region r JOIN owned USING(id)
      UNION ALL SELECT 'placement',p.id,p.x,p.y FROM placement p JOIN owned ON owned.id=p.parent_region_id
      ORDER BY kind,id
      """, arguments: [group.id])
    return try rows.map { row in
      let id: String = row["id"], x: Double = row["x"], y: Double = row["y"]
      return try .patch(db, row["kind"] as String == "region" ? .region : .placement, id,
        ["x": id == group.id ? point.x : x + dx, "y": id == group.id ? point.y : y + dy])
    }
  }

  static func edits(_ db: Database, board: String, mode: BoardRelayout, order: [String]? = nil,
                    at origin: CGPoint = origin) throws -> [RegionEdit] {
    var groups = try groups(db, board: board)
    var edits = [RegionEdit]()
    let sourceKeys = order.map(Set.init)
    if let order {
      let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
      // A retained review group can outlive its source key, including when a new
      // module takes its name. Keep its stable key and mark targets addressable.
      var titles = Set(groups.filter { rank[$0.key] != nil }.map(\.title))
      for group in groups where rank[group.key] == nil {
        var title = group.title
        while !titles.insert(title).inserted { title = CoreL10n.Boards.retainedGroup(title) }
        if title != group.title {
          edits += try setting(db, key: "region.title." + group.id, value: writingJSON(title))
        }
      }
      groups.sort { (rank[$0.key] ?? Int.max, $0.key) < (rank[$1.key] ?? Int.max, $1.key) }
      edits += try setting(db, key: "board.order." + board, value: writingJSON(groups.map(\.key)))
    }
    guard !groups.isEmpty else { return edits }
    let entries = try AtlasStore.mapEntries(db)
    let originalGroupFrames = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.bounds.rect) })

    // Stage 1: Repair intra-module stray child cards & region_id drift (mode == .auto || mode == .all).
    var repairedCards = [String: (regionID: String, frame: CGRect)]()
    if mode != .keep {
      let boardEntries = entries.filter { $0.board?.boardID == board }
      let byID = Dictionary(uniqueKeysWithValues: boardEntries.map { ($0.id, $0) })
      let groupsByID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
      let groupsByKey = Dictionary(uniqueKeysWithValues: groups.map { ($0.key, $0) })
      var membersByGroup = [String: [MapEntry]]()
      for entry in boardEntries {
        if let target = expectedGroup(for: entry, byID: byID, groupsByID: groupsByID, groupsByKey: groupsByKey) {
          membersByGroup[target.id, default: []].append(entry)
        }
      }
      for idx in groups.indices {
        let g = groups[idx]
        let hasNested = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM region WHERE parent_region_id=?)", arguments: [g.id]) == true
        guard (!hasNested || mode == .all), let members = membersByGroup[g.id], !members.isEmpty,
          let rootEntry = members.first(where: { $0.board?.role == .module }) else { continue }
        let regionRect = g.bounds.rect
        let strayMembers = members.filter { m in
          m.board?.pinnedByUser != true && (m.regionID != g.id || !regionRect.insetBy(dx: -4, dy: -4).contains(CanvasFootprint.reserved(m)))
        }
        let hasManualForeign = entries.contains { $0.regionID == g.id && ($0.board?.sourceKey == nil || $0.board?.boardID != board) }
        let hasPinnedCard = members.contains { $0.board?.pinnedByUser == true }
        let retained = sourceKeys?.contains(g.key) == false
        let fullReflow = mode == .all || (!hasManualForeign && ((retained && !g.pinned) || (!strayMembers.isEmpty && !hasPinnedCard)))
        if fullReflow {
          let ordered = members.sorted {
            ($0.board?.anchor?.line ?? Int.max, $0.board?.sourceKey ?? $0.id) < ($1.board?.anchor?.line ?? Int.max, $1.board?.sourceKey ?? $1.id)
          }
          let memberIDs = Set(ordered.map(\.id))
          let forest = CanvasForest(items: ordered.map { member in
            let parent = member.board?.parent.flatMap { memberIDs.contains($0) ? $0 : nil }
            return .init(id: member.id, parent: member.id == rootEntry.id ? nil : parent ?? rootEntry.id,
              size: CanvasFootprint.reserved(member).size)
          })
          let roles = Dictionary(uniqueKeysWithValues: ordered.compactMap { m in m.board?.role.map { (m.id, $0) } })
          var local = forest.lanes(root: rootEntry.id, roles: roles) ?? forest.frames(root: rootEntry.id, at: .zero)
          local[rootEntry.id]?.origin.y = 0
          let contents = local.values.reduce(CGRect.null) { $0.union($1) }
          let inner = CGPoint(x: regionRect.minX + BoardLayoutEngine.padding, y: regionRect.minY + BoardLayoutEngine.header)
          // Keep unrelated placements and nested groups together while reflowing this board's tree.
          var fixedFrames = entries.filter { $0.regionID == g.id && !memberIDs.contains($0.id) }.map { CanvasFootprint.reserved($0) }
          if hasNested {
            fixedFrames += try AtlasStore.canvasRegions(db, viewID: CanvasScope.id).filter { $0.parentID == g.id }.map(\.frame)
          }
          var tree = contents.offsetBy(dx: inner.x, dy: inner.y)
          for obstacle in fixedFrames.sorted(by: { $0.minX < $1.minX }) where tree.insetBy(dx: -BoardLayoutEngine.padding, dy: 0).intersects(obstacle) {
            tree.origin.x = obstacle.maxX + BoardLayoutEngine.padding
          }
          for member in ordered {
            guard let localRect = local[member.id] else { continue }
            repairedCards[member.id] = (g.id, localRect.offsetBy(dx: tree.minX, dy: tree.minY))
          }
          if !contents.isNull {
            let occupied = fixedFrames.reduce(tree) { $0.union($1) }
            let resized = CGRect(origin: regionRect.origin, size: CGSize(
              width: occupied.maxX - regionRect.minX + BoardLayoutEngine.trailingPadding,
              height: occupied.maxY - regionRect.minY + BoardLayoutEngine.bottomPadding))
            let nextRect = g.pinned && mode != .all ? resized.union(regionRect) : resized
            groups[idx] = .init(id: g.id, key: g.key, title: g.title,
              bounds: .init(x: nextRect.minX, y: nextRect.minY, width: nextRect.width, height: nextRect.height),
              pinned: g.pinned)
          }
        } else if !strayMembers.isEmpty {
          // Preserve pinned/manual cards inside this region while pulling stray auto cards back into open slots.
          let strayIDs = Set(strayMembers.map(\.id))
          var placedFrames = Dictionary(uniqueKeysWithValues: entries.filter {
            $0.regionID == g.id && !strayIDs.contains($0.id)
          }.map { ($0.id, CanvasFootprint.reserved($0)) })
          var expanded = regionRect
          for stray in strayMembers.sorted(by: { ($0.board?.anchor?.line ?? Int.max, $0.id) < ($1.board?.anchor?.line ?? Int.max, $1.id) }) {
            let parentRect = stray.board?.parent.flatMap { placedFrames[$0] ?? byID[$0].map { CanvasFootprint.reserved($0) } }
              ?? placedFrames[rootEntry.id] ?? CanvasFootprint.reserved(rootEntry)
            let siblings = members.filter { $0.id != stray.id && $0.board?.parent == stray.board?.parent }
              .compactMap { placedFrames[$0.id] }
            let slot = BoardLayoutEngine.insert(size: CanvasFootprint.reserved(stray).size, near: parentRect,
              after: siblings, avoiding: Array(placedFrames.values), asChild: true)
            placedFrames[stray.id] = slot
            repairedCards[stray.id] = (g.id, slot)
            expanded = BoardLayoutEngine.enclosing(slot, in: expanded)
          }
          groups[idx] = .init(id: g.id, key: g.key, title: g.title,
            bounds: .init(x: expanded.minX, y: expanded.minY, width: expanded.width, height: expanded.height),
            pinned: g.pinned)
        }
      }
    }

    let otherGroups = try neighbours(db, of: groups)
    var obstacles = otherGroups.map(\.frame)
    obstacles += entries.filter { entry in
      let effectiveRegion = repairedCards[entry.id]?.regionID ?? entry.regionID
      return effectiveRegion == nil
    }.map { CanvasFootprint.reserved($0) }
    let handPlacedCards = Set(entries.filter { $0.board?.layoutPinOnly == true }.compactMap { repairedCards[$0.id]?.regionID ?? $0.regionID })
    var fixed = Set<String>()
    for g in groups where mode != .all && g.pinned {
      if otherGroups.contains(where: { conflicts(g.bounds.rect, $0.frame, clearance: 64) }) ||
        groups.contains(where: { fixed.contains($0.id) && conflicts(g.bounds.rect, $0.bounds.rect, clearance: 64) }) {
        if mode == .keep { continue }
        throw AgentFault("PIN_CONFLICT", CoreL10n.Boards.pinConflict)
      }
      obstacles.append(g.bounds.rect); fixed.insert(g.id)
    }
    let flexible = groups.filter { !fixed.contains($0.id) }
    // Measure column widths with the same shortest-column rule used by the packer.
    var heights = [CGFloat.zero, CGFloat.zero], leftWidth: CGFloat = 0
    for g in flexible {
      let column = heights[0] <= heights[1] + gap ? 0 : 1
      heights[column] += g.bounds.height + gap
      if column == 0 { leftWidth = max(leftWidth, g.bounds.width) }
    }
    let rightColumn = origin.x + leftWidth + gap
    // Right-hand openings beside off-grid pins stay available to every automatic group.
    let extraColumns = obstacles.filter { $0.minX < rightColumn && $0.maxX + gap > origin.x &&
      $0.maxX + gap <= rightColumn + max(gap, leftWidth * 0.25) }.map { $0.maxX + gap }
    let columns = groups.count == 1 ? [origin.x] : Set([origin.x, rightColumn] + extraColumns).sorted()
    var lastTop = origin.y
    var lastX = -CGFloat.infinity
    var finalGroupOrigins = [String: CGPoint]()
    for g in groups where fixed.contains(g.id) {
      finalGroupOrigins[g.id] = g.bounds.rect.origin
    }
    for g in flexible {
      let current = g.bounds.rect
      let sortedObstacles = obstacles.sorted { $0.minY < $1.minY }
      func opening(x: Double, y: Double) -> CGRect {
        var rect = CGRect(origin: CGPoint(x: x, y: y), size: current.size)
        for obstacle in sortedObstacles where conflicts(rect, obstacle) {
          rect.origin.y = obstacle.maxY + gap
        }
        return rect
      }
      let rect: CGRect
      if mode == .keep { rect = opening(x: current.minX, y: current.minY) }
      else {
        let candidates = columns.map { opening(x: $0, y: $0 < lastX ? lastTop + 1 : lastTop) }
        let first = candidates.min { ($0.minY, $0.minX) < ($1.minY, $1.minX) }!
        // Near-level shelves read left to right. Taller differences retain the
        // shortest-column waterfall and cannot leave an empty row between groups.
        let compact = candidates[0].minY <= first.minY + gap ? candidates[0] : first
        // Within the same shelf, a small horizontal adjustment can preserve a
        // hand-positioned card exactly. It never reserves a row or creates a group pin.
        if mode == .auto, handPlacedCards.contains(g.id), current.minY == compact.minY,
          abs(current.minX - compact.minX) <= gap * 2,
          (current.minY, current.minX) >= (lastTop, lastX),
          !sortedObstacles.contains(where: { conflicts(current, $0) }) {
          rect = current
        } else { rect = compact }
        lastTop = rect.minY
        lastX = rect.minX
      }
      obstacles.append(rect)
      finalGroupOrigins[g.id] = rect.origin
      if mode == .all && g.pinned { edits += try setting(db, key: "region.pin." + g.id, value: nil) }
    }

    // Stage 2: Emit ONE clean RegionEdit per changed region and placement (combines intra-module repair + group translation).
    var emittedPlacements = Set<String>()
    let entriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    for g in groups {
      let destOrigin = finalGroupOrigins[g.id] ?? g.bounds.rect.origin
      let dx = destOrigin.x - g.bounds.x, dy = destOrigin.y - g.bounds.y
      let finalRect = CGRect(origin: destOrigin, size: g.bounds.rect.size)
      if let orig = originalGroupFrames[g.id], finalRect != orig {
        edits.append(try .patch(db, .region, g.id, try AtlasStore.regionGeometry(finalRect)))
      }
      // Translate nested regions (if any) when dx/dy != 0.
      if dx != 0 || dy != 0 {
        let nestedRegions = try Row.fetchAll(db, sql: """
          WITH RECURSIVE owned(id) AS (SELECT ? UNION SELECT r.id FROM region r JOIN owned ON r.parent_region_id=owned.id)
          SELECT r.id,r.x,r.y FROM region r JOIN owned USING(id) WHERE r.id<>? ORDER BY r.id
          """, arguments: [g.id, g.id])
        for row in nestedRegions {
          let rid: String = row["id"], rx: Double = row["x"], ry: Double = row["y"]
          edits.append(try .patch(db, .region, rid, ["x": rx + dx, "y": ry + dy]))
        }
      }
      // Gather all placements whose final region is g.id (or a nested child of g.id).
      let dbMemberRows = try Row.fetchAll(db, sql: """
        WITH RECURSIVE owned(id) AS (SELECT ? UNION SELECT r.id FROM region r JOIN owned ON r.parent_region_id=owned.id)
        SELECT p.id,p.x,p.y FROM placement p JOIN owned ON owned.id=p.parent_region_id ORDER BY p.id
        """, arguments: [g.id])
      for row in dbMemberRows {
        let pid: String = row["id"]
        if let rep = repairedCards[pid], rep.regionID != g.id { continue } // moved to another group
        emittedPlacements.insert(pid)
        if let rep = repairedCards[pid] {
          let shifted = rep.frame.offsetBy(dx: dx, dy: dy)
          if let orig = entriesByID[pid], shifted != CanvasFootprint.reserved(orig) || orig.regionID != rep.regionID {
            var patch: Fields = ["x": Double(shifted.minX), "y": Double(shifted.minY),
              "width": Double(shifted.width), "height": Double(shifted.height)]
            if orig.regionID != rep.regionID { patch["parent_region_id"] = rep.regionID }
            edits.append(try .patch(db, .placement, pid, patch))
          }
        } else if dx != 0 || dy != 0 {
          let px: Double = row["x"], py: Double = row["y"]
          edits.append(try .patch(db, .placement, pid, ["x": px + dx, "y": py + dy]))
        }
      }
      // Also emit placements repaired INTO g.id that previously had a different parent_region_id (or nil).
      for (pid, rep) in repairedCards.sorted(by: { $0.key < $1.key }) where rep.regionID == g.id && !emittedPlacements.contains(pid) {
        emittedPlacements.insert(pid)
        let shifted = rep.frame.offsetBy(dx: dx, dy: dy)
        var patch: Fields = ["parent_region_id": g.id, "x": Double(shifted.minX), "y": Double(shifted.minY),
          "width": Double(shifted.width), "height": Double(shifted.height)]
        if let orig = entriesByID[pid], orig.regionID == g.id { patch["parent_region_id"] = nil }
        edits.append(try .patch(db, .placement, pid, patch))
      }
    }
    return edits
  }
}

extension AtlasStore {
  /// Freeze visible geometry, links and text in one read transaction. Exporting a
  /// historical canvas must not seed legacy placements or change the active view.
  public func boardSnapshotScene(fullText: Bool = false) throws -> (map: AtlasMap, groups: [CanvasRegion], cards: [String: BoardCard]) {
    try canvasDatabase.read { try Self.boardSnapshotScene($0, fullText: fullText) }
  }

  static func boardSnapshotScene(_ db: Database, fullText: Bool) throws -> (map: AtlasMap, groups: [CanvasRegion], cards: [String: BoardCard]) {
    let entries = try Self.mapEntries(db)
    let map = try Self.assembleMap(db, entries: entries)
    let groups = try Self.canvasRegions(db, viewID: CanvasScope.id)
    let cards = try Self.boardSnapshotCards(db, entries: entries, fullText: fullText)
    return (map, groups, cards)
  }

  static func boardSnapshotCards(_ db: Database, entries: [MapEntry], fullText: Bool) throws -> [String: BoardCard] {
    var cards = try Self.boardCards(db)
    if entries.contains(where: { $0.board == nil }) {
      let rows = try Row.fetchAll(db, sql: """
        SELECT coalesce(p.content_id,p.document_id,p.turn_id) AS target,
          coalesce(nullif(n.title,''),nullif(d.title,''),substr(q.plain_text,1,160),?) AS title,
          substr(coalesce(draft.body_text,v.body_markdown,dv.markdown_text,dv.plain_text,''),1,?) AS body
        FROM placement p LEFT JOIN inquiry_turn turn ON turn.id=p.turn_id
        LEFT JOIN content_version q ON q.id=turn.question_version_id
        LEFT JOIN content_node n ON n.id=coalesce(p.content_id,turn.answer_node_id)
        LEFT JOIN content_version v ON v.id=n.current_version_id
        LEFT JOIN document d ON d.id=p.document_id LEFT JOIN document_version dv ON dv.id=d.current_version_id
        LEFT JOIN draft ON draft.content_id=p.content_id OR draft.document_id=p.document_id
        WHERE p.view_id=atlas_canvas_id() AND json_type(p.reader_state_json,'$.presentation') IS NULL
        """, arguments: [CoreL10n.Titles.未命名内容, fullText ? Int.max : 1200])
      for row in rows where cards[row["target"]] == nil {
        cards[row["target"]] = .init(title: row["title"], body: row["body"], ocr: nil)
      }
    }
    return cards
  }
}
