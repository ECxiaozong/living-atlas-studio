import Foundation
import GRDB

public struct BoardBacklink: Equatable, Identifiable, Sendable {
  public let id, sourceCanvasID, sourceCanvasTitle, sourceCardID, sourceCardTitle, snippet: String
  public let isCurrentCanvas: Bool
}

public struct BoardCardPresence: Equatable, Identifiable, Sendable {
  public var id: String { "\(canvasID):\(placementID)" }
  public let canvasID, canvasTitle, placementID: String
}

public struct BoardCardGraphSummary: Equatable, Sendable {
  public let links: [BoardCardLink]
  public let backlinks: [BoardBacklink]
  public let otherBoards: [BoardCardPresence]
}

public typealias BoardWikiTarget = (canvasID: String, canvasTitle: String, cardID: String, title: String)

public struct BoardConnectionIndex: Sendable {
  public fileprivate(set) var targets: [BoardWikiTarget] = []
  public fileprivate(set) var backlinks: [String: Int] = [:]
  public fileprivate(set) var otherBoards: [String: Int] = [:]

  public static func normalized(_ value: String) -> String {
    let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    return String(String.UnicodeScalarView(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
  }
}

private struct GraphCard {
  let wiki: BoardWikiTarget
  let target, body, rawTitle: String
}

private struct BoardGraph {
  var index = BoardConnectionIndex()
  var mentions: [BoardBacklink] = []
  var presences: [BoardCardPresence] = []

  // Read text once per refresh. Keep only titles and counts for the canvas view.
  init(_ db: Database, detail: String? = nil, targetsOnly: Bool = false) throws {
    let current = CanvasScope.id
    let rows = try Row.fetchCursor(db, sql: """
      WITH cards AS (
      SELECT p.id,p.view_id,c.title AS canvas,c.rowid AS board_order,p.rowid AS placement_order,
        json_extract(p.reader_state_json,'$.pdf_page') AS page,
        coalesce(p.content_id,p.document_id,p.turn_id) AS target,
        coalesce(nullif(n.title,''),nullif(d.title,''),nullif(q.title,''),qv.plain_text,
          substr(ltrim(draft.body_text,char(10)),1,60)) AS title,
        CASE WHEN av.id IS NOT NULL THEN qv.body_markdown || char(10) ELSE '' END ||
          coalesce(CASE WHEN json_extract(md.value_json,'$.pinnedVersion') IS NULL THEN draft.body_text END,
            v.body_markdown,dv.markdown_text,av.body_markdown,qv.body_markdown,'') AS body
      FROM placement p JOIN canvas_view c ON c.id=p.view_id
      LEFT JOIN content_node n ON n.id=p.content_id LEFT JOIN content_version v ON v.id=n.current_version_id
      LEFT JOIN document d ON d.id=p.document_id AND d.deleted_at IS NULL
      LEFT JOIN workspace_settings md ON d.kind='markdown' AND md.key='view.map.writing.'||p.id
      LEFT JOIN document_version dv ON d.kind='markdown' AND dv.document_id=d.id
        AND dv.id=coalesce(json_extract(md.value_json,'$.pinnedVersion'),d.current_version_id)
      LEFT JOIN draft ON draft.content_id=p.content_id OR draft.document_id=p.document_id
      LEFT JOIN inquiry_turn t ON t.id=p.turn_id
      LEFT JOIN content_node q ON q.id=t.question_node_id LEFT JOIN content_version qv ON qv.id=t.question_version_id
      LEFT JOIN content_node a ON a.id=t.answer_node_id
      LEFT JOIN workspace_settings shown ON t.id IS NOT NULL AND shown.key=CASE WHEN c.id='atlas'
        THEN 'view.map.shown-runs' ELSE 'view.canvas.'||c.id||'.map.shown-runs' END
      LEFT JOIN generation_run g ON g.turn_id=t.id AND g.id=(SELECT value FROM json_each(shown.value_json) WHERE key=p.id)
      LEFT JOIN content_version av ON av.id=CASE WHEN g.id IS NULL THEN a.current_version_id ELSE g.answer_version_id END
      WHERE c.id<>'reading' AND n.deleted_at IS NULL AND q.deleted_at IS NULL
        AND (n.id IS NOT NULL OR d.id IS NOT NULL OR t.id IS NOT NULL)
      )
      SELECT id,view_id,canvas,target,title,page,title=body AS same_title,
        CASE WHEN ?=0 AND instr(body,'[[')>0 THEN body ELSE '' END AS mentions
      FROM cards ORDER BY view_id='atlas' DESC,board_order,placement_order
      """, arguments: [targetsOnly])
    var cards: [GraphCard] = []
    var local: [String: [String]] = [:]
    var names: [String: [String: Int]] = [:]
    var first: [String: Int] = [:], qualified: [String: Int] = [:]
    let key = BoardConnectionIndex.normalized
    while let row = try rows.next() {
      let canvas: String = row["view_id"], board: String = row["canvas"], id: String = row["id"]
      var raw: String = row["title"] ?? CoreL10n.CardLinks.untitled
      if let json: String = row["page"], let page = try? JSONDecoder().decode(CanvasPDFPage.self, from: Data(json.utf8)) {
        raw += " · " + page.caption
      }
      let plain = BoardInlineMarkdown.plainText(raw)
      let sameTitle: Bool = row["same_title"] ?? false
      let title = sameTitle ? BoardInlineMarkdown.plainText(BoardReadingText(title: raw, body: raw).title) : plain
      let wiki: BoardWikiTarget = (canvas, board, id, title)
      index.targets.append(wiki)
      if targetsOnly { continue }
      let target: String = row["target"]
      if canvas == current { local[target, default: []].append(id) }
      let boardName = key(board)
      for name in Set([key(plain), key(title), key(id)]) where !name.isEmpty {
        if names[canvas]?[name] == nil { names[canvas, default: [:]][name] = cards.count }
        if first[name] == nil { first[name] = cards.count }
        let full = boardName + "/" + name
        if qualified[full] == nil { qualified[full] = cards.count }
      }
      cards.append(.init(wiki: wiki, target: target, body: row["mentions"], rawTitle: raw))
    }
    if targetsOnly { return }
    if let detail, !cards.contains(where: { $0.wiki.cardID == detail && $0.wiki.canvasID == current }) {
      throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
    }
    var placed = Set<String>()
    for card in cards {
      let source = card.wiki
      if source.canvasID != current, let ids = local[card.target],
        placed.insert(source.canvasID + ":" + card.target).inserted {
        for id in ids {
          index.otherBoards[id, default: 0] += 1
          if id == detail {
            presences.append(.init(canvasID: source.canvasID, canvasTitle: source.canvasTitle, placementID: source.cardID))
          }
        }
      }
      var seen = Set<String>()
      for text in [card.body, card.rawTitle] where text.contains("[[") {
        for (query, offset) in BoardInlineMarkdown.wikiMentions(in: text) {
          let parts = query.split(separator: "/", maxSplits: 1)
          let path = parts.count == 2 ? qualified[key(String(parts[0])) + "/" + key(String(parts[1]))] : nil
          let name = key(query)
          guard let i = path ?? names[source.canvasID]?[name] ?? first[name] else { continue }
          let destination = cards[i]
          guard destination.target != card.target, let ids = local[destination.target] else { continue }
          let destinations = destination.wiki.canvasID == current ? [destination.wiki.cardID] : ids
          for id in destinations where seen.insert(id).inserted {
            index.backlinks[id, default: 0] += 1
            guard id == detail else { continue }
            let excerpt = text.dropFirst(max(0, offset - 40)).prefix(104)
              .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            mentions.append(.init(id: "\(source.canvasID):\(source.cardID):\(offset)",
              sourceCanvasID: source.canvasID, sourceCanvasTitle: source.canvasTitle,
              sourceCardID: source.cardID, sourceCardTitle: source.title, snippet: excerpt,
              isCurrentCanvas: source.canvasID == current))
          }
        }
      }
    }
  }
}

extension AtlasStore {
  public func cardGraphSummary(cardID: String) throws -> BoardCardGraphSummary {
    try canvasDatabase.read { db in
      let graph = try BoardGraph(db, detail: cardID)
      return .init(links: try Self.listCardLinks(db, cardID: cardID),
                   backlinks: graph.mentions, otherBoards: graph.presences)
    }
  }

  public func boardConnectionIndex() throws -> BoardConnectionIndex {
    try canvasDatabase.read { try BoardGraph($0).index }
  }

  public func boardConnectionCounts() throws -> [String: Int] {
    try canvasDatabase.read { db in
      let index = try BoardGraph(db).index
      var counts = index.backlinks.merging(index.otherBoards, uniquingKeysWith: +)
      for link in try Self.listCardLinks(db) {
        counts[link.fromCardID, default: 0] += 1
        if link.fromCardID != link.toCardID { counts[link.toCardID, default: 0] += 1 }
      }
      for target in index.targets where target.canvasID == canvasID { counts[target.cardID, default: 0] += 0 }
      return counts
    }
  }

  public func crossBoardWikiTargets() throws -> [BoardWikiTarget] {
    try canvasDatabase.read { db in
      try BoardGraph(db, targetsOnly: true).index.targets.filter { $0.canvasID != canvasID }
    }
  }
}
