import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  func chatCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    if let input = p["input"]?.text {
      let file = URL(fileURLWithPath: input)
      let namespace = "atlas-local"
      let preview: ChatImportPreview
      if ["txt","json","zip"].contains(file.pathExtension.lowercased()) {
        preview = try ChatArchiveParser.preview(file: file, namespace: namespace)
      } else {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile == true, let count = info.fileSize, count <= ChatExportZIP.maxJSONBytes else { throw AgentFault.invalid }
        preview = try ChatArchiveParser.preview(bytes: Data(contentsOf: file), filename: file.lastPathComponent, namespace: namespace, plain: true)
      }
      let selection = try p["conversations"]?.decoded(Set<String>.self)
      guard selection == nil || p["all"] != .bool(true) else { throw AgentFault.invalid }
      let ids = selection ?? Set(preview.conversations.map(\.id))
      let chosen = preview.conversations.filter { ids.contains($0.id) }
      guard !ids.isEmpty, ids.count == chosen.count else { throw AgentFault.invalid }
      var result: AgentFields = ["sha256": .string(preview.sha256), "filename": .string(preview.filename),
        "diagnostics": try .encoded(preview.diagnostics), "conversations": .list(chosen.map { c in
          .object(["id": .string(c.id), "conversation_id": .string(c.id), "title": .string(c.title),
            "message_count": .count(c.messages.count), "branch_count": .count(c.branchCount),
            "attachment_count": .count(c.attachmentCount), "external_id": .optional(c.externalID)])
        })]
      if req.applying {
        let receipt = try store.saveChatImport(preview, selected: ids)
        result["archive_id"] = .string(receipt.archiveID)
        result["completed"] = try .encoded(receipt.completed)
        result["pending"] = try .encoded(receipt.pending)
        result["diagnostics"] = try .encoded(receipt.diagnostics)
        result["changes"] = .object(["new": .count(receipt.changes.new), "changed": .count(receipt.changes.changed),
          "unchanged": .count(receipt.changes.unchanged)])
      }
      return req.response(result)
    }
    let archives = try store.chatArchives()
    if req.method == "chat.list" {
      return .object(["archives": .list(try archives.map { archive in
        .object(["archive_id": .string(archive.id), "id": .string(archive.id), "filename": .string(archive.filename),
          "sha256": .string(archive.sha256), "status": .string(archive.status), "conversation_ids": try .encoded(archive.selection)])
      })])
    }
    guard let archive = archives.first(where: { $0.id == p["archive"]?.text }) else { throw AgentFault.invalid }
    let selection = p["conversation"]?.text.map { [$0] } ?? archive.selection
    guard Set(selection).isSubset(of: archive.selection) else { throw AgentFault.invalid }
    let messages = try store.chatSources(archiveID: archive.id, selected: Set(selection))
    if req.method == "chat.messages" {
      var rows = [AgentValue]()
      for m in messages {
        var row: AgentFields = ["message_version_id": .string(m.id), "message_id": .string(m.messageID),
          "conversation_id": .string(m.conversationID), "role": .string(m.role), "body": .string(m.body),
          "parent": .optional(m.parent), "external_id": .optional(m.externalID), "timestamp": .optional(m.timestamp)]
        row["parts"] = try .encoded(m.parts)
        if !m.body.isEmpty {
          row["source"] = try .encoded(ChatArchiveExcerpt.capture(m, range: NSRange(location: 0, length: m.body.utf16.count)))
        }
        rows.append(.object(row))
      }
      return .object(["messages": .list(rows)])
    }
    let items: [ChatProjectionItem]
    if p["mode"]?.text == "proposal" || (p["mode"] == nil && p["proposal"] != nil) {
      guard let value = p["proposal"]?.fields?["items"] else { throw AgentFault.invalid }
      items = try value.decoded([ChatProjectionItem].self)
    } else {
      guard p["proposal"] == nil else { throw AgentFault.invalid }
      items = try messages.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { m in
        let source = try ChatArchiveExcerpt.capture(m, range: NSRange(location: 0, length: m.body.utf16.count))
        return ChatProjectionItem(kind: .excerpt, title: m.conversationTitle + " · " + m.role, body: m.body, sources: [source])
      }
    }
    guard !items.isEmpty else { throw AgentFault.invalid }
    let permitted = Set(messages.map(\.id))
    func project(_ db: Database) throws -> AgentValue {
      var ids = [String](), rows = [AgentValue]()
      for index in stride(from: 0, to: items.count, by: 64) {
        let chunk = Array(items[index..<min(index+64, items.count)])
        let plan = try store.proposeChatProjection(db, chunk, permittedVersionIDs: permitted)
        if req.applying {
          _ = try store.applyChatProjection(db, plan.id)
          ids.append(plan.id)
        }
        for change in plan.changes {
          var row: AgentFields = ["title": .string(change.item.title), "sources": try .encoded(change.item.sources)]
          if req.applying {
            row["placement_id"] = .string("map.content." + change.nodeID)
            row["content_id"] = .string(change.nodeID)
            let refs = try String.fetchAll(db, sql: """
              SELECT reference_id FROM node_origin o JOIN content_node n ON n.current_version_id=o.content_version_id
              WHERE n.id=? ORDER BY o.rowid
              """, arguments: [change.nodeID])
            row["references"] = .list(try refs.map { try AtlasStore.sourceDetails(db, id: $0) })
          }
          rows.append(.object(row))
        }
      }
      return req.response(["canvas_id": .string(store.canvasID), "items": .list(rows), "projection_ids": try .encoded(ids)])
    }
    if req.applying { return try mutate(req, store, project) }
    return try store.canvasDatabase.write { db in
      var result = AgentValue.null
      try db.inSavepoint { result = try project(db); return .rollback }
      return result
    }
  }
}
