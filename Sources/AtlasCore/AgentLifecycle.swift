import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  // Explicit-project calls must not silently downgrade an applied write to a proposal.
  func enforceProjectGrant(_ req: AgentRequest, _ grant: AtlasAgentGrant) throws {
    let method = req.method
    if req.params["apply"] == .bool(true) || method == "batch.apply" {
      guard grant.apply else { throw AgentFault.denied }
    }
    if method == "batch.rollback" && !grant.rollback { throw AgentFault.denied }
    if req.params["version"] != nil && !grant.history { throw AgentFault.denied }
    if ["board.create", "board.sync", "proposal.submit", "board.submit"].contains(method), !grant.propose {
      throw AgentFault.denied
    }
  }

  func createDestination(_ req: AgentRequest, grant: AtlasAgentGrant, project: URL? = nil) throws -> AgentValue? {
    guard ["workspace.create", "package.import"].contains(req.method) else { return nil }
    guard grant.objects == nil, grant.create, grant.apply else { throw AgentFault.denied }
    let creating = req.method == "workspace.create"
    guard let path = req.params[creating ? "path" : "output"]?.text else { throw AgentFault.invalid }
    let target = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
    if let project, project.path != target.path { throw AgentFault.invalid }
    let id: String
    if creating {
      let fs = FileManager.default
      if fs.fileExists(atPath: target.path), try !fs.contentsOfDirectory(atPath: target.path).isEmpty {
        throw AgentFault.invalid
      }
      let title = try AtlasStore.canvasTitle(req.params["title"]?.text ?? target.lastPathComponent)
      id = try AtlasStore(directory: target, title: title).workspaceID
    } else {
      guard let input = req.params["input"]?.text else { throw AgentFault.invalid }
      id = try AtlasStore.restoreProject(from: URL(fileURLWithPath: input), to: target)
    }
    return .object(["id": .string(id), "workspace_id": .string(id), "path": .string(target.path), "schema_version": .number(1)])
  }

  func lifecycle(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let params = req.params
    if req.method == "app.status" {
      let title = try store.database.read { try String.fetchOne($0, sql: "SELECT title FROM workspace WHERE singleton=1") }
      return .object(["running": .bool(true), "workspace_id": .string(store.workspaceID), "title": .string(title ?? ""),
        "project_dir": .string(store.directory.resolvingSymlinksInPath().standardizedFileURL.path)])
    }
    if let result = try createDestination(req, grant: grant) { return result }
    let apply = params["apply"] == .bool(true)
    switch req.method {
    case "workspace.rename":
      let name = try AtlasStore.canvasTitle(params["title"]?.text ?? "")
      let result = AgentValue.object(["title": .string(name), "workspace_id": .string(store.workspaceID),
        "status": .string(apply ? "applied" : "preview")])
      guard apply else { return result }
      return try mutate(req, store) { db in
        try db.execute(sql: "UPDATE workspace SET title=?,updated_at=? WHERE singleton=1", arguments: [name, writingDate()])
        return result
      }
    case "workspace.trash":
      let action = params["action"]?.text, kind = params["kind"]?.text
      let items = try store.recyclableObjects().filter { kind == nil || $0.kind.rawValue == kind }
      if action == "list" {
        return .object(["items": .list(items.map { .object(["id": .string($0.objectID), "kind": .string($0.kind.rawValue),
          "title": .string($0.title), "deleted": .bool($0.deleted)]) })])
      }
      let matches = items.filter { $0.objectID == params["id"]?.text }
      guard matches.count == 1, let item = matches.first else { throw AgentFault.invalid }
      let result = AgentValue.object(["id": .string(item.objectID), "deleted": .bool(action == "trash"),
        "status": .string(apply ? "applied" : "preview")])
      guard apply else { return result }
      return try mutate(req, store) { db in
        try AtlasStore.setRecycled(db, item, deleted: action == "trash")
        return result
      }
    case "package.export":
      guard let path = params["output"]?.text else { throw AgentFault.invalid }
      let summary = try store.exportProject(to: URL(fileURLWithPath: path))
      return .object(["output": .string(path), "workspace_id": .string(summary.workspaceID), "assets": .number(Double(summary.assets))])
    case "package.verify":
      guard let path = params["input"]?.text else { throw AgentFault.invalid }
      return .object(["valid": .bool(true), "workspace_id": .string(try AtlasStore.verifyPackage(URL(fileURLWithPath: path)))])
    default: throw AgentFault.invalid
    }
  }
}
