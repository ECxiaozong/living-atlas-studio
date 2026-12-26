import AtlasIPC
import Foundation
import GRDB
import PDFKit

typealias AgentFields = [String: AgentValue]

extension AgentValue {
  static func optional(_ text: String?) -> Self { text.map(Self.string) ?? .null }
  static func count(_ value: Int) -> Self { .number(Double(value)) }
}

extension AgentRequest {
  var applying: Bool { params["apply"] == .bool(true) }
  func required(_ key: String) throws -> String {
    guard let text = params[key]?.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw AgentFault.invalid }
    return text
  }
  func response(_ fields: AgentFields = [:]) -> AgentValue {
    var result = fields
    result["status"] = .string(applying ? "applied" : "preview")
    return .object(result)
  }
  var hasRange: Bool { ["quote","start","end"].contains { params[$0] != nil } }
  func passage(in source: String) throws -> Range<Int> {
    let size = source.unicodeScalars.count
    if let quote = params["quote"]?.text {
      guard !quote.isEmpty, params["start"] == nil, params["end"] == nil,
        let match = source.range(of: quote, options: .literal),
        source.range(of: quote, options: .literal, range: source.index(after: match.lowerBound)..<source.endIndex) == nil,
        source[match].utf8.elementsEqual(quote.utf8) else { throw AgentFault.invalid }
      let start = source[..<match.lowerBound].unicodeScalars.count
      let end = start + quote.unicodeScalars.count
      guard source.atlasUTF16Range(start: start, end: end) != nil else { throw AgentFault.invalid }
      return start..<end
    }
    if !hasRange && size > 0 { return 0..<size }
    guard let start = params["start"]?.integer, let end = params["end"]?.integer,
      start >= 0, start < end, end <= size, source.atlasUTF16Range(start: start, end: end) != nil
    else { throw AgentFault.invalid }
    return start..<end
  }
}

struct InquirySource {
  var pdf: PDFAnchor?
  var markdown: (version: String, selection: [WritingSelection])?
  var answer: AnswerExcerpt?
  var message: ChatArchiveExcerpt?
  var quote: String {
    pdf?.quote ?? markdown?.selection.map(\.quote).joined(separator: "\n") ?? answer?.quote ?? message?.exact ?? ""
  }
}

extension AtlasStore {
  func documentSource(_ req: AgentRequest, document: String, version: String? = nil, pageIndex: Int? = nil) throws -> InquirySource {
    let (kind, head) = try documentHead(document)
    let vid = version ?? head
    if kind == "pdf" {
      let file = try pdf(versionID: vid)
      guard file.id == document else { throw AgentFault.invalid }
      let doc = try readablePDF(file)
      let number = req.params["page"]?.integer ?? ((pageIndex ?? 0) + 1)
      guard number > 0, let page = doc.page(at: number - 1), let raw = page.string else { throw AgentFault.invalid }
      let range = try req.passage(in: chatLF(raw))
      guard let native = PDFAnchor.utf16Range(raw, start: range.lowerBound, end: range.upperBound),
            let selection = page.selection(for: native) else { throw AgentFault.invalid }
      let anchor = try PDFAnchor.capture(selection, document: doc, versionID: vid)
      guard anchor.segments.first?.start == range.lowerBound, anchor.segments.last?.end == range.upperBound
      else { throw AgentFault.invalid }
      return InquirySource(pdf: anchor)
    }
    guard req.params["page"] == nil else { throw AgentFault.invalid }
    let blocks = try database.read { db in
      try String.fetchAll(db, sql: """
        SELECT plain_text FROM document_block WHERE document_version_id=? AND EXISTS
          (SELECT 1 FROM document_version WHERE id=? AND document_id=?) ORDER BY ordinal
        """, arguments: [vid, vid, document])
    }
    let range = try req.passage(in: blocks.joined(separator: "\n\n"))
    var offset = 0, selection = [WritingSelection]()
    for (index, block) in blocks.enumerated() {
      let count = block.unicodeScalars.count
      let start = max(0, range.lowerBound - offset), end = min(count, range.upperBound - offset)
      if end > start {
        let quote = String(block.unicodeScalars.dropFirst(start).prefix(end - start))
        selection.append(.init(block: index, start: start, end: end, quote: quote))
      }
      offset += count + 2
    }
    guard !selection.isEmpty else { throw AgentFault.invalid }
    return InquirySource(markdown: (vid, selection))
  }

  func documentHead(_ id: String) throws -> (String, String) {
    try database.read { db in
      guard let row = try Row.fetchOne(db, sql: """
        SELECT kind,current_version_id FROM document WHERE id=? AND kind IN ('markdown','pdf') AND deleted_at IS NULL
        """, arguments: [id]), let version: String = row["current_version_id"] else { throw AgentFault.invalid }
      return (row["kind"], version)
    }
  }

  // Read the immutable snapshot, never resolve offsets against today's replacement text.
  static func sourceDetails(_ db: Database, id: String) throws -> AgentValue {
    guard let ref = try Row.fetchOne(db, sql: """
      SELECT s.*,d.id AS document_id,n.id AS content_id,m.message_id,t.id AS turn_id,
        coalesce(d.current_version_id,n.current_version_id,im.current_version_id) AS current_id,
        coalesce(d.deleted_at,n.deleted_at) AS deleted,coalesce(cv.body_markdown,m.body_text) AS original
      FROM reference_snapshot s
      LEFT JOIN document_version dv ON dv.id=s.document_version_id LEFT JOIN document d ON d.id=dv.document_id
      LEFT JOIN content_version cv ON cv.id=s.content_version_id LEFT JOIN content_node n ON n.id=cv.node_id
      LEFT JOIN inquiry_turn t ON t.answer_node_id=n.id
      LEFT JOIN import_message_version m ON m.id=s.message_version_id LEFT JOIN import_message im ON im.id=m.message_id
      WHERE s.id=?
      """, arguments: [id]) else { throw AgentFault.invalid }
    let kind: String = ref["source_kind"]
    let version: String? = ref[kind + "_version_id"]
    let current: String? = ref["current_id"]
    let status = (ref["deleted"] as String?) != nil ? "deleted" : current != nil && version != current ? "historical" : "exact"
    var value: AgentFields = ["reference_id": .string(id), "source_kind": .string(kind), "version_id": .optional(version),
      "anchor_status": .string(status), "exact": .optional(ref["quote_snapshot"])]
    for key in ["document_id","content_id","turn_id","message_id",kind + "_version_id"] { value[key] = .optional(ref[key]) }
    let rows = try Row.fetchAll(db, sql: "SELECT * FROM source_anchor WHERE reference_id=? ORDER BY segment_order", arguments: [id])
    var segments: [AgentValue] = []
    for a in rows {
      var fields: AgentFields = [:]
      for key in ["selector_type","offset_unit","prefix","suffix","text_sha256","document_block_id"] { fields[key] = .optional(a[key]) }
      if let i: Int = a["page_index"] { fields["page"] = .count(i+1); fields["page_index"] = .count(i) }
      if let start: Int = a["start_offset"], let end: Int = a["end_offset"] {
        fields["start"] = .count(start)
        fields["end"] = .count(end)
        var text: String? = ref["original"]
        if let block: String = a["document_block_id"] {
          text = try String.fetchOne(db, sql: "SELECT plain_text FROM document_block WHERE id=?", arguments: [block])
        }
        if let text, end <= text.unicodeScalars.count {
          let scalars = text.unicodeScalars
          fields["exact"] = .string(String(scalars.dropFirst(start).prefix(end-start)))
          if fields["prefix"] == .null { fields["prefix"] = .string(String(scalars.prefix(start).suffix(32))) }
          if fields["suffix"] == .null { fields["suffix"] = .string(String(scalars.dropFirst(end).prefix(32))) }
        }
      }
      if let raw: String = a["geometry_json"], let geometry = try? JSONDecoder().decode(AgentValue.self, from: Data(raw.utf8)) {
        fields["geometry"] = geometry
        if let exact = geometry.fields?["exact"] { fields["exact"] = exact }
      }
      if rows.count == 1 { value.merge(fields) { old, _ in old } }
      segments.append(.object(fields))
    }
    value["segments"] = .list(segments)
    return .object(value)
  }
}
