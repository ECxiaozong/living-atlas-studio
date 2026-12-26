import AtlasCore
import AtlasIPC
import Darwin
import Foundation

func readInput(_ path: String) throws -> Data {
  let handle = path == "-" ? .standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
  defer { if path != "-" { try? handle.close() } }
  var result = Data()
  while let part = try handle.read(upToCount: 32_768), !part.isEmpty {
    result.append(part)
    guard result.count <= 1_048_576 else { throw AgentFault.invalid }
  }
  return result
}

do {
  var args = Array(CommandLine.arguments.dropFirst())
  if args.first == "mcp" {
    guard args.count == 1 else { throw AgentFault.invalid }
    let paths =
      ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
        AgentPaths(directory: URL(fileURLWithPath: $0))
      } ?? AgentPaths()
    MCPServer.run(paths: paths)
  }
  var project: String?
  if let i = args.firstIndex(of: "--project") {
    guard args.indices.contains(i + 1), !args[i+1].isEmpty, !args[i+1].hasPrefix("--") else { throw AgentFault.invalid }
    project = args[i+1]
    args.removeSubrange(i...i+1)
  }
  if args.last == "--help" || args == ["help"] {
    let info: [String: [String]] = [
      "commands": ["mcp", "ask", "board tour"] + AtlasCommandCatalog.commands.map(\.path),
      "options": ["--project DIR", "--workspace ID", "--request-id ID"] +
        Set(AtlasCommandCatalog.commands.flatMap { $0.flags.keys }).sorted().map { "--" + $0 },
      "board_usage": AtlasCommandCatalog.commands.flatMap(\.usage),
      "examples": [
        "atlas board create --title '海图计划' --markdown plan.md --apply --focus",
        "cat revised.md | atlas board sync --board BOARD_ID --markdown - --apply",
        "atlas board marks --board BOARD_ID --unresolved",
        "atlas blackboard export-handout --mode classroom_notes --include-references false --output notes.pdf",
        "atlas blackboard lesson-summary --canvas CANVAS_ID",
      ],
      "notes": [
        "board create reuses and names an empty active canvas or opens a separate canvas when it already contains cards or groups.",
        "Use --into-current to append here, --new-canvas for a separate page, or --canvas ID for a specific destination. Sync follows the board ID.",
        "Use # for modules, ## for mechanisms and indented - bullets for details. Keep atlas:KEY comments stable across revisions.",
        "Board JSON accepts a markdown field with optional structure, or nodes with stable key, parent, role, title, optional body and tags, and optional relations.",
        "Mutations honor the app grant. Check result.status for applied, reviewable or unchanged. Reuse --request-id to retry the same write.",
        "Rollbacks revert board changes and keep the immutable source document. Read additional marks with the returned next_offset.",
      ],
    ]
    let help = JSONEncoder()
    help.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let requested = args == ["ask", "--help"] ? "inquiry ask" : args.dropLast().joined(separator: " ")
    let command = requested == "board tour get" ? "board tour [get]" : requested
    let tourHelp = ["Provide JSON with stops and optional spotlight. Each stop takes one of key, region, card or viewport, plus optional title, speakerNote, curtain and aspect16x9. Set and reset preview the canvas route unless --apply is given."]
    let sketchHelp = ["Pass an elements array in a JSON object. Use x/y and width/height, points, near, or from and to. A stable id updates the same mark. Changes preview unless --apply is given. A board ID selects its canvas. Clear affects the entire selected layer."]
    let details = ["board sketch": sketchHelp, "board sketch draw": sketchHelp, "board sketch clear": sketchHelp,
      "board sketch import-excalidraw": sketchHelp, "board sketch remove": sketchHelp,"board list": [BoardCLIHelp.warnings], "board delete-region": [BoardCLIHelp.deleteRegion], "board sync": [BoardCLIHelp.prune, BoardCLIHelp.layout, BoardCLIHelp.warnings],
      "board layout": [BoardCLIHelp.layout, BoardCLIHelp.warnings], "board move": [BoardCLIHelp.move, BoardCLIHelp.warnings],
      "canvas snapshot": [BoardCLIHelp.snapshot], "widget open": [BoardCLIHelp.openWidget],
      "board diff": [CoreL10n.RevisionDiff.help], "board doctor": [CoreL10n.BoardDoctor.help],
      "board tags": [CoreL10n.BoardTags.help],
      "board tour": tourHelp, "board tour set": tourHelp, "board tour reset": tourHelp,
      "board templates": [CoreL10n.BoardTemplates.listHelp],
      "board link": [CoreL10n.CardLinks.help], "board link add": [CoreL10n.CardLinks.help],
      "board link remove": [CoreL10n.CardLinks.help]]
    var response = info
    if args.count > 1 {
      response = ["usage": (info["board_usage"] ?? []).filter { $0.hasPrefix(command) && !$0.hasPrefix(command + "-") }, "notes": details[command] ?? AtlasCommandCatalog.commands.filter { $0.path == requested }.map(\.summary)]
      if response["usage"]?.isEmpty == true {
        response["usage"] = (info["commands"] ?? []).filter { $0.hasPrefix(command) }
      }
    } else {
      response["notes", default: []] += [BoardCLIHelp.layout, BoardCLIHelp.move, BoardCLIHelp.warnings, BoardCLIHelp.snapshot]
    }
    FileHandle.standardOutput.write(try help.encode(response) + Data("\n".utf8))
    exit(0)
  }
  guard !args.isEmpty else {
    throw AgentFault(
      "USAGE",
      "atlas workspace list | read | search | content create | proposal submit | batch diff/apply/rollback | canvas list/create | board list/submit/create/sync/marks/mark-resolve。用 atlas --help 查看参数和示例。"
    )
  }
  let aliases = ["ask": "inquiry.ask", "propose": "proposal.submit", "diff": "batch.diff", "apply": "batch.apply", "rollback": "batch.rollback"]
  if let first = args.first, let method = aliases[first] { args.replaceSubrange(0...0, with: method.components(separatedBy: ".")) }
  if args.starts(with: ["board","tour"]), args.count == 2 || args[2].hasPrefix("--") { args.insert("get", at: 2) }
  guard let command = AtlasCommandCatalog.commands.first(where: { args.starts(with: $0.path.components(separatedBy: " ")) }),
        !command.local || project == nil else { throw AgentFault.invalid }
  args.removeFirst(command.path.components(separatedBy: " ").count)
  let method = command.method
  if method == "widget.install" {
    guard project == nil, let path = args.first, !path.hasPrefix("--"), args.count == 1 || (args.count == 3 && args[1] == "--plugins-dir") else {
      throw AgentFault.invalid
    }
    let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let directory = args.count == 3 ? URL(fileURLWithPath: (args[2] as NSString).expandingTildeInPath) : LocalPluginRegistry.defaultDirectory
    struct Receipt: Encodable { let pluginId, version: String; let doctor: WidgetPluginDoctor }
    do {
      let plugin = try LocalPluginRegistry.installLocal(source, in: directory)
      let result = Receipt(pluginId: plugin.id, version: plugin.version,
        doctor: WidgetPluginDoctor.inspect(pluginID: plugin.id, in: directory))
      FileHandle.standardOutput.write(try JSONEncoder().encode(result) + Data("\n".utf8))
      exit(0)
    } catch { throw AgentFault("PLUGIN_INSTALL", error.localizedDescription) }
  }
  if method == "widget.spec" || method == "widget.doctor" {
    if method == "widget.spec" {
      guard args.isEmpty else { throw AgentFault.invalid }
      FileHandle.standardOutput.write(try WidgetProtocolSpec.json() + Data("\n".utf8))
      exit(0)
    }
    var options: [String: String] = [:]
    while !args.isEmpty {
      let flag = args.removeFirst()
      guard ["--plugin", "--plugins-dir"].contains(flag), options[flag] == nil,
        let value = args.first, !value.isEmpty, !value.hasPrefix("--") else { throw AgentFault.invalid }
      options[flag] = args.removeFirst()
    }
    guard let pluginID = options["--plugin"] else { throw AgentFault.invalid }
    let directory = options["--plugins-dir"].map {
      URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
    } ?? LocalPluginRegistry.defaultDirectory
    let report = WidgetPluginDoctor.inspect(pluginID: pluginID, in: directory)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write(try encoder.encode(report) + Data("\n".utf8))
    exit(report.ok ? 0 : 2)
  }
  var workspace: String?
  var id = UUID().uuidString
  var params: [String: AgentValue] = [:]
  if let action = command.action { params["action"] = .string(action) }
  let boardWrite = ["board.create", "board.sync"].contains(method)
  let flags = command.flags
  var seen = Set<String>()
  let acceptsWorkspacePath = [AgentBoardOutline.method, AgentObsidianExport.method, AgentObsidianCardExport.method].contains(method)
  while !args.isEmpty {
    let flag = args.removeFirst()
    let key = String(flag.dropFirst(2))
    guard flag.hasPrefix("--"), seen.insert(flag).inserted,
          flags[key] != nil || flag == "--workspace" || flag == "--request-id" else { throw AgentFault.invalid }
    if command.switches.contains(key) {
      params[String(flag.dropFirst(2))] = .bool(true)
      continue
    }
    if method == "board.create", flag == "--template", args.first?.hasPrefix("--") != false {
      _ = try BoardTemplateCatalog.require(id: nil)
    }
    guard !args.isEmpty else { throw AgentFault.invalid }
    let value = args.removeFirst()
    if method == BlackboardDiagramCheck.method, key == "json" || key == "markdown" {
      // Keep malformed JSON and Markdown front matter intact for the shared preflight.
      params[key] = .string(value)
      continue
    }
    guard !value.hasPrefix("--"), !acceptsWorkspacePath || !value.isEmpty || flag == "--query" else { throw AgentFault.invalid }
    switch flags[key] {
    case .body:
      if value == "-" || (!method.hasPrefix("inbox.") && FileManager.default.fileExists(atPath: value)) {
        guard let text = String(data: try readInput(value), encoding: .utf8) else { throw AgentFault.invalid }
        params[key] = .string(text)
      } else { params[key] = .string(value) }
      continue
    case .boolean:
      guard let b = Bool(value) else { throw AgentFault.invalid }
      params[key] = .bool(b)
      continue
    case .strings where key != "scope":
      params[key] = .list(value.split(separator: ",").map { .string($0.trimmingCharacters(in: .whitespaces)) })
      continue
    case .path:
      guard !value.isEmpty else { throw AgentFault.invalid }
      params[key] = .string(URL(fileURLWithPath: value).path)
      continue
    case .number:
      guard let number = Double(value), number.isFinite else { throw AgentFault.invalid }
      params[key.replacingOccurrences(of: "-", with: "_")] = .number(number)
      continue
    case .integer:
      guard let n = Int(value) else { throw AgentFault.invalid }
      params[key] = .number(Double(n))
      continue
    default: break
    }
    switch flag {
    case "--workspace" where acceptsWorkspacePath:
      // Workspace IDs use the usual credential lookup. Resolve directory arguments in the caller’s cwd.
      if value.contains("/") || FileManager.default.fileExists(atPath: value) {
        workspace = URL(fileURLWithPath: value).resolvingSymlinksInPath().standardizedFileURL.path
      } else { workspace = value }
    case "--workspace": workspace = value
    case "--request-id": id = value
    case "--template" where method == "board.create":
      guard params["template"] == nil else { throw AgentFault.invalid }
      params["template"] = .string(value)
    case "--markdown" where boardWrite, "--json" where boardWrite:
      let key = flag == "--markdown" ? "markdown" : "structure"
      guard params[key] == nil else { throw AgentFault.invalid }
      params[key] = .string(value)
    case "--json" where method == "ui.drawing":
      let data = try JSONDecoder().decode(AgentValue.self, from: readInput(value))
      guard case .list(let points) = data.fields?["points"] ?? data else { throw AgentFault.invalid }
      params["points"] = .list(points)
    case "--json" where method == "blackboard.layout-problems":
      let data = try JSONDecoder().decode(AgentValue.self, from: readInput(value))
      guard case .list(let items) = data.fields?["problems"] ?? data else { throw AgentFault.invalid }
      params["problems"] = .list(try items.map { item in
        guard var fields = item.fields, let image = fields["image"]?.text, !image.isEmpty else { throw AgentFault.invalid }
        fields["image"] = .string(URL(fileURLWithPath: image).path)
        return .object(fields)
      })
    case "--json" where method == AgentBoardSketch.method:
      let payload = try JSONDecoder().decode([String: AgentValue].self, from: readInput(value))
      guard params["elements"] == nil, payload.count == 1, let elements = payload["elements"] else { throw AgentFault.invalid }
      params["elements"] = elements
    case "--file" where method == AgentBoardSketch.method:
      guard params["document"] == nil else { throw AgentFault.invalid }
      params["document"] = try JSONDecoder().decode(AgentValue.self, from: readInput(value))
    case "--json" where method == AgentBoardTour.method:
      let payload = try JSONDecoder().decode([String: AgentValue].self, from: readInput(value))
      guard params["stops"] == nil, payload["stops"] != nil,
        Set(payload.keys).isSubset(of: ["stops", "spotlight"]) else { throw AgentFault.invalid }
      params.merge(payload) { old, _ in old }
    case "--json" where flags[key] == .object:
      params["proposal"] = try JSONDecoder().decode(AgentValue.self, from: readInput(value))
    case "--json":
      let data = value == "-" ? try readInput(value) : Data(value.utf8)
      params = try JSONDecoder().decode([String: AgentValue].self, from: data)
    case "--scope" where method == AgentObsidianExport.method:
      params["scope"] = .string(value)
    case "--scope":
      params["scope"] = try .encoded(JSONDecoder().decode([String].self, from: Data(value.utf8)))
    default: params[key] = .string(value)
    }
  }
  if method == "board.create" { try BoardTemplateCatalog.validateInput(params) }
  if boardWrite {
    guard params["markdown"] == nil || params["structure"] == nil else { throw AgentFault.invalid }
    if let path = params["markdown"]?.text {
      guard let markdown = try String(data: readInput(path), encoding: .utf8) else { throw AgentFault.invalid }
      params["markdown"] = .string(markdown)
      let files = BoardMarkdownMedia.localImageFiles(in: markdown, input: path)
      if !files.isEmpty { params["images"] = .object(files) }
    }
    if let path = params["structure"]?.text {
      params["structure"] = try JSONDecoder().decode(AgentValue.self, from: readInput(path))
    }
  }
  let reportFormat: AgentBoardReportFormat?
  switch method {
  case AgentBoardTour.method: reportFormat = try AgentBoardTour(params: params).format
  case AgentBoardOutline.method: reportFormat = try AgentBoardOutline(params: params).format
  case "board.report": reportFormat = .markdown
  case AgentBoardDiff.method: reportFormat = try AgentBoardDiff(params: params).format
  case _ where AgentBoardReportFormat.methods.contains(method):
    reportFormat = try AgentBoardReportFormat(parameter: params["format"])
  default: reportFormat = nil
  }
  if method == AgentBoardSketch.method { _ = try AgentBoardSketch(params: params) }
  if method == AgentWidgetOpen.method { _ = try AgentWidgetOpen(params: params) }
  if method == AgentObsidianCardExport.method { _ = try AgentObsidianCardExport(params: params) }
  if method == AgentObsidianExport.method { _ = try AgentObsidianExport(params: params) }
  if method == AgentCanvasSnapshot.method { _ = try AgentCanvasSnapshot(params: params) }
  let paths =
    ProcessInfo.processInfo.environment["LIVING_ATLAS_IPC_DIR"].map {
      AgentPaths(directory: URL(fileURLWithPath: $0))
    } ?? AgentPaths()
  try command.validate(params)
  let result = try execute(command, workspace: workspace, project: project, params: params, id: id, paths: paths)
  if reportFormat == .markdown, result.error == nil {
    guard let markdown = result.result?.text else { throw AgentFault.invalid }
    FileHandle.standardOutput.write(Data(markdown.utf8))
    exit(0)
  }
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  FileHandle.standardOutput.write(try encoder.encode(result) + Data("\n".utf8))
  if result.error != nil { exit(2) }
} catch {
  let fault = error as? AgentFault ?? .invalid
  let data = try JSONEncoder().encode(AgentReply(nil, error: fault))
  FileHandle.standardOutput.write(data + Data("\n".utf8))
  FileHandle.standardError.write(Data((fault.localizedDescription + "\n").utf8))
  exit(2)
}
