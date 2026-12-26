import Foundation
import GRDB
import PDFKit

public enum BoardSynthesisIntent: String, CaseIterable, Identifiable, Sendable {
  case consensus, brief, actions
  public var id: String { rawValue }
  public var relation: MapRelation { self == .consensus ? .compares : .supports }
  public var label: String { title(.init(language: nil)) }

  fileprivate func title(_ text: CoreL10n.Synthesis) -> String {
    switch self {
    case .consensus: text.consensus
    case .brief: text.brief
    case .actions: text.actions
    }
  }
}

public struct BoardSynthesisSource: Equatable, Sendable {
  public let cardID, title, kindLabel, excerpt: String
  public init(cardID: String, title: String, kindLabel: String, excerpt: String) {
    self.cardID = cardID
    self.title = title
    self.kindLabel = kindLabel
    self.excerpt = excerpt
  }
  fileprivate var citation: String { BoardInlineMarkdown.wikiLink(title: title, fallback: cardID) }
}

public enum BoardSynthesisBuilder {
  public static func prepare(profile: ProviderProfile, sources: [BoardSynthesisSource],
                             intent: BoardSynthesisIntent, isChinese: Bool) throws -> PreparedProviderRequest {
    let text = CoreL10n.Synthesis(language: isChinese ? "zh-Hans" : "en")
    let instruction = switch intent {
    case .consensus: text.comparePrompt
    case .brief: text.briefPrompt
    case .actions: text.actionsPrompt
    }
    let packet = sources.prefix(10).map {
      ProviderMaterial.quotation("\($0.citation) · \($0.kindLabel)\n\($0.excerpt.prefix(1600))")
    }
    return try PreparedProviderRequest(profile: profile, question: intent.title(text) + "\n" + instruction,
      materials: packet, maxOutputTokens: 4000, task: .source, synthesisPolicy: text.policy)
  }

  fileprivate static func excerpt(_ raw: String, limit: Int = 1600) -> String {
    let clean = raw.prefix(limit * 4).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard clean.count > limit else { return clean }
    let prefix = clean.prefix(limit - 1)
    if let end = prefix.suffix(48).lastIndex(where: \.isWhitespace) { return String(prefix[..<end]) + "…" }
    return String(prefix) + "…"
  }

  public static func offlineMarkdown(sources: [BoardSynthesisSource], intent: BoardSynthesisIntent,
                                     isChinese: Bool) -> String {
    let text = CoreL10n.Synthesis(language: isChinese ? "zh-Hans" : "en")
    var lines = ["## " + intent.title(text), ""]
    if intent == .consensus {
      // Group exact passages only. Repeated wording alone cannot establish agreement.
      var citations = [String: [String]]()
      for source in sources {
        var seen = Set<String>()
        for part in source.excerpt.components(separatedBy: CharacterSet(charactersIn: "。！？.!?\n")) {
          let claim = part.trimmingCharacters(in: .whitespaces)
          if claim.count >= 6 && claim != text.missing && seen.insert(claim).inserted {
            citations[claim, default: []].append(source.citation)
          }
        }
      }
      let repeated = citations.filter { $0.value.count > 1 }.sorted {
        if $0.value.count != $1.value.count { return $0.value.count > $1.value.count }
        return $0.key < $1.key
      }
      if !repeated.isEmpty {
        lines += ["### " + text.repeated, ""]
        for (claim, links) in repeated.prefix(3) {
          lines.append("- " + excerpt(claim, limit: 160) + " — " + links.joined(separator: " "))
        }
        lines.append("")
      }
      lines += [text.table, "| --- | --- | --- |"]
    }
    for source in sources {
      let quote = excerpt(source.excerpt.isEmpty ? text.missing : source.excerpt, limit: 240)
      switch intent {
      case .consensus:
        let evidence = quote.replacingOccurrences(of: "|", with: "\\|")
        lines.append("| \(source.citation) | \(source.kindLabel) | \(evidence) |")
      case .brief:
        lines += ["### \(source.citation) · \(source.kindLabel)", "", "> " + quote, ""]
      case .actions:
        let tasks = source.excerpt.components(separatedBy: "- [ ] ").dropFirst()
        if tasks.isEmpty {
          lines.append("- [ ] \(text.review) \(source.citation) — \(quote)")
        } else {
          for task in tasks.prefix(3) {
            lines.append("- [ ] " + excerpt(task, limit: 180) + " " + source.citation)
          }
        }
      }
    }
    if intent == .actions {
      lines += ["", "- [ ] " + text.next]
    } else {
      lines += ["", "### " + text.gaps, ""]
      if intent == .consensus { lines.append("- " + text.compare) }
      lines.append("- " + text.gapQuestion)
    }
    return (lines + ["", "> " + text.archive]).joined(separator: "\n")
  }
}

extension AtlasStore {
  public func synthesisSources(for cardIDs: [String], limit: Int = 10) throws -> [BoardSynthesisSource] {
    let ids = Set(cardIDs)
    let shown = try readViewState([String: String].self, key: "map.shown-runs") ?? [:]
    let rows = try canvasDatabase.read { db in
      try Self.mapEntries(db).filter { ids.contains($0.id) }
        .sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }
        .prefix(max(0, min(limit, 10))).map { entry -> (MapEntry, OrganizationObject, WritingItem?) in
          guard let object = try organizationObject(db, entry.id, displayedRunID: shown[entry.id]) else {
            throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
          }
          let draft = object.version.isEmpty ? try Self.writing(entry.target, db: db) : nil
          return (entry, object, draft)
        }
    }
    let text = CoreL10n.Synthesis(language: nil)
    var documents = [String: PDFDocument]()
    return rows.map { entry, object, draft in
      var title = (draft?.displayTitle ?? object.title).trimmingCharacters(in: .whitespacesAndNewlines)
      var body = draft?.draft ?? object.body
      let kind: String
      if object.documentKind == "pdf" {
        kind = "PDF"
        if let page = entry.page { title += " · " + page.caption }
        if documents[object.version] == nil, let file = try? pdf(versionID: object.version) {
          documents[object.version] = try? readablePDF(file)
        }
        if let document = documents[object.version] {
          body = ""
          let start = object.pdfPageIndex ?? 0
          let end = min(document.pageCount, start + (object.pdfPageIndex == nil ? 10 : 1))
          if start >= 0, start < end {
            for index in start..<end {
              body += (document.page(at: index)?.string ?? "") + "\n"
              if body.count >= 1600 { break }
            }
          }
        }
      } else if entry.kind == "turn" {
        kind = text.turn
        if body != title { body = BoardSynthesisBuilder.excerpt(title, limit: 400) + "\n" + body }
      } else if entry.kind == "document" {
        kind = object.documentKind == "markdown" ? "Markdown" : text.document
      } else {
        kind = entry.board?.presentation == .stickyNote ? text.sticky : text.note
      }
      let excerpt = BoardSynthesisBuilder.excerpt(body)
      return BoardSynthesisSource(cardID: entry.id, title: title.isEmpty ? CoreL10n.CardLinks.untitled : title,
        kindLabel: kind, excerpt: excerpt.isEmpty ? text.missing : excerpt)
    }
  }

  @discardableResult
  public func createSynthesisCard(sourceIDs: [String], intent: BoardSynthesisIntent, title: String,
                                  body: String, at point: CGPoint? = nil,
                                  measuredHeights: [String: Double] = [:]) throws -> MapEntry {
    let ids = Set(sourceIDs)
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard ids.count >= 2, !name.isEmpty, name.count <= 240, body.utf8.count <= 1_048_576,
      point?.x.isFinite != false, point?.y.isFinite != false else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.选中的分组或卡片已改变)
    }
    return try canvasDatabase.write { db in
      let cards = try Self.mapEntries(db)
      let selected = cards.filter { ids.contains($0.id) }
      guard selected.count == ids.count else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard) }
      // Natural-height answers may extend below the persisted default reader size.
      func footprint(_ card: MapEntry) -> CGRect {
        CanvasFootprint.reserved(card, measuredHeight: measuredHeights[card.id].map { CGFloat($0) })
      }
      let bounds = selected.reduce(CGRect.null) { $0.union(footprint($1)) }
      let start = CGPoint(x: max(bounds.maxX + CanvasFootprint.columnGap, point?.x ?? bounds.maxX),
                          y: point?.y ?? bounds.minY)
      let obstacles = cards.map(footprint) + (try Self.canvasRegions(db, viewID: CanvasScope.id)).map(\.frame)
      let frame = CanvasFootprint.belowObstacles(CGRect(origin: start, size: CGSize(width: 460, height: 340)),
                                                  obstacles: obstacles)
      var meta = BoardPlacement(presentation: .standard)
      meta.role = .note
      meta.pinnedByUser = true
      let batch = writingID()
      let (entry, edits) = try Self.prepareManualBoardEntry(db, meta: meta, title: name, body: body,
        at: frame.origin, size: frame.size)
      let marker = try BoardSpatialLayout.setting(db, key: "board.synthesis." + entry.id, value: writingJSON(batch))
      try saveRegionBatch(db, edits + marker, title: intent.label, id: batch) {
        let shown = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?",
          arguments: ["view." + CanvasScope.key("map.shown-runs")]) ?? "{}"
        let endpoints = try Self.cardLinkEndpoints(db)
        guard let result = endpoints[entry.id] else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard) }
        let destination = try result.freeze(db)
        return try selected.map { source in
          // Resolve pinned versions with the same joins as the excerpts.
          guard let endpoint = endpoints[source.id] else { throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard) }
          let version = try String.fetchOne(db, sql: """
            SELECT coalesce(dv.id,v.id,av.id,qv.id) \(Self.organizationSources)
            WHERE p.id=? AND p.view_id=atlas_canvas_id()
            """, arguments: [shown, source.id]) ?? Self.synthesisDraftVersion(db, entry: source)
          let pinned = CardLinkEndpoint(id: source.id, target: source.target, title: endpoint.title,
            version: version, isDocument: endpoint.isDocument)
          return try Self.newCanvasRelation(db, fromReference: pinned.freeze(db), toReference: destination,
            kind: intent.relation, directed: intent.relation.directed, reason: "", actor: "user",
            entrances: (source.id, entry.id)).1
        }
      }
      return entry
    }
  }

  /// A reference requires immutable evidence, even before the first publication.
  /// Keep the draft and current head untouched. Reuse the snapshot on repeat synthesis.
  private static func synthesisDraftVersion(_ db: Database, entry: MapEntry) throws -> String {
    let item = try writing(entry.target, db: db)
    guard item.currentVersionID == nil, let draft = item.draft else {
      throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
    }
    let hash = atlasHash(Data(draft.utf8))
    let document = item.kind == .markdown
    let lookup = document
      ? "SELECT id FROM document_version WHERE document_id=? AND text_sha256=? AND markdown_text=?"
      : "SELECT id FROM content_version WHERE node_id=? AND body_sha256=? AND body_markdown=?"
    if let existing = try String.fetchOne(db, sql: lookup, arguments: [item.id, hash, draft]) { return existing }
    let version = writingID()
    let sql = document ? """
      INSERT INTO document_version(id,document_id,ordinal,markdown_text,plain_text,text_sha256,created_at)
      VALUES (?,?,1+coalesce((SELECT max(ordinal) FROM document_version WHERE document_id=?),0),?,?,?,?)
      """ : """
      INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,created_at,origin_kind,actor_kind)
      VALUES (?,?,1+coalesce((SELECT max(ordinal) FROM content_version WHERE node_id=?),0),?,?,?,?,'user','user')
      """
    try db.execute(sql: sql, arguments: [version, item.id, item.id, draft, draft, hash, writingDate()])
    return version
  }

  /// Stream previews are transient. Append one immutable final version to the creation
  /// batch, provided the user has neither removed the card nor edited its text.
  public func updateSynthesisCardBody(cardID: String, body: String) throws {
    try canvasDatabase.write { db in
      guard body.utf8.count <= 1_048_576, let row = try Row.fetchOne(db, sql: """
        SELECT n.id,n.title,o.batch_id FROM placement p JOIN content_node n ON n.id=p.content_id
        JOIN workspace_settings w ON w.key='board.synthesis.'||p.id
        JOIN change_operation o ON o.batch_id=json_extract(w.value_json,'$')
          AND o.target_kind='content_node' AND o.target_id=n.id
        WHERE p.view_id=atlas_canvas_id() AND p.id=? AND n.deleted_at IS NULL
          AND json_extract(o.after_json,'$.current_version_id')=n.current_version_id
        """, arguments: [cardID]) else { throw AtlasStoreError.invalid(CoreL10n.Errors.相关内容已变更) }
      let edit = try Self.boardContentEdit(db, id: row["id"], title: row["title"], body: body, actor: "ai")
      try appendCanvasOperations(db, [edit], to: row["batch_id"])
    }
  }
}
