import Foundation
import GRDB

extension AtlasStore {
  /// Apply the reading change and any resulting movements as one history entry.
  public func setCanvasReading(_ entry: MapEntry, expanded: Bool, sizes: [String: CGSize],
                               openingSize: CGSize) throws {
    try canvasDatabase.write { db in
      guard let current = try Self.mapEntries(db).first(where: { $0.id == entry.id }), current == entry else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.画布卡片已改变)
      }
      let edits: [RegionEdit] = current.expanded == expanded ? [] : [
        try .patch(db, .placement, entry.id, ["display_mode": expanded ? "reading" : "overview"])
      ]
      var dimensions = sizes
      dimensions[entry.id] = expanded ? openingSize : CanvasFootprint.preview
      try saveRegionBatch(db, edits, title: CoreL10n.Status.切换阅读) {
        guard expanded else { return [] }
        return try Self.canvasNudge(db, cards: [entry.id], sizes: dimensions)
      }
    }
  }

  @discardableResult public func makeCanvasRoom(for ids: Set<String>, sizes: [String: CGSize],
                                                 continuing previous: String? = nil) throws -> String? {
    try canvasDatabase.write { db in
      let edits = try Self.canvasNudge(db, cards: ids, sizes: sizes)
      guard !edits.isEmpty else { return nil }
      if let previous, try MapHistory.read(db).applied.last == previous {
        try appendCanvasOperations(db, edits, to: previous)
        return previous
      }
      let batch = UUID().uuidString
      try saveRegionBatch(db, edits, title: CoreL10n.Status.腾出阅读空间, id: batch)
      return batch
    }
  }

  public func setCanvasBranchFolds(_ ids: Set<String>, reopening entrances: Set<String>,
                                   sizes: [String: CGSize]) throws {
    try canvasDatabase.write { db in
      let key = "view." + CanvasScope.key("map.folded-follow-ups")
      let encoded = try writingJSON(ids.sorted())
      let old = try RegionTable.workspace_settings.image(db, id: key, keys: ["value_json"])
      let edit: RegionEdit
      if let old {
        edit = .init(.workspace_settings, key, old, ["value_json": encoded])
      } else {
        edit = .init(.workspace_settings, key, nil, ["key": key, "value_json": encoded, "updated_at": writingDate()])
      }
      try saveRegionBatch(db, [edit], title: entrances.isEmpty ? CoreL10n.Status.折叠追问 : CoreL10n.Status.展开追问) {
        try Self.canvasNudge(db, cards: entrances, sizes: sizes)
      }
    }
  }

  @discardableResult public func tidyCanvasLayout(region id: String? = nil, sizes: [String: CGSize] = [:]) throws -> Bool {
    try canvasDatabase.write { db in
      let arrangement = try Self.canvasArrangement(db, sizes: sizes)
      let origins = try Row.fetchAll(db, sql: """
        SELECT 'map.turn.' || substr(key, 17) AS child,json_extract(value_json,'$') AS parent
          FROM workspace_settings WHERE key LIKE 'view.map.source.%'
        UNION ALL
        SELECT json_extract(value_json,'$.child'),json_extract(value_json,'$.parent')
          FROM workspace_settings WHERE key LIKE 'manual.question.source.%'
        """)
      let parents = Dictionary(origins.compactMap { row -> (String, String)? in
        guard let child: String = row["child"], let parent: String = row["parent"] else { return nil }
        return (child, parent)
      }, uniquingKeysWith: { first, _ in first })
      var cards = arrangement.cards, regions = arrangement.regions
      let orderedGroups = arrangement.groups.keys.sorted()
      if let id, arrangement.groups[id] == nil { return false }
      let sortedGroups = orderedGroups.sorted {
        let lhs = arrangement.depth($0), rhs = arrangement.depth($1)
        return lhs == rhs ? $0 < $1 : lhs > rhs
      }
      let targets = id.map { container in sortedGroups.filter { arrangement.belongs($0, to: container) } } ?? sortedGroups
      let containers: [String?] = targets.map(Optional.some) + (id == nil ? [nil] : [])

      for container in containers {
        let members = arrangement.entries.filter { $0.regionID == container }
        let ordered = members.sorted {
          if $0.y != $1.y { return $0.y < $1.y }
          if $0.x != $1.x { return $0.x < $1.x }
          return $0.id < $1.id
        }
        let childGroups = orderedGroups.filter { arrangement.groups[$0]?.parentID == container }
        var occupied = childGroups.compactMap { regions[$0] }
        let floor = container.flatMap { regions[$0] }
        let origin = floor.map { CGPoint(x: $0.minX + BoardLayoutEngine.padding, y: $0.minY + BoardLayoutEngine.header) }
          ?? CGPoint(x: (ordered.map(\.x).min() ?? 0), y: (ordered.map(\.y).min() ?? 0))
        let forest = CanvasForest(items: ordered.compactMap { entry in
          cards[entry.id].map { .init(id: entry.id, parent: entry.board?.parent ?? parents[entry.id], size: $0.size) }
        })
        let roles = Dictionary(uniqueKeysWithValues: ordered.compactMap { item in
          item.board?.role.map { (item.id, $0) }
        })
        var next = origin
        let area = forest.roots.compactMap { forest.dimensions[$0] }.reduce(0) { $0 + $1.width * $1.height }
        let columnHeight = max(560, min(1600, sqrt(area) * 1.15))
        var right = origin.x
        for root in forest.roots {
          let lanes = forest.lanes(root: root, roles: roles)
          guard let size = lanes.map({ $0.values.reduce(CGRect.null) { $0.union($1) }.size }) ?? forest.dimensions[root] else { continue }
          var frame = CanvasFootprint.belowObstacles(CGRect(origin: next, size: size), obstacles: occupied)
          if container == nil, next.y > origin.y, frame.maxY - origin.y > columnHeight {
            next = CGPoint(x: right + CanvasFootprint.columnGap, y: origin.y)
            frame = CanvasFootprint.belowObstacles(CGRect(origin: next, size: size), obstacles: occupied)
          }
          right = max(right, frame.maxX)
          occupied.append(frame)
          let placed = lanes?.mapValues { $0.offsetBy(dx: frame.minX, dy: frame.minY) } ?? forest.frames(root: root, at: frame.origin)
          cards.merge(placed) { _, new in new }
          next.y = frame.maxY + CanvasFootprint.rowGap
        }
        if let container, let floor {
          let content = members.compactMap { cards[$0.id] } + childGroups.compactMap { regions[$0] }
          let bounds = content.reduce(CGRect.null) { $0.union($1) }
          if !bounds.isNull {
            regions[container] = BoardLayoutEngine.enclosing(bounds,
              in: CGRect(origin: floor.origin, size: CGSize(width: 180, height: 110)))
          }
        }
      }
      arrangement.resolve(cards: &cards, regions: &regions, cardAnchors: [], regionAnchors: Set(id.map { [$0] } ?? []),
        tidyContainers: Set(containers))
      var edits = try arrangement.edits(db, cards: cards, regions: regions)
      let boards = try id == nil ? Self.boardSummaries(db) : []
      for group in targets { edits += try BoardSpatialLayout.setting(db, key: "region.pin." + group, value: nil) }
      let batch = writingID()
      try saveRegionBatch(db, edits, title: CoreL10n.Status.整理排版, id: batch)
      for board in boards {
        let layout = try BoardSpatialLayout.edits(db, board: board.id, mode: .all)
        if try String.fetchOne(db, sql: "SELECT id FROM change_batch WHERE id=?", arguments: [batch]) != nil {
          try appendCanvasOperations(db, layout, to: batch)
        } else { try saveRegionBatch(db, layout, title: CoreL10n.Status.整理排版, id: batch) }
      }
      return try String.fetchOne(db, sql: "SELECT id FROM change_batch WHERE id=?", arguments: [batch]) != nil
    }
  }

  static func canvasNudge(_ db: Database, cards ids: Set<String> = [], regions growing: Set<String> = [],
                          sizes: [String: CGSize] = [:], fixedCards: Set<String> = []) throws -> [RegionEdit] {
    guard !ids.isEmpty || !growing.isEmpty else { return [] }
    let arrangement = try canvasArrangement(db, sizes: sizes)
    var cards = arrangement.cards, regions = arrangement.regions
    arrangement.resolve(cards: &cards, regions: &regions, cardAnchors: ids, regionAnchors: growing, fixedCards: fixedCards)
    return try arrangement.edits(db, cards: cards, regions: regions)
  }

  private static func canvasArrangement(_ db: Database, sizes: [String: CGSize]) throws -> CanvasArrangement {
    let entries = try mapEntries(db)
    let groups = try Row.fetchAll(db, sql: "SELECT id,parent_region_id FROM region WHERE view_id=atlas_canvas_id()")
    let regions = try boardRegions(db)
    return CanvasArrangement(entries: entries, cards: Dictionary(uniqueKeysWithValues: entries.map {
      let frame = CanvasFootprint.displayed($0)
      return ($0.id, CGRect(origin: frame.origin, size: sizes[$0.id] ?? frame.size))
    }), regions: regions, groups: Dictionary(uniqueKeysWithValues: groups.map {
      ($0["id"], CanvasArrangement.Group(parentID: $0["parent_region_id"]))
    }))
  }
}

private struct CanvasArrangement {
  struct Group {
    let parentID: String?
  }
  let entries: [MapEntry]
  let cards, regions: [String: CGRect]
  let groups: [String: Group]

  func depth(_ id: String) -> Int {
    var next = groups[id]?.parentID
    var seen: Set<String> = [id]
    while let id = next, seen.insert(id).inserted { next = groups[id]?.parentID }
    return seen.count
  }

  func belongs(_ member: String?, to container: String) -> Bool {
    var next = member, seen = Set<String>()
    while let id = next, seen.insert(id).inserted {
      if id == container { return true }
      next = groups[id]?.parentID
    }
    return false
  }

  func resolve(cards: inout [String: CGRect], regions: inout [String: CGRect], cardAnchors: Set<String>,
               regionAnchors: Set<String>, tidyContainers: Set<String?> = [], fixedCards: Set<String> = []) {
    var anchors = regionAnchors
    let fixedEntries = entries.filter { fixedCards.contains($0.id) }
    let fixedRegions = fixedEntries.isEmpty ? Set<String>() : Set(groups.keys.filter { group in
      fixedEntries.contains { belongs($0.regionID, to: group) }
    })
    let containers = groups.keys.sorted {
      let lhs = depth($0), rhs = depth($1)
      return lhs == rhs ? $0 < $1 : lhs > rhs
    }.map(Optional.some) + [nil]

    for container in containers {
      let members = entries.filter { $0.regionID == container }
      let children = groups.keys.filter { groups[$0]?.parentID == container }
      var units = Dictionary(uniqueKeysWithValues: members.compactMap { entry in cards[entry.id].map { (entry.id, $0) } })
      for id in children { units[id] = regions[id] }
      var leaders = cardAnchors.intersection(units.keys).union(anchors.intersection(children))
      if tidyContainers.contains(container) {
        // The trees are already laid out. Keep their cards fixed and move whole groups.
        leaders = Set(members.map(\.id))
        for id in children.sorted(by: { (units[$0]?.minY ?? 0, $0) < (units[$1]?.minY ?? 0, $1) }) {
          guard let frame = units[id] else { continue }
          units[id] = CanvasFootprint.belowObstacles(frame, obstacles: leaders.compactMap { units[$0] })
          leaders.insert(id)
        }
      } else {
        let fixed = fixedCards.intersection(units.keys).union(fixedRegions.intersection(children))
        units.merge(CanvasFootprint.nudge(units, anchors: leaders, fixed: fixed)) { _, new in new }
      }
      for entry in members { cards[entry.id] = units[entry.id] }
      for id in children {
        guard let old = regions[id], let next = units[id], next.origin != old.origin else { continue }
        let dx = next.minX - old.minX, dy = next.minY - old.minY
        regions[id] = next
        for other in groups.keys where other != id && belongs(other, to: id) {
          regions[other] = regions[other]?.offsetBy(dx: dx, dy: dy)
        }
        for entry in entries where belongs(entry.regionID, to: id) {
          cards[entry.id] = cards[entry.id]?.offsetBy(dx: dx, dy: dy)
        }
      }
      if let container, let current = regions[container], !leaders.isEmpty {
        let touched = members.filter { cardAnchors.contains($0.id) || cards[$0.id] != self.cards[$0.id] }
          .compactMap { cards[$0.id] } + children.filter { regions[$0] != self.regions[$0] || anchors.contains($0) }
          .compactMap { regions[$0] }
        let next = touched.reduce(current) { BoardLayoutEngine.enclosing($1, in: $0) }
        if next != current {
          regions[container] = next
          anchors.insert(container)
        }
      }
    }
  }

  func edits(_ db: Database, cards: [String: CGRect], regions: [String: CGRect]) throws -> [RegionEdit] {
    let groupEdits: [RegionEdit] = try regions.keys.sorted().compactMap { id in
      guard let frame = regions[id], frame != self.regions[id] else { return nil }
      return try .patch(db, .region, id, AtlasStore.regionGeometry(frame))
    }
    let cardEdits: [RegionEdit] = try cards.keys.sorted().compactMap { id in
      guard let frame = cards[id], let old = self.cards[id], frame != old else { return nil }
      var fields: Fields = ["x": Double(frame.minX), "y": Double(frame.minY)]
      if frame.size != old.size {
        fields["width"] = Double(frame.width)
        fields["height"] = Double(frame.height)
      }
      return try .patch(db, .placement, id, fields)
    }
    return groupEdits + cardEdits
  }
}
