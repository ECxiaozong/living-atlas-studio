import AppKit
import AtlasCore
import AtlasIPC

private func preferences() throws -> UserDefaults {
  let env = ProcessInfo.processInfo.environment
  var domain = "local.livingatlas.mac"
  if let home = env["LIVING_ATLAS_TRIAL_HOME"] ?? env["CFFIXED_USER_HOME"], home.hasPrefix("/") {
    let file = URL(fileURLWithPath: home).appendingPathComponent("preferences-id")
    if FileManager.default.fileExists(atPath: file.path) {
      let id = try String(contentsOf: file, encoding: .utf8)
      guard UUID(uuidString: id) != nil else { throw AgentFault.denied }
      domain = "local.livingatlas.trial." + id
    }
  }
  guard let defaults = UserDefaults(suiteName: domain) else { throw AgentFault.denied }
  return defaults
}

private func launch(project: URL?) throws {
  let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
  var folder = executable.deletingLastPathComponent()
  var candidates: [URL] = []
  for _ in 0..<5 {
    if folder.pathExtension == "app" { candidates.append(folder) }
    for name in ["Living Atlas.app", "LivingAtlas.app"] { candidates.append(folder.appendingPathComponent(name)) }
    candidates.append(folder.appendingPathComponent("dist/Living Atlas.app"))
    folder.deleteLastPathComponent()
  }
  if let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.livingatlas.mac") {
    candidates.append(installed)
  }
  guard let app = candidates.first(where: { Bundle(url: $0)?.bundleIdentifier == "local.livingatlas.mac" })
  else { throw AgentFault.absent }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
  process.arguments = [app.path] + (project.map { ["--args", "--project", $0.path] } ?? [])
  try process.run()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else { throw AgentFault.absent }
}

func execute(_ command: AtlasCommandDescriptor, workspace: String?, project: String?,
             params: [String: AgentValue], id: String, paths: AgentPaths) throws -> AgentReply {
  let method = command.method
  func ipc(_ method: String, _ target: String?, _ args: [String: AgentValue]) throws -> AgentReply {
    try AgentClient.request(method: method, workspace: target, params: args, id: id, paths: paths)
  }
  if method == BlackboardDiagramCheck.method {
    // Resolve files in the caller's process only. Never forward paths to the app.
    var input = params
    if let (key, value) = params.first, let text = value.text, text.utf8.count < Int(PATH_MAX),
       !text.contains(where: \.isNewline), !text.utf8.contains(0) {
      let path = (text as NSString).expandingTildeInPath
      if FileManager.default.fileExists(atPath: path) {
        let url = URL(fileURLWithPath: path)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw AgentFault.invalid }
        input[key] = .string(try String(contentsOf: url, encoding: .utf8))
      }
    }
    return AgentReply(id, result: try BlackboardDiagramCheck.report(input))
  }
  if method == "widget.spec" {
    return AgentReply(id, result: try JSONDecoder().decode(AgentValue.self, from: WidgetProtocolSpec.json()))
  }
  if method == "widget.doctor", let plugin = params["plugin"]?.text {
    let directory = params["plugins-dir"]?.text.map { URL(fileURLWithPath: $0) } ?? LocalPluginRegistry.defaultDirectory
    return AgentReply(id, result: try .encoded(WidgetPluginDoctor.inspect(pluginID: plugin, in: directory)))
  }
  if params["launch"] == .bool(true), let start = AtlasCommandCatalog.lookup("app.launch") {
    let launched = try execute(start, workspace: workspace, project: project, params: ["wait": .bool(true)], id: id, paths: paths)
    if let error = launched.error { throw error }
    var args = params
    args.removeValue(forKey: "launch")
    let deadline = ProcessInfo.processInfo.systemUptime + 15
    repeat {
      do {
        let reply = try execute(command, workspace: workspace, project: project, params: args, id: id, paths: paths)
        if reply.error?.code != "UI_NOT_READY" { return reply }
      } catch let fault as AgentFault where fault.code == "APP_NOT_RUNNING" {}
      Thread.sleep(forTimeInterval: 0.1)
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw AgentFault.absent
  }
  if method == "board.templates" {
    guard workspace == nil, params.isEmpty else { throw AgentFault.invalid }
    return AgentReply(id, result: BoardTemplateCatalog.listing)
  }
  // Existing commands remain socket-only unless a project directory was explicitly supplied.
  if project == nil && !method.hasPrefix("app.") { return try ipc(method, workspace, params) }
  let directory = project.map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL }
  let service = try AtlasAgentService(paths: paths, preferences: preferences())
  guard service.enabled else { throw AgentFault.denied }
  func status() throws -> AgentReply? {
    do {
      let reply = try ipc("app.status", nil, [:])
      // Older GUI builds can report identity but cannot confirm an exact project path.
      if reply.error?.code == "UNKNOWN_COMMAND" {
        let listing = try ipc("workspace.list", nil, [:])
        if let error = listing.error { throw error }
        guard case .list(let items) = listing.result?.fields?["workspaces"],
              let workspace = items.first?.fields, let idValue = workspace["id"], let title = workspace["title"]
        else { throw AgentFault.invalid }
        return AgentReply(id, result: .object(["running": .bool(true), "workspace_id": idValue, "title": title]))
      }
      if let error = reply.error { throw error }
      return reply
    } catch let error as AgentFault where error.code == "APP_NOT_RUNNING" { return nil }
  }
  let active = try status()
  if method == "app.status" {
    return active ?? AgentReply(id, result: .object(["running": .bool(false)]))
  }
  let current = active?.result?.fields?["project_dir"]?.text
  let destination = method == "workspace.create" ? params["path"]?.text : method == "package.import" ? params["output"]?.text : nil
  if let directory, let destination,
     directory.path == URL(fileURLWithPath: destination).resolvingSymlinksInPath().standardizedFileURL.path {
    guard workspace == nil else { throw AgentFault.invalid }
    return try service.headless(.init(method: method, workspace: nil, params: params, capability: "", requestID: id), directory: directory)
  }
  if method == "app.launch" {
    if let directory { _ = try service.checkProject(directory, workspace: workspace) }
    if let active {
      if let directory, current != directory.path { return try ipc("workspace.open", nil, ["path": .string(directory.path)]) }
      return active
    }
    try launch(project: directory)
    if params["wait"] == .bool(true) {
      let deadline = ProcessInfo.processInfo.systemUptime + 15
      repeat {
        Thread.sleep(forTimeInterval: 0.1)
        if let reply = try status(), directory == nil || reply.result?.fields?["project_dir"]?.text == directory?.path { return reply }
      } while ProcessInfo.processInfo.systemUptime < deadline
      throw AgentFault.absent
    }
    return AgentReply(id, result: .object(["launched": .bool(true)]))
  }
  guard let directory else { throw AgentFault.invalid }
  if method == "workspace.open" {
    guard current == directory.path || params["path"]?.text == directory.path else { throw AgentFault.invalid }
    return try ipc(method, workspace, params)
  }
  if current == directory.path {
    // Bind the second request to the probed directory even if the GUI switches between requests.
    return try AgentClient.request(method: method, workspace: workspace, params: params, id: id, paths: paths,
                                   projectDirectory: directory.path)
  }
  guard command.supportsHeadless(params) else { throw AgentFault.absent }
  return try service.headless(.init(method: method, workspace: workspace, params: params, capability: "", requestID: id), directory: directory)
}
