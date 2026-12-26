import AtlasIPC
import Foundation

extension AtlasAgentService {
  func peripheral(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let value: AgentValue
    switch req.method.split(separator: ".").first {
    case "board": return try report(req, store)
    case "plugin","widget": value = try pluginCommand(req, store)
    case "config": value = try configuration(req)
    case "sync": value = try syncCommand(req, store)
    default: throw AgentFault.invalid
    }
    if grantID != nil && !["plugin.list","config.get","sync.status"].contains(req.method) && req.params["mode"] != .string("check") {
      DispatchQueue.main.async { [flowChanged] in flowChanged?(store, req.method, nil) }
    }
    return value
  }

  private func report(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params, kind = try req.required("kind")
    let scope = try store.database.read { try BoardReportScope.destination($0, requested: p["board"]?.text ?? p["canvas"]?.text) }
    if let canvas = p["canvas"]?.text, scope.canvasID != canvas { throw AgentFault.invalid }
    let target = store.canvas(scope.canvasID)
    if kind == "full-markdown" || kind == "action-brief" {
      let board = try scope.boardID.map { id -> BoardSummary in
        guard let board = try target.boardSummaries().first(where: { $0.id == id }) else { throw AgentFault.invalid }
        return board
      }
      return .string(try BoardMarkdownSpecExporter.render(store: target, board: board, actionItemsOnly: kind == "action-brief").markdown)
    }
    let report = try BoardDoctor.inspect(target, boardID: scope.boardID ?? scope.canvasID, pluginsDirectory: pluginDirectory)
    switch kind {
    case "unresolved-todos":
      return .string(BoardReviewSummaryMarkdown.openReviewsMarkdown(boardTitle: report.title, marks: report.unresolvedMarks,
        language: CoreL10n.language))
    case "health-todos":
      return .string(BoardReviewSummaryMarkdown.healthChecklistMarkdown(boardTitle: report.title, report: report,
        language: CoreL10n.language))
    default: return .string(BoardReviewSummaryMarkdown.render(report, decisionsOnly: kind == "decision-list"))
    }
  }

  private func pluginCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let plugins = LocalPluginRegistry.discover(in: pluginDirectory)
    let bundled = PluginMarketplaceRegistry.featured
    func info(_ installed: LocalPlugin?, _ listing: PluginMarketplaceRegistry.Item?) -> AgentValue {
      let id = installed?.id ?? listing?.id ?? ""
      var capabilities = Set(listing?.capabilities ?? [])
      if let installed {
        if installed.isCommandPlugin { capabilities.insert("command") }
        if installed.isWidgetPlugin { capabilities.insert("sheet") }
        if installed.isSidebarWorkbenchPlugin { capabilities.insert("workspace") }
        if installed.widget?.inline?.supported == true { capabilities.insert("inline") }
      }
      return .object(["id": .string(id), "name": .string(installed?.name ?? listing?.name ?? id),
        "version": .string(installed?.version ?? listing?.version ?? ""), "featured": .bool(listing != nil),
        "installed": .bool(installed != nil), "capabilities": .list(capabilities.sorted().map(AgentValue.string)),
        "enabled": .bool(installed != nil && LocalPluginRegistry.isEnabled(id, defaults: preferences))])
    }
    if req.method == "plugin.list" {
      let ids = Set(plugins.map(\.id) + bundled.map(\.id))
      return .object(["plugins": .list(ids.sorted().map { id in
        info(plugins.first { $0.id == id }, bundled.first { $0.id == id })
      })])
    }
    let id = req.params["id"]?.text, item = bundled.first { $0.id == id }
    if req.method == "plugin.install" || req.method == "widget.install" {
      let source = req.params["source"]?.text
      guard (id == nil) != (source == nil) else { throw AgentFault.invalid }
      let installed: LocalPlugin
      if let source {
        installed = try LocalPluginRegistry.installLocal(URL(fileURLWithPath: source), in: pluginDirectory)
      } else if let item {
        installed = try waitForModel { try await item.install(into: self.pluginDirectory) }
      } else { throw AgentFault.invalid }
      return info(installed, bundled.first { $0.id == installed.id })
    }
    guard let id, let plugin = plugins.first(where: { $0.id == id }) else { throw AgentFault.invalid }
    switch req.method {
    case "plugin.enable","plugin.disable":
      LocalPluginRegistry.setEnabled(req.method == "plugin.enable", pluginID: id, defaults: preferences)
      preferences.synchronize()
      return info(plugin,item)
    case "plugin.uninstall":
      try LocalPluginRegistry.uninstall(plugin)
      return .object(["id": .string(id), "installed": .bool(false)])
    case "plugin.run":
      guard plugin.isCommandPlugin, LocalPluginRegistry.isEnabled(id, defaults: preferences) else { throw AgentFault.denied }
      let cli = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("atlas")
      let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/atlas")
      let path = FileManager.default.isExecutableFile(atPath: helper.path) ? helper.path : cli?.path ?? "atlas"
      let selection = try waitForModel { await self.selectedCards?(store) ?? [] }
      let context = LocalPluginContext(workspaceID: store.workspaceID, workspaceDirectory: store.directory,
        canvasID: store.canvasID, selectedCardIDs: selection, atlasCLIPath: path, ipcDirectory: ipcDirectory)
      let result = try waitForModel { try await LocalPluginRegistry.run(plugin, context: context) }
      return .object(["stdout": .string(result.stdout),"stderr": .string(result.stderr),
        "exitCode": .number(Double(result.exitCode)), "timed_out": .bool(result.timedOut)])
    default: throw AgentFault.invalid
    }
  }

  package static var themeFile: URL {
    let trial = ProcessInfo.processInfo.environment["LIVING_ATLAS_TRIAL_HOME"]
    let base = trial.map { URL(fileURLWithPath: $0) } ?? URL.applicationSupportDirectory
    return base.appendingPathComponent("Living Atlas/theme.json")
  }

  private func configuration(_ req: AgentRequest) throws -> AgentValue {
    let p = req.params, file = Self.themeFile
    var profile = try preferences.data(forKey: "modelProfile").map { try JSONDecoder().decode(ProviderProfile.self, from: $0) }
    // Permit setting either half of the first profile without inventing a default provider.
    let pendingURL = "modelProfile.pendingURL", pendingModel = "modelProfile.pendingModel"
    var endpoint = profile?.endpoint.absoluteString ?? preferences.string(forKey: pendingURL)
    var modelName = profile?.model ?? preferences.string(forKey: pendingModel)
    var custom = [String: AgentValue]()
    if FileManager.default.fileExists(atPath: file.path) {
      do { custom = try JSONDecoder().decode(AgentFields.self, from: Data(contentsOf: file)) }
      catch { if p["theme"] != nil { throw AgentFault.invalid } }
    }
    if req.method == "config.set" {
      guard !p.isEmpty else { throw AgentFault.invalid }
      if p["provider-url"] != nil || p["model"] != nil {
        if let url = p["provider-url"]?.text {
          guard let validated = try? ProviderProfile(address: url, model: "validation") else { throw AgentFault.invalid }
          endpoint = validated.endpoint.absoluteString
        }
        if let model = p["model"]?.text {
          let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty else { throw AgentFault.invalid }
          modelName = name
        }
        if let model = modelName, let endpoint {
          if p["provider-url"] == nil, profile?.isCodexCLI == true { profile = try ProviderProfile(codexModel: model) }
          else if p["provider-url"] == nil, let account = profile?.subscriptionAccount {
            profile = try ProviderProfile(subscriptionAccount: account, model: model)
          } else { profile = try ProviderProfile(address: endpoint, model: model) }
        }
      }
      if let theme = p["theme"]?.text {
        guard custom["version"] == nil || custom["version"] == .number(1) else { throw AgentFault.invalid }
        custom["version"] = .number(1)
        custom["appearance"] = .string(theme)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(custom).write(to: file, options: .atomic)
        preferences.set(theme, forKey: "appearancePreference")
      }
      if p["model"] != nil || p["provider-url"] != nil {
        if let profile { preferences.set(try JSONEncoder().encode(profile), forKey: "modelProfile") }
        preferences.set(profile == nil ? endpoint : nil, forKey: pendingURL)
        preferences.set(profile == nil ? modelName : nil, forKey: pendingModel)
      }
      if case .bool(let smooth) = p["smooth-cursor"] { preferences.set(smooth, forKey: "writing.smoothCaret") }
      if case .bool(let access) = p["agent-enabled"] { preferences.set(access, forKey: "atlas.agent.enabled.v20") }
      preferences.synchronize()
    }
    // Do not serialize the profile, account registration, credentials or arbitrary theme metadata.
    func values(_ key: String, roles: Set<String>, pattern: String) -> AgentValue {
      let fields = custom[key]?.fields ?? [:]
      return .object(fields.filter { name, value in
        roles.contains(name) && value.text?.range(of: pattern, options: .regularExpression) != nil
      })
    }
    let theme = preferences.string(forKey: "appearancePreference") ?? custom["appearance"]?.text ?? "light"
    return .object(["theme": .string(["dark","system"].contains(theme) ? theme : "light"),
      "colors": values("colors", roles: ["ink","secondaryInk","accent","line","paper","inset","selection"], pattern: #"\A#[0-9a-fA-F]{6}\z"#),
      "fonts": values("fonts", roles: ["reading","code"], pattern: #"\A[A-Za-z0-9 _.-]{1,100}\z"#),
      "provider_url": .optional(endpoint), "model": .optional(modelName),
      "smooth_cursor": .bool(preferences.object(forKey: "writing.smoothCaret") as? Bool ?? true),
      "agent_enabled": .bool(enabled)])
  }
}
