import AtlasIPC
import Foundation
import Security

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
  private let preferences: UserDefaults
  let pluginDirectory: URL
  private let preference = "atlas.agent.currentGrant.v1"
  private var server: AgentSocketServer?
  private var current: DeviceGrant?
  private var store: AtlasStore?
  var grantID: String? { current?.generation }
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
  public var enabled: Bool { preferences.object(forKey: enabledKey) as? Bool ?? true }
  func widgetIsEnabled(_ id: String) -> Bool { LocalPluginRegistry.isEnabled(id, defaults: preferences) }
  private func overrideKey(_ atlas: AtlasStore) -> String {
    let path = atlas.directory.standardizedFileURL.path
    return "atlas.agent.override." + atlas.workspaceID + "." + atlasHash(Data(path.utf8))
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
    let saved = preferences.data(forKey: overrideKey(atlas))
    let grant = try saved.map { try JSONDecoder().decode(AtlasAgentGrant.self, from: $0) } ?? .full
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
      if req.method == AgentObsidianExport.method { return self.obsidianExportReply(req) }
      if req.method == "board.export" { return self.exportReply(req) }
      if req.method == AgentCanvasSnapshot.method { return self.snapshotReply(req) }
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
    guard let store, let current,
      req.workspace == store.workspaceID || ([AgentObsidianExport.method, AgentObsidianCardExport.method, AgentBoardOutline.method].contains(req.method)
        && req.workspace == store.directory.resolvingSymlinksInPath().standardizedFileURL.path),
      current.workspace == store.workspaceID,
      FileManager.default.fileExists(atPath: store.directory.path),
      atlasHash(Data(req.capability.utf8)) == current.digest
    else { throw AgentFault.denied }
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
      if ["board.diff", "board.doctor", "board.tags"].contains(req.method) {
        return AgentReply(req.requestID, result: try dispatch(req, store: store, grant: current.permissions))
      }
      return AgentReply(
        req.requestID, result: try dispatch(req, store: store.canvas(try store.activeCanvasID()), grant: current.permissions))
    } catch let error as AgentFault { return AgentReply(req.requestID, error: error) } catch {
      return AgentReply(
        req.requestID, error: AgentFault("COMMAND_FAILED", CoreL10n.Errors.操作未完成))
    }
  }
}
