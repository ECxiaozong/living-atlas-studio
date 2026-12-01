import Foundation
import GRDB

extension AtlasStore {
  /// Use measured reader sizes so a naturally growing answer keeps its place.
  public func previewOverlap(anchor: String, neighbours: Set<String>, sizes: [String: CGSize],
                             cameraOrigin: CGPoint, zoom: Double, displayedRuns: [String: String] = [:]) throws -> OrganizationPlan {
    let (scope, edits) = try overlapLayout(anchor: anchor, neighbours: neighbours, sizes: sizes,
      cameraOrigin: cameraOrigin, zoom: zoom, displayedRuns: displayedRuns)
    return try previewOrganization(scope, edits: edits, title: CoreL10n.Status.排开重叠卡片)
  }

  public func arrangeOverlap(anchor: String, neighbours: Set<String>, sizes: [String: CGSize],
                             cameraOrigin: CGPoint, zoom: Double, displayedRuns: [String: String] = [:]) throws {
    let (scope, edits) = try overlapLayout(anchor: anchor, neighbours: neighbours, sizes: sizes,
      cameraOrigin: cameraOrigin, zoom: zoom, displayedRuns: displayedRuns)
    try canvasDatabase.write { db in
      for object in scope.objects {
        let revision = try Int.fetchOne(db, sql: "SELECT layout_revision FROM placement WHERE id=?", arguments: [object.id])
        guard revision == object.layoutRevision else { throw organizationError(CoreL10n.Errors.卡片位置已改变) }
      }
      let moving = Set(edits.map(\.target))
      var occupied = try Self.mapEntries(db).filter { !moving.contains($0.id) }.map { entry in
        CGRect(origin: CGPoint(x: entry.x, y: entry.y), size: sizes[entry.id] ?? CanvasFootprint.reserved(entry).size)
      }
      let changes = try edits.map { edit in
        guard let x = edit.x, let y = edit.y, let size = sizes[edit.target]
        else { throw organizationError(CoreL10n.Errors.缺少卡片位置) }
        let bounds = CGRect(origin: CGPoint(x: x, y: y), size: size)
        guard !occupied.contains(where: bounds.intersects) else {
          throw organizationError(CoreL10n.Errors.排布位置已改变)
        }
        occupied.append(bounds)
        return try RegionEdit.patch(db, .placement, edit.target, ["x": x, "y": y])
      }
      try saveRegionBatch(db, changes, title: CoreL10n.Status.排开重叠)
    }
  }

  private func overlapLayout(anchor: String, neighbours: Set<String>, sizes: [String: CGSize],
                             cameraOrigin: CGPoint, zoom: Double, displayedRuns: [String: String]) throws
    -> (OrganizationScope, [OrganizationEdit]) {
    let targets = neighbours.subtracting([anchor])
    guard !targets.isEmpty else { throw organizationError(CoreL10n.Errors.卡片已经分开) }
    let scopeIDs = targets.union([anchor])
    var scope = try organizationScope(placements: scopeIDs, allowed: [.move], displayedRuns: displayedRuns)
    scope.cameraX = cameraOrigin.x
    scope.cameraY = cameraOrigin.y
    scope.zoom = zoom
    scope.presentationSizes = sizes.filter { scopeIDs.contains($0.key) }
    let labels = try markdownEntranceLabels()
    let tree = CanvasRegionTree(try canvasRegions())
    let pins = try readViewState([String: String].self, key: "map.pdf-versions") ?? [:]
    let entriesPerDocument = try canvasDatabase.read { db in
      Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: """
        SELECT document_id,count(*) n FROM placement WHERE view_id=atlas_canvas_id() AND document_id IS NOT NULL GROUP BY document_id
        """).map { ($0["document_id"] as String, $0["n"] as Int) })
    }
    var descriptions = [String: String]()
    for object in scope.objects {
      var terms = [String]()
      if let label = labels[object.id] { terms.append(label) }
      else if object.documentKind == "pdf" {
        let pdf = try pdfInfo(versionID: object.version)
        let current = try pdfVersions(documentID: pdf.id).first?.versionID
        terms.append((pins[object.id] == nil ? CoreL10n.Status.最新 : (current == pdf.versionID ? CoreL10n.Status.固定 : CoreL10n.Status.历史)) + String(pdf.ordinal))
      }
      if let count = entriesPerDocument[object.target], count > 1 {
        terms.append(CoreL10n.Status.张卡片共用正文(String(count)))
      }
      if let region = object.region, let name = tree.regions[region]?.title { terms.append(name) }
      descriptions[object.id] = terms.joined(separator: " · ")
    }
    scope.entranceDescriptions = descriptions
    let hints = targets.sorted().map {
      OrganizationEdit(action: .move, target: $0, reason: CoreL10n.Status.移开重叠卡片, peer: anchor)
    }
    let edits = try layoutOrganizationIntents(hints, within: scope, displayedSizes: sizes)
    return (scope, edits)
  }

  /// The model supplies a semantic neighbour, never a world-space coordinate. The host chooses
  /// one bounded, repeatable position and persists that same position in Diff and commit.
  public func layoutOrganizationIntents(
    _ hints: [OrganizationEdit], within scope: OrganizationScope, displayedSizes: [String: CGSize] = [:]
  ) throws -> [OrganizationEdit] {
    let lookup = Dictionary(uniqueKeysWithValues: scope.objects.map { ($0.id, $0) })
    // Collision checking uses only local placement rectangles; the model never receives unselected material.
    var occupied = try canvasDatabase.read { db in
      Dictionary(
        uniqueKeysWithValues: try Row.fetchAll(
          db, sql: "SELECT id,x,y,width,height FROM placement WHERE view_id=atlas_canvas_id()"
        ).map { r in
          (
            r["id"] as String,
            CGRect(
              x: r["x"] as Double, y: r["y"] as Double, width: r["width"] as Double,
              height: r["height"] as Double)
          )
        })
    }
    for o in scope.objects {
      occupied[o.id] = CGRect(x: o.x, y: o.y, width: o.width, height: o.height)
    }
    for (id, size) in displayedSizes where occupied[id] != nil {
      guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
        throw organizationError(CoreL10n.Errors.卡片尺寸无效)
      }
      occupied[id]?.size = size
    }
    var output: [OrganizationEdit] = []
    for var e in hints {
      guard let o = lookup[e.target] else { throw organizationError(CoreL10n.Errors.布局意图超出所选材料) }
      if e.action == .move || e.action == .addEntrance {
        guard e.x == nil && e.y == nil else { throw organizationError(CoreL10n.Errors.模型整理仅接受布局意图) }
        let anchor: CGRect
        if e.action == .move {
          guard let id = e.peer, lookup[id] != nil, let neighbor = occupied[id], id != o.id else {
            throw organizationError(CoreL10n.Errors.相邻布局需要另一张所选卡片)
          }
          if let state = try? JSONSerialization.jsonObject(with: Data(o.reader.utf8))
            as? [String: Any], state["pinned"] as? Bool == true
          {
            throw organizationError(CoreL10n.Errors.该卡片已固定)
          }
          anchor = neighbor
          occupied.removeValue(forKey: o.id)
        } else {
          guard let region = scope.regions.first(where: { $0.id == e.region }) else {
            throw organizationError(CoreL10n.Errors.选择可写入的分组)
          }
          anchor = CGRect(
            x: region.x + 16 - o.width - 36, y: region.y + 38, width: o.width, height: o.height)
        }
        let size = displayedSizes[o.id] ?? CGSize(width: o.width, height: o.height)
        var next = CGRect(origin: CGPoint(x: anchor.maxX + 36, y: anchor.minY), size: size)
        func fits(_ candidate: CGRect) -> Bool {
          !occupied.values.contains { $0.insetBy(dx: -12, dy: -12).intersects(candidate) }
        }
        if scope.presentationSizes != nil && !fits(next) {
          let nearby = [CGPoint(x: anchor.minX - size.width - 36, y: anchor.minY),
                        CGPoint(x: anchor.minX, y: anchor.maxY + 36),
                        CGPoint(x: anchor.minX, y: anchor.minY - size.height - 36)]
            .map { CGRect(origin: $0, size: size) }.filter(fits)
          if let closest = nearby.min(by: {
            hypot($0.minX-o.x, $0.minY-o.y) < hypot($1.minX-o.x, $1.minY-o.y)
          }) { next = closest }
        }
        while !fits(next) {
          next.origin.y += next.height + 36
        }
        e.x = next.minX
        e.y = next.minY
        occupied[e.action == .move ? o.id : e.id] = next
      } else if e.x != nil || e.y != nil {
        throw organizationError(CoreL10n.Errors.该语义修改不能提供布局坐标)
      }
      output.append(e)
    }
    return output
  }
}
