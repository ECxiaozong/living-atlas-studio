import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  func boardTour(_ request: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let query = try AgentBoardTour(params: request.params)
    guard grant.objects == nil, !query.apply || grant.apply else { throw AgentFault.denied }

    func run(_ db: Database) throws -> AgentValue {
      let scope: BoardReportScope
      do {
        scope = try BoardReportScope.destination(db, requested: query.board ?? query.canvas ?? store.canvasID)
        guard query.canvas == nil || query.canvas == scope.canvasID else { throw AgentFault.invalid }
      } catch is AtlasStoreError {
        throw AgentFault("BOARD_NOT_FOUND", CoreL10n.BoardDoctor.boardUnavailable)
      }
      return try CanvasScope.$id.withValue(scope.canvasID) {
        let canvas = store.canvas(scope.canvasID)
        let regions = try AtlasStore.canvasRegions(db, viewID: scope.canvasID)
        let entries = try AtlasStore.mapEntries(db)
        let cards = try AtlasStore.boardSnapshotCards(db, entries: entries, fullText: query.action == .set)
        let custom: BoardTourRoute?
        switch query.action {
        case .get:
          let json = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
            arguments: ["view." + canvas.boardTourKey]) ?? "null"
          custom = try JSONDecoder().decode(BoardTourRoute?.self, from: Data(json.utf8))
        case .reset: custom = nil
        case .set:
          let members = try scope.members(db, regions: regions, tree: CanvasRegionTree(regions), entries: entries)
          let resolver = BoardTargetResolver(regions: members.regions, entries: members.entries, cards: cards)
          let stops = try query.stops.map(resolver.resolve)
          guard Set(stops.map(\.id)).count == stops.count else { throw AgentFault.invalid }
          custom = BoardTourRoute(stops: stops, spotlight: query.spotlight)
        }
        if query.apply {
          try AtlasStore.writeViewState(db, key: canvas.boardTourKey, json: try writingJSON(custom))
          if query.focus { try AtlasStore.writeViewState(db, key: "activeCanvas", json: try writingJSON(scope.canvasID)) }
        }
        let route = custom ?? .byRegion(regions, entries: entries) { cards[$0.target]?.title ?? $0.id }
        if query.format == .markdown {
          let lines = route.stops.enumerated().map { i, stop in
            "## \(i + 1). \(stop.title)\n\n\(stop.speakerNote)"
          }
          return .string((["# " + scope.title] + lines).joined(separator: "\n\n") + "\n")
        }
        return .object(["canvas_id": .string(scope.canvasID), "custom": .bool(custom != nil),
          "status": .string(query.action == .get ? "ok" : query.apply ? "applied" : "preview"),
          "route": try .encoded(route), "focus_canvas": query.focus && query.apply ? .string(scope.canvasID) : .null,
          "focus_board": query.focus && query.apply ? scope.boardID.map(AgentValue.string) ?? .null : .null])
      }
    }
    return try query.apply ? mutate(request, store, run) : store.canvasDatabase.read(run)
  }
}

package struct BoardTargetResolver {
  struct Target {
    let id, title: String
    let keys: Set<String>
    let frame: CGRect
    let kind: BoardTourStop.TargetKind
    var moduleRegion: String?
  }
  let groups, cards: [Target]

  package init(regions: [CanvasRegion], entries: [MapEntry], cards: [String: BoardCard]) {
    func keys(_ text: String, _ source: String? = nil) -> Set<String> {
      var keys = Set(text.matches(of: #/<!--\s*atlas:key=([\w.\-]+)\s*-->/#).map { String($0.1) })
      if let source { keys.insert(source.hasPrefix("id/") ? String(source.dropFirst(3)) : source) }
      return keys
    }
    var modules: [String: Set<String>] = [:]
    self.cards = entries.map { entry in
      let card = cards[entry.target]
      let title = card?.title ?? entry.id
      let labels = keys(title + "\n" + (card?.body ?? ""), entry.board?.sourceKey)
      let module = entry.board?.role == .module ? entry.regionID : nil
      if let module { modules[module, default: []].formUnion(labels) }
      return Target(id: entry.id, title: title, keys: labels, frame: CanvasFootprint.displayed(entry),
                    kind: .card(id: entry.id), moduleRegion: module)
    }
    groups = regions.map { region in
      Target(id: region.id, title: region.title, keys: keys(region.title).union(modules[region.id] ?? []),
             frame: region.frame, kind: .region(key: region.id))
    }
  }

  package func matchingIDs(_ query: String, selector: String) -> [String] {
    matches(query, selector: selector).map(\.id)
  }

  func matches(_ query: String, selector: String) -> [Target] {
    let key = query.hasPrefix("id/") ? String(query.dropFirst(3)) : query
    let matches: [Target]
    if selector == "key" {
      // Imported modules have a placement as well as a region. Prefer the region for that pair.
      let regions = groups.filter { $0.keys.contains(key) }
      let groupIDs = Set(regions.map(\.id))
      matches = regions + cards.filter { $0.keys.contains(key) && $0.moduleRegion.map(groupIDs.contains) != true }
    } else {
      let pool = selector == "region" ? groups : cards
      var found = pool.filter { $0.id == query }
      if found.isEmpty { found = pool.filter { $0.keys.contains(key) } }
      if found.isEmpty { found = pool.filter { $0.title == query } }
      matches = found
    }
    return matches
  }

  func resolve(_ value: AgentValue) throws -> BoardTourStop {
    guard let fields = value.fields, Set(fields.keys).isSubset(of: ["id", "title", "speakerNote", "speaker_note",
      "curtain", "curtainSummary", "fixedZoom", "key", "region", "card", "viewport", "aspect16x9"]),
      fields["speakerNote"] == nil || fields["speaker_note"] == nil,
      case .string(let note) = fields["speakerNote"] ?? fields["speaker_note"] ?? .string(""),
      case .bool(let curtain) = fields["curtain"] ?? .bool(false),
      case .bool(let wide) = fields["aspect16x9"] ?? .bool(false),
      case .string(let id) = fields["id"] ?? .string(UUID().uuidString), !id.isEmpty else { throw AgentFault.invalid }
    let fixedZoom: Double?
    if let zoomField = fields["fixedZoom"], zoomField != .null {
      guard case .number(let z) = zoomField, z > 0, z.isFinite else { throw AgentFault.invalid }
      fixedZoom = z
    } else { fixedZoom = nil }
    let summary: String?
    if let sumField = fields["curtainSummary"], sumField != .null {
      guard case .string(let s) = sumField else { throw AgentFault.invalid }
      summary = s
    } else { summary = nil }
    let selectors = ["key", "region", "card", "viewport"].filter { fields[$0] != nil }
    guard selectors.count == 1, let selector = selectors.first else { throw AgentFault.invalid }
    let kind: BoardTourStop.TargetKind
    let fallback: String
    if selector == "viewport" {
      guard !wide, let view = fields[selector]?.fields, view.count == 4,
        case .number(let x) = view["x"], case .number(let y) = view["y"],
        case .number(let w) = view["width"], case .number(let h) = view["height"],
        w > 0, h > 0, (x + w).isFinite, (y + h).isFinite else { throw AgentFault.invalid }
      kind = .viewport(x: x, y: y, width: w, height: h)
      fallback = CoreL10n.Lecture.frame
    } else {
      guard let query = fields[selector]?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
        !query.isEmpty else { throw AgentFault.invalid }
      let matches = matches(query, selector: selector)
      guard matches.count == 1, let target = matches.first else {
        throw AgentFault("TOUR_TARGET_UNRESOLVED", CoreL10n.Lecture.missingTarget(query))
      }
      kind = wide ? .init(viewport: BoardTourStop.widescreen(around: target.frame)) : target.kind
      fallback = target.title
    }
    guard case .string(let title) = fields["title"] ?? .string(fallback) else { throw AgentFault.invalid }
    var stop = BoardTourStop(id: id, title: title, speakerNote: note, targetKind: kind, curtain: curtain)
    stop.fixedZoom = fixedZoom
    stop.curtainSummary = summary
    return stop
  }
}
