import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  func boardSketch(_ request: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let query = try AgentBoardSketch(params: request.params)
    guard grant.objects == nil, !query.apply || grant.apply else { throw AgentFault.denied }
    func run(_ db: Database) throws -> AgentValue {
      let scope: BoardReportScope
      do {
        scope = try BoardReportScope.destination(db, requested: query.board ?? query.canvas ?? store.canvasID)
        guard query.canvas == nil || scope.canvasID == query.canvas else { throw AgentFault.invalid }
      } catch is AtlasStoreError {
        throw AgentFault("BOARD_NOT_FOUND", CoreL10n.BoardDoctor.boardUnavailable)
      }
      return try CanvasScope.$id.withValue(scope.canvasID) {
        let pad = LectureScratchpad(store: store.canvas(scope.canvasID))
        let board = try AtlasStore.canvasSketches(db)
        let original = try query.layer == .board ? board : pad.read(db)
        var elements = query.clear ? [] : original
        var changed: [CanvasSketchElement] = []
        var skipped = 0
        switch query.action {
        case .list: break
        case .clear: elements = []
        case .remove: elements.removeAll { query.ids.contains($0.id) }
        case .draw, .importExcalidraw:
          var input: [SketchInput]
          if let doc = query.document {
            let scene = try ExcalidrawScene.decode(doc, dx: query.offsetX, dy: query.offsetY)
            input = scene.items
            skipped = scene.skipped
          } else {
            do { input = try query.elements.map { try $0.decoded(SketchInput.self) } }
            catch { throw AgentFault.invalid }
          }
          let regions = try AtlasStore.canvasRegions(db, viewID: scope.canvasID)
          let entries = try AtlasStore.mapEntries(db)
          let members = try scope.members(db, regions: regions, tree: .init(regions), entries: entries)
          let targets = BoardTargetResolver(regions: members.regions, entries: members.entries,
            cards: try AtlasStore.boardSnapshotCards(db, entries: entries, fullText: true))
          var layout = SketchLayout(targets: targets, obstacles: entries.map { CanvasFootprint.displayed($0) })
          let ids = input.compactMap(\.id)
          let replacing = Set(ids)
          guard ids.count == replacing.count else { throw AgentFault.invalid }
          let other = try query.layer == .board ? pad.read(db) : board
          guard replacing.isDisjoint(with: other.map(\.id)) else { throw AgentFault.invalid }
          if query.layer == .scratchpad { for element in board { layout.add(element) } }
          var indices = [String: Int]()
          for (i, element) in elements.enumerated() {
            indices[element.id] = i
            if !replacing.contains(element.id) { layout.add(element) }
          }
          let clean = try BlackboardSettings.read(db, scope.canvasID).enabled
          for item in input {
            let old = item.id.flatMap { indices[$0] }.map { elements[$0] }
            var mark = try layout.resolve(item, old: old)
            if clean && mark.roughness == nil { mark.roughness = 0 }
            if let old, let i = indices[old.id] {
              if mark != old { mark.revision += 1 }
              elements[i] = mark
            } else { elements.append(mark) }
            layout.add(mark)
            changed.append(mark)
          }
        }
        let differs = elements != original
        var batch: String?
        if query.apply && differs {
          let json = try writingJSON(elements)
          if query.layer == .board {
            let id = writingID()
            let edits = try BoardSpatialLayout.setting(db, key: AtlasStore.scopedSketchesKey, value: json)
            try saveRegionBatch(db, edits, title: CoreL10n.Craft.sketch, id: id, actor: "cli")
            try DirectAgentBatch(kind: .sketch, target: AtlasStore.scopedSketchesKey, canvas: scope.canvasID).save(db, id: id)
            batch = id
          } else {
            try pad.replace(db, json: json)
          }
        }
        let status = query.action == .list ? "ok" : !query.apply ? "preview" : differs ? "applied" : "unchanged"
        return .object(["canvas_id": .string(scope.canvasID), "layer": .string(query.layer.rawValue),
          "status": .string(status), "batch_id": batch.map(AgentValue.string) ?? .null,
          "count": .number(Double(elements.count)), "previous_count": .number(Double(original.count)),
          "skipped": .number(Double(skipped)), "elements": try .encoded(query.action == .list ? elements : changed)])
      }
    }
    return try query.apply ? mutate(request, store, run) : store.canvasDatabase.read(run)
  }
}

struct SketchInput: Decodable {
  typealias Kind = CanvasSketchElement.Kind
  enum Edge: String, Decodable { case auto, top, bottom, left, right }
  struct Endpoint: Decodable {
    let target: String
    let edge: Edge
    enum CodingKeys: CodingKey { case target, edge }
    init(from decoder: Decoder) throws {
      if let string = try? decoder.singleValueContainer().decode(String.self) {
        target = string
        edge = .auto
      } else {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        target = try box.decode(String.self, forKey: .target)
        edge = try box.decodeIfPresent(Edge.self, forKey: .edge) ?? .auto
      }
    }
  }
  struct Near: Decodable {
    enum Side: String, Decodable { case right, left, above, below }
    let target: String
    let placement: Side
    let gap, width, height: Double?
  }
  var kind: Kind
  var id, text, ink, fillInk: String?
  var fillStyle: CanvasSketchElement.FillStyle?
  var strokeStyle: CanvasSketchElement.StrokeStyleKind?
  var roughness, thinning, strokeOpacity: Double?
  var strokeHex: String?
  var isHighlighter: Bool?
  var strokeWidth, fontSize, x, y, width, height: Double?
  var points: [CanvasSketchPoint]?
  var near: Near?
  var from, to: Endpoint?
}

extension CanvasEdgeStyle.Ink {
  static func sketchInk(_ value: String) throws -> Self {
    switch value.lowercased() {
    case "blue", "ocean", "navy": .ocean
    case "brass", "amber", "gold", "yellow", "orange": .brass
    case "red", "terracotta", "rose": .red
    case "green", "moss", "teal": .green
    case "gray", "grey", "slate": .gray
    case "ink", "black": .ink
    default: throw AgentFault.invalid
    }
  }
}

private struct SketchLayout {
  struct Anchor {
    let rect: CGRect
    var kind: CanvasSketchElement.Kind?
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    func snap(_ edge: SketchInput.Edge, toward target: CGPoint) -> CanvasSketchPoint {
      let rx = rect.width / 2, ry = rect.height / 2
      switch edge {
      case .top: return .init(x: rect.midX, y: rect.minY)
      case .bottom: return .init(x: rect.midX, y: rect.maxY)
      case .left: return .init(x: rect.minX, y: rect.midY)
      case .right: return .init(x: rect.maxX, y: rect.midY)
      case .auto:
        let dx = target.x - rect.midX, dy = target.y - rect.midY
        guard rx > 0, ry > 0 else { return .init(center) }
        let u = abs(dx) / rx, v = abs(dy) / ry
        let factor = kind == .diamond ? u + v : kind == .ellipse ? hypot(u, v) : max(u, v)
        guard factor > 0 else { return .init(center) }
        return .init(x: rect.midX + dx / factor, y: rect.midY + dy / factor)
      }
    }
  }

  let targets: BoardTargetResolver
  var obstacles: [CGRect]
  var sketches = [String: Anchor]()

  mutating func add(_ element: CanvasSketchElement) {
    sketches[element.id] = .init(rect: element.geometryBounds, kind: element.kind)
    if element.isShape || element.kind == .text { obstacles.append(element.geometryBounds) }
  }

  private func anchor(_ id: String) throws -> Anchor {
    let explicit = id.hasPrefix("atlas:key=") || id.hasPrefix("atlas:key:")
    if !explicit, let sketch = sketches[id] { return sketch }
    let exact = explicit ? [] : (targets.groups + targets.cards).filter { $0.id == id }
    let matches = exact.isEmpty ? targets.matches(explicit ? String(id.dropFirst(10)) : id, selector: "key") : exact
    guard matches.count == 1, let target = matches.first else {
      throw AgentFault("SKETCH_TARGET_UNRESOLVED", CoreL10n.Lecture.missingTarget(id))
    }
    return .init(rect: target.frame)
  }

  private func place(_ near: SketchInput.Near, size: CGSize) throws -> CGRect {
    let ref = try anchor(near.target).rect
    let gap = near.gap ?? 48
    guard gap >= 0, size.width > 0, size.height > 0 else { throw AgentFault.invalid }
    var box = CGRect(x: ref.midX - size.width / 2, y: ref.midY - size.height / 2, width: size.width, height: size.height)
    switch near.placement {
    case .left: box.origin.x = ref.minX - gap - size.width
    case .right: box.origin.x = ref.maxX + gap
    case .above: box.origin.y = ref.minY - gap - size.height
    case .below: box.origin.y = ref.maxY + gap
    }
    // Travel monotonically along the requested side, clearing one blocker per step.
    for _ in 0...obstacles.count {
      guard let hit = obstacles.first(where: { $0.intersects(box) }) else { return box }
      switch near.placement {
      case .left: box.origin.x = hit.minX - gap - size.width
      case .right: box.origin.x = hit.maxX + gap
      case .above: box.origin.y = hit.minY - gap - size.height
      case .below: box.origin.y = hit.maxY + gap
      }
    }
    throw AgentFault.invalid
  }

  func resolve(_ item: SketchInput, old: CanvasSketchElement?) throws -> CanvasSketchElement {
    guard (0...1).contains(item.roughness ?? 1), (0...1).contains(item.thinning ?? 0),
      item.isHighlighter != true || item.kind == .freehand else { throw AgentFault.invalid }
    let width = item.strokeWidth ?? (item.isHighlighter == true ? 14 : 2.4)
    let id = item.id ?? UUID().uuidString
    guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, (0.1...256).contains(width),
      (1...1024).contains(item.fontSize ?? 17),
      [item.points != nil, item.near != nil, item.from != nil || item.to != nil, item.x != nil || item.y != nil]
        .filter({ $0 }).count == 1 else { throw AgentFault.invalid }
    var mark = CanvasSketchElement(id: id, kind: item.kind, points: [], ink: try .sketchInk(item.ink ?? "ink"),
      strokeWidth: width, fillStyle: item.fillStyle, strokeStyle: item.strokeStyle,
      fillInk: try item.fillInk.map(CanvasEdgeStyle.Ink.sketchInk), text: item.text, fontSize: item.fontSize,
      seed: old?.seed ?? UInt64(chatDigest([id]).prefix(12), radix: 16) ?? 1, revision: old?.revision ?? 1)
    if item.kind == .freehand && item.isHighlighter != true {
      mark.pressureInkVersion = old == nil ? 1 : old?.pressureInkVersion
    }
    mark.strokeHex = item.strokeHex
    mark.strokeOpacity = item.strokeOpacity
    mark.roughness = item.roughness
    mark.thinning = item.thinning
    mark.isHighlighter = item.isHighlighter
    if let points = item.points {
      guard !mark.isShape || points.count == 2 else { throw AgentFault.invalid }
      mark.points = points
    } else if let from = item.from, let to = item.to, mark.isConnector {
      let a = try anchor(from.target), b = try anchor(to.target)
      mark.points = [a.snap(from.edge, toward: b.center), b.snap(to.edge, toward: a.center)]
    } else {
      let box: CGRect
      if let near = item.near {
        let size = item.kind == .text ? mark.textLayout.size :
          CGSize(width: near.width ?? item.width ?? 180, height: near.height ?? item.height ?? 84)
        box = try place(near, size: size)
      } else if let x = item.x, let y = item.y {
        if item.kind == .text { box = CGRect(x: x, y: y, width: 0, height: 0) }
        else {
          guard let w = item.width, let h = item.height, w > 0, h > 0 else { throw AgentFault.invalid }
          box = CGRect(x: x, y: y, width: w, height: h)
        }
      } else { throw AgentFault.invalid }
      guard mark.isShape || item.kind == .text else { throw AgentFault.invalid }
      mark.points = [.init(box.origin)]
      if mark.isShape { mark.points.append(.init(x: box.maxX, y: box.maxY)) }
    }
    guard mark.isValid, mark.points.allSatisfy({ abs($0.x) <= 1e7 && abs($0.y) <= 1e7 && (0...1).contains($0.p ?? 0) }),
      mark.geometryBounds.width <= 100_000, mark.geometryBounds.height <= 100_000 else { throw AgentFault.invalid }
    return mark
  }
}
