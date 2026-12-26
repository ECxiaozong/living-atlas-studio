import Darwin
import Foundation
import GRDB

public enum GitHubSyncMode: Sendable { case smart, forcePush, forcePull }

public struct GitHubSyncConflict: Equatable, Sendable {
  public struct LocalSummary: Equatable, Sendable {
    public let title, deviceName: String
    public let databaseBytes, assetCount: Int
    public let boards: [GitHubSyncManifest.Board]
  }

  public let local: LocalSummary
  public let workspaceID, localDBSHA256, commitSHA: String
  public let remote: GitHubSyncManifest

  public var localOnlyBoards: [String] {
    let remoteIDs = Set(remote.boards.map(\.id))
    return local.boards.filter { !remoteIDs.contains($0.id) }.map(\.title)
  }

  public var remoteOnlyBoards: [String] {
    let localIDs = Set(local.boards.map(\.id))
    return remote.boards.filter { !localIDs.contains($0.id) }.map(\.title)
  }

  public var sharedBoardCount: Int {
    Set(local.boards.map(\.id)).intersection(remote.boards.map(\.id)).count
  }
}

public enum GitHubSyncOutcome: Equatable, Sendable {
  case upToDate(commitSHA: String)
  case pushed(commitSHA: String, uploadedAssets: Int, skippedAssets: Int, exportedBoards: Int, warnings: [String])
  case pulled(commitSHA: String, downloadedAssets: Int, backupURL: URL, remoteTitle: String)
  case conflict(GitHubSyncConflict)
}

private actor ActiveSyncs {
  static let shared = ActiveSyncs()
  private var ids = Set<String>()

  func perform<T>(_ id: String, operation: () async throws -> T) async throws -> T {
    guard ids.insert(id).inserted else { throw GitHubSyncError.busy }
    defer { ids.remove(id) }
    return try await operation()
  }
}

public final class GitHubSyncEngine: Sendable {
  let session: URLSession
  let apiBaseURL: URL
  private let backupRootDirectory: URL
  // UserDefaults permits concurrent reads and writes. A cursor is stored as a single encoded value.
  private struct Preferences: @unchecked Sendable { let defaults: UserDefaults }
  private let preferences: Preferences
  private let deviceName: String
  private var fm: FileManager { .default }
  public typealias Progress = @Sendable (String) -> Void

  public init(session: URLSession = .shared, apiBaseURL: URL = URL(string: "https://api.github.com")!,
              backupRootDirectory: URL? = nil, defaults: UserDefaults = .standard,
              deviceName: String = Host.current().localizedName ?? "Mac") {
    self.session = session
    self.apiBaseURL = apiBaseURL
    self.backupRootDirectory = backupRootDirectory ?? URL.applicationSupportDirectory
      .appendingPathComponent("LivingAtlas/SyncBackups", isDirectory: true)
    self.preferences = .init(defaults: defaults)
    self.deviceName = deviceName
  }

  public func verifyConnection(config: GitHubSyncConfig, token: String) async throws -> GitHubConnectionInfo {
    try await GitHubAPI(engine: self, config: config, token: token).verify()
  }

  public func createPrivateRepository(name: String, description: String, token: String) async throws -> GitHubConnectionInfo {
    try await GitHubAPI(engine: self, config: .init(repository: "user/" + name), token: token)
      .create(name: name, description: description)
  }

  public func listRecentCommits(config: GitHubSyncConfig, token: String, limit: Int = 8) async throws -> [GitHubSyncCommit] {
    try await GitHubAPI(engine: self, config: config, token: token).commits(limit: limit)
  }

  public func listRemoteWorkspaces(config: GitHubSyncConfig, token: String) async throws -> [GitHubRemoteWorkspaceSummary] {
    let api = try GitHubAPI(engine: self, config: config, token: token)
    guard let head = try await api.head() else { return [] }
    var summaries = [(date: Date, summary: GitHubRemoteWorkspaceSummary)]()
    for path in head.files.keys {
      let parts = path.components(separatedBy: "/")
      guard parts.count == 3, parts.first == "workspaces", parts.last == "sync-manifest.json",
        let m = try await api.manifest(id: parts[1], at: head), let date = packageDate(m.synced_at) else { continue }
      summaries.append((date, .init(id: m.workspace_id, title: m.title, deviceName: m.device_name,
        syncedAt: m.synced_at, assetCount: m.assets.count, boardCount: m.boards.count)))
    }
    return summaries.sorted { ($0.date, $0.summary.id) > ($1.date, $1.summary.id) }.map(\.summary)
  }

  private func staging(in parent: URL) throws -> URL {
    let folder = parent.appendingPathComponent(".atlas-sync-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return folder
  }

  private func saveCursor(_ id: String, config: GitHubSyncConfig, commit: String, local: String, remote: GitHubSyncManifest) {
    GitHubWorkspaceSyncCursor(repository: config.repositoryKey!, branch: config.branch, lastCommitSHA: commit,
      lastLocalDBSHA256: local, lastRemoteDBSHA256: remote.database.sha256, lastSyncedAt: Date().ISO8601Format(),
      lastDeviceName: remote.device_name).save(workspaceID: id, to: preferences.defaults)
  }

  /// Compare with the same snapshot and cursor as smart sync without bootstrapping or advancing either side.
  func compare(_ store: AtlasStore, config: GitHubSyncConfig, token: String) async throws -> String {
    let api = try GitHubAPI(engine: self, config: config, token: token)
    let id = store.workspaceID
    guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw GitHubSyncError.invalidData }
    guard let head = try await api.head(), let remote = try await api.manifest(id: id, at: head) else { return "local_only" }
    let folder = try staging(in: fm.temporaryDirectory)
    defer { try? fm.removeItem(at: folder) }
    let local = try GitHubLocalSnapshot(store: store, folder: folder)
    if local.digest == remote.database.sha256 { return "up_to_date" }
    guard let cursor = GitHubWorkspaceSyncCursor.load(workspaceID: id, from: preferences.defaults),
          cursor.repository == config.repositoryKey, cursor.branch == config.branch else { return "conflict" }
    switch (local.digest != cursor.lastLocalDBSHA256, remote.database.sha256 != cursor.lastRemoteDBSHA256) {
    case (false,false): return "up_to_date"
    case (true,false): return "local_changed"
    case (false,true): return "remote_changed"
    case (true,true): return "conflict"
    }
  }

  public func sync(store: AtlasStore, config: GitHubSyncConfig, token: String, mode: GitHubSyncMode = .smart,
                   progress: @escaping Progress = { _ in }) async throws -> GitHubSyncOutcome {
    let api = try GitHubAPI(engine: self, config: config, token: token)
    guard UUID(uuidString: store.workspaceID)?.uuidString.lowercased() == store.workspaceID else { throw GitHubSyncError.invalidData }
    return try await ActiveSyncs.shared.perform(store.workspaceID) {
      let folder = try self.staging(in: self.fm.temporaryDirectory)
      defer { try? self.fm.removeItem(at: folder) }
      progress(CoreL10n.GitHubSync.snapshot)
      let local = try GitHubLocalSnapshot(store: store, folder: folder)
      progress(CoreL10n.GitHubSync.compare)
      let head: GitHubHead
      if let existing = try await api.head() { head = existing }
      else {
        guard mode != .forcePull else { throw GitHubSyncError.remoteWorkspaceMissing }
        head = try await api.bootstrap()
      }

      let id = store.workspaceID
      if let remote = try await api.manifest(id: id, at: head) {
        let cursor = GitHubWorkspaceSyncCursor.load(workspaceID: id, from: self.preferences.defaults)
        let sameBranch = cursor?.repository == config.repositoryKey && cursor?.branch == config.branch
        let localChanged = !sameBranch || cursor?.lastLocalDBSHA256 != local.digest
        let remoteChanged = !sameBranch || cursor?.lastRemoteDBSHA256 != remote.database.sha256
        if mode == .smart {
          if local.digest == remote.database.sha256 || (!localChanged && !remoteChanged) {
            self.saveCursor(id, config: config, commit: head.commit, local: local.digest, remote: remote)
            return .upToDate(commitSHA: head.commit)
          }
          if localChanged && remoteChanged {
            let summary = GitHubSyncConflict.LocalSummary(title: local.title, deviceName: self.deviceName,
              databaseBytes: local.bytes, assetCount: local.assets.count, boards: try local.boardInventory())
            return .conflict(.init(local: summary, workspaceID: id, localDBSHA256: local.digest, commitSHA: head.commit, remote: remote))
          }
        }
        if mode == .forcePull || (mode == .smart && remoteChanged) {
          let stage = try self.staging(in: folder)
          progress(CoreL10n.GitHubSync.download)
          let missing = try await self.download(remote, from: api, head: head, to: stage, existing: store.directory)
          progress(CoreL10n.GitHubSync.backup)
          let backup = try self.replace(store: store, local: local, with: stage, missing: missing)
          self.saveCursor(id, config: config, commit: head.commit, local: backup.digest, remote: remote)
          return .pulled(commitSHA: head.commit, downloadedAssets: missing.count, backupURL: backup.url, remoteTitle: remote.title)
        }
      } else if mode == .forcePull { throw GitHubSyncError.remoteWorkspaceMissing }
      progress(CoreL10n.GitHubSync.upload)
      return try await self.push(local, store: store, config: config, api: api, head: head)
    }
  }

  private func push(_ local: GitHubLocalSnapshot, store: AtlasStore, config: GitHubSyncConfig,
                    api: GitHubAPI, head: GitHubHead) async throws -> GitHubSyncOutcome {
    let prefix = "workspaces/\(store.workspaceID)/"
    var changes = [[String: Any]]()
    func add(_ path: String, sha: Any) {
      changes.append(["path": path, "mode": "100644", "type": "blob", "sha": sha])
    }
    if head.files["README.md"] == nil {
      add("README.md", sha: try await api.upload(Data(("# Living Atlas\n\n" + CoreL10n.GitHubSync.readme + "\n").utf8)))
    }
    var uploaded = 0, skipped = 0
    var warnings = [String]()
    for asset in local.assets {
      let path = prefix + asset.path
      if head.files[path] != nil { skipped += 1; continue }
      if asset.bytes > 45 * 1024 * 1024 {
        skipped += 1
        warnings.append(CoreL10n.GitHubSync.largeAsset(asset.path))
        continue
      }
      let file = try syncAssetURL(asset, in: store.directory)
      _ = try verifiedFile(file, expected: asset.file)
      let bytes = try Data(contentsOf: file)
      guard atlasHash(bytes) == asset.sha256 else { throw GitHubSyncError.invalidData }
      add(path, sha: try await api.upload(bytes))
      uploaded += 1
    }

    let gzip = try Data(contentsOf: local.gzipURL, options: .mappedIfSafe)
    add(prefix + "workspace.sqlite.gz", sha: try await api.upload(gzip))
    var boards = [GitHubSyncManifest.Board]()
    if config.exportMarkdownBoards {
      // Render from the exact revision already compressed, independently of ongoing edits.
      let snapshot = try AtlasStore(directory: local.url.deletingLastPathComponent())
      for (index, board) in try snapshot.allBoardSummaries().enumerated() {
        let item = GitHubSyncManifest.Board(board, index: index)
        let canvas = snapshot.canvas(board.canvas_id ?? snapshot.canvasID)
        let rendered = try BoardMarkdownSpecExporter.render(store: canvas, board: board)
        add(prefix + item.file, sha: try await api.upload(Data(rendered.markdown.utf8)))
        boards.append(item)
      }
    }
    let exported = Set(boards.map { prefix + $0.file })
    for path in head.files.keys where path.hasPrefix(prefix + "boards/") && path.hasSuffix(".md") && !exported.contains(path) {
      add(path, sha: NSNull())
    }
    let manifest = GitHubSyncManifest(format_version: "1.0", schema_version: 1, workspace_id: store.workspaceID,
      title: local.title, device_name: deviceName, synced_at: Date().ISO8601Format(),
      producer_app_version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.9.1-dev",
      database: .init(path: "workspace.sqlite.gz", sha256: local.digest, gzip_sha256: atlasHash(gzip),
                      bytes: local.bytes, gzip_bytes: gzip.count), assets: local.assets, boards: boards)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    add(prefix + "sync-manifest.json", sha: try await api.upload(encoder.encode(manifest)))
    let commit = try await api.publish(changes, from: head, message: CoreL10n.GitHubSync.commit(local.title))
    saveCursor(store.workspaceID, config: config, commit: commit, local: local.digest, remote: manifest)
    return .pushed(commitSHA: commit, uploadedAssets: uploaded, skippedAssets: skipped, exportedBoards: boards.count, warnings: warnings)
  }

  private func download(_ manifest: GitHubSyncManifest, from api: GitHubAPI, head: GitHubHead,
                        to stage: URL, existing: URL?) async throws -> [GitHubSyncManifest.Asset] {
    let prefix = "workspaces/\(manifest.workspace_id)/"
    let db = manifest.database
    var missing = [GitHubSyncManifest.Asset]()
    for asset in manifest.assets {
      if let existing {
        let file = try syncAssetURL(asset, in: existing)
        if fm.fileExists(atPath: file.path) { _ = try verifiedFile(file, expected: asset.file); continue }
      }
      missing.append(asset)
    }
    try checkRecoverySpace(in: stage, databaseBytes: db.bytes, assetBytes: missing.map(\.bytes))
    let gzip = try await api.blob(prefix + db.path, at: head)
    guard gzip.count == db.gzip_bytes, atlasHash(gzip) == db.gzip_sha256 else { throw GitHubSyncError.invalidData }
    let url = stage.appendingPathComponent("workspace.sqlite")
    guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try GitHubGzip.transform(gzip, compress: false, limit: db.bytes) { try handle.write(contentsOf: Data(buffer: $0)) }
    try handle.synchronize()
    _ = try verifiedFile(url, expected: .init(path: "workspace.sqlite", sha256: db.sha256, bytes: db.bytes))
    try validateRecoveredDatabase(url: url, workspaceID: manifest.workspace_id, assets: manifest.assets.map(\.file))
    // Treat remote snapshots as untrusted even when produced by another client.
    let queue = try DatabaseQueue(path: url.path)
    try await queue.write { try removeLocalAuthorizations($0) }
    try queue.close()
    for asset in missing {
      let bytes = try await api.blob(prefix + asset.path, at: head)
      guard bytes.count == asset.bytes, atlasHash(bytes) == asset.sha256 else { throw GitHubSyncError.invalidData }
      let target = stage.appendingPathComponent(asset.path)
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try bytes.write(to: target, options: .atomic)
    }
    return missing
  }

  private func replace(store: AtlasStore, local: GitHubLocalSnapshot, with stage: URL,
                       missing: [GitHubSyncManifest.Asset]) throws -> (url: URL, digest: String) {
    store.recoveryLock.lock()
    defer { store.recoveryLock.unlock() }
    guard store.database.inDatabase({ $0.totalChangesCount }) == local.changeCount else { throw GitHubSyncError.localChanged }
    try fm.createDirectory(at: backupRootDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let backup = backupRootDirectory.appendingPathComponent("\(store.workspaceID)-\(UUID().uuidString).latlas")
    try store.exportProject(to: backup)
    var config = Configuration()
    config.readonly = true
    let pulled = try DatabaseQueue(path: stage.appendingPathComponent("workspace.sqlite").path, configuration: config)
    let digest = try cleanDigest(of: pulled, parent: stage)
    // Both queues are exclusively borrowed without transactions. Check the write counter and
    // perform SQLite backup on the same destination connection so edits cannot slip between them.
    try pulled.inDatabase { source in
      try store.database.inDatabase { dest in
        guard dest.totalChangesCount == local.changeCount else { throw GitHubSyncError.localChanged }
        for asset in missing {
          let target = try syncAssetURL(asset, in: store.directory)
          try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
          let staged = stage.appendingPathComponent(asset.path)
          try withTemporarySibling(target) { folder in
            let file = folder.appendingPathComponent(asset.sha256)
            try fm.copyItem(at: staged, to: file)
            if fm.fileExists(atPath: target.path) { _ = try verifiedFile(target, expected: asset.file) }
            else { try publishFile(file, to: target, replacing: false) }
          }
        }
        try source.backup(to: dest)
      }
    }
    try AtlasSearchIndex(store: store).rebuild()
    return (backup, digest)
  }

  private func cleanDigest(of queue: DatabaseQueue, parent: URL) throws -> String {
    let folder = try staging(in: parent)
    defer { try? fm.removeItem(at: folder) }
    let url = folder.appendingPathComponent("workspace.sqlite")
    let clean = try cleanDatabaseSnapshot(of: queue, at: url)
    try clean.close()
    return try verifiedFile(url).sha256
  }

  public func pullAsNewWorkspace(remoteWorkspaceID id: String, destination: URL, config: GitHubSyncConfig,
                                 token: String, assignNewWorkspaceID: Bool = false,
                                 progress: @escaping Progress = { _ in }) async throws -> URL {
    let api = try GitHubAPI(engine: self, config: config, token: token)
    guard UUID(uuidString: id)?.uuidString.lowercased() == id else { throw GitHubSyncError.invalidData }
    return try await ActiveSyncs.shared.perform(id) {
      guard !self.fm.fileExists(atPath: destination.path) else { throw AtlasStoreError.invalid(CoreL10n.Errors.恢复目标已存在) }
      guard let head = try await api.head(), let manifest = try await api.manifest(id: id, at: head)
      else { throw GitHubSyncError.remoteWorkspaceMissing }
      let stage = try self.staging(in: destination.deletingLastPathComponent())
      defer { try? self.fm.removeItem(at: stage) }
      progress(CoreL10n.GitHubSync.download)
      _ = try await self.download(manifest, from: api, head: head, to: stage, existing: nil)
      let url = stage.appendingPathComponent("workspace.sqlite")
      let localID = assignNewWorkspaceID ? UUID().uuidString.lowercased() : id
      if assignNewWorkspaceID {
        let queue = try DatabaseQueue(path: url.path)
        try await queue.write { try assignRecoveredIdentity($0, id: localID, originID: id) }
        try queue.close()
      }
      let cache = try AtlasSearchIndex.cacheDirectory(for: destination, workspaceID: localID)
      let cacheExisted = self.fm.fileExists(atPath: cache.path)
      var published = false
      defer { if !published && !cacheExisted { try? self.fm.removeItem(at: cache) } }
      let recovered = try AtlasStore(directory: stage)
      try AtlasSearchIndex(store: recovered, cacheDirectory: cache).rebuild()
      let digest = try self.cleanDigest(of: recovered.database, parent: stage)
      try recovered.database.close()
      try syncFile(url)
      guard Darwin.renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
        throw POSIXError(.init(rawValue: errno) ?? .EIO)
      }
      published = true
      self.saveCursor(localID, config: config, commit: head.commit, local: digest, remote: manifest)
      return destination
    }
  }
}
