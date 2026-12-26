import Foundation
import GRDB

/// The immutable snapshot owns the quote and all page quads. Placements only need a locator.
public struct PDFExcerptSource: Codable, Equatable, Sendable {
  public let documentID, documentVersionID, referenceID: String
  public let pageIndex: Int
}

extension AtlasStore {
  public func createPDFExcerptCard(documentID: String, anchor: PDFAnchor, note: String = "",
    near sourceCardID: String? = nil, at fallbackCenter: CGPoint
  ) throws -> (entry: MapEntry, link: BoardCardLink?, batchID: String) {
    let quote = anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !quote.isEmpty, let page = anchor.segments.first?.pageIndex, page >= 0 else {
      throw AtlasStoreError.invalid(CoreL10n.Errors.此处没有可选文字)
    }
    guard fallbackCenter.x.isFinite, fallbackCenter.y.isFinite else {
      throw AtlasStoreError.invalid(CoreL10n.CardLinks.invalidPosition)
    }
    try validate(anchor)
    return try canvasDatabase.write { db in
      let title = try Self.relationDocumentInfo(db, documentID: documentID, versionID: anchor.versionID, kind: "pdf").title
      let entries = try Self.mapEntries(db)
      let source = entries.first { $0.id == sourceCardID }
      if let source {
        guard source.kind == "document", source.target == documentID,
          source.page.map({ $0.version == anchor.versionID && $0.index == page }) ?? true else {
          throw AtlasStoreError.invalid(CoreL10n.Errors.选中的画布卡片已改变)
        }
      }
      let ref = try Self.freezePDF(db, anchor: anchor)
      var meta = BoardPlacement(presentation: .stickyNote)
      meta.role = .note
      meta.pinnedByUser = true
      meta.pdfExcerptSource = .init(documentID: documentID, documentVersionID: anchor.versionID,
        referenceID: ref, pageIndex: page)
      var body = quote.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
      body += "\n\n" + CoreL10n.Excerpt.source(title, page + 1)
      let comment = note.trimmingCharacters(in: .whitespacesAndNewlines)
      if !comment.isEmpty { body += "\n\n" + comment }
      let size = BoardReadingText(title: title, body: body).size(for: .note, tags: [])
      let obstacles = entries.map { CanvasFootprint.reserved($0) } + Array(try Self.boardRegions(db).values)
      let point = source.map { CanvasFootprint.nearSource(CanvasFootprint.reserved($0), size: size, obstacles: obstacles) }
        ?? CanvasFootprint.available(near: CGPoint(x: fallbackCenter.x - size.width / 2, y: fallbackCenter.y - size.height / 2),
          size: size, obstacles: obstacles, viewport: CGSize(width: 1200, height: 800))
      let (entry, journal) = try Self.prepareManualBoardEntry(db, meta: meta, title: title, body: body, at: point, size: size)
      guard let version = journal.first(where: { $0.table == .content_node })?.after?["current_version_id"] as? String else {
        throw AtlasStoreError.invalid(CoreL10n.CardLinks.missingCard)
      }
      try db.execute(sql: "INSERT INTO node_origin VALUES (?,?,'excerpt')", arguments: [version, ref])
      var edits = journal
      var link: BoardCardLink?
      if let source {
        let destination = CardLinkEndpoint(id: entry.id, target: entry.target, title: title, version: version, isDocument: false)
        let (id, relation) = try Self.newCanvasRelation(db, fromReference: ref, toReference: destination.freeze(db),
          kind: .supports, directed: true, reason: "", actor: "user", directSource: true, entrances: (source.id, entry.id))
        edits.append(relation)
        link = CardLinkEndpoint(id: source.id, target: documentID, title: title, version: anchor.versionID, isDocument: true)
          .link(to: destination, id: id, relation: .supports, note: "")
      }
      let batch = writingID()
      try saveRegionBatch(db, edits, title: CoreL10n.Excerpt.create, id: batch)
      return (entry, link, batch)
    }
  }
}
