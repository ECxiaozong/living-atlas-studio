import Foundation
import AtlasIPC
import GRDB
import Testing
@testable import AtlasCore

/// The mock keeps immutable Git objects separately from the published branch, like GitHub.
private final class MockGitHub {
  typealias JSON = [String: Any]
  let id = UUID().uuidString.lowercased()
  let token = UUID().uuidString
  var base: URL { URL(string: "https://\(id).invalid")! }
  var head: String?
  var files: [String: String] { head.flatMap { commits[$0] }.flatMap { trees[$0] } ?? [:] }
  var blobs = [String: Data]()
  var trees = [String: [String: String]]()
  var commits = [String: String]()
  var parents = [String: String]()
  var history = [String]()
  var truncateRecursiveTree = false
  var updates = 0
  var failNext: Int?
  var interceptDownload: (() throws -> Void)?
  private let lock = NSLock()

  func response(_ request: URLRequest) throws -> (Int, Any) {
    try lock.withLock { try route(request) }
  }

  private func route(_ request: URLRequest) throws -> (Int, Any) {
    let url = try #require(request.url)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "LivingAtlas-GitHubSync/1.0")
    if let failNext { self.failNext = nil; return (failNext, [:]) }
    let path = url.path.replacingOccurrences(of: "/repos/owner/repo", with: "")
    let repo: JSON = ["full_name": "owner/repo", "private": true, "default_branch": "main",
      "owner": ["login": "owner"], "html_url": "https://github.com/owner/repo"]
    var body = JSON()
    var bytes = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      defer { stream.close() }
      var buffer = [UInt8](repeating: 0, count: 8192)
      while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        guard count >= 0 else { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
        if count == 0 { break }
        bytes.append(contentsOf: buffer.prefix(count))
      }
    }
    if !bytes.isEmpty { body = try #require(JSONSerialization.jsonObject(with: bytes) as? JSON) }
    let sha = UUID().uuidString.lowercased()
    switch (request.httpMethod, path) {
    case ("GET", "/user"): return (200, ["login": "owner"])
    case ("GET", ""): return (200, repo)
    case ("POST", "/user/repos"):
      #expect(body["private"] as? Bool == true && body["auto_init"] as? Bool == true)
      #expect(body["name"] as? String == "repo")
      return (201, repo)
    case ("GET", "/git/ref/heads/main"):
      guard let head else { return (409, [:]) }
      return (200, ["object": ["sha": head]])
    case ("PUT", "/contents/README.md"):
      #expect(head == nil && body["branch"] as? String == "main")
      let content = try #require(body["content"] as? String)
      let bytes = try #require(Data(base64Encoded: content))
      let key = atlasHash(bytes)
      blobs[key] = bytes
      trees[sha] = ["README.md": key]
      commits[sha] = sha
      head = sha
      history = [sha]
      return (201, [:])
    case ("POST", "/git/blobs"):
      let content = try #require(body["content"] as? String)
      let bytes = try #require(Data(base64Encoded: content))
      #expect(body["encoding"] as? String == "base64")
      let key = atlasHash(bytes)
      blobs[key] = bytes
      return (201, ["sha": key])
    case ("POST", "/git/trees"):
      let baseTree = try #require(body["base_tree"] as? String)
      var files = try #require(trees[baseTree])
      for change in try #require(body["tree"] as? [JSON]) {
        let file = try #require(change["path"] as? String)
        #expect(change["mode"] as? String == "100644" && change["type"] as? String == "blob")
        if change["sha"] is NSNull { #expect(files.removeValue(forKey: file) != nil) }
        else { files[file] = try #require(change["sha"] as? String) }
      }
      trees[sha] = files
      return (201, ["sha": sha])
    case ("POST", "/git/commits"):
      commits[sha] = try #require(body["tree"] as? String)
      parents[sha] = try #require((body["parents"] as? [String])?.first)
      return (201, ["sha": sha])
    case ("PATCH", "/git/refs/heads/main"):
      let commit = try #require(body["sha"] as? String)
      guard parents[commit] == head && body["force"] as? Bool == false else { return (422, [:]) }
      head = commit
      updates += 1
      history.insert(commit, at: 0)
      return (200, ["object": ["sha": commit]])
    case ("GET", "/commits"):
      guard head != nil else { return (409, [:]) }
      let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
      #expect(query?.first(where: { $0.name == "sha" })?.value == "main")
      let limit = Int(query?.first(where: { $0.name == "per_page" })?.value ?? "") ?? 0
      return (200, history.prefix(limit).map { ["sha": $0, "html_url": "https://github.com/owner/repo/commit/" + $0,
        "commit": ["message": "Sync", "author": ["name": "Owner", "date": "2026-01-01T00:00:00Z"]]] as JSON })
    default:
      let key = url.lastPathComponent
      if path.hasPrefix("/git/commits/"), let tree = commits[key] { return (200, ["tree": ["sha": tree]]) }
      if path.hasPrefix("/git/trees/"), let tree = trees[key] {
        if url.query == "recursive=1" {
          if truncateRecursiveTree { return (200, ["truncated": true, "tree": []] as JSON) }
          return (200, ["truncated": false, "tree": tree.map { ["path": $0.key, "type": "blob", "sha": $0.value] }] as JSON)
        }
        var entries = [[String: String]]()
        let groups = Dictionary(grouping: tree) { String($0.key.prefix { $0 != "/" }) }
        for (name, group) in groups {
          if let blob = tree[name] { entries.append(["path": name, "type": "blob", "sha": blob]); continue }
          let child = UUID().uuidString
          trees[child] = Dictionary(uniqueKeysWithValues: group.map { (String($0.key.dropFirst(name.count + 1)), $0.value) })
          entries.append(["path": name, "type": "tree", "sha": child])
        }
        return (200, ["truncated": false, "tree": entries] as JSON)
      }
      if path.hasPrefix("/git/blobs/"), let bytes = blobs[key] {
        if bytes.starts(with: [0x1f, 0x8b]) { try interceptDownload?() }
        return (200, ["content": bytes.base64EncodedString(options: .lineLength76Characters), "encoding": "base64"])
      }
      Issue.record("Unexpected request \(path)")
      return (404, [:])
    }
  }
}

private final class SyncURLProtocol: URLProtocol {
  private static let lock = NSLock()
  private static var servers = [String: MockGitHub]()
  static func register(_ server: MockGitHub) { lock.withLock { servers[server.base.host!] = server } }
  static func unregister(_ server: MockGitHub) { lock.withLock { servers[server.base.host!] = nil } }
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    do {
      let url = try #require(request.url)
      let server = try #require(Self.lock.withLock { Self.servers[url.host ?? ""] })
      let (status, object) = try server.response(request)
      let data = try JSONSerialization.data(withJSONObject: object)
      client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
                          cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch { client?.urlProtocol(self, didFailWithError: error) }
  }
}

struct GitHubSyncTests {
  private final class Fixture {
    let server = MockGitHub()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let domain = "test.sync." + UUID().uuidString
    let defaults: UserDefaults
    let store: AtlasStore
    let session: URLSession
    let engine: GitHubSyncEngine
    var config = GitHubSyncConfig(repository: "owner/repo")
    private var caches = [(directory: URL, id: String)]()
    var prefix: String { "workspaces/" + store.workspaceID + "/" }

    init() throws {
      defaults = UserDefaults(suiteName: domain)!
      store = try AtlasStore(directory: root.appendingPathComponent("source"), title: "Notebook")
      let cfg = URLSessionConfiguration.ephemeral
      cfg.protocolClasses = [SyncURLProtocol.self]
      session = URLSession(configuration: cfg)
      engine = GitHubSyncEngine(session: session, apiBaseURL: server.base,
        backupRootDirectory: root.appendingPathComponent("backups"), defaults: defaults, deviceName: "Test Mac")
      SyncURLProtocol.register(server)
    }

    deinit {
      SyncURLProtocol.unregister(server)
      session.invalidateAndCancel()
      defaults.removePersistentDomain(forName: domain)
      for cache in caches { try? AtlasSearchIndex.removeCache(for: cache.directory, workspaceID: cache.id) }
      try? FileManager.default.removeItem(at: root)
    }

    func sync(_ mode: GitHubSyncMode = .smart) async throws -> GitHubSyncOutcome {
      try await engine.sync(store: store, config: config, token: server.token, mode: mode)
    }

    func pullNew(_ path: String, fresh: Bool = false) async throws -> AtlasStore {
      let url = try await engine.pullAsNewWorkspace(remoteWorkspaceID: store.workspaceID, destination: root.appendingPathComponent(path),
        config: config, token: server.token, assignNewWorkspaceID: fresh)
      let pulled = try AtlasStore(directory: url)
      caches.append((url, pulled.workspaceID))
      return pulled
    }

    func bytes(_ relative: String) throws -> Data {
      let key = try #require(server.files[prefix + relative])
      return try #require(server.blobs[key])
    }

    func asset() throws -> StagedAsset {
      let asset = try store.stageAsset(Data("attachment".utf8), mime: "text/plain")
      try store.database.write { try asset.register($0) }
      return asset
    }

    func board() throws -> BoardSummary {
      let draft = try store.createWriting(.markdown, canvasOrigin: nil, initialText: "# Design\n\n## First group\n\n- Board content")
      let writing = try store.publishWriting(draft, blocks: [])
      let plan = try store.planBoard(source: store.boardSource(id: writing.id))
      try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: .zero)
      return try #require(store.allBoardSummaries().first)
    }
  }

  @Test func Wave3CLISyncCheckAndResolve() async throws {
    struct Vault: GitHubTokenStore {
      let token: String
      func readToken() throws -> String? { token }
      func writeToken(_ token: String?) throws { throw AgentFault.denied }
    }
    let f = try Fixture()
    f.config.save(to: f.defaults)
    let service = AtlasAgentService(preferences: f.defaults)
    func command(_ value: String, resolve: Bool = false) throws -> [String:AgentValue] {
      let req = AgentRequest(method: resolve ? "sync.resolve" : "sync.run",workspace: f.store.workspaceID,
        params: [resolve ? "keep" : "mode": .string(value)], capability: "")
      return try service.syncCommand(req, f.store, using: f.engine, vault: Vault(token: f.server.token)).fields ?? [:]
    }
    #expect(try command("check")["status"] == .string("local_only"))
    #expect(f.server.head == nil)
    #expect(try command("push")["status"] == .string("pushed"))
    let before = f.server.head
    #expect(try command("check")["status"] == .string("up_to_date"))
    #expect(before == f.server.head)
    let replica = try await f.pullNew("remote")
    let cursor = try #require(GitHubWorkspaceSyncCursor.load(workspaceID: f.store.workspaceID, from: f.defaults))
    _ = try replica.addBoardNote(at: .zero, body: "Remote")
    _ = try await f.engine.sync(store: replica, config: f.config, token: f.server.token, mode: .forcePush)
    cursor.save(workspaceID: f.store.workspaceID, to: f.defaults)
    _ = try f.store.addBoardNote(at: .zero, body: "Local")
    #expect(try command("sync")["status"] == .string("conflict"))
    let copy = try command("both", resolve: true)
    let path = try #require(copy["path"]?.text)
    let recovered = try AtlasStore(directory: URL(fileURLWithPath: path))
    #expect(recovered.workspaceID != f.store.workspaceID)
    try? AtlasSearchIndex.removeCache(for: recovered.directory, workspaceID: recovered.workspaceID)
    #expect(try command("local", resolve: true)["status"] == .string("pushed"))
  }

  @Test func gzipRoundTripAndCorruption() throws {
    let f = try Fixture()
    for data in [Data(), Data("Atlas".utf8), try Data(contentsOf: f.store.directory.appendingPathComponent("workspace.sqlite"))] {
      let gzip = try GitHubGzip.compress(data)
      #expect(gzip.starts(with: [0x1f, 0x8b, 0x08]))
      #expect(try GitHubGzip.decompress(gzip, limit: data.count) == data)
      #expect(throws: GitHubSyncError.self) { try GitHubGzip.decompress(gzip.dropLast()) }
    }
    #expect(throws: GitHubSyncError.self) { try GitHubGzip.decompress(Data("invalid".utf8)) }
  }

  @Test func repositoryAndPreferenceRoundTrip() throws {
    for text in ["owner/repo", "https://github.com/owner/repo", "https://github.com/owner/repo.git", "git@github.com:owner/repo.git"] {
      let repo = GitHubSyncConfig(repository: text).normalizedRepository
      #expect(repo?.owner == "owner" && repo?.repo == "repo")
    }
    for text in ["", "a", "a/..", "a/b/c", "/a/b", "a//b", "a/b?q", "https://other.invalid/a/b", "a/%2f"] {
      #expect(GitHubSyncConfig(repository: text).normalizedRepository == nil)
    }
    let f = try Fixture()
    f.config.autoSyncIntervalMinutes = 500
    f.config.save(to: f.defaults)
    #expect(GitHubSyncConfig.load(from: f.defaults).autoSyncIntervalMinutes == 120)
    #expect(GitHubSyncConfig(autoSyncIntervalMinutes: -1).autoSyncIntervalMinutes == 2)
  }

  @Test func bootstrapScrubsSecretsDeduplicatesAndPrunes() async throws {
    let f = try Fixture()
    let board = try f.board()
    let asset = try f.asset()
    let secret = UUID().uuidString
    try await f.store.database.write { db in
      for key in ["credential.example", "secret.example", "cli.auth.test", "automation.permission.test", "device.authorization.test"] {
        try db.execute(sql: "INSERT INTO workspace_settings VALUES (?,?,1,?)", arguments: [key, "\"\(secret)\"", writingDate()])
      }
    }
    guard case .pushed(let head, 1, 0, 1, []) = try await f.sync() else { Issue.record("Expected initial push"); return }
    let manifest = try GitHubSyncManifest.decode(f.bytes("sync-manifest.json"), id: f.store.workspaceID)
    #expect(manifest.assets.map(\.path) == [asset.path] && manifest.boards.map(\.id) == [board.id])
    let path = try #require(manifest.boards.first?.file)
    #expect(try String(decoding: f.bytes(path), as: UTF8.self).contains("Board content"))
    #expect(try f.bytes(asset.path) == Data("attachment".utf8))
    let sqlite = try GitHubGzip.decompress(f.bytes("workspace.sqlite.gz"))
    #expect(sqlite.range(of: Data(secret.utf8)) == nil && atlasHash(sqlite) == manifest.database.sha256)
    #expect(f.server.files["README.md"] != nil)
    #expect(try await f.sync() == .upToDate(commitSHA: head))
    let entry = try #require(f.store.atlasMap().entries.first { $0.board?.boardID == board.id })
    try f.store.editBoardCard(entry, title: "Updated", body: "Updated body")
    // Remove this board's association; its Markdown must disappear from the new tree.
    try await f.store.database.write { db in
      try db.execute(sql: "UPDATE placement SET reader_state_json=json_remove(reader_state_json,'$.board_id') WHERE json_extract(reader_state_json,'$.board_id')=?", arguments: [board.id])
    }
    guard case .pushed(_, 0, 1, 0, []) = try await f.sync() else { Issue.record("Expected incremental push"); return }
    #expect(f.server.files[f.prefix + path] == nil)
  }

  @Test func smartPullIntoLiveStoreBacksUpAndRebuilds() async throws {
    let f = try Fixture()
    _ = try await f.sync()
    let replica = try await f.pullNew("replica")
    let domain = UUID().uuidString
    let other = UserDefaults(suiteName: domain)!
    defer { other.removePersistentDomain(forName: domain) }
    let second = GitHubSyncEngine(session: f.session, apiBaseURL: f.server.base, backupRootDirectory: f.root.appendingPathComponent("backups"),
                                  defaults: other, deviceName: "Other Mac")
    let last = try #require(GitHubWorkspaceSyncCursor.load(workspaceID: replica.workspaceID, from: f.defaults))
    last.save(workspaceID: replica.workspaceID, to: other)
    let note = try f.store.addBoardNote(at: .zero, body: "Snapshot note")
    let sketch = CanvasSketchElement(kind: .text, points: [.init(x: 12, y: 20)], text: "Sketch")
    try f.store.appendCanvasSketch(sketch)
    let asset = try f.asset()
    _ = try await f.sync()
    guard case .pulled(let sha, 1, let backup, "Notebook") = try await second.sync(store: replica, config: f.config, token: f.server.token)
    else { Issue.record("Expected smart pull"); return }
    #expect(backup.pathExtension == "latlas" && FileManager.default.fileExists(atPath: backup.path))
    #expect(try replica.atlasMap().entries.contains { $0.id == note.id })
    #expect(try replica.canvasSketches().contains { $0.id == sketch.id })
    #expect(try Data(contentsOf: replica.directory.appendingPathComponent(asset.path)) == Data("attachment".utf8))
    let schema = try await replica.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") }
    #expect(schema == 1)
    #expect(try await second.sync(store: replica, config: f.config, token: f.server.token) == .upToDate(commitSHA: sha))
  }

  @Test func divergenceAndExplicitResolution() async throws {
    let f = try Fixture()
    let template = try #require(BoardTemplateCatalog.templates.first)
    let shared = try f.store.createBoard(from: template, title: "Shared", inCurrentCanvas: false)
    _ = try await f.sync()
    let replica = try await f.pullNew("other")
    let before = try #require(GitHubWorkspaceSyncCursor.load(workspaceID: f.store.workspaceID, from: f.defaults))
    _ = try replica.createBoard(from: template, title: "Remote board", inCurrentCanvas: false)
    let remoteNote = try replica.addBoardNote(at: .zero, body: "Remote")
    _ = try await f.engine.sync(store: replica, config: f.config, token: f.server.token, mode: .forcePush)
    before.save(workspaceID: f.store.workspaceID, to: f.defaults)
    _ = try f.store.createBoard(from: template, title: "Local board", inCurrentCanvas: false)
    _ = try f.asset()
    let localNote = try f.store.addBoardNote(at: .zero, body: "Local")
    let head = f.server.head
    let localBytes = try Data(contentsOf: f.store.directory.appendingPathComponent("workspace.sqlite"))
    let snapshotDir = f.root.appendingPathComponent("expected-snapshot")
    try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: false)
    let expected = try GitHubLocalSnapshot(store: f.store, folder: snapshotDir)
    guard case .conflict(let conflict) = try await f.sync() else { Issue.record("Expected conflict"); return }
    #expect(conflict.local.title == "Notebook" && conflict.local.deviceName == "Test Mac")
    #expect(conflict.local.databaseBytes == expected.bytes && conflict.localDBSHA256 == expected.digest)
    #expect(conflict.local.assetCount == 1 && conflict.local.boards.count == 2)
    #expect(conflict.local.boards.contains { $0.id == shared.boardID && $0.title == "Shared" })
    #expect(conflict.localOnlyBoards == ["Local board"] && conflict.remoteOnlyBoards == ["Remote board"])
    #expect(conflict.sharedBoardCount == 1)
    #expect(f.server.head == head && f.server.updates == 2)
    #expect(try Data(contentsOf: f.store.directory.appendingPathComponent("workspace.sqlite")) == localBytes)
    #expect(GitHubWorkspaceSyncCursor.load(workspaceID: f.store.workspaceID, from: f.defaults) == before)
    let copy = try await f.pullNew("conflict-copy", fresh: true)
    #expect(copy.workspaceID != replica.workspaceID)
    #expect(try copy.atlasMap().entries.contains { $0.id == remoteNote.id })
    let origin = try await copy.database.read { try String.fetchOne($0, sql: "SELECT origin_workspace_id FROM workspace") }
    #expect(origin == f.store.workspaceID)
    guard case .pushed = try await f.sync(.forcePush) else { Issue.record("Expected forced push"); return }
    guard case .pulled = try await f.engine.sync(store: replica, config: f.config, token: f.server.token, mode: .forcePull)
    else { Issue.record("Expected forced pull"); return }
    #expect(try replica.atlasMap().entries.contains { $0.id == localNote.id })
  }

  @Test func tamperingFailsBeforeBackupOrReplacement() async throws {
    let f = try Fixture()
    _ = try await f.sync()
    let key = try #require(f.server.files[f.prefix + "workspace.sqlite.gz"])
    f.server.blobs[key] = Data("changed".utf8)
    let url = f.store.directory.appendingPathComponent("workspace.sqlite")
    let bytes = try Data(contentsOf: url)
    await #expect(throws: GitHubSyncError.invalidData) { try await f.sync(.forcePull) }
    #expect(try Data(contentsOf: url) == bytes)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("backups").path))
    await #expect(throws: GitHubSyncError.invalidData) { try await f.pullNew("damaged") }
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("damaged").path))
  }

  @Test func localEditDuringDownloadSurvivesForcePull() async throws {
    let f = try Fixture()
    _ = try await f.sync()
    f.server.interceptDownload = { _ = try f.store.addBoardNote(at: .zero, body: "During download") }
    defer { f.server.interceptDownload = nil }
    await #expect(throws: GitHubSyncError.localChanged) { try await f.sync(.forcePull) }
    #expect(try f.store.atlasMap().entries.count == 1)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("backups").path))
  }

  @Test func matchingRemoteDigestsStillRequireTheSupportedSchema() async throws {
    let f = try Fixture()
    _ = try await f.sync()
    let remote = f.root.appendingPathComponent("remote.sqlite")
    try GitHubGzip.decompress(f.bytes("workspace.sqlite.gz")).write(to: remote)
    let queue = try DatabaseQueue(path: remote.path)
    try await queue.write { try $0.execute(sql: "CREATE TABLE unexpected(value TEXT)") }
    try queue.close()
    let data = try Data(contentsOf: remote)
    let gzip = try GitHubGzip.compress(data)
    let dbKey = try #require(f.server.files[f.prefix + "workspace.sqlite.gz"])
    let manifestKey = try #require(f.server.files[f.prefix + "sync-manifest.json"])
    var manifest = try #require(JSONSerialization.jsonObject(with: f.bytes("sync-manifest.json")) as? MockGitHub.JSON)
    manifest["database"] = ["path": "workspace.sqlite.gz", "sha256": atlasHash(data), "bytes": data.count,
                            "gzip_sha256": atlasHash(gzip), "gzip_bytes": gzip.count] as MockGitHub.JSON
    f.server.blobs[dbKey] = gzip
    f.server.blobs[manifestKey] = try JSONSerialization.data(withJSONObject: manifest)
    let live = f.store.directory.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: live)
    await #expect(throws: AtlasStoreError.self) { try await f.sync(.forcePull) }
    #expect(try Data(contentsOf: live) == before)
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("backups").path))
  }

  @Test func oversizedAttachmentIsReportedAndIncompleteRestoreDoesNotPublish() async throws {
    let f = try Fixture()
    let asset = try f.store.stageAsset(Data(repeating: 0, count: 45 * 1024 * 1024 + 1), mime: "application/octet-stream")
    try await f.store.database.write { try asset.register($0) }
    guard case .pushed(_, 0, 1, _, let warnings) = try await f.sync() else {
      Issue.record("Expected push with an omitted attachment"); return
    }
    #expect(warnings.count == 1 && f.server.files[f.prefix + asset.path] == nil)
    await #expect(throws: GitHubSyncError.missingAsset(f.prefix + asset.path)) { try await f.pullNew("incomplete") }
    #expect(!FileManager.default.fileExists(atPath: f.root.appendingPathComponent("incomplete").path))
  }

  @Test func connectionCreationListingsAndErrors() async throws {
    let f = try Fixture()
    let empty = try await f.engine.verifyConnection(config: f.config, token: f.server.token)
    #expect(empty.username == "owner" && empty.isPrivate && empty.isEmpty && empty.repoFullName == "owner/repo")
    #expect(try await f.engine.listRemoteWorkspaces(config: f.config, token: f.server.token).isEmpty)
    #expect(try await f.engine.listRecentCommits(config: f.config, token: f.server.token).isEmpty)
    let created = try await f.engine.createPrivateRepository(name: "repo", description: "Notebook", token: f.server.token)
    #expect(created.isPrivate && created.defaultBranch == "main")
    await #expect(throws: GitHubSyncError.remoteWorkspaceMissing) { try await f.sync(.forcePull) }
    _ = try await f.sync()
    f.server.truncateRecursiveTree = true
    let items = try await f.engine.listRemoteWorkspaces(config: f.config, token: f.server.token)
    #expect(items.map(\.id) == [f.store.workspaceID] && items.first?.deviceName == "Test Mac")
    let commits = try await f.engine.listRecentCommits(config: f.config, token: f.server.token, limit: 1)
    #expect(commits.count == 1 && commits.first?.sha == f.server.head)
    for status in [401, 403, 404, 409, 422] {
      f.server.failNext = status
      await #expect(throws: GitHubSyncError.http(status)) { try await f.engine.verifyConnection(config: f.config, token: f.server.token) }
    }
  }
}
