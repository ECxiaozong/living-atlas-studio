import Foundation

public struct LocalPluginManifest: Codable, Equatable, Sendable {
  public let id: String
  public let name: String
  public let description: String?
  public let command: String
  public let args: [String]?
  public let icon: String?
  public let keywords: String?
  public let timeoutSeconds: Int?
}

public struct LocalPlugin: Identifiable, Equatable, Sendable {
  public let manifest: LocalPluginManifest
  public let directory: URL
  public let executable: URL

  public var id: String { manifest.id }
  public var name: String { manifest.name }
  public var description: String { manifest.description ?? "" }
  public var icon: String { manifest.icon ?? "puzzlepiece.extension" }
  public var keywords: String { manifest.keywords ?? "plugin 插件 \(manifest.id)" }
}

public struct LocalPluginContext: Sendable {
  public let workspaceID: String
  public let workspaceDirectory: URL
  public let canvasID: String
  public let selectedCardIDs: [String]
  public let atlasCLIPath: String
  public let ipcDirectory: String?

  public init(workspaceID: String, workspaceDirectory: URL, canvasID: String,
              selectedCardIDs: [String] = [], atlasCLIPath: String, ipcDirectory: String? = nil) {
    self.workspaceID = workspaceID
    self.workspaceDirectory = workspaceDirectory
    self.canvasID = canvasID
    self.selectedCardIDs = selectedCardIDs
    self.atlasCLIPath = atlasCLIPath
    self.ipcDirectory = ipcDirectory
  }
}

public struct LocalPluginExecutionResult: Equatable, Sendable {
  public let exitCode: Int32
  public let stdout: String
  public let stderr: String
  public let timedOut: Bool

  public var displayMessage: String {
    if timedOut { return "插件执行超时，已自动中止。" }
    let trimmedOut = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    if exitCode == 0 {
      if let data = trimmedOut.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let msg = obj["message"] as? String, !msg.isEmpty {
        return msg
      }
      return trimmedOut.isEmpty ? "插件已执行完成。" : String(trimmedOut.prefix(160))
    }
    return trimmedErr.isEmpty ? "插件执行失败（退出码 \(exitCode)）。" : String(trimmedErr.prefix(160))
  }
}

public enum LocalPluginRegistry {
  public static var defaultDirectory: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".living-atlas/plugins", isDirectory: true)
  }

  public static func discover(in directory: URL = defaultDirectory) -> [LocalPlugin] {
    let fs = FileManager.default
    guard let folders = try? fs.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
      return []
    }
    var plugins = [LocalPlugin]()
    for folder in folders where folder.hasDirectoryPath {
      let manifestURL = folder.appendingPathComponent("manifest.json")
      guard let data = try? Data(contentsOf: manifestURL),
        let manifest = try? JSONDecoder().decode(LocalPluginManifest.self, from: data),
        !manifest.id.isEmpty, !manifest.name.isEmpty, !manifest.command.isEmpty else { continue }
      let resolvedFolder = folder.standardizedFileURL.resolvingSymlinksInPath()
      let resolvedCommand = folder.appendingPathComponent(manifest.command).standardizedFileURL.resolvingSymlinksInPath()
      // Security boundary: plugin executable MUST stay inside its own plugin folder.
      guard resolvedCommand.path.hasPrefix(resolvedFolder.path + "/"),
        fs.fileExists(atPath: resolvedCommand.path) else { continue }
      plugins.append(LocalPlugin(manifest: manifest, directory: resolvedFolder, executable: resolvedCommand))
    }
    return plugins.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
  }

  @discardableResult
  public static func installSamplePlugin(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let fs = FileManager.default
    let folder = directory.appendingPathComponent("board-summary", isDirectory: true)
    try fs.createDirectory(at: folder, withIntermediateDirectories: true)

    let manifest = LocalPluginManifest(
      id: "board-summary",
      name: "统计当前画板结构",
      description: "通过本地插件统计当前画板的分组、卡片与已砍项数量",
      command: "run.py",
      args: [],
      icon: "chart.bar.doc.horizontal",
      keywords: "plugin stats summary 插件 统计 摘要",
      timeoutSeconds: 10
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)

    let script = """
    #!/usr/bin/env python3
    import json, os, subprocess

    cli = os.environ.get("LIVING_ATLAS_ATLAS_CLI", os.path.expanduser("~/.local/bin/atlas"))
    canvas_id = os.environ.get("LIVING_ATLAS_CANVAS_ID", "atlas")
    try:
      out = subprocess.check_output([cli, "board", "list"], text=True, timeout=6)
      data = json.loads(out)
      boards = data.get("result", {}).get("boards", [])
      matched = [b for b in boards if b.get("canvas_id") == canvas_id] or boards
      regions = sum(len(b.get("regions", [])) for b in matched)
      cards = sum(len(b.get("entries", [])) for b in matched)
      print(json.dumps({"message": f"当前画板共 {len(matched)} 个结构、{regions} 个分组、{cards} 张卡片。"}, ensure_ascii=False))
    except Exception as exc:
      print(json.dumps({"message": f"当前画板 ID：{canvas_id}（CLI 状态：{exc}）"}, ensure_ascii=False))
    """
    let scriptURL = folder.appendingPathComponent("run.py")
    try Data(script.utf8).write(to: scriptURL, options: .atomic)
    try fs.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

    return LocalPlugin(
      manifest: manifest,
      directory: folder.standardizedFileURL.resolvingSymlinksInPath(),
      executable: scriptURL.standardizedFileURL.resolvingSymlinksInPath()
    )
  }

  public static func run(_ plugin: LocalPlugin, context: LocalPluginContext) async throws -> LocalPluginExecutionResult {
    let timeout = max(1, min(60, plugin.manifest.timeoutSeconds ?? 15))
    return try await Task.detached(priority: .userInitiated) {
      let proc = Process()
      let isPython = plugin.executable.pathExtension.lowercased() == "py"
      let isShell = plugin.executable.pathExtension.lowercased() == "sh"
      if FileManager.default.isExecutableFile(atPath: plugin.executable.path) {
        proc.executableURL = plugin.executable
        proc.arguments = plugin.manifest.args ?? []
      } else if isPython {
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [plugin.executable.path] + (plugin.manifest.args ?? [])
      } else if isShell {
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [plugin.executable.path] + (plugin.manifest.args ?? [])
      } else {
        proc.executableURL = plugin.executable
        proc.arguments = plugin.manifest.args ?? []
      }
      proc.currentDirectoryURL = plugin.directory
      var env = ProcessInfo.processInfo.environment
      env["LIVING_ATLAS_WORKSPACE_ID"] = context.workspaceID
      env["LIVING_ATLAS_WORKSPACE_DIR"] = context.workspaceDirectory.path
      env["LIVING_ATLAS_CANVAS_ID"] = context.canvasID
      env["LIVING_ATLAS_SELECTED_CARDS"] = context.selectedCardIDs.joined(separator: ",")
      env["LIVING_ATLAS_ATLAS_CLI"] = context.atlasCLIPath
      if let ipc = context.ipcDirectory { env["LIVING_ATLAS_IPC_DIR"] = ipc }
      proc.environment = env

      let outPipe = Pipe()
      let errPipe = Pipe()
      proc.standardOutput = outPipe
      proc.standardError = errPipe

      try proc.run()
      let deadline = Date().addingTimeInterval(TimeInterval(timeout))
      var timedOut = false
      while proc.isRunning {
        if Date() >= deadline {
          timedOut = true
          proc.terminate()
          break
        }
        try? await Task.sleep(for: .milliseconds(30))
      }
      proc.waitUntilExit()
      let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      return LocalPluginExecutionResult(exitCode: proc.terminationStatus, stdout: stdout, stderr: stderr, timedOut: timedOut)
    }.value
  }
}
