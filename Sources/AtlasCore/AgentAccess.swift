import AtlasIPC
import Foundation
import Security
import GRDB

public struct AtlasAgentGrant: Codable, Equatable, Sendable {
  /// nil denotes explicit permission over the entire current Atlas. Empty means no objects.
  public var objects: Set<String>? = []
  public var create = false, propose = false, apply = false, rollback = false,
    removeEntrance = false, history = false
  public init() {}
  public static let full: Self = {
    var grant = Self()
    grant.objects = nil
    grant.create = true
    grant.propose = true
    grant.apply = true
    grant.rollback = true
    grant.removeEntrance = true
    grant.history = true
    return grant
  }()
}

private struct DeviceGrant: Codable {
  let workspace, path, digest: String
  let permissions: AtlasAgentGrant
  let generation: String?
}

public final class AtlasAgentService: @unchecked Sendable {
  let worker = DispatchQueue(label: "LivingAtlas.AgentCommands", qos: .userInitiated)
  private let paths: AgentPaths
  let preferences: UserDefaults
  let pluginDirectory: URL
  private let preference = "atlas.agent.currentGrant.v1"
  private var server: AgentSocketServer?
  private var current: DeviceGrant?
  private var store: AtlasStore?
  var grantID: String? { current?.generation }
  // Only set on request-scoped services. Model calls outlive the initial authorization.
  private(set) var recheckFlow: (() throws -> Void)?
  var pages: [String: AgentPage] = [:]
  public typealias Snapshot = @MainActor (AtlasStore, Int, AgentCanvasSnapshot.Target?) async throws -> (Data, Int, Int, Int)
  public typealias BoardExport = @MainActor (AtlasStore, String, URL) async throws -> Int
  private let export: BoardExport?
  private let snapshot: Snapshot?
  public init(paths: AgentPaths? = nil, preferences: UserDefaults = .standard, snapshot: Snapshot? = nil,
              export: BoardExport? = nil, pluginDirectory: URL = LocalPluginRegistry.defaultDirectory) {
    self.export = export
    self.snapshot = snapshot
    self.paths =
      paths ?? ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
        AgentPaths(directory: URL(fileURLWithPath: $0))
      } ?? AgentPaths()
    self.preferences = preferences
    self.pluginDirectory = pluginDirectory
  }
  private let enabledKey = "atlas.agent.enabled.v20"
  public var enabled: Bool {
    guard let value = preferences.object(forKey: enabledKey) else { return true }
    return value as? Bool == true
  }
  func widgetIsEnabled(_ id: String) -> Bool { LocalPluginRegistry.isEnabled(id, defaults: preferences) }
  var ipcDirectory: String { paths.directory.path }
  public var selectedCards: (@MainActor (AtlasStore) -> [String])?
  public var remoteControl: (@MainActor (AgentRequest, AtlasStore) async throws -> AgentValue)?
  public var openWorkspace: (@MainActor (URL) throws -> Void)?
  public var flowChanged: (@MainActor (AtlasStore, String, String?) -> Void)?

  private func overrideKey(_ atlas: AtlasStore) -> String {
    overrideKey(id: atlas.workspaceID, directory: atlas.directory)
  }
  private func overrideKey(id: String, directory: URL) -> String {
    "atlas.agent.override." + id + "." + atlasHash(Data(directory.standardizedFileURL.path.utf8))
  }
  private func savedGrant(id: String, directory: URL) throws -> AtlasAgentGrant {
    guard enabled else { throw AgentFault.denied }
    let key = overrideKey(id: id, directory: directory)
    if let raw = preferences.object(forKey: key) {
      guard let data = raw as? Data, let grant = try? JSONDecoder().decode(AtlasAgentGrant.self, from: data)
      else { throw AgentFault.denied }
      return grant
    }
    if let data = preferences.data(forKey: preference) {
      guard let old = try? JSONDecoder().decode(DeviceGrant.self, from: data) else { throw AgentFault.denied }
      if old.workspace == id && old.path == directory.standardizedFileURL.path { return old.permissions }
    }
    return .full
  }

  // Check identity without acquiring a write lease or reconciling interrupted runs.
  func projectGrant(_ directory: URL) throws -> (String, AtlasAgentGrant) {
    guard enabled else { throw AgentFault.denied }
    let file = directory.appendingPathComponent("workspace.sqlite")
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
          (attributes[.referenceCount] as? NSNumber)?.intValue == 1 else { throw AgentFault.denied }
    var config = Configuration()
    config.readonly = true
    let queue = try DatabaseQueue(path: file.path, configuration: config)
    let id = try queue.read { db in
      try String.fetchOne(db, sql: """
        SELECT id FROM workspace WHERE singleton=1 AND EXISTS
        (SELECT 1 FROM schema_meta WHERE singleton=1 AND application_id='living-atlas' AND schema_version=1)
        """)
    }
    guard let id else { throw AgentFault.invalid }
    return (id, try savedGrant(id: id, directory: directory))
  }

  // A short-lived service never publishes credentials or starts a socket.
  package func headless(_ req: AgentRequest, directory: URL) throws -> AgentReply {
    guard enabled, !req.requestID.isEmpty, req.requestID.utf8.count <= 128,
          let command = AtlasCommandCatalog.lookup(req.method, action: req.params["action"]?.text),
          command.supportsHeadless(req.params), !command.local else { throw AgentFault.denied }
    try command.validate(req.params)
    if !FileManager.default.fileExists(atPath: directory.appendingPathComponent("workspace.sqlite").path),
       let created = try createDestination(req, grant: .full, project: directory) {
      return AgentReply(req.requestID, result: created)
    }
    let (id, grant) = try projectGrant(directory)
    guard req.workspace == nil || req.workspace == id || req.workspace == directory.path else { throw AgentFault.denied }
    try command.authorize(req.params, grant: grant)
    try enforceProjectGrant(req, grant)
    let atlas = try AtlasStore(directory: directory)
    guard atlas.workspaceID == id, try savedGrant(id: id, directory: directory) == grant else { throw AgentFault.denied }
    let service = AtlasAgentService(paths: paths, preferences: preferences, pluginDirectory: pluginDirectory)
    service.store = atlas
    service.current = DeviceGrant(workspace: id, path: directory.path, digest: atlasHash(Data()),
      permissions: grant, generation: nil)
    service.recheckFlow = {
      guard try self.savedGrant(id: id, directory: directory) == grant else { throw AgentFault.denied }
    }
    let local = AgentRequest(method: req.method, workspace: id, params: req.params, capability: "",
      requestID: req.requestID, projectDirectory: directory.path)
    if req.method == "board.export" { return service.exportReply(local) }
    if req.method == AgentObsidianExport.method { return service.obsidianExportReply(local) }
    return service.handle(local)
  }

  package func checkProject(_ directory: URL, workspace: String?) throws -> String {
    let (id, grant) = try projectGrant(directory)
    guard grant.objects == nil, workspace == nil || workspace == id || workspace == directory.path else { throw AgentFault.denied }
    return id
  }

  private func openReply(_ req: AgentRequest) -> AgentReply {
    do {
      guard let path = req.params["path"]?.text, path.hasPrefix("/"), req.params.count == 1,
            let openWorkspace else { throw AgentFault.invalid }
      let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
      return try DispatchQueue.main.sync {
        let id = try worker.sync {
          let (_, active) = try authorized(req)
          let (id, grant) = try projectGrant(url)
          guard active.permissions.objects == nil, grant.objects == nil else { throw AgentFault.denied }
          return id
        }
        try openWorkspace(url)
        return AgentReply(req.requestID, result: .object(["workspace_id": .string(id), "path": .string(url.path)]))
      }
    } catch { return AgentReply(req.requestID, error: error as? AgentFault ?? .invalid) }
  }
  public func hasOverride(for atlas: AtlasStore) -> Bool {
    preferences.object(forKey: overrideKey(atlas)) != nil
  }
  public func attach(store next: AtlasStore?) {
    worker.sync {
      if store === next && current != nil { return }
      release()
      store = next
      guard let next else { return }
      do {
        if let data = preferences.data(forKey: preference) {
          let previous = try JSONDecoder().decode(DeviceGrant.self, from: data)
          if previous.workspace == next.workspaceID && previous.path == next.directory.standardizedFileURL.path {
            preferences.set(try JSONEncoder().encode(previous.permissions), forKey: overrideKey(next))
            preferences.removeObject(forKey: preference)
          }
        }
        try activate(next)
      } catch { release() }
    }
  }
  private func activate(_ atlas: AtlasStore) throws {
    guard enabled else { return }
    let grant = try savedGrant(id: atlas.workspaceID, directory: atlas.directory)
    try issue(grant, for: atlas)
  }
  public func setEnabled(_ value: Bool) throws {
    try worker.sync {
      release()
      preferences.set(value, forKey: enabledKey)
      if let store { try activate(store) }
    }
  }
  public func clearOverride(for atlas: AtlasStore) throws {
    try worker.sync {
      guard store?.database === atlas.database else { throw AgentFault.denied }
      release()
      preferences.removeObject(forKey: overrideKey(atlas))
      try activate(atlas)
    }
  }
  private func release() {
    if current != nil { try? paths.removeCredential() }
    current = nil
    pages.removeAll()
    server?.stop()
    server = nil
  }
  private func listen() throws {
    guard server == nil else { return }
    let listener = AgentSocketServer(paths: paths) { [weak self] req in
      guard let self else { return AgentReply(req.requestID, error: .absent) }
      if req.method == "workspace.open" { return self.openReply(req) }
      if req.method == AgentObsidianExport.method { return self.obsidianExportReply(req) }
      if req.method == "board.export" { return self.exportReply(req) }
      if req.method == AgentCanvasSnapshot.method { return self.snapshotReply(req) }
      // A provider call may last minutes. Authenticate on the serial queue but keep it
      // available for status checks, switching projects and revocation while streaming.
      if AtlasCommandCatalog.lookup(req.method)?.handler == .remote ||
         ["inquiry.ask","inquiry.retry","research.fetch","pupu.send","sync.run","sync.resolve","plugin.run"].contains(req.method) {
        do {
          let scoped = try self.worker.sync { () -> AtlasAgentService in
            let (store, grant) = try self.authorized(req)
            let session = AtlasAgentService(paths: self.paths, preferences: self.preferences, pluginDirectory: self.pluginDirectory)
            session.store = store
            session.current = grant
            session.flowChanged = self.flowChanged
            session.remoteControl = self.remoteControl
            session.selectedCards = self.selectedCards
            session.recheckFlow = {
              try self.worker.sync { _ = try self.authorized(req) }
            }
            return session
          }
          return scoped.handle(req)
        } catch { return AgentReply(req.requestID, error: error as? AgentFault ?? .denied) }
      }
      return self.worker.sync { self.handle(req) }
    }
    try listener.start()
    server = listener
  }
  public func permissions(for store: AtlasStore) -> AtlasAgentGrant? {
    worker.sync {
      guard self.store?.database === store.database else { return nil }
      return current?.permissions
    }
  }
  public func authorize(_ grant: AtlasAgentGrant, for atlas: AtlasStore) throws {
    try worker.sync {
      guard enabled, store?.database === atlas.database else { throw AgentFault.denied }
      let data = try JSONEncoder().encode(grant)
      try issue(grant, for: atlas)
      preferences.set(data, forKey: overrideKey(atlas))
    }
  }
  private func issue(_ grant: AtlasAgentGrant, for atlas: AtlasStore) throws {
    guard store?.database === atlas.database, FileManager.default.fileExists(atPath: atlas.directory.path) else {
      throw AgentFault.denied
    }
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw AgentFault("IPC_UNAVAILABLE", CoreL10n.Errors.不能生成设备授权)
    }
    let token = Data(bytes).base64EncodedString()
    let record = DeviceGrant(
      workspace: atlas.workspaceID, path: atlas.directory.standardizedFileURL.path,
      digest: atlasHash(Data(token.utf8)), permissions: grant, generation: UUID().uuidString)
    try listen()
    do { try paths.publish(.init(workspace: atlas.workspaceID, token: token)) } catch {
      release()
      throw error
    }
    pages.removeAll()
    current = record
  }
  public func revoke() { try? setEnabled(false) }
  private func authorized(_ req: AgentRequest) throws -> (AtlasStore, DeviceGrant) {
    guard req.protocolVersion == 1 else {
      throw AgentFault("PROTOCOL_UNSUPPORTED", CoreL10n.Errors.本机接口支持版本1)
    }
    guard enabled, let store, let current,
      req.workspace == store.workspaceID || ([AgentObsidianExport.method, AgentObsidianCardExport.method, AgentBoardOutline.method].contains(req.method)
        && req.workspace == store.directory.resolvingSymlinksInPath().standardizedFileURL.path),
      current.workspace == store.workspaceID,
      FileManager.default.fileExists(atPath: store.directory.path),
      atlasHash(Data(req.capability.utf8)) == current.digest
    else { throw AgentFault.denied }
    if let path = req.projectDirectory {
      guard path == store.directory.resolvingSymlinksInPath().standardizedFileURL.path,
        try savedGrant(id: store.workspaceID, directory: store.directory) == current.permissions else { throw AgentFault.denied }
    }
    guard !req.requestID.isEmpty, req.requestID.utf8.count <= 128 else {
      throw AgentFault.invalid
    }
    return (store, current)
  }

  private func readableCanvas(_ req: AgentRequest) throws -> AtlasStore {
    try worker.sync {
      let (store, current) = try authorized(req)
      guard current.permissions.objects == nil else { throw AgentFault.denied }
      let id = try req.params["canvas"]?.text ?? store.activeCanvasID()
      guard try store.canvasViews().contains(where: { $0.id == id }) else { throw AgentFault.invalid }
      return store.canvas(id)
    }
  }

  private func obsidianExportReply(_ req: AgentRequest) -> AgentReply {
    do {
      let request = try AgentObsidianExport(params: req.params)
      let canvas = try readableCanvas(req)
      let options = ObsidianVaultExportOptions(scope: request.scope == .current ? .currentBoard : .entireWorkspace,
        splitCardNotes: !request.noCards, includeReviewCallouts: !request.noReviews)
      let report = try ObsidianVaultExporter.export(store: canvas, to: URL(fileURLWithPath: request.output), options: options) { publish in
        try worker.sync {
          _ = try authorized(req)
          try publish()
        }
      }
      return AgentReply(req.requestID, result: .object([
        "output": .string(report.destination.path), "scope": .string(request.scope.rawValue),
        "boardCount": .number(Double(report.boardCount)), "cardCount": .number(Double(report.cardNoteCount)),
        "assetCount": .number(Double(report.assetCount)),
      ]))
    } catch { return AgentReply(req.requestID, error: error as? AgentFault ?? AgentFault("EXPORT_FAILED", error.localizedDescription)) }
  }

  private func exportReply(_ req: AgentRequest) -> AgentReply {
    do {
      guard Set(req.params.keys).isSubset(of: ["canvas", "format", "output"]),
        req.params["canvas"] == nil || req.params["canvas"]?.text != nil,
        let format = req.params["format"]?.text, ["atlas", "pdf", "html", "markdown"].contains(format),
        let path = req.params["output"]?.text, path.hasPrefix("/"), !path.utf8.contains(0)
      else { throw AgentFault.invalid }
      let canvas = try readableCanvas(req)
      let destination = try AgentWorkspaceAuthorization.outputURL(path, in: canvas.directory)
      let ext = destination.pathExtension.lowercased()
      if format == "markdown" {
        guard ext == "md" || ext == "markdown" else { throw AgentFault.invalid }
        let stem = destination.deletingPathExtension().lastPathComponent
        let relAssets = stem + "_assets"
        let fs = FileManager.default
        let scratch = try fs.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fs.removeItem(at: scratch) }
        let stagedFile = scratch.appendingPathComponent(destination.lastPathComponent)
        let stagedAssets = scratch.appendingPathComponent(relAssets)
        let spec = try BoardMarkdownSpecExporter.render(
          store: canvas,
          selectedRegionIDs: nil,
          assetsRelativeDir: relAssets,
          writeAssetsTo: stagedAssets
        )
        try Data(spec.markdown.utf8).write(to: stagedFile, options: .atomic)
        let finalAssets = destination.deletingLastPathComponent().appendingPathComponent(relAssets)
        try worker.sync {
          _ = try authorized(req)
          _ = try AgentWorkspaceAuthorization.outputURL(destination.path, in: canvas.directory)
          _ = try AgentWorkspaceAuthorization.outputURL(finalAssets.path, in: canvas.directory)
          if fs.fileExists(atPath: destination.path) { try fs.removeItem(at: destination) }
          try fs.moveItem(at: stagedFile, to: destination)
          if fs.fileExists(atPath: stagedAssets.path) {
            if fs.fileExists(atPath: finalAssets.path) { try fs.removeItem(at: finalAssets) }
            try fs.moveItem(at: stagedAssets, to: finalAssets)
          }
        }
        return AgentReply(req.requestID, result: .object([
          "path": .string(path),
          "format": .string(format),
          "canvas_id": .string(canvas.canvasID),
          "region_count": .number(Double(spec.regionCount)),
          "card_count": .number(Double(spec.cardCount)),
          "cut_count": .number(Double(spec.cutCount)),
          "pending_or_risk_count": .number(Double(spec.pendingOrRiskCount)),
          "open_review_count": .number(Double(spec.openReviewCount)),
          "assets_dir": spec.assetsDir != nil ? .string(finalAssets.path) : .null,
          "page_count": .number(1),
        ]))
      }
      guard let export, format == "atlas" || ext == format else { throw AgentFault.invalid }
      let fs = FileManager.default
      let scratch = try fs.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
      defer { try? fs.removeItem(at: scratch) }
      let staged = scratch.appendingPathComponent("share")
      let ready = DispatchSemaphore(value: 0)
      var result: Result<Int, Error>?
      let task = Task { @MainActor in
        defer { ready.signal() }
        do { result = .success(try await export(canvas, format, staged)) } catch { result = .failure(error) }
      }
      if ready.wait(timeout: .now() + 285) == .timedOut {
        task.cancel()
        ready.wait() // The renderer owns the staged file until cancellation completes.
        throw AgentFault.invalid
      }
      guard let result else { throw AgentFault.invalid }
      let count = try result.get()
      try worker.sync {
        _ = try authorized(req)
        _ = try AgentWorkspaceAuthorization.outputURL(destination.path, in: canvas.directory)
        try fs.moveItem(at: staged, to: destination)
      }
      return AgentReply(req.requestID, result: .object(["path": .string(path), "format": .string(format),
        "canvas_id": .string(canvas.canvasID), "page_count": .number(Double(count))]))
    } catch { return AgentReply(req.requestID, error: error as? AgentFault ?? AgentFault("EXPORT_FAILED", error.localizedDescription)) }
  }

  // Wait on the socket connection thread. Keep the grant worker free for AppKit
  // workspace switches, and verify the capability again before releasing pixels.
  private func snapshotReply(_ req: AgentRequest) -> AgentReply {
    do {
      let request = try AgentCanvasSnapshot(params: req.params)
      guard let snapshot else { throw AgentFault.invalid }
      let canvas = try readableCanvas(req)
      let destination = try AgentWorkspaceAuthorization.outputURL(request.output, in: canvas.directory)
      let ready = DispatchSemaphore(value: 0)
      var rendered: Result<(Data, Int, Int, Int), Error>?
      Task { @MainActor in
        defer { ready.signal() }
        do { rendered = .success(try await snapshot(canvas, request.width, request.target)) } catch { rendered = .failure(error) }
      }
      guard ready.wait(timeout: .now() + 85) == .success, let rendered else { throw AgentFault.invalid }
      let (png, height, regions, cards) = try rendered.get()
      try worker.sync {
        _ = try authorized(req)
        _ = try AgentWorkspaceAuthorization.outputURL(destination.path, in: canvas.directory)
        try png.write(to: destination, options: .atomic)
      }
      return AgentReply(req.requestID, result: .object(["path": .string(request.output), "width": .number(Double(request.width)),
        "height": .number(Double(height)), "canvas_id": .string(canvas.canvasID),
        "region_count": .number(Double(regions)), "card_count": .number(Double(cards))]))
    } catch { return AgentReply(req.requestID, error: error as? AgentFault ?? AgentFault("SNAPSHOT_FAILED", CoreL10n.Boards.snapshotFailed)) }
  }

  private func handle(_ req: AgentRequest) -> AgentReply {
    do {
      let (store, current) = try authorized(req)
      if ["board.diff", "board.doctor", "board.tags", "board.bridges", "board.recall", "board.essay", "board.table", "board.citations", "board.journal", "board.backlinks", "board.summary"].contains(req.method) {
        return AgentReply(req.requestID, result: try dispatch(req, store: store, grant: current.permissions))
      }
      return AgentReply(
        req.requestID, result: try dispatch(req, store: store.canvas(try store.activeCanvasID()), grant: current.permissions))
    } catch let error as AgentFault {
      if req.projectDirectory != nil && error.code == "approval_required" { return AgentReply(req.requestID, error: .denied) }
      return AgentReply(req.requestID, error: error)
    } catch {
      return AgentReply(
        req.requestID, error: AgentFault("COMMAND_FAILED", CoreL10n.Errors.操作未完成))
    }
  }
}
