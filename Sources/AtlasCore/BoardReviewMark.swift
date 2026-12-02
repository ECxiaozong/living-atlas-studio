import Foundation
import GRDB

public struct BoardReviewMark: Codable, Equatable, Identifiable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case question, risk, todo, approved

    public var label: String {
      switch self {
      case .question: CoreL10n.Status.待确认
      case .risk: CoreL10n.Status.有风险
      case .todo: CoreL10n.Status.待修改
      case .approved: CoreL10n.Status.已定稿
      }
    }
  }

  public let id, targetID, targetTitle: String
  public let regionTitle: String?
  public var kind: Kind
  public var note: String
  public var resolution: String?
  public var resolved: Bool
  public let createdAt: String
  public var resolvedAt: String?
  public var anchor: [String: String]? = nil
  var canvasID: String? = nil
  var boardID: String? = nil

  enum CodingKeys: String, CodingKey {
    case id, targetID = "target_id", targetTitle = "target_title", regionTitle = "region_title"
    case kind, note, resolution, resolved, anchor, createdAt = "created_at", resolvedAt = "resolved_at"
    case canvasID = "canvas_id", boardID = "board_id"
  }

  static let prefix = "view.board.review."
}

public struct BoardReviewTarget: Equatable, Sendable {
  public let id, title, excerpt: String
  public let regionTitle, boardID: String?
  public let canvasID, canvasTitle: String
  public let isRegion: Bool
}

extension AtlasStore {
  public func boardReviewMarks() throws -> [BoardReviewMark] {
    try canvasDatabase.read(Self.boardReviewMarks)
  }

  public func boardReviewMarks(viewID: String) throws -> [BoardReviewMark] {
    try database.read { db in
      try Self.boardReviewMarks(db).filter { try Self.boardReviewTarget(db, $0.targetID)?.canvasID == viewID }
    }
  }

  public func boardWidgetReviewMarks(entry: MapEntry) throws -> [BoardReviewMark] {
    try canvasDatabase.read { try Self.boardWidgetReviewMarks($0, entry: entry) }
  }

  public func resolveBoardWidgetReviewMark(entry: MapEntry, id: String, resolution: String?,
                                         matching expected: BoardWidgetDescriptor? = nil) throws {
    try canvasDatabase.write { db in
      if let expected, try Self.boardWidgetDescriptor(db, entry: entry)?.hasSameBinding(as: expected) != true {
        throw AtlasStoreError.invalid(CoreL10n.Boards.widgetUnavailable)
      }
      guard let mark = try Self.boardWidgetReviewMarks(db, entry: entry).first(where: { $0.id == id }) else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.疑问对应的卡片或分组已移除)
      }
      let text = resolution?.trimmingCharacters(in: .whitespacesAndNewlines)
      _ = try Self.resolveReviewMark(db, mark, resolution: text?.isEmpty == false ? text : nil)
    }
  }

  private static func boardWidgetReviewMarks(_ db: Database, entry: MapEntry) throws -> [BoardReviewMark] {
    let placement = try placementState(db, entry.id)
    guard placement["content_id"] as? String == entry.target else {
      throw AtlasStoreError.invalid(CoreL10n.Boards.widgetUnavailable)
    }
    let region = placement["parent_region_id"] as? String
    return try boardReviewMarks(db).filter { $0.targetID == entry.id || $0.targetID == region }
  }

  static func boardReviewMarks(_ db: Database) throws -> [BoardReviewMark] {
    try String.fetchAll(db, sql: """
      SELECT value_json FROM workspace_settings
      WHERE key GLOB 'view.board.review.*' ORDER BY json_extract(value_json,'$.created_at'),key
      """).map { try JSONDecoder().decode(BoardReviewMark.self, from: Data($0.utf8)) }
  }

  public func boardReviewTarget(_ id: String) throws -> BoardReviewTarget? {
    try canvasDatabase.read { try Self.boardReviewTarget($0, id) }
  }

  static func boardReviewTarget(_ db: Database, _ id: String) throws -> BoardReviewTarget? {
    let regionTitle = "coalesce(json_extract(s.value_json,'$'),t.title)"
    func board(in region: String?) throws -> String? {
      guard let region else { return nil }
      return try String.fetchOne(db, sql: """
        WITH RECURSIVE ancestors(id,depth) AS (
          SELECT ?,0 UNION ALL SELECT r.parent_region_id,a.depth+1 FROM region r
          JOIN ancestors a ON a.id=r.id WHERE r.parent_region_id IS NOT NULL AND a.depth < 64
        )
        SELECT json_extract(p.reader_state_json,'$.board_id') FROM ancestors a JOIN placement p
        ON p.parent_region_id=a.id WHERE json_extract(p.reader_state_json,'$.role')='module'
        ORDER BY a.depth,p.id LIMIT 1
        """, arguments: [region])
    }
    if let row = try Row.fetchOne(db, sql: """
      SELECT p.view_id,(SELECT title FROM canvas_view WHERE id=p.view_id) AS canvas_title,p.parent_region_id,\(regionTitle) AS region_title,
        json_extract(p.reader_state_json,'$.board_id') AS board_id,
        coalesce(n.title,d.title,q.title,'材料') AS title,
        coalesce(v.body_markdown,dv.markdown_text,av.body_markdown,qv.body_markdown,'') AS body
      FROM placement p LEFT JOIN region r ON r.id=p.parent_region_id
      LEFT JOIN topic t ON t.id=r.topic_id LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id
      LEFT JOIN content_node n ON n.id=p.content_id LEFT JOIN content_version v ON v.id=n.current_version_id
      LEFT JOIN document d ON d.id=p.document_id LEFT JOIN document_version dv ON dv.id=d.current_version_id
      LEFT JOIN inquiry_turn it ON it.id=p.turn_id LEFT JOIN content_node q ON q.id=it.question_node_id
      LEFT JOIN content_version qv ON qv.id=q.current_version_id LEFT JOIN content_node a ON a.id=it.answer_node_id
      LEFT JOIN content_version av ON av.id=a.current_version_id WHERE p.id=? AND p.view_id<>'reading'
      """, arguments: [id]) {
      let boardID = try (row["board_id"] as String?) ?? board(in: row["parent_region_id"])
      return .init(id: id, title: row["title"], excerpt: String((row["body"] as String).prefix(1200)),
        regionTitle: row["region_title"], boardID: boardID, canvasID: row["view_id"], canvasTitle: row["canvas_title"], isRegion: false)
    }
    guard let row = try Row.fetchOne(db, sql: """
      SELECT r.view_id,(SELECT title FROM canvas_view WHERE id=r.view_id) AS canvas_title,coalesce(\(regionTitle),'分组') AS title,t.description FROM region r LEFT JOIN topic t ON t.id=r.topic_id
      LEFT JOIN workspace_settings s ON s.key='region.title.'||r.id WHERE r.id=? AND r.view_id<>'reading'
      """, arguments: [id]) else { return nil }
    let boardID = try board(in: id)
    return .init(id: id, title: row["title"], excerpt: String(((row["description"] as String?) ?? "").prefix(1200)),
      regionTitle: row["title"], boardID: boardID, canvasID: row["view_id"], canvasTitle: row["canvas_title"], isRegion: true)
  }

  @discardableResult public func addBoardReviewMark(targetID: String, kind: BoardReviewMark.Kind = .question,
                                                   note: String, anchor: [String: String]? = nil) throws -> BoardReviewMark {
    try canvasDatabase.write { try Self.addBoardReviewMark($0, targetID: targetID, kind: kind, note: note, anchor: anchor) }
  }

  public func addBoardWidgetReviewMark(entry: MapEntry, matching descriptor: BoardWidgetDescriptor,
                                       kind: BoardReviewMark.Kind, note: String, anchor: [String: String]) throws -> BoardReviewMark {
    try canvasDatabase.write { db in
      guard try Self.boardWidgetDescriptor(db, entry: entry)?.hasSameBinding(as: descriptor) == true else {
        throw AtlasStoreError.invalid(CoreL10n.Boards.widgetUnavailable)
      }
      return try Self.addBoardReviewMark(db, targetID: entry.id, kind: kind, note: note, anchor: anchor)
    }
  }

  static func addBoardReviewMark(_ db: Database, targetID: String, kind: BoardReviewMark.Kind,
                                 note: String, anchor: [String: String]?, appendingTo batch: String? = nil) throws -> BoardReviewMark {
    guard let target = try boardReviewTarget(db, targetID) else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.疑问对应的卡片或分组已移除)
    }
    let mark = BoardReviewMark(id: writingID(), targetID: target.id, targetTitle: target.title,
      regionTitle: target.regionTitle, kind: kind, note: try reviewText(note), resolution: nil,
      resolved: false, createdAt: reviewStamp(), resolvedAt: nil, anchor: anchor,
      canvasID: target.canvasID, boardID: target.boardID)
    try writeReviewMark(db, before: nil, after: mark, title: CoreL10n.Status.记疑问, appendingTo: batch)
    return mark
  }

  @discardableResult public func editBoardReviewMark(_ mark: BoardReviewMark,
                                                     kind: BoardReviewMark.Kind, note: String) throws -> Bool {
    var next = mark
    next.kind = kind
    next.note = try Self.reviewText(note)
    return try canvasDatabase.write {
      try Self.writeReviewMark($0, before: mark, after: next, title: CoreL10n.Status.编辑疑问)
    }
  }

  @discardableResult public func resolveBoardReviewMark(_ mark: BoardReviewMark, resolution: String? = nil,
                                                        resolved: Bool = true) throws -> Bool {
    try canvasDatabase.write {
      try Self.resolveReviewMark($0, mark, resolution: resolution, resolved: resolved)
    }
  }

  @discardableResult public func deleteBoardReviewMark(_ mark: BoardReviewMark) throws -> Bool {
    try canvasDatabase.write {
      try Self.writeReviewMark($0, before: mark, after: nil, title: CoreL10n.Status.删除疑问)
    }
  }

  static func reviewStamp() -> String { Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt).format(.now) }

  static func reviewText(_ text: String) throws -> String {
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty, clean.utf8.count <= 8_192 else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.疑问和结论需有正文)
    }
    return clean
  }

  static func resolveReviewMark(_ db: Database, _ mark: BoardReviewMark, resolution: String?,
                                resolved: Bool = true, actor: String = "user") throws -> Bool {
    var next = mark
    next.resolved = resolved
    if let resolution {
      next.resolution = resolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : try reviewText(resolution)
    }
    next.resolvedAt = resolved ? (mark.resolvedAt ?? reviewStamp()) : nil
    return try writeReviewMark(db, before: mark, after: next, title: resolved ? CoreL10n.Status.解决疑问 : CoreL10n.Status.重开疑问, actor: actor)
  }

  @discardableResult
  private static func writeReviewMark(_ db: Database, before: BoardReviewMark?, after: BoardReviewMark?,
                                      title: String, actor: String = "user", appendingTo batch: String? = nil) throws -> Bool {
    guard before != after, let id = (before ?? after)?.id else { return false }
    let key = BoardReviewMark.prefix + id
    let old = try RegionTable.workspace_settings.image(db, id: key, keys: RegionTable.workspace_settings.columns)
    let raw = old?["value_json"] as? String
    guard try raw.map({ try JSONDecoder().decode(BoardReviewMark.self, from: Data($0.utf8)) }) == before else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.疑问已修改)
    }
    let fields: Fields? = try after.map { ["key": key, "value_json": try writingJSON($0), "updated_at": writingDate()] }
    // Existing rows use an update so unrelated review marks and layout keep their own revisions.
    let edit: RegionEdit
    if let old, let fields {
      let keys = ["value_json", "updated_at"]
      edit = .init(.workspace_settings, key, old.filter { keys.contains($0.key) }, fields.filter { keys.contains($0.key) })
    } else {
      edit = .init(.workspace_settings, key, old, fields)
    }
    if let batch { try appendCanvasOperations(db, [edit], to: batch) }
    else { try saveRegionBatch(db, [edit], title: title, actor: actor) }
    return true
  }
}

public enum BoardMeetingMinutes {
  public static func markdown(title: String, marks: [BoardReviewMark]) -> String {
    func oneLine(_ text: String) -> String {
      text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
    func indent(_ text: String) -> String {
      text.components(separatedBy: .newlines).joined(separator: "\n  ")
    }
    let categories: [(String, (BoardReviewMark) -> Bool)] = [
      (CoreL10n.Status.待确认与风险项, { !$0.resolved && ($0.kind == .question || $0.kind == .risk) }),
      (CoreL10n.Status.待修改项, { !$0.resolved && $0.kind == .todo }),
      (CoreL10n.Status.已定稿, { !$0.resolved && $0.kind == .approved }),
      (CoreL10n.Status.已解决与结论, { $0.resolved }),
    ]
    var sections = [CoreL10n.Status.会议纪要("\(oneLine(title))")]
    for (label, matches) in categories {
      sections.append("## " + label)
      let groups = Dictionary(grouping: marks.filter(matches)) { $0.regionTitle ?? CoreL10n.Status.未分组 }
      for name in groups.keys.sorted() {
        sections.append("### " + oneLine(name))
        let rows = groups[name, default: []].sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        sections.append(rows.map { mark in
          var line = "- **\(oneLine(mark.targetTitle))** · \(mark.kind.label) · \(mark.createdAt)\n  \(indent(mark.note))"
          if let resolution = mark.resolution { line += CoreL10n.Status.结论("\(indent(resolution))") }
          return line
        }.joined(separator: "\n"))
      }
    }
    return sections.joined(separator: "\n\n") + "\n"
  }
}
