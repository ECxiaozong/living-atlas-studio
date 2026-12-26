import AtlasIPC
import Foundation

extension AtlasAgentService {
  func syncCommand(_ req: AgentRequest, _ store: AtlasStore, using supplied: GitHubSyncEngine? = nil,
                   vault: any GitHubTokenStore = KeychainGitHubTokenStore()) throws -> AgentValue {
    let p = req.params
    var settings = GitHubSyncConfig.load(from: preferences)
    if req.method == "sync.configure" {
      guard !p.isEmpty else { throw AgentFault.invalid }
      if let repo = p["repo"]?.text {
        settings.repository = repo
        guard settings.normalizedRepository != nil else { throw AgentFault.invalid }
      }
      if let branch = p["branch"]?.text { settings.branch = branch }
      guard settings.validBranch else { throw AgentFault.invalid }
      if let minutes = p["auto-minutes"]?.integer {
        guard minutes == 0 || (2...120).contains(minutes) else { throw AgentFault.invalid }
        settings.autoSyncEnabled = minutes > 0
        if minutes > 0 { settings.autoSyncIntervalMinutes = minutes }
      }
      settings.save(to: preferences)
      preferences.synchronize()
    }
    let config = settings
    if req.method == "sync.status" || req.method == "sync.configure" {
      let saved = GitHubWorkspaceSyncCursor.load(workspaceID: store.workspaceID, from: preferences)
      let cursor = saved?.repository == settings.repositoryKey && saved?.branch == settings.branch ? saved : nil
      return .object(["repo": .string(config.repository), "branch": .string(config.branch),
        "configured": .bool(config.normalizedRepository != nil && config.validBranch),
        "auto_minutes": .count(config.autoSyncEnabled ? config.autoSyncIntervalMinutes : 0),
        "last_sync": .optional(cursor?.lastSyncedAt), "commit": .optional(cursor?.lastCommitSHA)])
    }
    guard config.normalizedRepository != nil, config.validBranch else { throw AgentFault.invalid }
    guard let token = try vault.readToken(), !token.isEmpty else {
      throw AgentFault("SYNC_NOT_CONFIGURED", CoreL10n.Errors.操作未完成)
    }
    let engine = supplied ?? GitHubSyncEngine(defaults: preferences)
    let keep = p["keep"]?.text
    let mode = p["mode"]?.text ?? "sync"
    return try waitForModel {
      if mode == "check" || keep != nil {
        let comparison = try await engine.compare(store, config: config, token: token)
        if mode == "check" { return .object(["status": .string(comparison)]) }
        guard comparison == "conflict" else { throw AgentFault.invalid }
        try self.recheckFlow?()
      }
      if keep == "both" {
        let dir = store.directory.deletingLastPathComponent().appendingPathComponent(store.directory.lastPathComponent + "-remote-" + UUID().uuidString)
        let url = try await engine.pullAsNewWorkspace(remoteWorkspaceID: store.workspaceID, destination: dir,
          config: config, token: token, assignNewWorkspaceID: true)
        return .object(["status": .string("copied"),"path": .string(url.path)])
      }
      let operation: GitHubSyncMode = keep == "local" || mode == "push" ? .forcePush :
        keep == "remote" || mode == "pull" ? .forcePull : .smart
      switch try await engine.sync(store: store, config: config, token: token, mode: operation) {
      case .upToDate(let sha): return .object(["status": .string("up_to_date"), "commit": .string(sha)])
      case .conflict(let conflict):
        return .object(["status": .string("conflict"), "commit": .string(conflict.commitSHA),
          "local_only": try .encoded(conflict.localOnlyBoards), "remote_only": try .encoded(conflict.remoteOnlyBoards)])
      case .pushed(let sha, let uploaded, let skipped, let boards, let warnings):
        return .object(["status": .string("pushed"),"commit": .string(sha), "uploaded": .count(uploaded),
          "skipped": .count(skipped), "boards": .count(boards), "warnings": try .encoded(warnings)])
      case .pulled(let sha, let assets, let url, let title):
        return .object(["status": .string("pulled"),"commit": .string(sha), "downloaded": .count(assets),
          "backup": .string(url.path),"title": .string(title)])
      }
    }
  }
}
