import AtlasIPC
import AppKit
import GRDB
import PDFKit

extension AtlasAgentService {
  func documentCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    switch req.method {
    case "doc.list":
      let rows = try store.database.read { db in
        try Row.fetchAll(db, sql: """
          SELECT id,kind,title,current_version_id FROM document WHERE kind IN ('pdf','markdown')
          AND deleted_at IS NULL AND source_only=0 AND kind=coalesce(?,kind) ORDER BY rowid DESC
          """, arguments: [p["kind"]?.text])
      }
      return .object(["documents": .list(rows.map {
        .object(["id": .string($0["id"]), "document_id": .string($0["id"]), "kind": .string($0["kind"]),
          "title": .string($0["title"]), "version_id": .optional($0["current_version_id"])])
      })])
    case "doc.create-markdown", "doc.edit-markdown": return try publishMarkdown(req, store)
    case "doc.import-pdf":
      let url = URL(fileURLWithPath: try req.required("file"))
      let title = try AtlasStore.canvasTitle(p["title"]?.text ?? url.lastPathComponent)
      let password = p["password"]?.text
      let place = p["canvas"] != nil || p["x"] != nil || p["y"] != nil
      let doc = try AtlasStore.unlockedDocument(PDFDocument(url: url), password: password)
      var result: AgentFields = ["title": .string(title), "page_count": .count(doc.pageCount), "canvas_id": .string(store.canvasID)]
      guard doc.pageCount > 0 else { throw AgentFault.invalid }
      guard req.applying else { return req.response(result) }
      let origin = try store.agentOrigin(p, region: nil)
      let textPages = (0..<doc.pageCount).filter { doc.page(at: $0)?.string?.isEmpty == false }
      result["text_page_count"] = .count(textPages.count)
      let file = try store.importPDF(at: url, password: password, canvasOrigin: place ? origin : nil,
        deferPlacement: !place, title: title)
      result["id"] = .string(file.id)
      result["document_id"] = .string(file.id)
      result["version_id"] = .string(file.versionID)
      if place { result["placement_id"] = .string("map.document." + file.id) }
      return req.response(result)
    case "doc.remove-annotation":
      let mark = try req.required("annotation-id")
      func remove(_ db: Database) throws -> AgentValue {
        guard try String.fetchOne(db, sql: """
          SELECT a.id FROM annotation a JOIN annotation_version v ON v.id=a.current_version_id
          WHERE a.id=? AND a.deleted_at IS NULL AND v.kind IN ('highlight','underline','text')
          """, arguments: [mark]) != nil else { throw AgentFault.invalid }
        if req.applying {
          try db.execute(sql: "UPDATE annotation SET deleted_at=?,revision=revision+1 WHERE id=?", arguments: [writingDate(),mark])
        }
        return req.response(["annotation_id": .string(mark)])
      }
      return try req.applying ? mutate(req, store, remove) : store.database.read(remove)
    default: break
    }
    let id = try req.required("id")
    let (kind, current) = try store.documentHead(id)
    let version = p["version"]?.text ?? current
    guard let info = try store.database.read({ db in
      try Row.fetchOne(db, sql: """
        SELECT d.title,v.ordinal,v.plain_text FROM document_version v JOIN document d ON d.id=v.document_id
        WHERE v.id=? AND d.id=?
        """, arguments: [version,id])
    }) else { throw AgentFault.invalid }
    var result: AgentFields = ["id": .string(id), "document_id": .string(id), "version_id": .string(version),
      "ordinal": .count(info["ordinal"]), "kind": .string(kind), "title": .string(info["title"])]
    switch req.method {
    case "doc.get":
      if kind == "markdown" {
        guard p["page"] == nil else { throw AgentFault.invalid }
        result["body"] = .string(try store.markdownVersion(version, documentID: id).body)
        result["plain_text"] = .optional(info["plain_text"])
      } else {
        let file = try store.pdf(versionID: version)
        let document = try store.readablePDF(file)
        let page = p["page"]?.integer
        if let page, page < 1 || page > document.pageCount { throw AgentFault.invalid }
        let indices = page.map { [$0-1] } ?? Array(0..<document.pageCount)
        let text = indices.map { chatLF(document.page(at: $0)?.string ?? "") }
        result["pages"] = .list(zip(indices,text).map { .object(["page": .count($0+1), "text": .string($1)]) })
        result["page_count"] = .count(document.pageCount)
        result["body"] = .string(text.joined(separator: "\n"))
        result["sha256"] = .string(file.sourceSHA256)
      }
    case "doc.export":
      guard p["format"]?.text == kind, let choice = try store.exportVersions().first(where: { $0.id == version })
      else { throw AgentFault.invalid }
      let path = try req.required("output")
      try store.exportContent(choice, to: URL(fileURLWithPath: path))
      result["output"] = .string(path)
    case "doc.annotations":
      let marks = try store.textMarks(documentID: id).filter { p["version"] == nil || $0.versionID == version }
      result["annotations"] = .list(try store.database.read { db in
        try marks.map { mark in
          let ink = try String.fetchOne(db, sql: "SELECT json_extract(style_json,'$.ink') FROM annotation_version WHERE id=?",
                                        arguments: [mark.revisionID])
          return .object(["id": .string(mark.id), "annotation_id": .string(mark.id), "version_id": .string(mark.versionID),
            "kind": .string(mark.kind == .text ? "note" : mark.kind.rawValue), "ink": .optional(ink),
            "note": .string(mark.text), "quote": .string(mark.quote), "source": try AtlasStore.sourceDetails(db, id: mark.referenceID)])
        }
      })
    case "doc.annotate":
      let name = try req.required("kind")
      let ink = p["ink"]?.text
      if let ink, AtlasStore.markColor(ink) == nil { throw AgentFault.invalid }
      let note = p["note"]?.text ?? ""
      guard let type = TextMarkKind(rawValue: name == "note" ? "text" : name),
        type != .text || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentFault.invalid }
      let source = try store.documentSource(req, document: id, version: version)
      result["quote"] = .string(source.quote)
      guard req.applying else { return req.response(result) }
      return try mutate(req, store) { db in
        let ref: String
        if let anchor = source.pdf { ref = try AtlasStore.freezePDF(db, anchor: anchor) }
        else if let md = source.markdown { ref = try AtlasStore.insertMarkdownReference(db, versionID: version, selection: md.selection) }
        else { throw AgentFault.invalid }
        let mark = try AtlasStore.addMark(db, reference: ref, kind: type, text: note, ink: ink)
        result["id"] = .string(mark)
        result["annotation_id"] = .string(mark)
        return req.response(result)
      }
    default: throw AgentFault.invalid
    }
    return .object(result)
  }

  private func publishMarkdown(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let body = chatLF(try req.required("body"))
    let existing = try req.params["id"]?.text.map { try store.writing(id: $0) }
    guard existing == nil || (existing?.kind == .markdown && existing?.draft == nil) else { throw AgentFault.invalid }
    let title = try AtlasStore.canvasTitle(req.params["title"]?.text ?? existing?.title ?? "")
    let region = try store.agentRegion(req.params)
    let origin = try store.agentOrigin(req.params, region: region)
    let labels = try writingJSON(CoreL10n.markdownLabels)
    let blocks = try WrittenParser(labels: "var atlasLabels = " + labels + ";").parse(body).map(\.content)
    guard !blocks.isEmpty else { throw AgentFault.invalid }
    var result: AgentFields = ["canvas_id": .string(store.canvasID), "title": .string(title), "blocks": .count(blocks.count)]
    guard req.applying else { return req.response(result) }
    return try mutate(req, store) { db in
      let id = existing?.id ?? writingID(), stamp = writingDate()
      if let existing {
        let live = try AtlasStore.writing(id, db: db)
        guard existing.currentVersionID == live.currentVersionID, live.draft == nil else { throw AgentFault.invalid }
      } else {
        try db.execute(sql: "INSERT INTO document(id,kind,title,created_at) VALUES (?,'markdown',?,?)", arguments: [id,title,stamp])
      }
      try db.execute(sql: """
        INSERT INTO draft(id,owner_kind,document_id,base_document_version_id,edit_serial,body_text,saved_at)
        VALUES (?,'document',?,?,1,?,?)
        """, arguments: [writingID(),id,existing?.currentVersionID,body,stamp])
      let saved = try AtlasStore.publishWriting(AtlasStore.writing(id, db: db), blocks: blocks, db: db, actor: "cli")
      try db.execute(sql: "UPDATE document SET title=? WHERE id=?", arguments: [title,id])
      if existing == nil {
        let placement = "map.document." + id
        try AtlasStore.recordFirstEntrance(db, MapEntry(id: placement, kind: "document", target: id, topic: region?.id,
          x: origin.x, y: origin.y, expanded: true))
        result["placement_id"] = .string(placement)
      }
      result["id"] = .string(id)
      result["document_id"] = .string(id)
      result["version_id"] = .optional(saved.currentVersionID)
      return req.response(result)
    }
  }
}

extension AtlasStore {
  func agentRegion(_ params: AgentFields) throws -> CanvasRegion? {
    try params["region"]?.text.map { key in try canvasDatabase.read { try AgentBoardSelection($0).region(key) } }
  }

  func agentOrigin(_ p: AgentFields, region: CanvasRegion?) throws -> CGPoint {
    var point = CGPoint(x: (region?.frame.minX ?? 0) + 36, y: (region?.frame.minY ?? 0) + 72)
    if case .number(let x) = p["x"] { point.x = x }
    if case .number(let y) = p["y"] { point.y = y }
    guard abs(point.x) < 1e12, abs(point.y) < 1e12 else { throw AgentFault.invalid }
    if p["x"] != nil || p["y"] != nil { return point }
    return try canvasDatabase.read { try Self.branchPlacement($0, source: nil, near: point, size: CanvasFootprint.question) }
  }
}
