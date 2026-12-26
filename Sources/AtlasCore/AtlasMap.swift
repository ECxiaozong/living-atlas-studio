import Foundation
import GRDB
import PDFKit

public struct CanvasPDFPage: Codable, Equatable, Sendable {
  public let version: String
  public let index: Int
  public let label: String
  public let width, height: CGFloat
  // Older saved page entrances have the pinned version and display size only.
  public var cropBox: CGRect?
  public var rotation: Int?
  public var sourceSHA256: String?
  public static let header: CGFloat = 36
  public var caption: String {
    let number = String(index + 1)
    return label.isEmpty || label == number ? CoreL10n.Status.第页(number) : CoreL10n.Status.第张(number, label)
  }
}

public enum AtlasRelativePosition: String, Codable, Sendable, CaseIterable {
  case above, below, left, right
  public var label: String {
    switch self { case .above: CoreL10n.Status.上方; case .below: CoreL10n.Status.下方; case .left: CoreL10n.Status.左侧; case .right: CoreL10n.Status.右侧 }
  }
}

public struct MapEntry: Codable, Identifiable, Equatable, Sendable {
  public let id, kind, target: String
  public var topic: String?
  public var x, y: Double
  public var readingWidth: Double?
  public var readingHeight: Double?
  public var page: CanvasPDFPage?
  public var expanded: Bool
  private var boardStorage: BoardStorage?
  fileprivate var standaloneTags: [BoardTag]?

  public var board: BoardPlacement? {
    get { boardStorage?.value }
    set { boardStorage = newValue.map(BoardStorage.init) }
  }
  package var placementTags: [BoardTag] { board?.tags ?? standaloneTags ?? [] }
  public var statusTags: [BoardTag] { placementTags.filter(\.isStatus) }

  public var primaryStatusTag: BoardTag? {
    let tags = statusTags
    return tags.first { $0.name == "风险" } ?? tags.first(where: \.isLifecycleStatus) ?? tags.first
  }

  enum CodingKeys: String, CodingKey {
    case id, kind, target, topic, x, y, readingWidth, readingHeight, page, expanded
    case boardStorage = "board"
    case standaloneTags
  }

  init(id: String, kind: String, target: String, topic: String? = nil, x: Double, y: Double,
       readingWidth: Double? = nil, readingHeight: Double? = nil, page: CanvasPDFPage? = nil,
       expanded: Bool, board: BoardPlacement? = nil, standaloneTags: [BoardTag]? = nil) {
    self.id = id
    self.kind = kind
    self.target = target
    self.topic = topic
    self.x = x
    self.y = y
    self.readingWidth = readingWidth
    self.readingHeight = readingHeight
    self.page = page
    self.expanded = expanded
    self.boardStorage = board.map(BoardStorage.init)
    self.standaloneTags = standaloneTags
  }

  // Keep the metadata out of the inline footprint of the camera's entrance arrays.
  private final class BoardStorage: Codable, Equatable, Sendable {
    let value: BoardPlacement
    init(_ value: BoardPlacement) { self.value = value }
    init(from decoder: Decoder) throws { value = try BoardPlacement(from: decoder) }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    static func == (lhs: BoardStorage, rhs: BoardStorage) -> Bool {
      lhs === rhs || lhs.value == rhs.value
    }
  }
}
public struct CanvasReference: Codable, Sendable {
  public let entry: MapEntry
  public let pin: String?
  public init(entry: MapEntry, pin: String?) { self.entry = entry; self.pin = pin }
}

public struct MapEdge: Identifiable, Sendable {
  public let id, from, to, label, explanation: String
  public var style: CanvasEdgeStyle? = nil
  public var relationKind: MapRelation? = nil
  public var relationVersion: String? = nil
  public var fromVersion: String? = nil
  public var toVersion: String? = nil
  public var evidence: [String] = []
  public var citation = false
  final class EntrancePair: Sendable {
    let from, to: MapEntry?
    init(from: MapEntry?, to: MapEntry?) { self.from = from; self.to = to }
  }
  var pinnedEntrances: EntrancePair? = nil
  public var fromEntrance: MapEntry? { pinnedEntrances?.from }
  public var toEntrance: MapEntry? { pinnedEntrances?.to }
  public func resolvedEntrances(defaults: [String: MapEntry]) -> (from: MapEntry?, to: MapEntry?) {
    if let pinnedEntrances { return (pinnedEntrances.from, pinnedEntrances.to) }
    return (defaults[from], defaults[to])
  }
  public func entrances(defaults: [String: MapEntry]) -> (MapEntry, MapEntry)? {
    let pair = resolvedEntrances(defaults: defaults)
    guard let left = pair.from, let right = pair.to else { return nil }
    return (left, right)
  }
  public let directed, history: Bool
}
public struct MapTopic: Identifiable { public let id, title: String }
public struct AtlasMap {
  public let entries: [MapEntry]
  public let edges: [MapEdge]
  public let topics: [MapTopic]
  public var citationEdges: [MapEdge] = []

  public func filtering(entrances allows: (MapEntry) -> Bool, edges connects: (MapEdge) -> Bool,
                        includingCitations: Bool = false) -> AtlasMap {
    let connections = includingCitations ? edges + citationEdges : edges
    return AtlasMap(entries: entries.filter(allows), edges: connections.filter(connects), topics: topics)
  }
}
public enum MapRelation: String, Codable, CaseIterable, Identifiable, Sendable {
  case compares, depends_on, related_to, supports, critiques, analogous_to, reinterprets, contradicts
  public var id: Self { self }
  public var directed: Bool { ![Self.compares, .related_to, .analogous_to].contains(self) }
  public var label: String {
    switch self {
    case .compares: CoreL10n.Relations.比较
    case .depends_on: CoreL10n.Relations.依赖
    case .related_to: CoreL10n.Relations.相关
    case .supports: CoreL10n.Relations.支持
    case .critiques: CoreL10n.Relations.质疑
    case .contradicts: CoreL10n.CardLinks.contradicts
    case .analogous_to: CoreL10n.Relations.类比
    case .reinterprets: CoreL10n.Relations.重新解释
    }
  }

  // Schema v1 stores contradiction in the critique family. The qualifier follows the version.
  var storedType: String { self == .contradicts ? Self.critiques.rawValue : rawValue }

  static let versionTypeSQL = """
    CASE WHEN v.relation_type='critiques' AND EXISTS(
      SELECT 1 FROM workspace_settings WHERE key='relation.contradicts.'||v.id)
    THEN 'contradicts' ELSE v.relation_type END
    """

  func saveQualifier(_ db: Database, version: String, stamp: String) throws {
    guard self == .contradicts else { return }
    try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,'true',1,?)",
      arguments: ["relation.contradicts." + version, stamp])
  }
}
extension CanvasFootprint {
  static func insertionObstacle(_ entry: MapEntry) -> CGRect {
    // available and nearSource already apply rowGap on every side.
    let extra = max(0, 36 - rowGap)
    return reserved(entry).insetBy(dx: -extra, dy: -extra)
  }
}

private func encoded<T: Encodable>(_ value: T) throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  return String(decoding: try encoder.encode(value), as: UTF8.self)
}

extension AtlasStore {
  static func mapEntries(_ db: Database) throws -> [MapEntry] {
    try Row.fetchAll(
      db,
      sql: """
        SELECT id,target_kind,coalesce(turn_id,document_id,content_id) AS target,
        parent_region_id,x,y,width,height,json_extract(reader_state_json,'$.pdf_page') AS pdf_page,
        CASE WHEN json_type(reader_state_json,'$.presentation')='text' THEN reader_state_json END AS board,
        CASE WHEN json_type(reader_state_json,'$.image_asset')='text' THEN
          (SELECT value_json FROM workspace_settings WHERE key='view.blackboard.ocr.tags.'||p.id)
        END AS ocr_tags,
        CASE WHEN json_type(reader_state_json,'$.presentation') IS NULL
          THEN json_extract(reader_state_json,'$.tags') END AS standalone_tags,
        display_mode FROM placement p WHERE view_id=atlas_canvas_id()
        AND (p.document_id IS NULL OR EXISTS(SELECT 1 FROM document d WHERE d.id=p.document_id AND d.deleted_at IS NULL))
        AND (p.content_id IS NULL OR EXISTS(SELECT 1 FROM content_node n WHERE n.id=p.content_id AND n.deleted_at IS NULL))
        AND (p.turn_id IS NULL OR EXISTS(SELECT 1 FROM inquiry_turn t JOIN content_node n ON t.question_node_id=n.id WHERE t.id=p.turn_id AND n.deleted_at IS NULL))
        ORDER BY p.rowid
        """
    ).map { r in
      let page = try (r["pdf_page"] as String?).map { try JSONDecoder().decode(CanvasPDFPage.self, from: Data($0.utf8)) }
      var board = (r["board"] as String?).flatMap { try? JSONDecoder().decode(BoardPlacement.self, from: Data($0.utf8)) }
      // OCR enriches the read model without rewriting a placement or invalidating
      // its layout undo receipt. Explicitly edited tags take precedence.
      if let json = r["ocr_tags"] as String?,
        let extra = try? JSONDecoder().decode(BlackboardOCRBatch.Topics.self, from: Data(json.utf8)),
        board?.imageAsset == extra.hash, board?.tags == extra.initial {
        board?.tags = extra.tags
      }
      let tags = (r["standalone_tags"] as String?).flatMap { try? JSONDecoder().decode([BoardTag].self, from: Data($0.utf8)) }
      let width: Double = r["width"], height: Double = r["height"]
      let sized = page != nil || board != nil
      return MapEntry(
        id: r["id"], kind: r["target_kind"], target: r["target"], topic: r["parent_region_id"],
        x: r["x"], y: r["y"], readingWidth: sized || width != 248 ? width : nil,
        readingHeight: sized || height != 116 ? height : nil, page: page,
        expanded: (r["display_mode"] as String) == "reading", board: board, standaloneTags: tags)
    }
  }

  static func place(_ db: Database, _ e: MapEntry) throws {
    guard e.x.isFinite, e.y.isFinite else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布位置无效) }
    try db.execute(
      sql: """
        INSERT INTO placement(id,view_id,target_kind,turn_id,document_id,content_id,parent_region_id,x,y,width,height,display_mode)
        VALUES (?,atlas_canvas_id(),?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET x=excluded.x,y=excluded.y,parent_region_id=excluded.parent_region_id,
        width=excluded.width,height=excluded.height,display_mode=excluded.display_mode,layout_revision=layout_revision+1
        """,
      arguments: [
        e.id, e.kind, e.kind == "turn" ? e.target : nil, e.kind == "document" ? e.target : nil,
        e.kind == "content" ? e.target : nil, e.topic, e.x, e.y, e.readingWidth ?? 248, e.readingHeight ?? 116,
        e.expanded ? "reading" : "overview",
      ])
    if let board = e.board {
      try Self.writeBoardState(db, entry: e.id, state: board)
    } else if let tags = e.standaloneTags {
      try db.execute(sql: "UPDATE placement SET reader_state_json=json_set(reader_state_json,'$.tags',json(?)) WHERE id=?",
        arguments: [try encoded(tags), e.id])
    }
    if let page = e.page {
      try db.execute(sql: "UPDATE placement SET reader_state_json=json_set(reader_state_json,'$.pdf_page',json(?)) WHERE id=?",
        arguments: [try encoded(page), e.id])
    }
  }

  public func canvasPage(_ file: AtlasPDF, index: Int, at origin: CGPoint) throws -> MapEntry {
    try canvasPage(file, document: readablePDF(file), index: index, at: origin)
  }

  public func canvasPage(_ file: AtlasPDF, document doc: PDFDocument, index: Int, at origin: CGPoint) throws -> MapEntry {
    guard index >= 0, index < doc.pageCount, let pg = doc.page(at: index) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.页码超出原件范围)
    }
    let box = pg.bounds(for: .cropBox)
    let sideways = abs(pg.rotation) % 180 == 90
    let width = sideways ? box.height : box.width, height = sideways ? box.width : box.height
    guard width > 0, height > 0 else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法取得纸页尺寸) }
    let page = CanvasPDFPage(version: file.versionID, index: index, label: pg.label ?? "", width: width, height: height,
                             cropBox: box, rotation: (pg.rotation % 360 + 360) % 360, sourceSHA256: file.sourceSHA256)
    return MapEntry(id: UUID().uuidString, kind: "document", target: file.id, x: origin.x, y: origin.y,
      readingWidth: width, readingHeight: height + CanvasPDFPage.header, page: page, expanded: true)
  }

  public func putCanvasEntries(_ entries: [MapEntry]) throws {
    try canvasDatabase.write { db in try Self.putCanvasEntries(db, entries) }
  }

  static func putCanvasEntries(_ db: Database, _ entries: [MapEntry]) throws {
    for entry in entries {
      if CanvasScope.id != "atlas" { try markSeeded(db, kind: entry.kind, target: entry.target) }
      if let page = entry.page {
        guard try String.fetchOne(db, sql: "SELECT document_id FROM document_version WHERE id=?", arguments: [page.version]) == entry.target
        else { throw AtlasStoreError.invalid(CoreL10n.Errors.来源版本与文档不符) }
      }
    }
    try saveRegionBatch(db, entries.map(Self.newCanvasPlacement), title: CoreL10n.Status.放到画布) {
      try Self.canvasNudge(db, cards: Set(entries.map(\.id)))
    }
  }

  static func newCanvasPlacement(_ entry: MapEntry) throws -> RegionEdit {
    let raw = try entry.board.map { try mergedBoardState("{}", $0) } ?? "{}"
    var reader = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] ?? [:]
    if let page = entry.page { reader["pdf_page"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(page)) }
    return .init(.placement, entry.id, nil, [
      "id": entry.id, "view_id": CanvasScope.id, "target_kind": entry.kind,
      "turn_id": entry.kind == "turn" ? entry.target as Any : NSNull(),
      "document_id": entry.kind == "document" ? entry.target as Any : NSNull(),
      "content_id": entry.kind == "content" ? entry.target as Any : NSNull(),
      "parent_region_id": entry.regionID as Any? ?? NSNull(),
      "x": entry.x, "y": entry.y, "width": entry.readingWidth ?? 248,
      "height": entry.readingHeight ?? 116, "display_mode": entry.expanded ? "reading" : "overview",
      "reader_state_json": String(decoding: try JSONSerialization.data(withJSONObject: reader, options: [.sortedKeys]), as: UTF8.self),
    ])
  }

  public func canvasBook(_ file: AtlasPDF, at point: CGPoint) -> MapEntry {
    MapEntry(id: UUID().uuidString, kind: "document", target: file.id, x: point.x, y: point.y, expanded: true)
  }
  static func seedEntry(
    _ db: Database, id: String, kind: String, target: String, parent: String?, entries: inout [MapEntry]
  ) throws {
    var entry = MapEntry(id: id, kind: kind, target: target, x: 64, y: 72, expanded: false)
    let frame = CanvasFootprint.reserved(entry)
    let obstacles = entries.map(CanvasFootprint.insertionObstacle)
    let point: CGPoint
    if let parent, let source = entries.first(where: { $0.target == parent }) {
      point = CanvasFootprint.nearSource(CanvasFootprint.reserved(source), size: frame.size, obstacles: obstacles)
    } else {
      point = CanvasFootprint.available(near: frame.origin, size: frame.size, obstacles: obstacles, viewport: frame.size)
    }
    entry.x = point.x
    entry.y = point.y
    try recordFirstEntrance(db, entry)
    entries.append(entry)
  }

  /// Place new canvas materials in the same transaction as their content and initial draft/version.
  static func placeNewMaterial(_ db: Database, kind: String, target: String, at origin: CGPoint) throws {
    let entry = MapEntry(id: "map." + kind + "." + target, kind: kind, target: target,
      topic: nil, x: origin.x, y: origin.y, expanded: true)
    try recordFirstEntrance(db, entry)
  }

  static func markSeeded(_ db: Database, kind: String, target: String) throws {
    try db.execute(sql: "INSERT OR IGNORE INTO workspace_settings VALUES (?,'true',1,?)",
      arguments: ["map.seed.map." + kind + "." + target, writingDate()])
  }

  static func recordFirstEntrance(_ db: Database, _ entry: MapEntry) throws {
    try place(db, entry)
    let key = "map.seed." + entry.id
    try db.execute(
      sql:
        "INSERT INTO workspace_settings(key,value_json,revision,updated_at) VALUES (?,'true',1,?)",
      arguments: [key, Date.now.ISO8601Format()])
  }
  private static func seedLegacyMaterials(_ db: Database, entries: inout [MapEntry]) throws {
    let rows = try Row.fetchAll(
      db,
      sql: """
        SELECT 'turn' kind,t.id, (SELECT g.turn_id FROM inquiry_reference i JOIN source_anchor a ON a.reference_id=i.reference_id
        JOIN generation_run g ON g.id=json_extract(a.geometry_json,'$.parentRunID') WHERE i.turn_id=t.id AND i.role='actual_trigger' LIMIT 1) parent,0 AS sequence_group,t.rowid AS sequence_no FROM inquiry_turn t JOIN content_node q ON q.id=t.question_node_id WHERE q.deleted_at IS NULL
        UNION ALL SELECT 'document',id,NULL,1,rowid FROM document WHERE deleted_at IS NULL AND source_only=0
        UNION ALL SELECT 'content',id,NULL,2,rowid FROM content_node WHERE kind='idea' AND deleted_at IS NULL ORDER BY sequence_group,sequence_no
        """)
    var seeded = Set(
      try String.fetchAll(
        db, sql: "SELECT key FROM workspace_settings WHERE key LIKE 'map.seed.%'"))
    for row in rows {
      let target: String = row["id"]
      let kind: String = row["kind"]
      let parent: String? = row["parent"]
      let id = "map." + kind + "." + target
      let key = "map.seed." + id
      guard seeded.insert(key).inserted else { continue }
      try Self.seedEntry(db, id: id, kind: kind, target: target, parent: parent, entries: &entries)
    }
  }

  /// Seed each existing object exactly once, including Atlases created before the shared canvas.
  /// Removing an entrance never makes a later open recreate it.
  public func atlasMap() throws -> AtlasMap {
    try canvasDatabase.write { db in
      var entries = try Self.mapEntries(db)
      if canvasID == "atlas" { try Self.seedLegacyMaterials(db, entries: &entries) }
      return try Self.assembleMap(db, entries: entries)
    }
  }

  static func assembleMap(_ db: Database, entries: [MapEntry]) throws -> AtlasMap {
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    let byTarget = Dictionary(grouping: entries, by: \.target)
    let sources = try Row.fetchAll(db, sql: """
      SELECT i.turn_id,i.role,i.ordinal,s.content_version_id,s.document_version_id,s.quote_snapshot,
        coalesce(g.turn_id,d.document_id,v.node_id) AS target, g.turn_id AS parent_turn,
        (SELECT page_index FROM source_anchor WHERE reference_id=s.id ORDER BY segment_order LIMIT 1) AS page_index,
        json_extract(w.value_json,'$') AS origin
      FROM inquiry_reference i JOIN reference_snapshot s ON s.id=i.reference_id
      LEFT JOIN source_anchor a ON a.reference_id=s.id AND a.segment_order=0
      LEFT JOIN generation_run g ON g.id=json_extract(a.geometry_json,'$.parentRunID')
      LEFT JOIN content_version v ON v.id=s.content_version_id
      LEFT JOIN document_version d ON d.id=s.document_version_id
      LEFT JOIN workspace_settings w ON w.key='view.map.source.' || i.turn_id AND i.role='actual_trigger'
      WHERE i.role IN ('actual_trigger','explicit_reference')
      """)
    var branches: [MapEdge] = [], materialEdges: [MapEdge] = []
    var citationEdges: [MapEdge] = []
    for row in sources {
      guard let target: String = row["target"] else { continue }
      let child: String = row["turn_id"], role: String = row["role"]
      let parent: String? = row["parent_turn"], origin: String? = row["origin"]
      let version: String? = row["document_version_id"] ?? row["content_version_id"]
      let index: Int? = row["page_index"]
      let destination = byID["map.turn." + child] ?? byTarget[child]?.first
      let materials = byTarget[target] ?? []
      let pages = materials.filter { $0.page?.version == version && $0.page?.index == index }
      let pinned = origin.flatMap { byID[$0] }.flatMap { entry -> MapEntry? in
        entry.target == target && (entry.page == nil || pages.contains(entry)) ? entry : nil
      }
      let nearest = pages.min { lhs, rhs in
        let x = destination?.x ?? 0, y = destination?.y ?? 0
        return hypot(lhs.x-x,lhs.y-y) < hypot(rhs.x-x,rhs.y-y)
      }
      let source = pinned ?? nearest ?? materials.first { $0.page == nil }
      if role == "explicit_reference" {
        if let source, let destination {
          let ordinal: Int = row["ordinal"]
          citationEdges.append(MapEdge(id: "citation." + child + "." + String(ordinal), from: target, to: child,
            label: CoreL10n.Status.引用, explanation: CoreL10n.Status.提问时引用的材料, fromVersion: version, citation: true,
            pinnedEntrances: .init(from: source, to: destination), directed: true, history: false))
        }
        continue
      }
      let fromAnswer = parent != nil
      let edge = MapEdge(id: (fromAnswer ? "history." : "material.") + child, from: target,
        to: child, label: fromAnswer ? CoreL10n.Status.追问 : CoreL10n.Status.引自,
        explanation: fromAnswer ? CoreL10n.Status.从当时的回答继续提问 : CoreL10n.Status.提问时绑定的原文版本,
        fromVersion: version, evidence: [row["quote_snapshot"] as String?].compactMap { $0 },
        pinnedEntrances: fromAnswer && pinned == nil ? nil : .init(from: source, to: destination),
        directed: true, history: true)
      if fromAnswer { branches.append(edge) } else { materialEdges.append(edge) }
    }
    let relations = try semanticMapEdges(db, entries: entries)
    let topics = try Row.fetchAll(
      db, sql: "SELECT id,title FROM topic WHERE deleted_at IS NULL ORDER BY rowid"
    ).map { MapTopic(id: $0["id"], title: $0["title"]) }
    let manual = try Row.fetchAll(db, sql: """
      SELECT w.value_json, s.quote_snapshot, coalesce(s.content_version_id,s.document_version_id,s.relation_version_id) AS version
      FROM workspace_settings w JOIN reference_snapshot s ON s.id=json_extract(w.value_json,'$.reference')
      WHERE w.key LIKE 'manual.question.source.%'
      """).compactMap { row -> MapEdge? in
        let trace = try JSONDecoder().decode([String:String].self, from: Data((row["value_json"] as String).utf8))
        guard let parent = trace["parentTarget"], let child = trace["target"],
              let from = trace["parent"], let to = trace["child"] else { return nil }
        return MapEdge(id: "manual.history." + child, from: parent, to: child, label: CoreL10n.Status.追问,
          explanation: CoreL10n.Status.从所选版本手动留下问题, fromVersion: row["version"],
          evidence: [row["quote_snapshot"] as String?].compactMap { $0 },
          pinnedEntrances: .init(from: byID[from], to: byID[to]), directed: true, history: true)
    }
    let edges = (branches + materialEdges + manual + relations).filter { byTarget[$0.from] != nil && byTarget[$0.to] != nil }
    return AtlasMap(entries: entries, edges: edges, topics: topics, citationEdges: citationEdges)
  }

  static func semanticMapEdges(_ db: Database, entries: [MapEntry], allBoards: Bool = false) throws -> [MapEdge] {
    let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    let pins = try Row.fetchAll(db, sql: """
      SELECT coalesce(json_extract(value_json,'$.version'),json_extract(value_json,'$.relation')) AS relation,
        json_extract(value_json,'$.lhs') AS lhs,
        json_extract(value_json,'$.rhs') AS rhs FROM workspace_settings
        WHERE (? OR NOT EXISTS (SELECT 1 FROM placement other WHERE other.id=json_extract(value_json,'$.lhs') AND other.view_id<>atlas_canvas_id()))
        AND key GLOB 'view.map.relation-pair.*'
      """, arguments: [allBoards])
    var pairs = [String: MapEdge.EntrancePair]()
    if !pins.isEmpty {
      for pin in pins {
        if let id: String = pin["relation"], let lhs: String = pin["lhs"], let rhs: String = pin["rhs"] {
          pairs[id] = .init(from: byID[lhs], to: byID[rhs])
        }
      }
    }
    return try Row.fetchAll(
      db,
      sql: """
        SELECT json_extract(label.value_json,'$') AS custom_label,style.value_json AS style,r.id,v.id AS relation_version,\(MapRelation.versionTypeSQL) AS relation_type,v.direction,v.explanation,coalesce(x.id,dx.id) AS lversion,coalesce(y.id,dy.id) AS rversion,a.quote_snapshot AS levidence,b.quote_snapshot AS revidence,coalesce(l.turn_id,x.node_id,dx.document_id) AS lhs,coalesce(h.turn_id,y.node_id,dy.document_id) AS rhs
        FROM semantic_relation r JOIN relation_version v ON v.id=r.current_version_id
        LEFT JOIN workspace_settings style ON style.key='edge.style.'||r.id
        LEFT JOIN workspace_settings label ON label.key='edge.label.'||r.id
        JOIN reference_snapshot a ON a.id=v.from_reference_id LEFT JOIN content_version x ON x.id=a.content_version_id LEFT JOIN document_version dx ON dx.id=a.document_version_id
        LEFT JOIN generation_run l ON l.answer_version_id=x.id
        JOIN reference_snapshot b ON b.id=v.to_reference_id LEFT JOIN content_version y ON y.id=b.content_version_id LEFT JOIN document_version dy ON dy.id=b.document_version_id
        LEFT JOIN generation_run h ON h.answer_version_id=y.id WHERE r.deleted_at IS NULL AND coalesce(l.turn_id,x.node_id,dx.document_id) IS NOT NULL AND coalesce(h.turn_id,y.node_id,dy.document_id) IS NOT NULL
        """
    ).map { r in
      let pair = pairs[r["relation_version"]] ?? pairs[r["id"]]
      let kind = MapRelation(rawValue: r["relation_type"])
      return MapEdge(
        id: r["id"], from: pair?.from?.target ?? r["lhs"], to: pair?.to?.target ?? r["rhs"],
        label: r["custom_label"] ?? kind?.label ?? CoreL10n.Status.关系,
        explanation: r["explanation"], style: (r["style"] as String?).flatMap {
          try? JSONDecoder().decode(CanvasEdgeStyle.self, from: Data($0.utf8))
        }, relationKind: kind, relationVersion: r["relation_version"], fromVersion: r["lversion"], toVersion: r["rversion"],
        evidence: [r["levidence"] as String?, r["revidence"] as String?].compactMap { $0 },
        pinnedEntrances: pair, directed: (r["direction"] as String) == "directed", history: false)
    }
  }

  public func relate(_ lhs: AtlasRun, _ rhs: AtlasRun, as kind: MapRelation, reason: String) throws
  {
    try relate(.answer(lhs), .answer(rhs), as: kind, reason: reason)
  }

  public func relate(_ lhs: MapRelationMaterial, _ rhs: MapRelationMaterial, as kind: MapRelation, reason: String,
                     entrances: (from: String, to: String)? = nil, requestID: UUID = UUID()) throws {
    guard lhs.objectID != rhs.objectID else { throw AtlasStoreError.invalid(CoreL10n.Errors.请选择两份不同的材料) }
    func identity(_ material: MapRelationMaterial) throws -> [String] {
      switch material {
      case .writing(let id, let version): return ["writing",id,version]
      case .answer(let run): return ["answer", run.turnID, run.id, run.versionID ?? ""]
      case .pdf(let file, let selection): return ["pdf", file.id, file.versionID, try encoded(selection)]
      case .markdown(let document, let version, let selection): return ["markdown", document, version, try encoded(selection)]
      }
    }
    for material in [lhs, rhs] {
      if case .pdf(_, let anchor?) = material { try validate(anchor) }
    }
    let fields = try identity(lhs) + identity(rhs) + [kind.rawValue, reason, entrances?.from ?? "", entrances?.to ?? ""]
    let digest = atlasHash(Data(try encoded(fields).utf8))
    try canvasDatabase.write { db in
      if let receipt = try Row.fetchOne(db, sql: "SELECT command_type,payload_sha256 FROM command_receipt WHERE request_id=?",
                                       arguments: [requestID.uuidString]) {
        guard receipt["command_type"] as String == "canvas_relation", receipt["payload_sha256"] as String == digest else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.这次建立关系的操作已用不同材料或说明提交)
        }
        return
      }
      let (id, edit) = try Self.newCanvasRelation(db, lhs, rhs, kind: kind, reason: reason, entrances: entrances)
      try saveRegionBatch(db, [edit], title: CoreL10n.Status.建立连线)
      try db.execute(sql: "INSERT INTO command_receipt VALUES (?,'canvas_relation',?,?,?)",
                     arguments: [requestID.uuidString, digest, try encoded(id), writingDate()])
    }
  }

  static func newCanvasRelation(_ db: Database, _ lhs: MapRelationMaterial, _ rhs: MapRelationMaterial,
                                kind: MapRelation, reason: String, entrances: (from: String, to: String)?) throws -> (String, RegionEdit) {
    let a = try lhs.freeze(in: db)
    let b = try rhs.freeze(in: db)
    if let entrances {
      for (entrance, target) in [(entrances.from, lhs.objectID), (entrances.to, rhs.objectID)] {
        guard try Bool.fetchOne(db, sql: """
          SELECT EXISTS(SELECT 1 FROM placement WHERE id=? AND view_id=atlas_canvas_id() AND coalesce(turn_id,document_id,content_id)=?)
          """, arguments: [entrance, target]) == true else { throw AtlasStoreError.invalid(CoreL10n.Errors.选中的画布卡片已改变) }
      }
    }
    return try newCanvasRelation(db, fromReference: a, toReference: b, kind: kind, directed: kind.directed,
      reason: reason, actor: "user", entrances: entrances)
  }

  static func newCanvasRelation(_ db: Database, fromReference a: String, toReference b: String,
                                kind: MapRelation, directed: Bool, reason: String, actor: String,
                                directSource: Bool = false, entrances: (from: String, to: String)?) throws -> (String, RegionEdit) {
    let id = UUID().uuidString
    let v = UUID().uuidString
    let stamp = Date.now.ISO8601Format()
    try db.execute(
      sql: "INSERT INTO semantic_relation(id,current_version_id,created_at,deleted_at) VALUES (?,?,?,?)",
      arguments: [id, v, stamp, stamp])
    try db.execute(
      sql:
        "INSERT INTO relation_version(id,relation_id,ordinal,from_reference_id,to_reference_id,relation_type,direction,epistemic_kind,explanation,actor_kind,created_at) VALUES (?,?,1,?,?,?,?,?,?,?,?)",
      arguments: [
        v, id, a, b, kind.storedType, directed ? "directed" : "undirected",
        directSource ? "direct_source" : kind == .related_to ? "exploratory" : "synthesis", reason, actor, stamp,
      ])
    try kind.saveQualifier(db, version: v, stamp: stamp)
    if let entrances {
      try Self.saveRelationEntrances(db, relation: id, from: entrances.from, to: entrances.to, stamp: stamp)
    }
    for source in [a, b] {
      try db.execute(
        sql: "INSERT INTO relation_evidence VALUES (?,?,'context')", arguments: [v, source])
    }
    let edit = try RegionEdit.patch(db, .semantic_relation, id, ["current_version_id": v, "deleted_at": NSNull()])
    return (id, edit)
  }

  static func saveRelationEntrances(_ db: Database, relation: String, from: String, to: String, stamp: String, version: String? = nil) throws {
    try db.execute(sql: """
      INSERT INTO workspace_settings(key,value_json,revision,updated_at)
      VALUES (?,json_object('relation',?,'lhs',?,'rhs',?,'version',?),1,?)
      """, arguments: ["view.map.relation-pair." + (version ?? relation), relation, from, to, version, stamp])
  }

  public func addMapTopic(_ title: String) throws -> String {
    // Historical callers use this handle as a placement's layout parent.
    return try insertMapRegion(title: title, topicID: nil, parentID: nil, frame: nil, viewID: canvasID)
  }
}

private struct EntryChange: Codable {
  let before, after: MapEntry?
  var id: String { (before ?? after!).id }
}
struct MapHistory: Codable {
  var applied: [String] = []
  var undone: [String] = []
  static func read(_ db: Database) throws -> Self {
    guard
      let text = try String.fetchOne(
        db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: [CanvasScope.key("map.history")])
    else { return Self() }
    return try JSONDecoder().decode(Self.self, from: Data(text.utf8))
  }
  func save(_ db: Database) throws {
    try db.execute(
      sql:
        "INSERT INTO workspace_settings VALUES (?,?,1,?) ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,revision=revision+1,updated_at=excluded.updated_at",
      arguments: [CanvasScope.key("map.history"), try encoded(self), Date.now.ISO8601Format()])
  }
}

extension AtlasStore {
  private static func changeMap(_ db: Database, changes: [EntryChange], title: String, id: String = UUID().uuidString) throws {
    guard !changes.isEmpty else { return }
    var history = try MapHistory.read(db)
    let timestamp = writingDate()
    let scope = try encoded(changes.map(\.id))
    let entries = Dictionary(uniqueKeysWithValues: try mapEntries(db).map { ($0.id, $0) })
    let revisions = try changes.reduce(into: [String: Int]()) { values, c in
      values[c.id] =
        try Int.fetchOne(
          db, sql: "SELECT layout_revision FROM placement WHERE id=?", arguments: [c.id]) ?? 0
    }
    try db.execute(
      sql: """
        INSERT INTO change_batch(id,status,actor_kind,read_scope_json,write_scope_json,base_revisions_json,policy_revision_at_plan,summary,created_at,applied_at)
        SELECT ?,'applied','user',?,?,?,policy_revision,?,?,? FROM workspace WHERE singleton=1
        """, arguments: [id, scope, scope, try encoded(revisions), title, timestamp, timestamp])
    for (index, c) in changes.enumerated() {
      guard c.before == entries[c.id] else { throw AtlasStoreError.invalid(CoreL10n.Errors.画布卡片已改变) }
      try db.execute(
        sql:
          "INSERT INTO change_operation(id,batch_id,ordinal,operation_type,target_kind,target_id,facet,expected_revision,before_json,after_json) VALUES (?,?,?,'map_placement','placement',?,'layout',?,?,?)",
        arguments: [
          UUID().uuidString, id, index, c.id, revisions[c.id] ?? 0, try c.before.map(encoded),
          try c.after.map(encoded),
        ])
      try applyEntry(db, c.id, c.after)
    }
    history.applied.append(id)
    history.undone = []
    try history.save(db)
  }
  private static func applyEntry(_ db: Database, _ id: String, _ value: MapEntry?) throws {
    if let value {
      try place(db, value)
    } else {
      try db.execute(sql: "DELETE FROM placement WHERE id=? AND view_id=atlas_canvas_id()", arguments: [id])
    }
  }
  /// Resolve both entrances and record one ordinary canvas undo command in the same transaction.
  public func moveEntrance(_ sourceID: String, relativeTo otherID: String, position: AtlasRelativePosition) throws -> String? {
    try canvasDatabase.write { db in
      let entries = try Self.mapEntries(db)
      guard sourceID != otherID, let source = entries.first(where: { $0.id == sourceID }),
        let peer = entries.first(where: { $0.id == otherID }) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.请选择两个仍在画布上的不同卡片)
      }
      let anchor = CanvasFootprint.reserved(peer), size = CanvasFootprint.reserved(source).size
      var next = source
      next.x = anchor.minX
      next.y = anchor.minY
      switch position {
      case .below: next.y = anchor.maxY + CanvasFootprint.rowGap
      case .above: next.y = anchor.minY - CanvasFootprint.rowGap - size.height
      case .right: next.x = anchor.maxX + CanvasFootprint.columnGap
      case .left: next.x = anchor.minX - CanvasFootprint.columnGap - size.width
      }
      guard next.x != source.x || next.y != source.y else { return nil }
      let target = CGRect(origin: CGPoint(x: next.x, y: next.y), size: size)
      guard !entries.contains(where: { $0.id != sourceID && CanvasFootprint.reserved($0).intersects(target) }) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.这个位置已有卡片)
      }
      let batch = UUID().uuidString
      try Self.changeMap(db, changes: [EntryChange(before: source, after: next)], title: CoreL10n.Status.移动卡片, id: batch)
      return batch
    }
  }
  public func moveMapEntries(_ entries: [MapEntry], dx: Double, dy: Double,
    batchID: String = UUID().uuidString, leavingGroups: Set<String> = []
  ) throws {
    guard dx != 0 || dy != 0 else { return }
    try canvasDatabase.write { db in
      try Self.changeMap(db, changes: entries.map { entry in
        var next = entry
        next.x += dx
        next.y += dy
        if leavingGroups.contains(next.id) { next.topic = nil }
        next.board?.pinLayout()
        return EntryChange(before: entry, after: next)
      }, title: leavingGroups.isEmpty ? CoreL10n.Status.移动卡片 : CoreL10n.Status.移出分组, id: batchID)
    }
  }
  public func removeMapEntries(_ entries: [MapEntry]) throws {
    try canvasDatabase.write { db in try Self.removeCanvasEntrances(db, entries) }
  }
  public func growMapAnswer(_ entry: MapEntry) throws {
    guard entry.kind == "turn" else {throw AtlasStoreError.invalid(CoreL10n.Errors.请选择问答卡片)}
    var next=entry
    next.readingHeight=nil
    try canvasDatabase.write { db in
      try Self.changeMap(db,changes:[EntryChange(before:entry,after:next)],title:CoreL10n.Status.随回答长高)
    }
  }
  /// Pin the existing entrance in one undoable operation, rechecking its location at commit.
  public func pinMapReader(_ entry: MapEntry, size: CGSize, near origin: CGPoint) throws {
    guard size.width.isFinite, size.height.isFinite, origin.x.isFinite, origin.y.isFinite else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.阅读窗的位置或尺寸无效)
    }
    try canvasDatabase.write { db in
      let obstacles = try Self.mapEntries(db).filter { $0.id != entry.id }.map { CanvasFootprint.reserved($0) }
      var next = entry
      let point = CanvasFootprint.available(near: origin, size: size, obstacles: obstacles,
        viewport: CGSize(width: 1200, height: 800))
      next.x = point.x
      next.y = point.y
      next.readingWidth = size.width
      next.readingHeight = size.height
      next.expanded = true
      try Self.changeMap(db, changes: [EntryChange(before: entry, after: next)], title: CoreL10n.Status.固定阅读窗)
    }
  }
  public func resizeMapEntry(_ entry: MapEntry, width: Double, height: Double) throws {
    guard width.isFinite, height.isFinite else { throw AtlasStoreError.invalid(CoreL10n.Errors.卡片尺寸无效) }
    var next = entry
    if let board = entry.board {
      let w = min(2400, max(150, width))
      next.readingWidth = w
      let bare = board.presentation == .blackboardImage
      next.readingHeight = board.aspect.map { bare ? w / $0 : w / max(0.05, $0) + 32 } ?? min(6000, max(80, height))
      next.board?.pinLayout()
    } else {
      next.readingWidth = min(2400, max(320, width))
      next.readingHeight = min(6000, max(220, height))
    }
    try canvasDatabase.write { db in
      try Self.changeMap(db, changes: [EntryChange(before: entry, after: next)], title: CoreL10n.Status.调整阅读窗)
    }
  }
  public func toggleMapEntry(_ entry: MapEntry) throws {
    try setCanvasReading(entry, expanded: !entry.expanded, sizes: [:], openingSize: CanvasFootprint.reserved(entry).size)
  }
  public func addMapEntrance(_ entry: MapEntry, to topic: String) throws {
    try canvasDatabase.write { db in
      // Legacy callers pass either the first region's handle or a topic chosen from the menu.
      let region = try String.fetchOne(db, sql: """
        SELECT id FROM region WHERE view_id=atlas_canvas_id() AND (id=:handle OR topic_id=:handle)
        ORDER BY (id=:handle) DESC,rowid LIMIT 1
        """, arguments: ["handle":topic])
      guard let region else { throw AtlasStoreError.invalid(CoreL10n.Errors.请先选择目标分组) }
      if try Self.mapEntries(db).contains(where: { $0.target == entry.target && $0.kind == entry.kind && $0.regionID == region }) { return }
      _ = try Self.copyEntrance(db, entry.id, region, existing: entry)
    }
  }
  public func latestCanvasEditID() throws -> String? {
    try canvasDatabase.read { try MapHistory.read($0).applied.last }
  }

  @discardableResult public func replayMapEdit(redo: Bool, expectedBatchID: String? = nil) throws -> Bool {
    try canvasDatabase.write { db in
      var history = try MapHistory.read(db)
      if let expectedBatchID, expectedBatchID != (redo ? history.undone.last : history.applied.last) { return false }
      guard let id = (redo ? history.undone.popLast() : history.applied.popLast()) else { return false }
      var legacyEntries: [String:MapEntry]?
      for row in try Row.fetchAll(
        db, sql: "SELECT * FROM change_operation WHERE batch_id=? ORDER BY ordinal " + (redo ? "ASC" : "DESC"), arguments: [id]
      ) {
        if ["canvas_region_edit", "canvas_relation_edit"].contains(row["operation_type"] as String) {
          let edit = try Self.regionOperation(row, redo: redo)
          try edit.apply(db)
          if edit.table == .workspace_settings, edit.id == LectureScratchpad(store: self).spaceKey {
            try LectureScratchpad(store: self).replaySpace(db, edit: edit, redo: redo)
          }
          continue
        }
        func entry(_ key: String) throws -> MapEntry? {
          guard let text: String = row[key] else { return nil }
          return try JSONDecoder().decode(MapEntry.self, from: Data(text.utf8))
        }
        let target: String = row["target_id"]
        if legacyEntries == nil {
          legacyEntries = Dictionary(uniqueKeysWithValues: try Self.mapEntries(db).map { ($0.id, $0) })
        }
        guard try entry(redo ? "before_json" : "after_json") == legacyEntries?[target] else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.有卡片已发生其他变更)
        }
        try Self.applyEntry(db, target, entry(redo ? "after_json" : "before_json"))
      }
      try db.execute(
        sql: "UPDATE change_batch SET status=? WHERE id=?",
        arguments: [redo ? "applied" : "rolled_back", id])
      if redo { history.applied.append(id) } else { history.undone.append(id) }
      try history.save(db)
      return true
    }
  }
}
