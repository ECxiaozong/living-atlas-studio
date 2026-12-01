import Foundation
import GRDB
import PDFKit

func pupuJSON<T: Encodable>(_ value: T) throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return String(decoding: try encoder.encode(value), as: UTF8.self)
}

public struct PupuOutline: Codable, Sendable {
  struct Row: Equatable, Codable, Sendable {
    let id, line, fingerprint: String
    var region: String? = nil
  }
  let rows: [Row]
  public var markdown: String { rows.map(\.line).joined(separator: "\n") }

  func delta(from previous: Self) -> String? {
    let old = Dictionary(uniqueKeysWithValues: previous.rows.map { ($0.id, $0) })
    let ids = Set(rows.map(\.id))
    var changes = rows.compactMap { row -> String? in
      guard old[row.id] != row else { return nil }
      return (old[row.id] == nil ? "+ " : "~ ") + row.line + (row.region.map { " [region_id=\($0)]" } ?? "")
    }
    changes += previous.rows.filter { !ids.contains($0.id) }.map { "- " + $0.id }
    return changes.isEmpty ? nil : "[画板增量变更]\n" + changes.joined(separator: "\n")
  }
}

public struct PupuSnapshot: Sendable {
  let store: AtlasStore
  public internal(set) var context: CollaboratorContext
  public let outline: PupuOutline
  let marks: [BoardReviewMark]
  let sketches: [BoardSketchAnnotation]
  let frames: [String: CGRect]

  struct Source: Sendable {
    let target, kind: String
    let questionVersion, anchor: String?
    let length: Int
    let table, diagram, draft: Bool
  }
  let sources: [String: Source]

  // Read the exact immutable version named in the directory. A concurrent edit may
  // change the live placement, but cannot replace the evidence for this turn.
  func hydrated(_ db: Database, ids: Set<String>) throws -> CollaboratorContext {
    var result = context
    for i in result.cards.indices where ids.contains(result.cards[i].id) {
      try Task.checkCancellation()
      var card = result.cards[i]
      guard let source = sources[card.id] else { throw ServiceError.protocolError }
      if !source.draft && !card.version.isEmpty {
        let sql = source.kind == "document" ?
          "SELECT coalesce(markdown_text,plain_text,'') FROM document_version WHERE id=?" :
          "SELECT body_markdown FROM content_version WHERE id=?"
        guard let body = try String.fetchOne(db, sql: sql, arguments: [card.version]) else {
          throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale)
        }
        card.body = body
        if let question = source.questionVersion, question != card.version,
          let original = try String.fetchOne(db, sql: "SELECT body_markdown FROM content_version WHERE id=?", arguments: [question]) {
          card.body = original + "\n\n" + body
        }
      }
      let citations = try AtlasStore.collaboratorQuote(db, target: source.target, version: card.version)
      let quotes = [source.anchor, citations].compactMap { $0 }
      card.quote = quotes.isEmpty ? nil : (quotes.first == quotes.last ? quotes.first : quotes.joined(separator: "\n\n"))
      result.cards[i] = card
    }
    return result
  }

  private struct Relative: Encodable {
    let id, title: String
    init(_ card: CollaboratorContext.Card) { id = card.id; title = card.title }
  }

  func cardText(_ card: CollaboratorContext.Card) throws -> String {
    struct Detail: Encodable {
      let id, title, body: String
      let region_id, region, quote: String?
      let parent: Relative?
      let children: [Relative]
      let tags: [BoardTag]
      let editable: Bool
    }
    let parent = context.cards.first { $0.id == card.parent }
    return try pupuJSON(Detail(id: card.id, title: card.title, body: card.body,
      region_id: card.group, region: card.group.flatMap { context.groups[$0] }, quote: card.quote,
      parent: parent.map(Relative.init), children: context.cards.filter { $0.parent == card.id }.map(Relative.init),
      tags: card.tags, editable: card.editable))
  }

  func focus() throws -> String? {
    if !context.selected.isEmpty {
      let ids = Set(context.selected)
      return try "[聚焦卡片]\n" + context.cards.filter { ids.contains($0.id) }.map { try cardText($0) }.joined(separator: "\n")
    }
    if let group = context.group {
      return "[聚焦分组] \(group)\n" + context.cards.filter { $0.group == group }.map { "\($0.id) \($0.title)" }.joined(separator: "\n")
    }
    return nil
  }
}

extension AtlasStore {
  /// All helpers here borrow db. No public store read is entered from inside this transaction.
  public func pupuSnapshot(selected: Set<String> = [], group: String? = nil,
                           displayedRuns: [String: String] = [:]) throws -> PupuSnapshot {
    try canvasDatabase.read { db in
      try Self.requireCanvas(db, canvasID)
      let entries = try Self.mapEntries(db)
      let groups = try Self.canvasRegions(db, viewID: canvasID)
      let groupsByID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.title) })
      guard selected.isSubset(of: Set(entries.map(\.id))), group.map({ groupsByID[$0] != nil }) ?? true else {
        throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale)
      }
      let graph = try Self.collaboratorGraph(db, entries: entries)
      let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
      // Pinned readers retain their published version. A live draft has no immutable
      // version to reopen, so capture its bytes alongside the catalog metadata.
      let visibleDraft = """
        draft.id IS NOT NULL AND (p.content_id IS NOT NULL OR
          (d.kind='markdown' AND json_extract(md.value_json,'$.pinnedVersion') IS NULL))
        """
      let cursor = try Row.fetchCursor(db, sql: """
        WITH cards AS (SELECT p.id,p.layout_revision,n.kind AS node_kind,
          coalesce(d.title,n.title,nullif(q.title,''),substr(qv.plain_text,1,160),'') AS title,
          coalesce(dv.id,v.id,av.id,qv.id,'') AS version,qv.id AS question_version,
          CASE WHEN av.id IS NOT NULL THEN qv.body_markdown || char(10,10) ELSE '' END ||
            coalesce(CASE WHEN \(visibleDraft) THEN draft.body_text END,
              dv.markdown_text,dv.plain_text,v.body_markdown,av.body_markdown,qv.body_markdown,'') AS body,
          (\(visibleDraft)) AS visible_draft,
          g.id AS shown_run,draft.id IS NOT NULL AS has_draft
          \(Self.organizationSources)
          LEFT JOIN draft ON draft.content_id=p.content_id OR draft.document_id=p.document_id
          WHERE p.view_id=atlas_canvas_id())
        SELECT id,title,version,node_kind,layout_revision,question_version,shown_run,has_draft,
          length(body) AS chars, instr(body,'|')>0 AND
            (instr(body,'---')>0 OR instr(body,'--:')>0) AS has_table,
          instr(lower(body),'```mermaid')>0 AS has_diagram,
          visible_draft, CASE WHEN visible_draft THEN body ELSE '' END AS draft_body FROM cards ORDER BY id
        """, arguments: [try pupuJSON(displayedRuns)])
      var sources = [String: PupuSnapshot.Source]()
      var catalog = [CollaboratorContext.Card]()
      let whole = selected.isEmpty && group == nil
      while let row = try cursor.next() {
        try Task.checkCancellation()
        let id: String = row["id"]
        guard let entry = byID[id] else { continue }
        if let shown = displayedRuns[id], row["shown_run"] as String? != shown {
          throw AtlasStoreError.invalid(CoreL10n.Collaborator.stale)
        }
        let version: String = row["version"]
        sources[id] = .init(target: entry.target, kind: entry.kind, questionVersion: row["question_version"],
          anchor: entry.board?.anchor?.quote, length: row["chars"], table: row["has_table"], diagram: row["has_diagram"],
          draft: row["visible_draft"])
        let editable = entry.board != nil || (!version.isEmpty && !(row["has_draft"] as Bool) &&
          OrganizationObject.mayRewrite(kind: entry.kind, nodeKind: row["node_kind"]))
        catalog.append(.init(id: id, title: row["title"], body: row["draft_body"], version: version,
          group: entry.regionID, parent: graph.parents[id], quote: entry.board?.anchor?.quote,
          tags: entry.board?.tags ?? [], editable: editable, supportsTags: entry.board != nil,
          inScope: whole || selected.contains(id) || (group != nil && group == entry.regionID), layoutRevision: row["layout_revision"]))
      }
      let context = try CollaboratorContext(workspace: workspaceID, canvas: canvasID,
        title: String.fetchOne(db, sql: "SELECT title FROM canvas_view WHERE id=?", arguments: [canvasID]) ?? "",
        selected: selected.sorted(), group: group, groups: groupsByID,
        connections: graph.connections, groupRevisions: Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.revision) }), cards: catalog)
      let cards = Dictionary(uniqueKeysWithValues: context.cards.map { ($0.id, $0) })
      let titles = Dictionary(entries.compactMap { entry in
        cards[entry.id].map { (entry.target, BoardCard(title: $0.title, body: "", ocr: nil)) }
      }, uniquingKeysWith: { first, _ in first })
      let sketches = try BoardMarkdownSpecExporter.sketchAnnotations(sketches: Self.canvasSketches(db),
        entries: entries, regions: groups, cards: titles)
      var frames = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.frame) })
      for entry in entries { frames[entry.id] = CanvasFootprint.displayed(entry) }
      let marks = try Self.boardReviewMarks(db).filter { frames[$0.targetID] != nil }
      let open = Dictionary(grouping: marks.filter { !$0.resolved }, by: \.targetID)
      let stickers = Dictionary(grouping: sketches.sorted { $0.id < $1.id }, by: \.targetCardID)
      let members = Dictionary(grouping: context.cards, by: \.group)
      var rows = [PupuOutline.Row]()
      func append(_ id: String, _ line: String, _ fingerprint: String = "", region: String? = nil) {
        rows.append(.init(id: id, line: line.replacingOccurrences(of: "\n", with: " "), fingerprint: fingerprint, region: region))
      }
      append("canvas/" + canvasID, "# \(context.title) [\(canvasID)]")
      for groupID in groups.map({ Optional($0.id) }) + [nil] {
        if let id = groupID { append("region/" + id, "## \(context.groups[id] ?? "") [region_id=\(id)]") }
        else if members[nil] != nil { append("ungrouped", "## 未分组") }
        for card in members[groupID] ?? [] {
          guard let source = sources[card.id] else { continue }
          let tags = card.tags.map(\.displayName).joined(separator: ",")
          var fields = ["- \(card.id)", card.title, tags, "\(source.length)字",
                        "批注 \(open[card.id]?.count ?? 0)"]
          if source.table { fields.append("表格") }
          if source.diagram { fields.append("Mermaid") }
          fields += (stickers[card.id] ?? []).map { String($0.text.prefix(48)) }
          let version = source.draft ? atlasHash(Data(card.body.utf8)) : card.version
          let fingerprint = try [version, card.parent ?? "", card.quote ?? "", pupuJSON(card.tags)].joined(separator: "\n")
          append(card.id, fields.filter { !$0.isEmpty }.joined(separator: " · "), atlasHash(Data(fingerprint.utf8)), region: card.group ?? "null")
        }
      }
      var snapshot = PupuSnapshot(store: self, context: context, outline: .init(rows: rows), marks: marks, sketches: sketches,
        frames: frames, sources: sources)
      snapshot.context = try snapshot.hydrated(db, ids: selected)
      return snapshot
    }
  }
}

public struct PupuTools: Sendable {
  public struct Result: Sendable {
    public let text: String
    public var cards = [String: String]()
    public var canvasID: String?
    public var edits: [CollaboratorEdit]?
    public var scope: CollaboratorContext?
    public var annotations: PupuStep.Annotations?
    public var document: PupuDocumentStep?
  }
  var store: AtlasStore { snapshot.store }
  let snapshot: PupuSnapshot
  let searchCache: URL?
  private let documents = DocumentSources()

  public init(snapshot: PupuSnapshot, searchCache: URL? = nil) {
    self.snapshot = snapshot; self.searchCache = searchCache
  }

  struct Arguments: Decodable {
    var ids: [String]?
    var query, canvas_id: String?
    var document_id: String?
    var limit, offset, start_page, end_page: Int?
    var unresolved_only: Bool?
  }

  public func preview(_ arguments: String) throws -> Result {
    struct Targets: Decodable {
      struct Operation: Decodable { let target: String? }
      let operations: [Operation]
    }
    guard arguments.utf8.count <= 256_000,
          let targets = try? JSONDecoder().decode(Targets.self, from: Data(arguments.utf8)),
          (1...32).contains(targets.operations.count) else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.invalid) }
    let scope = try store.canvasDatabase.read { try snapshot.hydrated($0, ids: Set(targets.operations.compactMap(\.target))) }
    let edits = try CollaboratorEdit.preview(arguments, in: scope)
    return Result(text: "Preview prepared for user review. No changes applied.", edits: edits, scope: scope)
  }

  public func execute(_ name: String, arguments: String) throws -> Result {
    let invalid = AtlasStoreError.invalid(CoreL10n.Collaborator.invalid)
    guard arguments.utf8.count <= 256_000 else { throw invalid }
    let args = try JSONDecoder().decode(Arguments.self, from: Data(arguments.utf8))
    let canvas = args.canvas_id ?? store.canvasID
    func board() throws -> PupuSnapshot {
      try canvas == store.canvasID ? snapshot : store.canvas(canvas).pupuSnapshot()
    }
    switch name {
    case "list_documents":
      return try Result(text: pupuJSON(listDocuments()))
    case "read_document_pages":
      return try prepareDocument(args).read()
    case "read_cards":
      guard let ids = args.ids, (1...8).contains(ids.count), Set(ids).count == ids.count else {
        return Result(text: "Request 1–8 distinct card IDs per batch.")
      }
      let board = try board()
      let scope = try store.canvas(canvas).canvasDatabase.read { try board.hydrated($0, ids: Set(ids)) }
      var parts = [String](), titles = [String: String]()
      var size = 0
      for id in ids {
        guard let card = scope.cards.first(where: { $0.id == id }) else { throw invalid }
        let record = try board.cardText(card)
        titles[id] = card.title
        if let offset = args.offset {
          // Page the entire record, including long quotations and lists of relatives.
          struct Page: Encodable { let fragment: String; let next_offset: Int? }
          let scalars = record.unicodeScalars
          guard ids.count == 1, offset >= 0,
            let start = scalars.index(scalars.startIndex, offsetBy: offset, limitedBy: scalars.endIndex)
          else { throw invalid }
          let fragment = scalars[start...].prefix(8192)
          let next = fragment.endIndex == scalars.endIndex ? nil : offset + fragment.count
          return try Result(text: pupuJSON(Page(fragment: String(fragment), next_offset: next)), cards: titles, canvasID: canvas)
        }
        size += record.utf8.count + (parts.isEmpty ? 0 : 1)
        guard size <= 65_536 else {
          return Result(text: "Result exceeds 64 KiB. Read one ID per batch. For a long record start with offset=0. Concatenate fragment values and follow next_offset until absent.")
        }
        parts.append(record)
      }
      let text = parts.joined(separator: "\n")
      return Result(text: text, cards: titles, canvasID: canvas)
    case "search_workspace":
      guard let query = args.query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        query.count <= 1024 else { throw invalid }
      let hits = try AtlasSearchIndex(store: store, cacheDirectory: searchCache).matches(query, limit: min(20, max(1, args.limit ?? 6)))
      return try Result(text: pupuJSON(hits.map { ["id": $0.objectID, "version": $0.versionID, "title": $0.title,
        "locator": $0.locator, "kind": $0.kind.rawValue, "excerpt": String($0.preview.prefix(1000))] }))
    case "list_marks_and_sketches":
      let board = try board()
      struct Mark: Encodable { let mark: BoardReviewMark; let targetFrame: CGRect? }
      struct Annotations: Encodable { let marks: [Mark]; let sketches: [BoardSketchAnnotation] }
      let marks = board.marks.filter { args.unresolved_only != true || !$0.resolved }
      let targets = Set(marks.map(\.targetID) + board.sketches.compactMap(\.targetCardID))
      let links = Dictionary(uniqueKeysWithValues: board.context.cards.filter { targets.contains($0.id) }.map { ($0.id, $0.title) })
      return try Result(text: pupuJSON(Annotations(marks: marks.map { Mark(mark: $0, targetFrame: board.frames[$0.targetID]) },
        sketches: board.sketches)), cards: links, canvasID: canvas, annotations: .init(marks: marks.count, stickers: board.sketches.count))
    case "list_canvases":
      return try Result(text: pupuJSON(store.canvasViews().map { ["canvas_id": $0.id, "title": $0.title] }))
    case "read_canvas_outline":
      guard args.canvas_id != nil else { throw invalid }
      return try Result(text: board().outline.markdown)
    case "propose_board_edits":
      return try preview(arguments)
    default: throw invalid
    }
  }
}

public struct PupuDocumentStep: Codable, Sendable {
  public let title: String
  public var pages: ClosedRange<Int>?
}

extension PupuTools {
  private struct DocumentSummary: Encodable {
    let id, title, kind: String
    let on_canvas: Bool
    var total_chars, total_pages: Int?
  }

  // Keep drafts and published bodies in the same precedence order as the readers.
  // Scope placement to the current board, while materials belong to the entire atlas.
  private static let documentsSQL = """
    SELECT d.id,d.title,d.kind,d.current_version_id AS version,
      json_extract(v.source_metadata_json,'$.page_count') AS page_count,
      coalesce(draft.body_text,v.markdown_text,v.plain_text,'') AS body,
      EXISTS(SELECT 1 FROM placement WHERE view_id=atlas_canvas_id() AND document_id=d.id) AS placed
    FROM document d LEFT JOIN document_version v ON v.id=d.current_version_id
    LEFT JOIN draft ON draft.document_id=d.id
    WHERE d.deleted_at IS NULL AND d.kind IN ('pdf','markdown')
    UNION ALL
    SELECT n.id,n.title,'markdown',n.current_version_id,NULL,coalesce(draft.body_text,v.body_markdown,''),
      EXISTS(SELECT 1 FROM placement WHERE view_id=atlas_canvas_id() AND content_id=n.id)
    FROM content_node n LEFT JOIN content_version v ON v.id=n.current_version_id
    LEFT JOIN draft ON draft.content_id=n.id
    WHERE n.deleted_at IS NULL AND (n.kind IN ('idea','note') OR
      (n.kind='question' AND NOT EXISTS(SELECT 1 FROM inquiry_turn WHERE question_node_id=n.id)))
    """

  private func documentTitle(_ row: Row) -> String {
    let title: String = row["title"]
    guard title.isEmpty else { return title }
    return WritingItem(id: row["id"], kind: .markdown, title: title, currentVersionID: row["version"],
      draft: row["body"], editSerial: nil).displayTitle
  }

  private func listDocuments() throws -> [DocumentSummary] {
    let rows = try store.canvasDatabase.read { db in
      let cursor = try Row.fetchCursor(db, sql: Self.documentsSQL)
      var result = [(DocumentSummary, String?)]()
      while let row = try cursor.next() {
        try Task.checkCancellation()
        let kind: String = row["kind"]
        result.append((DocumentSummary(id: row["id"], title: documentTitle(row), kind: kind, on_canvas: row["placed"],
          total_chars: kind == "markdown" ? (row["body"] as String).count : nil, total_pages: row["page_count"]), row["version"]))
      }
      return result
    }
    return try rows.sorted { ($0.0.title, $0.0.id) < ($1.0.title, $1.0.id) }.map { summary, version in
      try Task.checkCancellation()
      var item = summary
      if item.kind == "pdf", item.total_pages == nil, let version {
        // A locked or missing attachment must not hide the other library records.
        item.total_pages = try? store.readablePDF(store.pdfInfo(versionID: version)).pageCount
      }
      return item
    }
  }

  // Each tool set belongs to one turn. A draft edit or PDF replacement during a
  // multi-call read must not splice two different texts together at the cursor.
  private final class DocumentSources: @unchecked Sendable {
    enum Source {
      case pdf(String, AtlasPDF)
      case markdown(String, String)
    }
    private let lock = NSLock()
    private var sources = [String: Source]()

    func source(for id: String, load: () throws -> Source) rethrows -> Source {
      try lock.withLock {
        if let source = sources[id] { return source }
        let source = try load()
        sources[id] = source
        return source
      }
    }
  }

  func prepareDocument(_ args: Arguments) throws -> DocumentRead {
    let invalid = AtlasStoreError.invalid(CoreL10n.Collaborator.invalid)
    guard let id = args.document_id, (args.offset ?? 0) >= 0 else { throw invalid }
    let source = try documents.source(for: id) {
      guard let row = try store.canvasDatabase.read({ db in
        try Row.fetchOne(db, sql: "SELECT * FROM (\(Self.documentsSQL)) WHERE id=?", arguments: [id])
      }) else { throw invalid }
      if row["kind"] as String == "pdf" {
        guard let version: String = row["version"] else { throw invalid }
        return try .pdf(row["title"], store.pdfInfo(versionID: version))
      }
      return .markdown(documentTitle(row), row["body"])
    }
    switch source {
    case let .pdf(title, file):
      guard args.limit == nil else { throw invalid }
      let bytes = try store.verifiedPDFBytes(file)
      let pdf = try AtlasStore.unlockedDocument(PDFDocument(data: bytes),
        password: store.pdfPasswords.password(for: file.sourceSHA256))
      let first = args.start_page ?? 1
      let last = args.end_page ?? pdf.pageCount
      guard (1...pdf.pageCount).contains(first), last >= first else { throw invalid }
      let end = first + min(4, min(last, pdf.pageCount) - first)
      return .pdf(title, pdf, first...end, args.offset ?? 0)
    case let .markdown(title, body):
      guard args.start_page == nil, args.end_page == nil, (args.limit ?? 1) > 0 else { throw invalid }
      return .markdown(title, body, args.offset ?? 0, min(8192, args.limit ?? 8192))
    }
  }

  enum DocumentRead {
    case pdf(String, PDFDocument, ClosedRange<Int>, Int)
    case markdown(String, String, Int, Int)

    var step: PupuDocumentStep {
      switch self {
      case let .pdf(title, _, pages, _): .init(title: title, pages: pages)
      case let .markdown(title, _, _, _): .init(title: title)
      }
    }

    func read() throws -> Result {
      switch self {
      case let .markdown(title, body, offset, limit):
        struct Segment: Encodable {
          let document_title, text: String
          let total_chars: Int
          let next_offset: Int?
        }
        guard let start = body.index(body.startIndex, offsetBy: offset, limitedBy: body.endIndex)
        else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.invalid) }
        let part = body[start...].prefix(limit)
        let next = part.endIndex < body.endIndex ? offset + part.count : nil
        return try Result(text: pupuJSON(Segment(document_title: title, text: String(part), total_chars: body.count,
          next_offset: next)), document: step)
      case let .pdf(title, pdf, range, offset):
        return try readPDF(title, pdf, range, offset)
      }
    }

    private func readPDF(_ title: String, _ pdf: PDFDocument, _ range: ClosedRange<Int>, _ offset: Int) throws -> Result {
      struct Pages: Encodable {
        let document_title: String
        let total_pages: Int
        var pages = [String]()
        var next_page, next_offset: Int?
      }
      let budget = 24 * 1024
      var packet = Pages(document_title: title, total_pages: pdf.pageCount)
      var last = range.lowerBound
      for number in range {
        try Task.checkCancellation()
        guard let page = pdf.page(at: number - 1) else { throw AtlasStoreError.invalid(CoreL10n.Errors.无法解析PDF) }
        let body = page.string ?? ""
        let skip = number == range.lowerBound ? offset : 0
        guard let start = body.index(body.startIndex, offsetBy: skip, limitedBy: body.endIndex)
        else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.invalid) }
        let marker = CoreL10n.Collaborator.pageMarker(number) + "\n"
        let remaining = body[start...]
        var candidate = packet
        candidate.next_page = number < pdf.pageCount ? number + 1 : nil
        if remaining.utf8.count <= budget {
          candidate.pages.append(marker + remaining)
          if try pupuJSON(candidate).utf8.count <= budget {
            packet = candidate
            last = number
            continue
          }
        }
        // Prefer whole pages. Only split a page if it cannot fit by itself.
        if !packet.pages.isEmpty { break }
        packet.next_page = number
        var low = 0, high = remaining.prefix(budget).count
        while low < high {
          let mid = low + (high - low + 1) / 2
          packet.pages = [marker + remaining.prefix(mid)]
          packet.next_offset = skip + mid
          if try pupuJSON(packet).utf8.count <= budget { low = mid } else { high = mid - 1 }
        }
        guard low > 0 else { throw ServiceError.outputBudget }
        packet.pages = [marker + remaining.prefix(low)]
        packet.next_offset = skip + low
        break
      }
      return try Result(text: pupuJSON(packet), document: .init(title: title, pages: range.lowerBound...last))
    }
  }
}
