import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  func inboxCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let inbox = GlobalInboxStore()
    let p = req.params, id = p["id"]?.text ?? ""
    let title = p["title"]?.text, body = p["body"]?.text
    let tags = try p["tags"]?.decoded([String].self)
    let pinned = try p["pinned"]?.decoded(Bool.self)
    switch req.method {
    case "inbox.list":
      let archived = p["include-archived"] == .bool(true)
      let notes = try inbox.list(query: p["query"]?.text, tag: p["tag"]?.text)
      return .object(["notes": try .encoded(notes.filter { archived || $0.archivedTo == nil })])
    case "inbox.add":
      var images = [GlobalInboxImageAttachment]()
      if let path = p["image"]?.text {
        let url = URL(fileURLWithPath: path)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= 100_000_000 else { throw AgentFault.invalid }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        _ = try BoardImage.decode(data)
        images.append(.init(data: data))
      }
      return try .encoded(inbox.add(title: title, body: body ?? "", manualTags: tags ?? [], images: images, pinned: pinned ?? false))
    case "inbox.edit":
      return try .encoded(inbox.update(id: id, title: title.map { .some($0) }, body: body, manualTags: tags, pinned: pinned))
    case "inbox.delete":
      guard try inbox.delete(id: id) != nil else { throw AgentFault.invalid }
      return .object(["id": .string(id), "deleted": .bool(true)])
    case "inbox.promote":
      let apply = p["apply"] == .bool(true)
      let target = store.canvas(p["canvas"]?.text ?? store.canvasID)
      let region = try target.canvasDatabase.read { db -> String? in
        try AtlasStore.requireCanvas(db, target.canvasID)
        return try p["region"]?.text.map { try AgentBoardSelection(db).region($0).id }
      }
      guard let note = try inbox.list().first(where: { $0.id == id }) else { throw AgentFault.invalid }
      var result: [String: AgentValue] = ["note_id": .string(id), "title": .string(note.cardTitle),
        "canvas_id": .string(target.canvasID), "status": .string("preview")]
      guard apply else { return .object(result) }
      let batch = writingID()
      let sent = try inbox.sendToBoard(noteID: id, into: target, regionID: region, at: CGPoint(x: 400, y: 300), agentBatch: batch)
      let saved = try target.canvasDatabase.read { db in
        try String.fetchOne(db, sql: """
          SELECT o.batch_id FROM change_operation o JOIN change_batch b ON o.batch_id=b.id
          JOIN workspace_settings s ON s.key='agent.undo.'||b.id
          WHERE o.target_kind='placement' AND o.target_id=? AND o.before_json IS NULL
            AND b.status='applied' AND json_extract(s.value_json,'$.kind')='promotion'
          ORDER BY b.rowid DESC LIMIT 1
          """, arguments: [sent.entry.id])
      }
      result["id"] = .string(sent.entry.id)
      result["placement_id"] = .string(sent.entry.id)
      result["status"] = .string(saved == batch ? "applied" : "unchanged")
      result["batch_id"] = saved.map(AgentValue.string) ?? .null
      result["archived_to"] = try .encoded(sent.note.archivedTo)
      if grantID != nil {
        DispatchQueue.main.async {
          NotificationCenter.default.post(name: .atlasAgentCommitted, object: target, userInfo: ["method": req.method])
        }
      }
      return .object(result)
    default: throw AgentFault.invalid
    }
  }
}
