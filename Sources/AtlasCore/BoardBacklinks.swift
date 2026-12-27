import Foundation
import GRDB

public struct BoardBacklink: Equatable, Identifiable, Sendable {
  public let id, sourceCanvasID, sourceCanvasTitle, sourceCardID, sourceCardTitle, snippet: String
  public let isCurrentCanvas: Bool
}

public struct BoardUnlinkedMention: Equatable, Identifiable, Sendable {
  public var id: String { "\(sourceCanvasID):\(sourceCardID):\(range.location)" }
  public let sourceCanvasID, sourceCanvasTitle, sourceCardID, sourceCardTitle: String
  public let matchedText, snippet: String
  public let isCurrentCanvas: Bool
  package let targetTitle: String
  fileprivate let targetCardID, sourceTarget, fingerprint: String
  fileprivate let range: NSRange
}

public struct BoardCardPresence: Equatable, Identifiable, Sendable {
  public var id: String { "\(canvasID):\(placementID)" }
  public let canvasID, canvasTitle, placementID: String
}

public struct BoardCardGraphSummary: Equatable, Sendable {
  public let links: [BoardCardLink]
  public let backlinks: [BoardBacklink]
  public let otherBoards: [BoardCardPresence]
  public let unlinkedMentions: [BoardUnlinkedMention]

  public init(links: [BoardCardLink], backlinks: [BoardBacklink], otherBoards: [BoardCardPresence],
              unlinkedMentions: [BoardUnlinkedMention] = []) {
    self.links = links
    self.backlinks = backlinks
    self.otherBoards = otherBoards
    self.unlinkedMentions = unlinkedMentions
  }
}

public typealias BoardWikiTarget = (canvasID: String, canvasTitle: String, cardID: String, title: String)

public struct BoardConnectionIndex: Sendable {
  public fileprivate(set) var targets: [BoardWikiTarget] = []
  public fileprivate(set) var wikiLinksByCard: [String: Set<String>] = [:]
  public fileprivate(set) var backlinks: [String: Int] = [:]
  public fileprivate(set) var otherBoards: [String: Int] = [:]

  public static func normalized(_ value: String) -> String {
    let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    return String(String.UnicodeScalarView(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
  }
}

struct GraphCard {
  let wiki: BoardWikiTarget
  let target, body, rawTitle: String
}

private struct MentionMatcher {
  let title: String
  let pattern: NSRegularExpression

  init?(_ raw: String) {
    title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !["笔记", "便签", "未命名", "未命名卡片", "未命名笔记", "note", "untitled",
            "untitled card", "untitled note", "sticky note"].contains(title.lowercased()),
      !title.contains(where: { $0.isNewline || "[]|".contains($0) }) else { return nil }
    let cjk = title.matches(of: #/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]/#).count
    guard cjk >= 2 || title.matches(of: #/[\p{Latin}\p{Nd}]/#).count >= 4 else { return nil }
    let literal = NSRegularExpression.escapedPattern(for: title)
    let word = #"[\p{Latin}\p{M}\p{Nd}_]"#
    let term = cjk == 0 ? "(?<!\(word))\(literal)(?!\(word))" : literal
    // Consume protected spans before considering a title. Fences may run to EOF.
    let fence = #"(?m:^[ \t]*(`{3,}|~{3,})[^\r\n]*(?s:.*?)(?:^[ \t]*\1[`~]*[ \t]*$|\z))"#
    let code = #"(?<!`)(`+)(?!`)(?s:.*?)(?<!`)\2(?!`)"#
    let links = #"\[\[[^\r\n]*?\]\]|\]\((?:[^()\r\n]|\([^()\r\n]*\))*\)|https?://[^\s<>，。；！？]+"#
    guard let pattern = try? NSRegularExpression(pattern: "\(fence)|\(code)|\(links)|(?<mention>\(term))",
      options: .caseInsensitive) else { return nil }
    self.pattern = pattern
  }

  func first(in body: String) -> NSRange? {
    guard body.range(of: title, options: .caseInsensitive) != nil else { return nil }
    var found: NSRange?
    pattern.enumerateMatches(in: body, range: NSRange(body.startIndex..., in: body)) { result, _, stop in
      guard let range = result?.range(withName: "mention"), range.location != NSNotFound,
        let indices = Range(range, in: body),
        body[..<indices.lowerBound].reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2)
      else { return }
      found = range
      stop.pointee = true
    }
    return found
  }
}

struct BoardGraph {
  var atlasCards: [GraphCard] = []
  var atlasLinks: [String: Set<String>] = [:]
  var index = BoardConnectionIndex()
  var mentions: [BoardBacklink] = []
  var presences: [BoardCardPresence] = []
  var unlinked: [BoardUnlinkedMention] = []
  var replacement: String?

  // Read text once per refresh. Keep only titles and counts for the canvas view.
  init(_ db: Database, detail: String? = nil, targetsOnly: Bool = false,
       collectAtlas: Bool = false, onlyCard: String? = nil, converting: BoardUnlinkedMention? = nil) throws {
    let current = CanvasScope.id
    let rows = try Row.fetchCursor(db, sql: """
      WITH cards AS (
      SELECT p.id,p.view_id,c.title AS canvas,c.rowid AS board_order,p.rowid AS placement_order,
        json_extract(p.reader_state_json,'$.pdf_page') AS page,
        coalesce(p.content_id,p.document_id,p.turn_id) AS target,
        coalesce(nullif(n.title,''),nullif(d.title,''),nullif(q.title,''),qv.plain_text,
          substr(ltrim(draft.body_text,char(10)),1,60)) AS title,
        CASE WHEN av.id IS NOT NULL AND ?=0 THEN qv.body_markdown || char(10) ELSE '' END ||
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
      WHERE c.id<>'reading' AND (? IS NULL OR p.id=?) AND n.deleted_at IS NULL AND q.deleted_at IS NULL
        AND (n.id IS NOT NULL OR d.id IS NOT NULL OR t.id IS NOT NULL)
      )
      SELECT id,view_id,canvas,target,title,page,title=body AS same_title,
        CASE WHEN ? OR (?=0 AND instr(body,'[[')>0) THEN body ELSE '' END AS mentions
      FROM cards ORDER BY view_id='atlas' DESC,board_order,placement_order
      """, arguments: [onlyCard != nil, onlyCard, onlyCard, collectAtlas, targetsOnly])
    var cards: [GraphCard] = []
    var local: [String: [String]] = [:]
    var names: [String: [String: Int]] = [:]
    var first: [String: Int] = [:], qualified: [String: Int] = [:]
    let key = BoardConnectionIndex.normalized
    while let row = try rows.next() {
      if detail == nil { try Task.checkCancellation() }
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
    if collectAtlas { atlasCards = cards }
    if targetsOnly || onlyCard != nil { return }
    if let detail {
      guard let i = cards.firstIndex(where: { $0.wiki.cardID == detail && $0.wiki.canvasID == current }) else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      let target = cards[i].wiki
      if let matcher = MentionMatcher(target.title) {
        try discover(db, matcher: matcher, target: target, owner: cards[i].target,
          resolvesLocally: names[current]?[key(matcher.title)] == i,
          resolvesQualified: qualified[key(target.canvasTitle) + "/" + key(matcher.title)] == i,
          converting: converting)
      }
    }

    if converting != nil { return }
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
          if collectAtlas, destination.target != card.target {
            atlasLinks[source.cardID, default: []].insert(destination.wiki.cardID)
          }
          guard destination.target != card.target, let ids = local[destination.target] else { continue }
          let destinations = destination.wiki.canvasID == current ? [destination.wiki.cardID] : ids
          for id in destinations where seen.insert(id).inserted {
            if source.canvasID == current && destination.wiki.canvasID == current {
              index.wikiLinksByCard[source.cardID, default: []].insert(id)
            }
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

  private mutating func discover(_ db: Database, matcher: MentionMatcher, target: BoardWikiTarget,
                                 owner: String, resolvesLocally: Bool, resolvesQualified: Bool,
                                 converting: BoardUnlinkedMention?) throws {
    let useTitle = resolvesLocally && !matcher.title.contains("/")
    let usePath = resolvesQualified &&
      !target.canvasTitle.contains(where: { $0.isNewline || "[]|/".contains($0) })
    let fallback = "[[\(target.cardID)|\(matcher.title)]]"
    let localLink = useTitle ? "[[\(matcher.title)]]" : fallback
    let remoteLink = usePath ? "[[\(target.canvasTitle)/\(matcher.title)|\(matcher.title)]]" : fallback
    let byID = Dictionary(uniqueKeysWithValues: index.targets.map { ($0.cardID, $0) })
    // Only the inspector reads unlinked prose. Stream editable placements, local first.
    let candidates = try Row.fetchCursor(db, sql: """
      SELECT p.id,coalesce(n.id,d.id) AS owner,
        coalesce(draft.body_text,v.body_markdown,dv.markdown_text,'') AS body
      FROM placement p
      LEFT JOIN content_node n ON n.id=p.content_id AND n.kind='idea' AND n.deleted_at IS NULL
      LEFT JOIN content_version v ON v.id=n.current_version_id
      LEFT JOIN document d ON d.id=p.document_id AND d.kind='markdown' AND d.deleted_at IS NULL
      LEFT JOIN document_version dv ON dv.id=d.current_version_id
      LEFT JOIN workspace_settings md ON md.key='view.map.writing.'||p.id
      LEFT JOIN draft ON draft.content_id=n.id OR draft.document_id=d.id
      WHERE coalesce(n.id,d.id)<>? AND p.view_id<>'reading'
        AND json_extract(md.value_json,'$.pinnedVersion') IS NULL
        AND json_extract(p.reader_state_json,'$.image_asset') IS NULL
        AND json_extract(p.reader_state_json,'$.media') IS NULL
        AND (? IS NULL OR p.id=?)
      ORDER BY p.view_id=atlas_canvas_id() DESC,p.rowid
      """, arguments: [owner, converting?.sourceCardID, converting?.sourceCardID])
    while unlinked.count < 20, let row = try candidates.next() {
      let body: String = row["body"]
      guard let source = byID[row["id"]], let range = matcher.first(in: body),
        let match = Range(range, in: body) else { continue }
      let before = body[..<match.lowerBound].suffix(40)
      let excerpt = body[before.startIndex...].prefix(max(90, before.count + body[match].count))
      let local = source.canvasID == CanvasScope.id
      let mention = BoardUnlinkedMention(sourceCanvasID: source.canvasID, sourceCanvasTitle: source.canvasTitle,
        sourceCardID: source.cardID, sourceCardTitle: source.title, matchedText: String(body[match]),
        snippet: excerpt.split(whereSeparator: \.isWhitespace).joined(separator: " "), isCurrentCanvas: local,
        targetTitle: matcher.title, targetCardID: target.cardID, sourceTarget: row["owner"],
        fingerprint: atlasHash(Data(body.utf8)), range: range)
      unlinked.append(mention)
      if mention == converting {
        replacement = body.replacingCharacters(in: match, with: local ? localLink : remoteLink)
      }
    }
  }
}

extension AtlasStore {
  public func cardGraphSummary(cardID: String) throws -> BoardCardGraphSummary {
    try canvasDatabase.read { db in
      let graph = try BoardGraph(db, detail: cardID)
      return .init(links: try Self.listCardLinks(db, cardID: cardID),
                   backlinks: graph.mentions, otherBoards: graph.presences, unlinkedMentions: graph.unlinked)
    }
  }

  public func linkUnlinkedMention(mention: BoardUnlinkedMention, targetTitle: String) throws {
    try canvasDatabase.write { db in
      // Revalidate the exact source, body and target in the same transaction as the edit.
      guard targetTitle == mention.targetTitle ||
        BoardInlineMarkdown.plainText(targetTitle).trimmingCharacters(in: .whitespacesAndNewlines) == mention.targetTitle,
        let body = try BoardGraph(db, detail: mention.targetCardID, converting: mention).replacement
      else { throw AtlasStoreError.invalid(CoreL10n.Errors.相关内容已变更) }
      let owner = mention.sourceTarget
      let edits: [RegionEdit] = try CanvasScope.$id.withValue(mention.sourceCanvasID) {
        let item = try Self.writing(owner, db: db)
        if let draft = try String.fetchOne(db, sql: "SELECT id FROM draft WHERE document_id=? OR content_id=?",
          arguments: [owner, owner]) {
          return [try .patch(db, .draft, draft, ["body_text": body, "saved_at": writingDate()])]
        }
        if item.kind == .markdown {
          let id = writingID()
          return [.init(.draft, id, nil, ["id": id, "owner_kind": "document", "document_id": owner,
            "base_document_version_id": item.currentVersionID as Any? ?? NSNull(),
            "body_text": body, "saved_at": writingDate()])]
        }
        if let entry = try Self.mapEntries(db).first(where: { $0.id == mention.sourceCardID }), entry.board != nil {
          return try Self.boardCardEdits(db, entry: entry, title: item.title, body: body, tags: nil).0
        }
        return [try Self.boardContentEdit(db, id: owner, title: item.title, body: body, preserveOrigins: true)]
      }
      // Undo belongs to the board where the inspector action was invoked.
      try saveRegionBatch(db, edits, title: CoreL10n.CardLinks.convertMention)
    }
    NotificationCenter.default.post(name: .atlasWritingChanged, object: workspaceID,
      userInfo: ["itemID": mention.sourceTarget])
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

  /// Resolves every card across the Atlas whose `[[WikiLink]]` mentions a WritingDesk document,
  /// even when the note itself has not yet been placed on the current board.
  public func writingBacklinks(documentID: String, title: String) throws -> [BoardBacklink] {
    try canvasDatabase.read { db in
      let graph = try BoardGraph(db, collectAtlas: true)
      let key = BoardConnectionIndex.normalized
      let current = canvasID

      var plainKeys = Set<String>()
      var qualifiedKeys = Set<String>()
      for raw in [title, BoardInlineMarkdown.plainText(title)] {
        let k = key(raw)
        if !k.isEmpty { plainKeys.insert(k) }
      }
      for card in graph.atlasCards where card.target == documentID {
        for raw in [card.wiki.cardID, card.wiki.title, card.rawTitle] {
          let k = key(raw)
          if !k.isEmpty { plainKeys.insert(k) }
        }
        let boardKey = key(card.wiki.canvasTitle)
        let titleKey = key(card.wiki.title)
        if !boardKey.isEmpty, !titleKey.isEmpty {
          qualifiedKeys.insert(boardKey + "/" + titleKey)
        }
      }
      guard !plainKeys.isEmpty || !qualifiedKeys.isEmpty else { return [] }

      var seen = Set<String>()
      var results: [BoardBacklink] = []
      for card in graph.atlasCards where card.target != documentID {
        let source = card.wiki
        let dedupKey = source.canvasID + ":" + source.cardID
        guard !seen.contains(dedupKey) else { continue }
        for text in [card.body, card.rawTitle] where text.contains("[[") {
          for (query, offset) in BoardInlineMarkdown.wikiMentions(in: text) {
            let parts = query.split(separator: "/", maxSplits: 1)
            let matched: Bool
            if parts.count == 2 {
              let qualified = key(String(parts[0])) + "/" + key(String(parts[1]))
              let targetPart = key(String(parts[1]))
              matched = qualifiedKeys.contains(qualified) || plainKeys.contains(targetPart)
            } else {
              matched = plainKeys.contains(key(query))
            }
            guard matched else { continue }
            seen.insert(dedupKey)
            let excerpt = text.dropFirst(max(0, offset - 40)).prefix(110)
              .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            results.append(.init(
              id: "\(source.canvasID):\(source.cardID):\(offset)",
              sourceCanvasID: source.canvasID,
              sourceCanvasTitle: source.canvasTitle,
              sourceCardID: source.cardID,
              sourceCardTitle: source.title,
              snippet: excerpt,
              isCurrentCanvas: source.canvasID == current
            ))
            break
          }
          if seen.contains(dedupKey) { break }
        }
      }
      return results.sorted { a, b in
        if a.isCurrentCanvas != b.isCurrentCanvas { return a.isCurrentCanvas }
        return false
      }
    }
  }
}
