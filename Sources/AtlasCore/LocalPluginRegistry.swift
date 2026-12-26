import Darwin
import Foundation

public struct LocalPluginManifest: Codable, Equatable, Sendable {
  public var schemaVersion: Int? = 1
  public let id: String
  public let name: String
  public var version: String? = nil
  public let description: String?
  public var command: String? = nil
  public let args: [String]?
  public let icon: String?
  public let keywords: String?
  public let timeoutSeconds: Int?
  public var widget: LocalWidgetPluginSpec? = nil

  public var effectiveSchemaVersion: Int { schemaVersion ?? 1 }
}

public struct LocalWidgetInlineSpec: Codable, Equatable, Sendable {
  public let supported: Bool
  public let actionLabel: String?
  public let minWidth: Int?
  public let minHeight: Int?

  public init(supported: Bool, actionLabel: String? = nil, minWidth: Int? = nil, minHeight: Int? = nil) {
    self.supported = supported
    self.actionLabel = actionLabel
    self.minWidth = minWidth
    self.minHeight = minHeight
  }
}

public struct LocalWidgetSidebarSpec: Codable, Equatable, Sendable {
  public let supported: Bool
  public let label: String?
  public let icon: String?
  public let defaultMode: String?
  public let keepAlive: Bool?

  public init(supported: Bool, label: String? = nil, icon: String? = nil,
              defaultMode: String? = nil, keepAlive: Bool? = nil) {
    self.supported = supported
    self.label = label
    self.icon = icon
    self.defaultMode = defaultMode
    self.keepAlive = keepAlive
  }
}

public struct LocalWidgetPluginSpec: Codable, Equatable, Sendable {
  public let entry: String
  public var actionLabel: String? = nil
  public var devUrl: String? = nil
  public var allowFileBridge: Bool? = nil
  public var defaultWidth: Int? = nil
  public var defaultHeight: Int? = nil
  public let sidebar: LocalWidgetSidebarSpec?
  public let inline: LocalWidgetInlineSpec?

  public init(entry: String, actionLabel: String? = nil, devUrl: String? = nil, allowFileBridge: Bool? = nil,
              defaultWidth: Int? = nil, defaultHeight: Int? = nil, inline: LocalWidgetInlineSpec? = nil,
              sidebar: LocalWidgetSidebarSpec? = nil) {
    self.sidebar = sidebar
    self.entry = entry
    self.actionLabel = actionLabel
    self.devUrl = devUrl
    self.allowFileBridge = allowFileBridge
    self.defaultWidth = defaultWidth
    self.defaultHeight = defaultHeight
    self.inline = inline
  }

  public static func developmentURL(_ value: String?) -> URL? {
    guard let value, let components = URLComponents(string: value),
      components.scheme?.lowercased() == "http",
      let host = components.encodedHost?.lowercased(), ["localhost", "127.0.0.1", "[::1]"].contains(host),
      components.user == nil, components.password == nil,
      components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
    return components.url
  }
}

public struct LocalPlugin: Identifiable, Equatable, Sendable {
  public let manifest: LocalPluginManifest
  public let directory: URL
  public let installLocation: URL
  public let isSymlink: Bool
  public let executable: URL?
  public let widgetEntry: URL?
  fileprivate let installRoot: URL
  fileprivate let installFileNumber: UInt64?

  public var id: String { manifest.id }
  public var name: String { manifest.name }
  public var version: String { manifest.version ?? "" }
  public var description: String { manifest.description ?? "" }
  public var icon: String { manifest.icon ?? "puzzlepiece.extension" }
  public var keywords: String { manifest.keywords ?? "plugin 插件 \(manifest.id)" }
  public var widget: LocalWidgetPluginSpec? { manifest.widget }
  public var isCommandPlugin: Bool { executable != nil }
  public var isWidgetPlugin: Bool { widget != nil && widgetEntry != nil }

  public var isSidebarWorkbenchPlugin: Bool { isWidgetPlugin && widget?.sidebar?.supported == true }
  public var sidebarLabel: String { sidebarValue(widget?.sidebar?.label) ?? name }
  public var sidebarIcon: String { sidebarValue(widget?.sidebar?.icon) ?? icon }
  public var sidebarDefaultMode: String { sidebarValue(widget?.sidebar?.defaultMode) ?? "edit" }
  public var sidebarKeepAlive: Bool { widget?.sidebar?.keepAlive ?? true }

  private func sidebarValue(_ raw: String?) -> String? {
    guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
  }

  public var widgetSnippet: String {
    guard isWidgetPlugin, let widget else { return "" }
    var lines = ["```atlas-widget", "plugin: \(id)"]
    if let label = widget.actionLabel?.split(whereSeparator: \.isNewline).joined(separator: " ")
      .trimmingCharacters(in: .whitespaces), !label.isEmpty {
      lines.append("action: \(label)")
    }
    if widget.allowFileBridge == true { lines.append("# file: /path/to/your-file") }
    lines.append("```")
    return lines.joined(separator: "\n")
  }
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
    if timedOut { return CoreL10n.Plugins.timedOut }
    let trimmedOut = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    if exitCode == 0 {
      if let data = trimmedOut.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let msg = obj["message"] as? String, !msg.isEmpty {
        return msg
      }
      return trimmedOut.isEmpty ? CoreL10n.Plugins.completed : String(trimmedOut.prefix(160))
    }
    return trimmedErr.isEmpty ? CoreL10n.Plugins.runFailed(Int(exitCode)) : String(trimmedErr.prefix(160))
  }
}

public enum LocalPluginRegistry {
  private static let disabledIDsKey = "plugins.disabledIDs"
  private static let preferencesLock = NSLock()
  private static let installationLock = NSLock()

  public enum InstallationError: LocalizedError, Sendable {
    case invalidPlugin, overlappingFolders, installationChanged

    public var errorDescription: String? {
      switch self {
      case .invalidPlugin: CoreL10n.Plugins.invalidPlugin
      case .overlappingFolders: CoreL10n.Plugins.overlappingFolders
      case .installationChanged: CoreL10n.Plugins.installationChanged
      }
    }
  }

  package static func installLocal(_ source: URL, in directory: URL) throws -> LocalPlugin {
    if try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
      return try installFromFolder(source, link: false, in: directory)
    }
    return try PluginPackageInstaller().installFromZip(source, into: directory)
  }

  public static var defaultDirectory: URL {
    let trial = ProcessInfo.processInfo.environment["LIVING_ATLAS_TRIAL_HOME"]
    return (trial.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser)
      .appendingPathComponent(".living-atlas/plugins", isDirectory: true)
  }

  public static func discover(in directory: URL = defaultDirectory) -> [LocalPlugin] {
    let root = directory.resolvingSymlinksInPath().standardizedFileURL
    guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]) else {
      return []
    }
    return folders.compactMap { folder in
      let location = root.appendingPathComponent(folder.lastPathComponent, isDirectory: false)
      return loadPlugin(at: location, in: root)
    }.sorted {
      ($0.name, $0.id, $0.directory.path, $0.installLocation.path) <
        ($1.name, $1.id, $1.directory.path, $1.installLocation.path)
    }
  }

  public static func disabledIDs(in defaults: UserDefaults = .standard) -> Set<String> {
    Set(defaults.stringArray(forKey: disabledIDsKey) ?? [])
  }

  public static func setEnabled(_ enabled: Bool, pluginID: String, defaults: UserDefaults = .standard) {
    preferencesLock.withLock {
      var disabled = disabledIDs(in: defaults)
      if enabled { disabled.remove(pluginID) } else { disabled.insert(pluginID) }
      defaults.set(disabled.sorted(), forKey: disabledIDsKey)
    }
  }

  public static func isEnabled(_ pluginID: String, defaults: UserDefaults = .standard) -> Bool {
    !disabledIDs(in: defaults).contains(pluginID)
  }

  /// Checks both the user's preference and the installed command and widget plugins.
  public static func isPluginEnabled(_ id: String, in directory: URL = defaultDirectory,
                                     defaults: UserDefaults = .standard) -> Bool {
    isEnabled(id, defaults: defaults) && discover(in: directory).contains { $0.id == id }
  }

  @discardableResult
  public static func installFromFolder(_ sourceFolder: URL, link: Bool, in directory: URL = defaultDirectory) throws -> LocalPlugin {
    try installationLock.withLock {
      let source = sourceFolder.resolvingSymlinksInPath().standardizedFileURL
      let plugin = try validatedPlugin(at: source, in: source.deletingLastPathComponent())
      let requestedRoot = directory.resolvingSymlinksInPath().standardizedFileURL
      guard requestedRoot.path != source.path, !requestedRoot.path.hasPrefix(source.path + "/") else {
        throw InstallationError.overlappingFolders
      }
      let root = try createInstallRoot(directory)
      let target = root.appendingPathComponent(plugin.id, isDirectory: false)
      let fs = FileManager.default
      var relationship: FileManager.URLRelationship = .other
      try fs.getRelationship(&relationship, ofDirectoryAt: source, toItemAt: root)
      guard relationship == .other else { throw InstallationError.overlappingFolders }
      if try itemAttributes(at: target)?[.type] as? FileAttributeType == .typeDirectory {
        try fs.getRelationship(&relationship, ofDirectoryAt: target, toItemAt: source)
        guard relationship == .other else { throw InstallationError.overlappingFolders }
        try fs.getRelationship(&relationship, ofDirectoryAt: source, toItemAt: target)
        guard relationship == .other else { throw InstallationError.overlappingFolders }
      }
      return try install(at: target, in: root, replacing: !link) { staged in
        if link { try fs.createSymbolicLink(at: staged, withDestinationURL: source) }
        else {
          try fs.copyItem(at: source, to: staged)
          try WidgetPluginDoctor.diagnose(at: staged, expectedID: plugin.id).requireHealthy()
        }
      }
    }
  }

  public static func uninstall(_ plugin: LocalPlugin) throws {
    try installationLock.withLock {
      let location = plugin.installLocation
      let parent = location.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
      let fs = FileManager.default
      guard parent.path == plugin.installRoot.path else { throw InstallationError.installationChanged }
      let lock = try lockInstallDirectory(parent)
      defer { close(lock) }
      guard let attributes = try itemAttributes(at: location),
        attributes[.type] as? FileAttributeType == (plugin.isSymlink ? .typeSymbolicLink : .typeDirectory),
        (attributes[.systemFileNumber] as? NSNumber)?.uint64Value == plugin.installFileNumber else {
        throw InstallationError.installationChanged
      }
      if plugin.isSymlink {
        // unlink also works for dangling links and cannot recursively remove a directory.
        guard unlink(location.path) == 0 else {
          throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: location.path])
        }
      } else {
        try fs.removeItem(at: location)
      }
    }
  }

  private static func loadPlugin(at location: URL, in installRoot: URL) -> LocalPlugin? {
    let fs = FileManager.default
    let root = location.resolvingSymlinksInPath().standardizedFileURL
    guard let attributes = try? fs.attributesOfItem(atPath: location.path),
      let type = attributes[.type] as? FileAttributeType, [.typeDirectory, .typeSymbolicLink].contains(type),
      (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
      let manifestURL = containedFile("manifest.json", in: root),
      let data = try? Data(contentsOf: manifestURL),
      let manifest = try? JSONDecoder().decode(LocalPluginManifest.self, from: data),
      WidgetProtocolSpec.manifestVersions.contains(manifest.effectiveSchemaVersion),
      !manifest.id.isEmpty, !manifest.name.isEmpty else { return nil }
    let executable = manifest.command.flatMap { containedFile($0, in: root) }
    let widgetEntry = manifest.widget.flatMap {
      // The ID is also the authority of the widget origin.
      guard safeID(manifest.id), let entry = containedFile($0.entry, in: root),
        ["html", "htm"].contains(entry.pathExtension.lowercased()) else { return nil as URL? }
      return entry
    }
    guard executable != nil || widgetEntry != nil else { return nil }
    return LocalPlugin(manifest: manifest, directory: root, installLocation: location,
      isSymlink: type == .typeSymbolicLink, executable: executable, widgetEntry: widgetEntry, installRoot: installRoot,
      installFileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value)
  }

  static func safeID(_ id: String) -> Bool {
    id.wholeMatch(of: #/[A-Za-z0-9_][A-Za-z0-9._-]*/#) != nil
  }

  private static func validatedPlugin(at location: URL, in root: URL) throws -> LocalPlugin {
    guard let plugin = loadPlugin(at: location, in: root), safeID(plugin.id),
      !plugin.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      plugin.manifest.command == nil || plugin.isCommandPlugin,
      plugin.widget == nil || plugin.isWidgetPlugin,
      plugin.widget?.devUrl == nil || LocalWidgetPluginSpec.developmentURL(plugin.widget?.devUrl) != nil else {
      throw InstallationError.invalidPlugin
    }
    return plugin
  }

  private static func createInstallRoot(_ directory: URL) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.resolvingSymlinksInPath().standardizedFileURL
  }

  private static func itemAttributes(at url: URL) throws -> [FileAttributeKey: Any]? {
    do { return try FileManager.default.attributesOfItem(atPath: url.path) }
    catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { return nil }
  }

  // The CLI and the app can publish or uninstall simultaneously. Lock the directory inode
  // during the identity check, rename and possible rollback without creating a visible lock file.
  private static func lockInstallDirectory(_ root: URL) throws -> Int32 {
    let descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    guard flock(descriptor, LOCK_EX) == 0 else {
      let error = errno
      close(descriptor)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
    }
    return descriptor
  }

  private static func install(at target: URL, in root: URL, replacing: Bool, prepare: (URL) throws -> Void) throws -> LocalPlugin {
    let fs = FileManager.default
    let staging = root.appendingPathComponent(".plugin-install-\(UUID().uuidString)")
    let candidate = staging.appendingPathComponent("candidate")
    try fs.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var keepPrevious = false
    defer { if !keepPrevious { try? fs.removeItem(at: staging) } }
    try prepare(candidate)
    guard try validatedPlugin(at: candidate, in: staging).id == target.lastPathComponent else {
      throw InstallationError.invalidPlugin
    }
    let lock = try lockInstallDirectory(root)
    defer { close(lock) }
    let attributes = try itemAttributes(at: target)
    if let attributes {
      guard replacing, let type = attributes[.type] as? FileAttributeType,
        type == .typeDirectory || type == .typeSymbolicLink else { throw CocoaError(.fileWriteFileExists) }
    }
    // Both names are on the same volume. Swap the directory entries themselves, including dangling links.
    let flags = attributes == nil ? RENAME_EXCL : RENAME_SWAP
    guard renamex_np(candidate.path, target.path, UInt32(flags)) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    do {
      return try validatedPlugin(at: target, in: root)
    } catch {
      if attributes != nil {
        keepPrevious = renamex_np(candidate.path, target.path, UInt32(RENAME_SWAP)) != 0
      } else {
        try? fs.removeItem(at: target)
      }
      throw error
    }
  }

  public static func discoverCommands(in directory: URL = defaultDirectory) -> [LocalPlugin] {
    discover(in: directory).filter(\.isCommandPlugin)
  }

  public static func discoverWidgets(in directory: URL = defaultDirectory) -> [LocalPlugin] {
    discover(in: directory).filter(\.isWidgetPlugin)
  }

  public static func widget(id: String, in directory: URL = defaultDirectory) -> LocalPlugin? {
    discoverWidgets(in: directory).first { $0.id == id }
  }

  public static func resolveAsset(plugin: LocalPlugin, relativePath: String) -> URL? {
    resolveAsset(relativePath, in: plugin.directory)
  }

  static func resolveAsset(_ relativePath: String, in root: URL) -> URL? {
    guard let decoded = relativePath.removingPercentEncoding, safeRelativePath(relativePath),
      safeRelativePath(decoded) else { return nil }
    // Validate nested encodings without repeatedly decoding the on-disk name.
    var candidate = decoded
    while let next = candidate.removingPercentEncoding, next != candidate {
      guard safeRelativePath(next) else { return nil }
      candidate = next
    }
    return containedFile(decoded, in: root)
  }

  private static func safeRelativePath(_ path: String) -> Bool {
    !path.isEmpty && !path.hasPrefix("/") && !path.hasPrefix("~") &&
      !path.contains("\\") && !path.contains("\0") && !path.contains(":") &&
      !path.split(separator: "/").contains("..")
  }

  static func containedFile(_ path: String, in root: URL) -> URL? {
    guard safeRelativePath(path) else { return nil }
    let file = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
    guard file.path.hasPrefix(root.path + "/"),
      (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
    return file
  }

  @discardableResult
  public static func installSamplePlugin(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let fs = FileManager.default
    let manifest = LocalPluginManifest(
      id: "board-summary",
      name: CoreL10n.Plugins.sampleCommandName,
      version: "1.0.0",
      description: CoreL10n.Plugins.sampleCommandDescription,
      command: "run.py",
      args: [CoreL10n.Plugins.summaryResult("{boards}", "{regions}", "{cards}"), CoreL10n.Plugins.summaryUnavailable],
      icon: "chart.bar.doc.horizontal",
      keywords: "plugin stats summary 插件 统计 摘要",
      timeoutSeconds: 10
    )

    let script = """
    #!/usr/bin/env python3
    import json, os, subprocess, sys

    cli = os.environ["LIVING_ATLAS_ATLAS_CLI"]
    workspace_id = os.environ["LIVING_ATLAS_WORKSPACE_ID"]
    canvas_id = os.environ["LIVING_ATLAS_CANVAS_ID"]
    try:
      out = subprocess.check_output([cli, "board", "list", "--workspace", workspace_id],
                                    text=True, timeout=6, stderr=subprocess.DEVNULL)
      boards = json.loads(out)["result"]["boards"]
      matched = [b for b in boards if b.get("canvas_id") == canvas_id]
      regions = sum(len(b.get("regions", [])) for b in matched)
      cards = sum(len(b.get("entries", [])) for b in matched)
      message = sys.argv[1].format(boards=len(matched), regions=regions, cards=cards)
      print(json.dumps({"message": message}, ensure_ascii=False))
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
      sys.stderr.write(sys.argv[2])
      sys.exit(1)
    """
    return try installBundledSample(manifest, in: directory) { folder in
      let scriptURL = folder.appendingPathComponent("run.py")
      try Data(script.utf8).write(to: scriptURL)
      try fs.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }
  }

  static func installBundledSample(_ manifest: LocalPluginManifest, in directory: URL,
                                   writeFiles: (URL) throws -> Void) throws -> LocalPlugin {
    try installationLock.withLock {
      let root = try createInstallRoot(directory)
      let existing = discover(in: root).first { $0.id == manifest.id }
      if let existing,
        let current = SemanticVersion(existing.version), let offered = SemanticVersion(manifest.version ?? ""),
        current >= offered { return existing }
      let target = root.appendingPathComponent(manifest.id, isDirectory: false)
      return try install(at: target, in: root, replacing: existing?.installLocation == target) { folder in
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try writeFiles(folder)
        try WidgetPluginDoctor.diagnose(at: folder, expectedID: manifest.id).requireHealthy()
      }
    }
  }

  public static func run(_ plugin: LocalPlugin, context: LocalPluginContext) async throws -> LocalPluginExecutionResult {
    guard let executable = plugin.executable else { throw CocoaError(.fileNoSuchFile) }
    let timeout = max(1, min(60, plugin.manifest.timeoutSeconds ?? 15))
    return try await Task.detached(priority: .userInitiated) {
      let proc = Process()
      let isPython = executable.pathExtension.lowercased() == "py"
      let isShell = executable.pathExtension.lowercased() == "sh"
      if FileManager.default.isExecutableFile(atPath: executable.path) {
        proc.executableURL = executable
        proc.arguments = plugin.manifest.args ?? []
      } else if isPython {
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [executable.path] + (plugin.manifest.args ?? [])
      } else if isShell {
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [executable.path] + (plugin.manifest.args ?? [])
      } else {
        proc.executableURL = executable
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
