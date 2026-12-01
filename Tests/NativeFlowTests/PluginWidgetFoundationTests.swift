import AppKit
import AtlasIPC
import CryptoKit
import ImageIO
import SwiftUI
import Testing
import WebKit

@testable import AtlasCore
@testable import LivingAtlas

@MainActor
struct PluginWidgetFoundationTests {
  @Test func installsDevelopmentLinkAndUninstallsOnlyTheLink() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makePluginFolder(in: root)
    let registry = root.appendingPathComponent("plugins")
    let plugin = try LocalPluginRegistry.installFromFolder(source, link: true, in: registry)

    #expect(plugin.isSymlink)
    #expect(plugin.installLocation.path == registry.resolvingSymlinksInPath().appendingPathComponent("local-widget").path)
    #expect(plugin.directory.path == source.resolvingSymlinksInPath().path)
    #expect(LocalPluginRegistry.discover(in: registry) == [plugin])
    try LocalPluginRegistry.uninstall(plugin)
    #expect(LocalPluginRegistry.discover(in: registry).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: registry.path).isEmpty)
    #expect(try String(contentsOf: source.appendingPathComponent("index.html"), encoding: .utf8) == "<!doctype html>")
    #expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path))
  }

  @Test func copiesOverAnExistingLinkAndSafelyUninstallsTheCopy() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makePluginFolder(in: root)
    let registry = root.appendingPathComponent("plugins")
    let link = try LocalPluginRegistry.installFromFolder(source, link: true, in: registry)
    let copied = try LocalPluginRegistry.installFromFolder(source, link: false, in: registry)

    #expect(!copied.isSymlink)
    #expect(copied.directory.path == copied.installLocation.path)
    #expect(copied.installLocation == link.installLocation)
    let entry = try #require(copied.widgetEntry)
    try Data("edited development file".utf8).write(to: source.appendingPathComponent("index.html"))
    #expect(try String(contentsOf: entry, encoding: .utf8) == "<!doctype html>")
    #expect(throws: LocalPluginRegistry.InstallationError.installationChanged) {
      try LocalPluginRegistry.uninstall(link)
    }

    let updatedCopy = try LocalPluginRegistry.installFromFolder(source, link: false, in: registry)
    #expect(try String(contentsOf: entry, encoding: .utf8) == "edited development file")
    #expect(throws: LocalPluginRegistry.InstallationError.installationChanged) {
      try LocalPluginRegistry.uninstall(copied)
    }
    try LocalPluginRegistry.uninstall(updatedCopy)
    #expect(try FileManager.default.contentsOfDirectory(atPath: registry.path).isEmpty)
    #expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("index.html").path))
  }

  @Test func rejectsUnsafeInstallWithoutReplacingTheExistingPlugin() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makePluginFolder(in: root)
    let registry = root.appendingPathComponent("plugins")
    let original = try LocalPluginRegistry.installFromFolder(source, link: false, in: registry)
    #expect(throws: LocalPluginRegistry.InstallationError.overlappingFolders) {
      try LocalPluginRegistry.installFromFolder(original.directory, link: false, in: registry)
    }
    #expect(throws: LocalPluginRegistry.InstallationError.overlappingFolders) {
      try LocalPluginRegistry.installFromFolder(source, link: false, in: source.appendingPathComponent("nested"))
    }
    #expect(!FileManager.default.fileExists(atPath: source.appendingPathComponent("nested").path))
    let manifest = source.appendingPathComponent("manifest.json")
    try Data(#"{"id":"local-widget","name":"Widget","widget":{"entry":"../outside.html"}}"#.utf8).write(to: manifest)
    #expect(throws: LocalPluginRegistry.InstallationError.invalidPlugin) {
      try LocalPluginRegistry.installFromFolder(source, link: false, in: registry)
    }
    try Data(#"{"id":"../outside","name":"Command","command":"index.html"}"#.utf8).write(to: manifest)
    #expect(throws: LocalPluginRegistry.InstallationError.invalidPlugin) {
      try LocalPluginRegistry.installFromFolder(source, link: true, in: registry)
    }
    #expect(LocalPluginRegistry.discover(in: registry) == [original])
  }

  @Test func uninstallRejectsAnInstallRootRedirectedAfterDiscovery() throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    let source = try makePluginFolder(in: root)
    let registry = root.appendingPathComponent("plugins")
    let plugin = try LocalPluginRegistry.installFromFolder(source, link: false, in: registry)
    let moved = root.appendingPathComponent("moved")
    try fs.moveItem(at: registry, to: moved)
    try fs.createSymbolicLink(at: registry, withDestinationURL: moved)

    #expect(throws: LocalPluginRegistry.InstallationError.installationChanged) {
      try LocalPluginRegistry.uninstall(plugin)
    }
    #expect(fs.fileExists(atPath: moved.appendingPathComponent("local-widget/index.html").path))
  }

  @Test func savesDisabledPluginIDsAndRestoresAnIndividualPlugin() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(LocalPluginRegistry.isEnabled("local-widget", defaults: defaults))
    LocalPluginRegistry.setEnabled(false, pluginID: "local-widget", defaults: defaults)
    LocalPluginRegistry.setEnabled(false, pluginID: "board-summary", defaults: defaults)

    let reloaded = try #require(UserDefaults(suiteName: name))
    #expect(reloaded.stringArray(forKey: "plugins.disabledIDs") == ["board-summary", "local-widget"])
    #expect(!LocalPluginRegistry.isEnabled("local-widget", defaults: reloaded))
    LocalPluginRegistry.setEnabled(true, pluginID: "local-widget", defaults: reloaded)
    #expect(LocalPluginRegistry.isEnabled("local-widget", defaults: defaults))
    #expect(LocalPluginRegistry.disabledIDs(in: defaults) == ["board-summary"])
  }

  @Test func widgetSnippetRoundTripsWithoutBindingThePlaceholderFile() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = try makePluginFolder(in: root)
    let plugin = try LocalPluginRegistry.installFromFolder(source, link: false, in: root.appendingPathComponent("plugins"))
    let parsed = BoardWidgetDescriptor.extract(from: plugin.widgetSnippet)
    let descriptor = try #require(parsed.descriptor)
    #expect(plugin.version == "1.2.0")
    #expect(descriptor.pluginID == plugin.id)
    #expect(descriptor.action == "打开网格")
    #expect(descriptor.file == nil)
    #expect(descriptor.params.isEmpty)
    #expect(parsed.displayMarkdown.isEmpty)
    #expect(plugin.widgetSnippet.contains("# file: /path/to/your-file"))
  }

  @Test func commandSampleCountsOnlyTheActiveCanvas() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    let plugin = try LocalPluginRegistry.installSamplePlugin(in: root.appendingPathComponent("plugins"))
    let cli = root.appendingPathComponent("mock-cli")
    let script = """
    #!/bin/sh
    [ "$*" = "board list --workspace test-workspace" ] || exit 1
    cat <<'JSON'
    {"result":{"boards":[{"canvas_id":"atlas","regions":[{}],"entries":[{},{}]},
                         {"canvas_id":"other","regions":[{},{},{}],"entries":[{}]}]}}
    JSON
    """
    try Data(script.utf8).write(to: cli)
    try fs.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
    let context = LocalPluginContext(workspaceID: "test-workspace", workspaceDirectory: root,
      canvasID: "atlas", atlasCLIPath: cli.path)
    let result = try await LocalPluginRegistry.run(plugin, context: context)

    #expect(result.exitCode == 0)
    #expect(result.displayMessage == CoreL10n.Plugins.summaryResult("1", "1", "2"))
  }

  private func makePluginFolder(in root: URL) throws -> URL {
    let source = root.appendingPathComponent("development")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    let manifest = """
    {"schemaVersion":2,"id":"local-widget","name":"本地网格","version":"1.2.0",
     "widget":{"entry":"index.html","actionLabel":"打开网格","allowFileBridge":true}}
    """
    try Data(manifest.utf8).write(to: source.appendingPathComponent("manifest.json"))
    try Data("<!doctype html>".utf8).write(to: source.appendingPathComponent("index.html"))
    return source
  }

  @Test func manifestV1V2SymlinksAndSandboxTraversal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("widget-reg-\(UUID().uuidString)", isDirectory: true)
    let pluginsDir = root.appendingPathComponent("plugins", isDirectory: true)
    let externalDir = root.appendingPathComponent("external-dev-plugin", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: externalDir.appendingPathComponent("web", isDirectory: true), withIntermediateDirectories: true)

    // 1. Legacy v1 command-only plugin still works
    let v1Dir = pluginsDir.appendingPathComponent("legacy-cmd", isDirectory: true)
    try FileManager.default.createDirectory(at: v1Dir, withIntermediateDirectories: true)
    try Data(#"{"id":"legacy-cmd","name":"旧命令插件","command":"run.sh"}"#.utf8)
      .write(to: v1Dir.appendingPathComponent("manifest.json"))
    try Data("#!/bin/sh\necho ok\n".utf8).write(to: v1Dir.appendingPathComponent("run.sh"))

    // 2. Symlinked v2 widget-only plugin (dev workflow!)
    let v2Manifest = """
      {
        "schemaVersion": 2,
        "id": "demo-symlink-widget",
        "name": "软链接交互插件",
        "version": "1.0.0",
        "icon": "gamecontroller",
        "widget": {
          "entry": "web/index.html",
          "actionLabel": "试玩 / 编辑",
          "devUrl": "http://127.0.0.1:8130",
          "allowFileBridge": true,
          "defaultWidth": 1080,
          "defaultHeight": 720
        }
      }
      """
    try Data(v2Manifest.utf8).write(to: externalDir.appendingPathComponent("manifest.json"))
    try Data("<!doctype html><script type='module' src='./app.mjs'></script>".utf8)
      .write(to: externalDir.appendingPathComponent("web/index.html"))
    try Data("export const ok = true;\n".utf8)
      .write(to: externalDir.appendingPathComponent("web/app.mjs"))
    try Data("secret".utf8).write(to: root.appendingPathComponent("outside-secret.txt"))
    try FileManager.default.createSymbolicLink(
      at: pluginsDir.appendingPathComponent("demo-symlink-widget"),
      withDestinationURL: externalDir
    )

    let all = LocalPluginRegistry.discover(in: pluginsDir)
    #expect(all.count == 2)
    let commands = LocalPluginRegistry.discoverCommands(in: pluginsDir)
    #expect(commands.map(\.id) == ["legacy-cmd"])
    let widgets = LocalPluginRegistry.discoverWidgets(in: pluginsDir)
    #expect(widgets.map(\.id) == ["demo-symlink-widget"])

    let widget = try #require(LocalPluginRegistry.widget(id: "demo-symlink-widget", in: pluginsDir))
    #expect(widget.isWidgetPlugin && !widget.isCommandPlugin)
    #expect(widget.widget?.allowFileBridge == true)
    #expect(widget.widget?.inline == nil)
    #expect(LocalPluginRegistry.resolveAsset(plugin: widget, relativePath: "web/app.mjs") != nil)
    // Traversal MUST be rejected
    #expect(LocalPluginRegistry.resolveAsset(plugin: widget, relativePath: "../outside-secret.txt") == nil)
    #expect(LocalPluginRegistry.resolveAsset(plugin: widget, relativePath: "web/../../outside-secret.txt") == nil)
    #expect(LocalPluginRegistry.resolveAsset(plugin: widget, relativePath: "/etc/passwd") == nil)
    #expect(LocalPluginRegistry.resolveAsset(plugin: widget, relativePath: "%2e%2e/outside-secret.txt") == nil)
  }

  @Test func widgetDescriptorExtractAndLosslessUpdate() throws {
    let body = """
      首关房间说明。

      ```atlas-widget
      # 房间配置
      plugin: demo-widget
      action: 试跳这个房间
      file: ~/Projects/demo.json
      room: room_01_entry
      mode: play
      ```

      补充评审意见。
      """
    let extracted = BoardWidgetDescriptor.extract(from: body)
    let desc = try #require(extracted.descriptor)
    #expect(desc.pluginID == "demo-widget")
    #expect(desc.action == "试跳这个房间")
    #expect(desc.file == "~/Projects/demo.json")
    #expect(desc.params == ["room": "room_01_entry", "mode": "play"])
    #expect(!extracted.displayMarkdown.contains("atlas-widget"))
    #expect(extracted.displayMarkdown.contains("首关房间说明。"))
    #expect(extracted.displayMarkdown.contains("补充评审意见。"))

    let updated = BoardWidgetDescriptor.updating(markdown: body, params: [
      "room": "room_02_cliff",
      "mode": "edit",
      "zoom": "2",
      "plugin": "hijack-attempt",
    ])
    let after = try #require(BoardWidgetDescriptor.extract(from: updated).descriptor)
    // Reserved key `plugin` cannot be hijacked by params update
    #expect(after.pluginID == "demo-widget")
    #expect(after.params == ["room": "room_02_cliff", "mode": "edit", "zoom": "2"])
    #expect(updated.contains("# 房间配置"))
    #expect(updated.contains("补充评审意见。"))
  }

  @Test func schemeHandlerReturnsStrictMimeTypesAndRejectsTraversal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("widget-mime-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let plugin = try LocalPluginRegistry.installSampleWidgetPlugin(in: root)

    #expect(AtlasPluginSchemeHandler.mimeType(for: "html") == "text/html; charset=utf-8")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "js") == "application/javascript; charset=utf-8")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "mjs") == "application/javascript; charset=utf-8")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "css") == "text/css; charset=utf-8")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "json") == "application/json; charset=utf-8")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "png") == "image/png")
    #expect(AtlasPluginSchemeHandler.mimeType(for: "wasm") == "application/wasm")

    let jsReq = URLRequest(url: URL(string: "atlas-plugin://sample-grid-widget/app.js")!)
    let (jsResp, jsData) = try #require(AtlasPluginSchemeHandler.response(to: jsReq, plugin: plugin))
    #expect(jsResp.statusCode == 200)
    #expect(jsResp.value(forHTTPHeaderField: "Content-Type") == "application/javascript; charset=utf-8")
    #expect(jsResp.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*")
    #expect(jsResp.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    #expect(PluginWidgetBridge.protocolVersion == "atlas-widget-v1")
    #expect(String(decoding: jsData, as: UTF8.self).contains(PluginWidgetBridge.protocolVersion))

    let badReq = URLRequest(url: URL(string: "atlas-plugin://sample-grid-widget/../manifest.json")!)
    let (badResp, _) = try #require(AtlasPluginSchemeHandler.response(to: badReq, plugin: plugin))
    #expect(badResp.statusCode == 404)
  }

  @Test func widgetParamsPersistWithSQLiteSchemaVersionOne() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let plugin = try LocalPluginRegistry.installSampleWidgetPlugin(in: root.appendingPathComponent("plugins"))
    let workspaceDir = root.appendingPathComponent("workspace")
    let store = try AtlasStore(directory: workspaceDir)
    let entry = try store.addBoardNote(at: .zero, body: "网格\n\n" + plugin.widgetSnippet)
    let descriptor = try #require(try store.boardWidgetDescriptor(entry: entry))
    try store.updateBoardWidgetResult(entry: entry, thumbnailData: nil, updatedParams: ["grid": "[]"], matching: descriptor)
    #expect(try store.boardWidgetDescriptor(entry: entry)?.params == ["grid": "[]"])
    try verifySQLiteIntegrity(in: workspaceDir)
  }

  @Test func inlineManifestAndInitialMode() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try makePluginFolder(in: root)
    let manifest = folder.appendingPathComponent("manifest.json")
    try Data(#"{"schemaVersion":2,"id":"local-widget","name":"网格","widget":{"entry":"index.html","inline":{"supported":true,"actionLabel":"试一局","minWidth":360,"minHeight":240}}}"#.utf8)
      .write(to: manifest, options: .atomic)
    let plugin = try LocalPluginRegistry.installFromFolder(folder, link: false, in: root.appendingPathComponent("plugins"))
    #expect(plugin.widget?.inline == .init(supported: true, actionLabel: "试一局", minWidth: 360, minHeight: 240))
    let store = try AtlasStore(directory: root.appendingPathComponent("workspace"))
    let entry = try store.addBoardNote(at: .zero, body: "```atlas-widget\nplugin: \(plugin.id)\n```")
    let descriptor = try #require(try store.boardWidgetDescriptor(entry: entry))
    let url = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    let card = PluginWidgetCard(entry: entry, title: "网格", descriptor: descriptor, plugin: plugin)
    let inline = PluginWidgetBridge(card: card, store: store, url: url, presentation: .inline) { _ in }
    #expect(try (inline.initPayload()["params"] as? [String: String])?["mode"] == "play")
    let sheet = PluginWidgetBridge(card: card, store: store, url: url) { _ in }
    #expect(try (sheet.initPayload()["params"] as? [String: String])?["mode"] == nil)
    var expanded = card
    expanded.modeOverride = "edit"
    let editor = PluginWidgetBridge(card: expanded, store: store, url: url) { _ in }
    #expect(try (editor.initPayload()["params"] as? [String: String])?["mode"] == "edit")
  }

  @Test func widgetSpecIsAvailableWithTheAppClosed() throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let (data, status) = try Self.run(fixture.cli, paths: fixture.paths, ["widget", "spec"])
    let document = try JSONDecoder().decode(AgentValue.self, from: data)
    #expect(status == 0)
    #expect(document == WidgetProtocolSpec.document)
    let root = try #require(document.fields)
    #expect(root["protocol"]?.text == "atlas-widget-v1")
    let manifest = try #require(root["manifestSchema"]?.fields?["fields"]?.fields)
    #expect(manifest["id"]?.fields?["required"] == .bool(true))
    #expect(manifest["widget"]?.fields?["fields"]?.fields?["inline"]?.fields?["required"] == .bool(false))
    #expect(manifest["widget"]?.fields?["fields"]?.fields?["sidebar"]?.fields?["required"] == .bool(false))
    #expect(root["openWorkspace"]?.text == "atlas widget open --plugin <id> --presentation workspace")
    #expect(root["cardSyntax"]?.fields?["example"]?.text?.contains("```atlas-widget") == true)
    let host = try #require(root["hostToWidget"]?.fields)
    let widget = try #require(root["widgetToHost"]?.fields)
    #expect(Set(host.keys) == ["init", "contextChanged", "saved", "markResolved", "markCreated", "focusTarget"])
    #expect(Set(widget.keys) == ["ready", "save", "resolveMark", "createMark", "focusTarget", "roomChanged", "notify"])
    let initialize = try #require(host["init"]?.fields?["fields"]?.fields)
    #expect(Set(initialize.keys).isSuperset(of: ["presentation", "theme", "hostTheme", "params", "file", "marks"]))
    #expect(initialize["presentation"]?.fields?["enum"] == .list(["inline", "sheet", "workspace"].map(AgentValue.string)))
    #expect(initialize["marks"]?.fields?["items"]?.fields?["fields"]?.fields?["anchor"]?.fields?["required"] == .bool(false))
    let save = try #require(widget["save"]?.fields?["fields"]?.fields)
    #expect(Set(save.keys).isSuperset(of: ["content", "thumbnailDataUrl", "thumbnailsByKey", "thumbnailsByRoom", "params"]))
    let create = try #require(widget["createMark"]?.fields?["fields"]?.fields)
    #expect(create["anchor"]?.fields?["example"]?.fields?["x"] == .number(120))
    #expect(create["anchor"]?.fields?["required"] == .bool(true))
  }

  @Test func widgetDoctorReportsValidLinksAndBrokenConfigurationsOffline() throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let fs = FileManager.default
    let source = try makePluginFolder(in: fixture.root)
    let web = source.appendingPathComponent("web")
    try fs.createDirectory(at: web, withIntermediateDirectories: true)
    let stylesheet = source.appendingPathComponent("theme.css")
    try Data().write(to: stylesheet)
    try Data().write(to: web.appendingPathComponent("module script.js"))
    let entry = web.appendingPathComponent("index.html")
    try Data(#"""
      <!-- <script src="ignored.js"></script> -->
      <SCRIPT type=module src="module%20script.js?version=2#main"></SCRIPT>
      <link rel="stylesheet" href="../theme.css">
      <script>const sample = '<link href="ignored.css">';</script>
      """#.utf8).write(to: entry)
    let id = "local-widget"
    let manifest = source.appendingPathComponent("manifest.json")
    try Data(#"{"id":"local-widget","name":"Test","schemaVersion":2,"widget":{"entry":"web/index.html","devUrl":"http://127.0.0.1:5173","inline":{"supported":true,"minWidth":400,"minHeight":200}}}"#.utf8)
      .write(to: manifest)
    let plugin = try LocalPluginRegistry.installFromFolder(source, link: true, in: fixture.plugins)
    func inspect(status expected: Int32) throws -> [String: AgentValue] {
      let (data, status) = try Self.run(fixture.cli, paths: fixture.paths,
        ["widget", "doctor", "--plugin", id, "--plugins-dir", fixture.plugins.path])
      #expect(status == expected)
      let report = try #require(JSONDecoder().decode(AgentValue.self, from: data).fields)
      #expect(report["ok"] == .bool(expected == 0))
      #expect(report["pluginId"]?.text == plugin.id)
      #expect(report["isSymlink"] == .bool(true))
      return Dictionary(uniqueKeysWithValues: try #require(try report["checks"]?.decoded([AgentValue].self)).compactMap { check in
        check.fields?["name"]?.text.map { ($0, check) }
      })
    }
    let valid = try inspect(status: 0)
    #expect(valid["widget.assets"]?.fields?["status"]?.text == "pass")
    try fs.removeItem(at: stylesheet)
    let external = fixture.root.appendingPathComponent("external.css")
    try Data().write(to: external)
    try fs.createSymbolicLink(at: stylesheet, withDestinationURL: external)
    try Data(#"{"id":"other","name":"Test","schemaVersion":3,"widget":{"entry":"web/index.html","devUrl":"https://example.invalid","inline":{"supported":true,"minWidth":0,"minHeight":-1}}}"#.utf8)
      .write(to: manifest)
    let invalid = try inspect(status: 2)
    for check in ["manifest.id", "manifest.schemaVersion", "widget.assets", "widget.devUrl", "widget.inline.minWidth", "widget.inline.minHeight"] {
      #expect(invalid[check]?.fields?["status"]?.text == "fail")
    }
    #expect(invalid["widget.assets"]?.fields?["detail"]?.text?.contains("../theme.css") == true)
    try Data(#"{"id":"local-widget","name":"Test","widget":{"entry":"../outside.html"}}"#.utf8).write(to: manifest)
    #expect(try inspect(status: 2)["widget.entry"]?.fields?["status"]?.text == "fail")
    try Data("not a JSON manifest".utf8).write(to: manifest)
    #expect(try inspect(status: 2)["manifest"]?.fields?["status"]?.text == "fail")
    try fs.removeItem(at: source)
    #expect(try inspect(status: 2)["directory"]?.fields?["status"]?.text == "fail")
  }

  @Test func localSnapshotRequestsRenderTargetsAtNativeResolutionAndRejectOutsidePaths() async throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let store = fixture.store
    let id = "example-widget"
    let body = "```atlas-widget\nplugin: \(id)\nroom: room_02\nkey: detail\n```"
    let entry = try store.addBoardNote(at: CGPoint(x: 120, y: 140), body: body)
    try store.editBoardCard(entry, title: "潮池试玩", body: body)
    let other = try store.addBoardNote(at: CGPoint(x: 12_000, y: 130), body: "远处卡片")
    try store.editBoardCard(other, title: "room_02", body: "远处卡片")
    let group = try store.createMapRegion(title: "潮池分组", frame: CGRect(x: 60, y: 70, width: 620, height: 500),
      placementIDs: [entry.id])
    _ = try store.createMapRegion(title: group, frame: CGRect(x: 11_800, y: 80, width: 900, height: 500),
      placementIDs: [other.id])
    let scene = try store.boardSnapshotScene()
    let target = CanvasFootprint.displayed(try #require(scene.map.entries.first { $0.id == entry.id }))
    let groupFrame = try #require(scene.groups.first { $0.id == group }).frame

    let destination = store.directory.appendingPathComponent("local.png")
    for (key, queries, bounds) in [
      ("region", [group, "潮池分组", "潮池"], groupFrame.insetBy(dx: -28, dy: -28)),
      ("card", [entry.id, "room_02", "detail", "潮池试玩", "试玩"], target.insetBy(dx: -24, dy: -24)),
    ] {
      for query in queries {
        let request = try AgentCanvasSnapshot(params: [key: .string(query), "output": .string(destination.path)])
        #expect(request.width == 1600)
        let (data, height, regions, entries) = try await BoardSnapshotRenderer.render(store, width: request.width, target: request.target)
        #expect(height == Int(ceil(bounds.height * CGFloat(request.width) / bounds.width)))
        #expect(entries == 1 && regions == 1)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1600 && image.height == height)
        #expect(image.bitsPerComponent == 8)
        #expect([.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo))
      }
    }
    let missing = AgentCanvasSnapshot.Target.card("missing")
    let frames = Dictionary(uniqueKeysWithValues: scene.map.entries.map { ($0.id, CanvasFootprint.displayed($0)) })
    #expect(throws: AgentFault("SNAPSHOT_CARD_NOT_FOUND", CoreL10n.Boards.snapshotCardNotFound("missing"))) {
      try missing.bounds(entries: scene.map.entries, regions: scene.groups, cards: scene.cards, frames: frames)
    }
    let outside = fixture.root.appendingPathComponent("outside.png")
    let redirect = store.directory.appendingPathComponent("redirect")
    try FileManager.default.createSymbolicLink(at: redirect, withDestinationURL: fixture.root)
    let fault = AgentFault("OUTPUT_PATH_OUTSIDE_WORKSPACE", CoreL10n.Boards.outputOutsideWorkspace(store.directory.path))
    for path in [outside.path, redirect.appendingPathComponent("outside.png").path, fixture.root.appendingPathComponent("outside.md").path] {
      #expect(throws: fault) { try AgentWorkspaceAuthorization.outputURL(path, in: store.directory) }
    }
    #expect(try AgentWorkspaceAuthorization.outputURL(destination.path, in: store.directory).path == destination.path)
    _ = try fixture.call(["canvas", "snapshot", "--region", group, "--card", entry.id, "--output", destination.path],
      error: "INVALID_REQUEST")
    _ = try fixture.call(["canvas", "snapshot", "--region", group, "--output", destination.path], error: "APP_NOT_RUNNING")
    _ = try fixture.call(["canvas", "snapshot", "--card", entry.id, "--output", destination.path], error: "APP_NOT_RUNNING")
    let tools = try fixture.mcpTools()
    let schema = try #require(tools.first { $0["name"] as? String == "snapshot_canvas" }?["inputSchema"] as? [String: Any])
    let properties = try #require(schema["properties"] as? [String: [String: String]])
    #expect(properties["region"] == ["type": "string"] && properties["card"] == ["type": "string"])
    try verifySQLiteIntegrity(in: store.directory)
  }

  @Test func cardSnapshotFitsEveryRowOfALongTable() async throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let rows = (1...36).map { "| 第 \($0) 项 | 验收条件 \($0) |" }
    let body = (["| 条目 | 条件 |", "| --- | --- |"] + rows).joined(separator: "\n")
    let source = "# 玩法概览\n\n**规则表**\n" + body
    let result = try fixture.dispatch("board.create", ["title": .string("长表格"), "markdown": .string(source), "apply": .bool(true)])
    let canvas = fixture.store.canvas(try #require(result.fields?["canvas_id"]?.text))
    let entry = try #require(try canvas.atlasMap().entries.first { $0.board?.role == .table })
    try canvas.resizeMapEntry(entry, width: 460, height: 260)
    let target = AgentCanvasSnapshot.Target.card(entry.id)
    let (_, height, _, _) = try await BoardSnapshotRenderer.render(canvas, width: 1600, target: target)
    let table = BoardTable(body)
    #expect(table.rows.count == 37)
    #expect(height >= Int(ceil((table.height + 48) * 1600 / (460 + 48))))
  }

  @Test func replacingStatusTagKeepsCardContentAndUsesCanvasUndo() throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let store = fixture.store
    let entry = try store.addBoardNote(at: .zero, body: "会议结论")
    let pending = try #require(BoardTag.statuses.first { $0.name == "待定" })
    let approved = try #require(BoardTag.statuses.first { $0.name == "已定稿" })
    let other = BoardTag("本周评审", .slate)
    try store.editBoardCard(entry, title: "试玩结论", body: "会议结论", tags: [other, pending])
    #expect(try store.replaceBoardStatusTag(for: entry, named: pending.name, with: approved))
    func tags() throws -> [BoardTag]? {
      try store.atlasMap().entries.first { $0.id == entry.id }?.board?.tags
    }
    #expect(try tags() == [other, approved])
    #expect(try store.boardCards()[entry.target]?.body == "会议结论")
    #expect(try store.replayMapEdit(redo: false))
    #expect(try tags() == [other, pending])
    #expect(try store.replayMapEdit(redo: true))
    #expect(try tags() == [other, approved])
    #expect(try store.replaceBoardStatusTag(for: entry, named: approved.name, with: nil))
    #expect(try tags() == [other])
    try verifySQLiteIntegrity(in: store.directory)
  }

  private nonisolated static func run(_ cli: URL, paths: AgentPaths, _ args: [String]) throws -> (Data, Int32) {
    let process = Process(), output = Pipe()
    process.executableURL = cli
    process.arguments = args
    process.environment = ["LIVING_ATLAS_IPC_DIR": paths.directory.path]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (data, process.terminationStatus)
  }

  @Test func widgetOpenCLIResolvesCardPriorityCanvasAndAvailability() throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let plugin = try LocalPluginRegistry.installFromFolder(makePluginFolder(in: fixture.root),
      link: false, in: fixture.plugins)
    let view = try fixture.store.createCanvasView(title: "插件测试")
    let canvas = fixture.store.canvas(view.id)
    func add(_ title: String, param: String) throws -> MapEntry {
      let body = "```atlas-widget\nplugin: \(plugin.id)\n\(param)\n```"
      let entry = try canvas.addBoardNote(at: .zero, body: body)
      try canvas.editBoardCard(entry, title: title, body: body)
      return entry
    }
    let partialTitle = try add("潮池试玩说明", param: "")
    let exactTitle = try add("潮池", param: "")
    let room = try add("房间卡", param: "room: 潮池")
    let key = try add("细节", param: "key: detail")
    _ = try add("卡片 ID 作为参数", param: "room: " + key.id)
    _ = try add("detail", param: "")

    let cards = try canvas.boardWidgets()
    #expect(BoardWidgetPlacement.matching("潮池", in: cards)?.entry.id == room.id)
    #expect(BoardWidgetPlacement.matching("潮池", in: cards.filter { $0.entry.id != room.id })?.entry.id == exactTitle.id)
    #expect(BoardWidgetPlacement.matching("说明", in: cards)?.entry.id == partialTitle.id)
    #expect(BoardWidgetPlacement.matching(key.id, in: cards)?.entry.id == key.id)

    let request = ["card": AgentValue.string("detail"), "mode": .string("edit"), "canvas": .string(view.id)]
    let opened = try fixture.dispatch(AgentWidgetOpen.method, request)
    #expect(opened.fields?["card_id"]?.text == key.id)
    #expect(opened.fields?["mode"]?.text == "edit")
    #expect(opened.fields?["canvas_id"]?.text == view.id)
    #expect(try fixture.dispatch(AgentWidgetOpen.method, ["card": .string(room.id), "canvas": .string(view.id)])
      .fields?["card_id"]?.text == room.id)
    #expect(try fixture.dispatch(AgentWidgetOpen.method, ["card": .string("说明"), "canvas": .string(view.id)])
      .fields?["card_id"]?.text == partialTitle.id)
    _ = try fixture.dispatch(AgentWidgetOpen.method, ["card": .string("detail")], error: "WIDGET_CARD_NOT_FOUND")
    let flags = ["--workspace", fixture.store.workspaceID, "--canvas", view.id]
    _ = try fixture.call(["widget", "open", "--card", "detail", "--mode", "browse"] + flags, error: "INVALID_REQUEST")
    _ = try fixture.call(["widget", "open"] + flags, error: "INVALID_REQUEST")
    let tools = try fixture.mcpTools()
    let tool = try #require(tools.first { $0["name"] as? String == "open_widget" })
    let schema = try #require(tool["inputSchema"] as? [String: Any])
    let properties = try #require(schema["properties"] as? [String: Any])
    #expect(Set(properties.keys) == ["card", "plugin", "presentation", "mode", "workspace_id", "canvas_id"])
    #expect(schema["required"] == nil)
    LocalPluginRegistry.setEnabled(false, pluginID: plugin.id, defaults: fixture.defaults)
    _ = try fixture.dispatch(AgentWidgetOpen.method, request, error: "WIDGET_DISABLED")
    try LocalPluginRegistry.uninstall(plugin)
    _ = try fixture.dispatch(AgentWidgetOpen.method, request, error: "WIDGET_NOT_INSTALLED")
  }

  @Test func boardSyncCLIRefreshesPNGAtTheSameRelativePath() throws {
    let fixture = try AgentFixture()
    defer { fixture.close() }
    let image = fixture.root.appendingPathComponent("thumb.png")
    let markdown = fixture.root.appendingPathComponent("plan.md")
    let source = "# 画板\n\n![预览](thumb.png) <!-- atlas:preview -->\n"
    try source.write(to: markdown, atomically: true, encoding: .utf8)
    let original = try png(.red), revised = try png(.blue)
    try original.write(to: image, options: .atomic)
    func params() -> [String: AgentValue] {
      ["apply": .bool(true), "markdown": .string(source),
       "images": .object(BoardMarkdownMedia.localImageFiles(in: source, input: markdown.path))]
    }
    let created = try fixture.dispatch("board.create", params().merging(["title": .string("同路径图片")]) { _, title in title })
    let boardID = try #require(created.fields?["board_id"]?.text)
    let canvasID = try #require(created.fields?["canvas_id"]?.text)
    let canvas = fixture.store.canvas(canvasID)
    let entry = try #require(try canvas.atlasMap().entries.first { $0.board?.role == .image })
    #expect(entry.board?.imageAsset == hash(original))
    try canvas.resizeMapEntry(entry, width: 320, height: 240)
    let resized = try #require(try canvas.atlasMap().entries.first { $0.id == entry.id })
    try revised.write(to: image, options: .atomic)
    let synced = try fixture.dispatch("board.sync", params().merging(["board": .string(boardID)]) { _, id in id })
    #expect(synced.fields?["status"]?.text == "applied")
    let refreshed = try #require(try canvas.atlasMap().entries.first { $0.id == entry.id })
    #expect(refreshed.board?.imageAsset == hash(revised))
    #expect(refreshed.readingWidth == resized.readingWidth && refreshed.readingHeight == resized.readingHeight)
  }

  @MainActor private final class AgentFixture {
    let root: URL
    let plugins: URL
    let paths: AgentPaths
    let store: AtlasStore
    let service: AtlasAgentService
    let defaults: UserDefaults
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
    private let domain = "LivingAtlas.test.widget." + UUID().uuidString

    init() throws {
      root = URL(fileURLWithPath: "/private/tmp/lawidget-" + UUID().uuidString.prefix(10))
      plugins = root.appendingPathComponent("plugins")
      paths = AgentPaths(directory: root.appendingPathComponent("ipc"))
      defaults = try #require(UserDefaults(suiteName: domain))
      store = try AtlasStore(directory: root.appendingPathComponent("atlas"))
      service = AtlasAgentService(paths: paths, preferences: defaults, pluginDirectory: plugins)
    }

    func close() {
      defaults.removePersistentDomain(forName: domain)
      try? FileManager.default.removeItem(at: root)
    }

    func call(_ args: [String], error: String? = nil) throws -> AgentValue {
      try BoardOfficeTests.runCLI(cli, paths: paths, args, error: error)
    }

    func dispatch(_ method: String, _ params: [String: AgentValue], error: String? = nil) throws -> AgentValue {
      let request = AgentRequest(method: method, workspace: store.workspaceID, params: params, capability: "")
      do {
        let result = try service.dispatch(request, store: store, grant: .full)
        #expect(error == nil)
        return result
      } catch let fault as AgentFault {
        guard let error else { throw fault }
        #expect(fault.code == error)
        return .null
      }
    }

    func mcpTools() throws -> [[String: Any]] {
      let process = Process(), input = Pipe(), output = Pipe()
      process.executableURL = cli
      process.arguments = ["mcp"]
      process.environment = ["LIVING_ATLAS_IPC_DIR": paths.directory.path]
      process.standardInput = input
      process.standardOutput = output
      try process.run()
      try input.fileHandleForWriting.write(contentsOf: Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8) + Data("\n".utf8))
      try input.fileHandleForWriting.close()
      let bytes = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      #expect(process.terminationStatus == 0)
      let json = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
      let response = try #require(json["result"] as? [String: Any])
      return try #require(response["tools"] as? [[String: Any]])
    }
  }

  @Test func widgetMessagesResolveMarksAndUpdateLinkedPreviews() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let workspaceDir = root.appendingPathComponent("workspace", isDirectory: true)
    let pluginsDir = root.appendingPathComponent("plugins", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)

    let plugin = try LocalPluginRegistry.installFromFolder(makePluginFolder(in: root), link: false, in: pluginsDir)
    let boundFile = root.appendingPathComponent("grid-state.json")
    try Data("{}".utf8).write(to: boundFile)
    let store = try AtlasStore(directory: workspaceDir)
    let cardBody = """
      交互测试卡片

      ```atlas-widget
      plugin: \(plugin.id)
      action: 打开网格
      file: \(boundFile.path)
      mode: edit
      room: alpha
      ```
      """
    let entry = try store.addBoardNote(at: .zero, body: cardBody)
    func addLinkedWidget(file: String, param: String, in store: AtlasStore) throws -> MapEntry {
      try store.addBoardNote(at: .zero, body: "```atlas-widget\nplugin: \(plugin.id)\nfile: \(file)\n\(param)\n```")
    }
    let otherRoom = try addLinkedWidget(file: "../grid-state.json", param: "key: beta", in: store)
    let world = try addLinkedWidget(file: boundFile.path, param: "view: world", in: store)
    let unrelated = try addLinkedWidget(file: "elsewhere.json", param: "room: alpha", in: store)
    let otherView = try store.createCanvasView(title: "另一张画板")
    let sameFileOtherView = try addLinkedWidget(file: boundFile.path, param: "room: alpha", in: store.canvas(otherView.id))
    let region = try store.createMapRegion(title: "交互区", frame: CGRect(x: 0, y: 0, width: 440, height: 360),
      placementIDs: [entry.id])
    let mark = try store.addBoardReviewMark(targetID: entry.id, kind: .todo, note: "确认第二格")
    let regionMark = try store.addBoardReviewMark(targetID: region, kind: .risk, note: "核对操作范围")
    let unrelatedMark = try store.addBoardReviewMark(targetID: unrelated.id, note: "留在另一张卡片")
    let descriptor = try #require(try store.boardWidgetDescriptor(entry: entry))
    let card = PluginWidgetCard(entry: entry, title: "网格", descriptor: descriptor, plugin: plugin)
    let url = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    var highlighted: String?
    var status: PluginWidgetStatus?
    let bridge = PluginWidgetBridge(card: card, store: store, url: url, presentation: .inline,
      appearance: .light, focusTarget: { highlighted = $0 }, status: { status = $0 })

    @discardableResult
    func send(_ type: String, _ fields: [String: Any] = [:]) -> [String: Any]? {
      var payload = fields
      payload["protocol"] = PluginWidgetBridge.protocolVersion
      payload["type"] = type
      return bridge.reply(to: payload)
    }

    let initPayload = try #require(bridge.replies(to: ["protocol": PluginWidgetBridge.protocolVersion, "type": "ready"]).first)
    #expect(initPayload["theme"] as? String == "light")
    #expect(initPayload["presentation"] as? String == "inline")
    #expect((initPayload["params"] as? [String: String])?["mode"] == "edit")
    let hostTheme = try #require(initPayload["hostTheme"] as? [String: String])
    #expect(Set(hostTheme.keys) == ["appearance", "canvasBg", "surfaceBg", "ink", "accent", "brass", "fontFamily"])
    #expect(hostTheme["appearance"] == "light" && hostTheme["fontFamily"]?.contains("PingFang SC") == true)
    let darkUpdate = try #require(bridge.appearanceUpdates(.dark).first)
    #expect(darkUpdate["type"] as? String == "contextChanged")
    #expect(darkUpdate["hostTheme"] as? [String: String] == AtlasTheme.current.widgetTheme(for: .dark))
    #expect(try bridge.appearanceUpdates(.dark).isEmpty)
    let marks = try #require(initPayload["marks"] as? [[String: Any]])
    #expect(Set(marks.compactMap { $0["id"] as? String }) == [mark.id, regionMark.id])
    #expect(marks.first { $0["id"] as? String == mark.id }?["kind"] as? String == "todo")
    #expect(marks.first { $0["id"] as? String == mark.id }?["text"] as? String == mark.note)
    #expect(marks.allSatisfy { $0["resolved"] as? Bool == false })

    let resolved = try #require(send("resolveMark", ["markId": mark.id, "resolution": "  第二格已确认  "]))
    #expect(resolved["type"] as? String == "markResolved")
    #expect(resolved["markId"] as? String == mark.id)
    #expect(resolved["ok"] as? Bool == true)
    #expect(status?.text == AtlasL10n.Plugins.widgetMarkResolved)
    #expect(send("resolveMark", ["markId": unrelatedMark.id])?["ok"] as? Bool == false)
    let storedMarks = try store.boardReviewMarks()
    #expect(storedMarks.first { $0.id == mark.id }?.resolved == true)
    #expect(storedMarks.first { $0.id == mark.id }?.resolution == "第二格已确认")
    #expect(storedMarks.first { $0.id == unrelatedMark.id }?.resolved == false)

    send("focusTarget", ["match": ["key": "beta"]])
    #expect(highlighted == otherRoom.id)
    send("roomChanged", ["room": "alpha"])
    #expect(highlighted == entry.id)

    let red = try png(.red), green = try png(.green), blue = try png(.blue)
    func dataURL(_ data: Data) -> String { "data:image/png;base64," + data.base64EncodedString() }
    let saved = send("save", [
      "thumbnailsByRoom": ["alpha": dataURL(red), "beta": dataURL(green)],
      "thumbnailsByKey": ["beta": dataURL(blue), "__world__": dataURL(green)]
    ])
    #expect(saved?["ok"] as? Bool == true)
    #expect(send("save", ["thumbnailsByKey": ["alpha": dataURL(blue), "beta": "malformed"]])?["ok"] as? Bool == false)
    let assets = try store.atlasMap().entries
    #expect(assets.first { $0.id == entry.id }?.board?.imageAsset == hash(red))
    #expect(assets.first { $0.id == otherRoom.id }?.board?.imageAsset == hash(blue))
    #expect(assets.first { $0.id == world.id }?.board?.imageAsset == hash(green))
    #expect(assets.first { $0.id == unrelated.id }?.board?.imageAsset == nil)
    #expect(try store.canvas(otherView.id).atlasMap().entries.first { $0.id == sameFileOtherView.id }?.board?.imageAsset == nil)

    try verifySQLiteIntegrity(in: workspaceDir)
  }

  @Test func widgetCreateMarkRoundTripsThroughSQLiteAndFocusHandshake() throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    let workspace = root.appendingPathComponent("atlas")
    let plugin = try LocalPluginRegistry.installFromFolder(makePluginFolder(in: root), link: false,
      in: root.appendingPathComponent("plugins"))
    let url = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    let entry: MapEntry
    let oldID: String
    let newID: String
    let coordinates = ["room": "alpha", "x": "120", "y": "64"]
    do {
      let store = try AtlasStore(directory: workspace)
      let body = "```atlas-widget\nplugin: \(plugin.id)\nroom: alpha\n```"
      entry = try store.addBoardNote(at: .zero, body: body)
      oldID = try store.addBoardReviewMark(targetID: entry.id, note: "原有疑问").id
      let descriptor = try #require(try store.boardWidgetDescriptor(entry: entry))
      let card = PluginWidgetCard(entry: entry, title: "网格", descriptor: descriptor, plugin: plugin)
      var status: PluginWidgetStatus?
      let bridge = PluginWidgetBridge(card: card, store: store, url: url) { status = $0 }
      let message: [String: Any] = ["protocol": "atlas-widget-v1", "type": "createMark",
        "kind": "risk", "text": "核对坐标", "anchor": ["room": "alpha", "x": 120, "y": 64] as [String: Any]]
      let created = try #require(bridge.replies(to: message).first)
      #expect(created["type"] as? String == "markCreated")
      #expect(created["protocol"] as? String == "atlas-widget-v1")
      #expect(created["ok"] as? Bool == true)
      #expect(status?.text == AtlasL10n.Plugins.widgetMarkCreated)
      let replyMark = try #require(created["mark"] as? [String: Any])
      newID = try #require(replyMark["id"] as? String)
      #expect(replyMark["anchor"] as? [String: String] == coordinates)
      #expect(replyMark["resolved"] as? Bool == false)
      var invalid = message
      invalid["anchor"] = ["x": true]
      #expect(bridge.reply(to: invalid)?["ok"] as? Bool == false)
    }
    let reopened = try AtlasStore(directory: workspace)
    let found = try #require(try reopened.boardReviewMarks().first { $0.id == newID })
    #expect(found.targetID == entry.id && found.note == "核对坐标" && found.anchor == coordinates)
    let descriptor = try #require(try reopened.boardWidgetDescriptor(entry: entry))
    let located = PluginWidgetCard(entry: entry, title: "网格", descriptor: descriptor, plugin: plugin,
      initialFocusTarget: found.anchor)
    let bridge = PluginWidgetBridge(card: located, store: reopened, url: url, presentation: .inline) { _ in }
    let replies = bridge.replies(to: ["protocol": "atlas-widget-v1", "type": "ready"])
    #expect(replies.compactMap { $0["type"] as? String } == ["init", "focusTarget"])
    #expect(replies.last?["match"] as? [String: String] == coordinates)
    let marks = try #require(replies.first?["marks"] as? [[String: Any]])
    #expect(marks.first { $0["id"] as? String == newID }?["anchor"] as? [String: String] == coordinates)
    #expect(marks.first { $0["id"] as? String == oldID }?["anchor"] == nil)
    #expect(try reopened.deleteBoardReviewMark(found))
    #expect(try reopened.boardReviewMarks().contains { $0.id == newID } == false)
    #expect(try reopened.replayMapEdit(redo: false))
    #expect(try reopened.boardReviewMarks().first { $0.id == newID }?.anchor == coordinates)
    try verifySQLiteIntegrity(in: workspace)
  }

  @Test func liveWebViewHandshakeAtomicFileSaveThumbnailAndSQLiteIntegrity() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("widget-e2e-\(UUID().uuidString)", isDirectory: true)
    let workspaceDir = root.appendingPathComponent("workspace", isDirectory: true)
    let pluginsDir = root.appendingPathComponent("plugins", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)

    // Install sample widget and enable allowFileBridge for end-to-end bound file test
    let sample = try LocalPluginRegistry.installSampleWidgetPlugin(in: pluginsDir)
    let manifestURL = sample.directory.appendingPathComponent("manifest.json")
    let updatedManifestJSON = """
      {
        "schemaVersion": 2,
        "id": "\(sample.id)",
        "name": "\(sample.name)",
        "version": "1.0.0",
        "icon": "square.grid.3x3",
        "widget": {
          "entry": "index.html",
          "actionLabel": "打开网格",
          "allowFileBridge": true,
          "defaultWidth": 720,
          "defaultHeight": 560
        }
      }
      """
    try Data(updatedManifestJSON.utf8).write(to: manifestURL, options: .atomic)
    let plugin = try #require(LocalPluginRegistry.widget(id: sample.id, in: pluginsDir))

    let boundFile = root.appendingPathComponent("grid-state.json")
    let initialCells = [true] + Array(repeating: false, count: 35)
    try Data(JSONSerialization.data(withJSONObject: ["cells": initialCells])).write(to: boundFile, options: .atomic)

    let store = try AtlasStore(directory: workspaceDir)
    let cardBody = """
      交互测试卡片

      ```atlas-widget
      plugin: \(plugin.id)
      action: 打开网格
      file: \(boundFile.path)
      mode: edit
      ```
      """
    let entry = try store.addBoardNote(at: .zero, body: cardBody)
    let descriptor = try #require(try store.boardWidgetDescriptor(entry: entry))
    let anchor = ["room": "alpha", "x": "120", "y": "64"]
    let mark = try store.addBoardReviewMark(targetID: entry.id, kind: .todo, note: "确认落点", anchor: anchor)
    let widgetCard = PluginWidgetCard(entry: entry, title: "网格实验", descriptor: descriptor, plugin: plugin,
      initialFocusTarget: mark.anchor)

    var lastStatus: PluginWidgetStatus?
    let entryURL = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    let bridge = PluginWidgetBridge(card: widgetCard, store: store, url: entryURL) { lastStatus = $0 }
    let web = bridge.makeWebView()
    let window = NSWindow(
      contentRect: CGRect(x: 40, y: 40, width: 640, height: 520),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = web
    window.orderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }

    // 1. Wait for ES module app.js to boot over atlas-plugin://, send ready, receive init, and enable #save
    try await waitForWorkbench("widget navigation") {
      if case .error(let message) = lastStatus { throw AtlasStoreError.invalid(message) }
      return !web.isLoading && web.url == entryURL && web.estimatedProgress == 1
    }
    try await waitForWorkbench("ready->init handshake") {
      let enabled = try? await web.evaluateJavaScript("document.querySelector('#save') && !document.querySelector('#save').disabled") as? Bool
      return enabled == true
    }

    _ = try await web.evaluateJavaScript("""
      window.atlasTestMessages = [];
      window.LivingAtlasWidget.onMessage(message => window.atlasTestMessages.push(message));
      window.LivingAtlasWidget.send({protocol: window.LivingAtlasWidget.version, type: 'ready'});
      true;
      """)
    try await waitForWorkbench("init followed by focusTarget inside WebKit") {
      let types = try? await web.evaluateJavaScript("window.atlasTestMessages.map(m => m.type)") as? [String]
      return types == ["init", "focusTarget"]
    }
    let dispatched = try await web.evaluateJavaScript("window.atlasTestMessages[1].match") as? [String: String]
    #expect(dispatched == anchor)

    // Verify cell 0 was hydrated from boundFile via init
    let cell0Pressed = try await web.evaluateJavaScript("document.querySelectorAll('#grid button')[0].getAttribute('aria-pressed')") as? String
    #expect(cell0Pressed == "true")

    // 2. Toggle cell 1 and click Save -> triggers atlas-widget-v1 save with content + thumbnailDataUrl + params
    _ = try await web.evaluateJavaScript("document.querySelectorAll('#grid button')[1].click(); document.querySelector('#save').click();")

    try await waitForWorkbench("save completion") {
      if case .saved = lastStatus { return true }
      return false
    }

    // 3. Verify boundFile was atomically updated with cell 1 == true
    let savedData = try Data(contentsOf: boundFile)
    let savedObj = try #require(try JSONSerialization.jsonObject(with: savedData) as? [String: Any])
    let savedCells = try #require(savedObj["cells"] as? [Bool])
    #expect(savedCells[0] == true && savedCells[1] == true)

    // 4. Verify board card now has PNG imageAsset & updated params in SQLite
    let refreshedEntry = try #require(try store.atlasMap().entries.first { $0.id == entry.id })
    #expect(refreshedEntry.board?.imageAsset != nil)
    let refreshedDesc = try #require(try store.boardWidgetDescriptor(entry: refreshedEntry))
    #expect(refreshedDesc.params["grid"]?.contains("true,true") == true)

    try verifySQLiteIntegrity(in: workspaceDir)
  }

  private func png(_ color: NSColor) throws -> Data {
    let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let rgb = try #require(color.usingColorSpace(.deviceRGB))
    context.setFillColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let image = try #require(context.makeImage())
    return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
  }

  private func hash(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }

  private func verifySQLiteIntegrity(in workspaceDir: URL) throws {
    let proc = Process(), output = Pipe()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    proc.arguments = [
      "-readonly", workspaceDir.appendingPathComponent("workspace.sqlite").path,
      "SELECT schema_version FROM schema_meta; PRAGMA integrity_check; SELECT count(*) FROM pragma_foreign_key_check;"
    ]
    proc.standardOutput = output
    try proc.run()
    proc.waitUntilExit()
    #expect(proc.terminationStatus == 0)
    #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "1\nok\n0\n")
  }

  @Test func tableWeightedColumnsStatusMutexAndSketchTextExport() throws {
    let tableMD = """
      | 能力/形态 | 键位与触发 | 核心行为与边界 | 状态 |
      | --- | --- | --- | --- |
      | 河马（本体） | `A/D` + `Space` | 左右走、普通跳（无二段跳）、可推箱（不可拿起/举起）；三能力共用 3 颗心（支持 0.5 精度） | [已定稿] |
      """
    let table = BoardTable(tableMD)
    let widths = table.columnWidths(for: 800)
    #expect(widths.count == 4)
    #expect(widths[2] > widths[3] * 1.6)
    #expect(abs(widths.reduce(0, +) - 800) < 1)
    #expect(BoardTag.statusPill(forCell: "[已定稿]")?.name == "已定稿")
    #expect(BoardTag.statusPill(forCell: "待定")?.name == "待定")

    let start: [BoardTag] = [.init("核心", .slate), .init("待定", .ochre), .init("风险", .terracotta)]
    let approved = BoardTag.applying(.init("已定稿", .sage), to: start)
    #expect(approved.map(\.name) == ["核心", "已定稿", "风险"])
    let cut = BoardTag.applying(.init("砍项", .plum), to: approved)
    #expect(cut.map(\.name) == ["核心", "砍项", "风险"])

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sketch-export-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = try AtlasStore(directory: dir)
    let card = try store.addBoardNote(at: CGPoint(x: 100, y: 100), body: "表 1 · 玩家能力表")
    try store.appendCanvasSketch(CanvasSketchElement(
      id: "sk-orange",
      kind: .text,
      points: [.init(x: 130, y: 120)],
      ink: .red,
      strokeWidth: 2,
      text: "我要橘子🍊",
      fontSize: 18
    ))
    let spec = try BoardMarkdownSpecExporter.render(store: store)
    #expect(spec.markdown.contains("画板手绘文字标注"))
    #expect(spec.markdown.contains("我要橘子🍊"))
    #expect(spec.markdown.contains(card.id) || spec.markdown.contains("表 1 · 玩家能力表") || spec.markdown.contains("便签"))

    let (map, regions, cards) = try store.boardSnapshotScene(fullText: false)
    let annotations = BoardMarkdownSpecExporter.sketchAnnotations(
      sketches: try store.canvasSketches(), entries: map.entries, regions: regions, cards: cards)
    #expect(annotations.count == 1)
    #expect(annotations[0].text == "我要橘子🍊")
    #expect(annotations[0].targetCardID == card.id)
    #expect(annotations[0].relation == "overlap")

    // Regression guard: calling `board.marks` through AtlasAgentService must never re-enter GRDB.DatabaseQueue.
    let ipcRoot = URL(fileURLWithPath: "/private/tmp/la-marks-" + UUID().uuidString.prefix(8))
    try FileManager.default.createDirectory(at: ipcRoot, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: ipcRoot) }
    let suite = "atlas.marks.test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let service = AtlasAgentService(paths: AgentPaths(directory: ipcRoot), preferences: defaults)
    service.attach(store: store)
    func sketches(on canvas: String, grant: AtlasAgentGrant = .full) throws -> [AgentValue] {
      let reply = try service.dispatch(
        AgentRequest(method: "board.marks", workspace: store.workspaceID,
          params: ["unresolved": .bool(true), "canvas": .string(canvas)], capability: ""),
        store: store, grant: grant)
      guard case .list(let items) = reply.fields?["sketch_annotations"] else {
        Issue.record("Missing sketch_annotations array")
        return []
      }
      return items
    }
    let second = try store.canvas(store.createCanvasView(title: "复核").id)
    let other = try second.addBoardNote(at: CGPoint(x: 100, y: 100), body: "另一张表")
    try second.appendCanvasSketch(.init(id: "sk-other", kind: .text, points: [.init(x: 130, y: 120)],
      ink: .red, strokeWidth: 2, text: "复核", fontSize: 18))
    for (canvas, text, target) in [(store, "我要橘子🍊", card.id), (second, "复核", other.id)] {
      let result = try sketches(on: canvas.canvasID)
      #expect(result.count == 1)
      #expect(result.first?.fields?["text"]?.text == text)
      #expect(result.first?.fields?["target_card_id"]?.text == target)
    }
    _ = try store.addBoardNote(at: CGPoint(x: 480, y: 100), body: "旁注", exact: true)
    try store.appendCanvasSketch(.init(id: "sk-neighbor", kind: .text, points: [.init(x: 500, y: 120)],
      ink: .red, strokeWidth: 2, text: "旁注", fontSize: 18))
    var limited = AtlasAgentGrant()
    limited.objects = [card.target]
    let permitted = try sketches(on: store.canvasID, grant: limited)
    #expect(permitted.compactMap { $0.fields?["id"]?.text } == ["sk-orange"])
    #expect(try sketches(on: second.canvasID, grant: limited).isEmpty)
    #expect(try sketches(on: "missing-canvas").isEmpty)
  }
}

extension PluginWidgetFoundationTests {
  private func sidebarPlugin(_ fixture: AgentFixture, spec: LocalWidgetSidebarSpec = .init(supported: true),
                             schemaVersion: Int = 2) throws -> LocalPlugin {
    let folder = try makePluginFolder(in: fixture.root)
    let manifest = folder.appendingPathComponent("manifest.json")
    var model = try JSONDecoder().decode(LocalPluginManifest.self, from: Data(contentsOf: manifest))
    model.schemaVersion = schemaVersion
    model.widget = .init(entry: "index.html", allowFileBridge: true, sidebar: spec)
    try JSONEncoder().encode(model).write(to: manifest)
    return try LocalPluginRegistry.installFromFolder(folder, link: true, in: fixture.plugins)
  }

  private func sidebarSession(_ f: AgentFixture) -> Session {
    let session = Session(defaults: f.defaults, agentAccess: f.service)
    session.store = f.store
    session.area = .overview
    session.refreshSidebarPlugins(in: f.plugins)
    return session
  }

  private func room(_ room: String, plugin: LocalPlugin, store: AtlasStore, file: String = "scene.json") throws -> MapEntry {
    try store.addBoardNote(at: .zero, body: "```atlas-widget\nplugin: \(plugin.id)\nfile: \(file)\nroom: \(room)\n```")
  }

  @Test func sidebarManifestDoctorAndTransientLifetime() throws {
    let f = try AgentFixture()
    defer { f.close() }
    let custom = LocalWidgetSidebarSpec(supported: true, label: "场景", icon: "map.fill", defaultMode: "play", keepAlive: false)
    let plugin = try sidebarPlugin(f, spec: custom, schemaVersion: 1)
    #expect(plugin.isSidebarWorkbenchPlugin && plugin.widget?.sidebar == custom)
    #expect(plugin.sidebarLabel == "场景" && plugin.sidebarIcon == "map.fill")
    #expect(plugin.sidebarDefaultMode == "play" && !plugin.sidebarKeepAlive)
    #expect(WidgetPluginDoctor.inspect(pluginID: plugin.id, in: f.plugins).ok)
    let s = sidebarSession(f)
    #expect(s.sidebarPlugins == [plugin] && s.workbenches.isEmpty)
    s.openSidebarPlugin(plugin)
    let first = try #require(s.workbenches.first)
    s.area = .history
    #expect(s.workbenches.isEmpty && s.activeWorkbenchID == nil)
    s.openSidebarPlugin(plugin)
    #expect(s.activeWorkbenchID != first.id)
    var model = plugin.manifest
    model.widget = .init(entry: "index.html", sidebar: .init(supported: true, label: " ", icon: "bad icon", defaultMode: "browse"))
    try JSONEncoder().encode(model).write(to: plugin.directory.appendingPathComponent("manifest.json"))
    let report = WidgetPluginDoctor.inspect(pluginID: plugin.id, in: f.plugins)
    #expect(!report.ok && report.checks.contains { $0.name == "widget.sidebar.defaultMode" && $0.status == .fail })
    #expect(Set(report.checks.filter { $0.status == .warn }.map(\.name)) == ["widget.sidebar.label", "widget.sidebar.icon"])
    try LocalPluginRegistry.uninstall(plugin)
    s.refreshSidebarPlugins(in: f.plugins)
    #expect(s.sidebarPlugins.isEmpty && s.workbenches.isEmpty && s.area == .overview)
  }

  @Test func sidebarBindingEmptyProjectAndLinkedCanvasTransactions() throws {
    let f = try AgentFixture()
    defer { f.close() }
    let plugin = try sidebarPlugin(f)
    #expect(plugin.sidebarDefaultMode == "edit" && plugin.sidebarKeepAlive)
    #expect(plugin.sidebarLabel == plugin.name && plugin.sidebarIcon == plugin.icon)
    let s = sidebarSession(f)
    let url = try #require(AtlasPluginSchemeHandler.entryURL(plugin))
    func open() throws -> PluginWidgetBridge {
      s.openSidebarPlugin(plugin)
      let mounted = try #require(s.workbenches.first)
      return PluginWidgetBridge(card: mounted.card, store: mounted.store, url: url, presentation: .workspace) { _ in }
    }
    let empty = try open().initPayload()
    #expect(empty["cardId"] as? String == "" && empty["file"] == nil)
    #expect(empty["params"] as? [String: String] == ["mode": "edit"])
    let secondary = f.store.canvas(try f.store.createCanvasView(title: "其他画板").id)
    let distant = try room("beta", plugin: plugin, store: secondary)
    #expect(try open().card.id == distant.id)
    let primary = try room("alpha", plugin: plugin, store: f.store)
    let sibling = try room("beta", plugin: plugin, store: f.store)
    let otherFile = try room("beta", plugin: plugin, store: f.store, file: "other.json")
    let old = try secondary.addBoardReviewMark(targetID: distant.id, note: "旧记录")
    _ = try secondary.resolveBoardReviewMark(old)
    let pending = try f.store.addBoardReviewMark(targetID: sibling.id, note: "新记录")
    _ = try f.store.addBoardReviewMark(targetID: otherFile.id, note: "另一份工程")
    let bridge = try open()
    let payload = try bridge.initPayload()
    #expect(payload["cardId"] as? String == primary.id)
    #expect(payload["presentation"] as? String == "workspace")
    let marks = try #require(payload["marks"] as? [[String: Any]])
    #expect(Set(marks.compactMap { $0["id"] as? String }) == [old.id, pending.id])
    #expect(marks.first { $0["id"] as? String == old.id }?["resolved"] as? Bool == true)
    func send(_ type: String, _ fields: [String: Any]) -> [String: Any]? {
      bridge.reply(to: fields.merging(["type": type, "protocol": WidgetProtocolSpec.version]) { _, value in value })
    }
    let created = send("createMark", ["kind": "risk", "text": "核对位置", "anchor": ["room": "beta", "x": 120, "y": 64]])
    let id = try #require((created?["mark"] as? [String: Any])?["id"] as? String)
    let mark = try #require(try f.store.boardReviewMarks().first { $0.id == id })
    #expect(mark.targetID == sibling.id && mark.anchor?["x"] == "120")
    #expect(send("resolveMark", ["markId": pending.id])?["ok"] as? Bool == true)
    let image = try png(.green)
    let thumbnail = "data:image/png;base64," + image.base64EncodedString()
    #expect(send("save", ["content": "updated", "thumbnailsByRoom": ["alpha": thumbnail, "beta": thumbnail]])?["ok"] as? Bool == true)
    #expect(try String(contentsOf: f.store.directory.appendingPathComponent("scene.json"), encoding: .utf8) == "updated")
    let placements = try f.store.workspaceWidgets()
    #expect(Set(placements.filter { $0.entry.board?.imageAsset == hash(image) }.map { $0.entry.id }) == [primary.id, sibling.id, distant.id])
    let preview = try png(.red)
    let generic = "data:image/png;base64," + preview.base64EncodedString()
    #expect(send("save", ["thumbnailDataUrl": generic])?["ok"] as? Bool == true)
    let shared = try f.store.workspaceWidgets().filter { $0.entry.board?.imageAsset == hash(preview) }
    #expect(Set(shared.map { $0.entry.id }) == [primary.id, sibling.id, distant.id])
    var highlighted: String?
    bridge.focusTarget = { highlighted = $0 }
    _ = send("focusTarget", ["match": ["room": "beta", "x": 120, "y": 64]])
    #expect(highlighted == sibling.id)
    _ = send("roomChanged", ["room": "alpha"])
    #expect(highlighted == primary.id)
    _ = send("createMark", ["kind": "todo", "text": "未知位置", "anchor": ["key": "missing"]])
    #expect(try f.store.boardReviewMarks().first { $0.note == "未知位置" }?.targetID == primary.id)
    let mounted = s.activeWorkbenchID
    s.area = .library
    let siblingDescriptor = try #require(try f.store.boardWidgetDescriptor(entry: sibling))
    let anchored = PluginWidgetCard(entry: sibling, title: "", descriptor: siblingDescriptor, plugin: plugin,
      initialFocusTarget: mark.anchor)
    let cold = PluginWidgetBridge(card: anchored, store: f.store, url: url, presentation: .workspace) { _ in }
    let ready: [String: Any] = ["type": "ready", "protocol": WidgetProtocolSpec.version]
    #expect(cold.replies(to: ready).compactMap { $0["type"] as? String } == ["init", "focusTarget"])
    _ = bridge.replies(to: ready)
    #expect(try bridge.workbenchUpdates(card: bridge.card, store: f.store, isActive: false).isEmpty)
    let hot = try bridge.workbenchUpdates(card: anchored, store: f.store, isActive: true)
    #expect(hot.compactMap { $0["type"] as? String } == ["contextChanged", "focusTarget"])
    #expect(hot.first?["cardId"] as? String == sibling.id && hot.last?["match"] as? [String: String] == mark.anchor)
    #expect((hot.first?["marks"] as? [[String: Any]])?.contains { $0["id"] as? String == pending.id && $0["resolved"] as? Bool == true } == true)
    let other = try #require(placements.first { $0.entry.id == otherFile.id })
    let rebound = try bridge.workbenchUpdates(card: .init(entry: other.entry, title: other.title, descriptor: other.descriptor,
      plugin: plugin, initialFocusTarget: ["room": "beta"]), store: f.store, isActive: true)
    #expect(rebound.compactMap { $0["type"] as? String } == ["init", "focusTarget"])
    #expect((rebound.first?["file"] as? [String: String])?["path"]?.hasSuffix("/other.json") == true)
    #expect(s.openAnchoredWorkbench(anchored, in: f.store))
    #expect(s.activeWorkbenchID == mounted)
    s.store = try AtlasStore(directory: f.root.appendingPathComponent("second-atlas"))
    #expect(s.workbenches.isEmpty && s.activeWorkbenchID == nil && s.area == .overview)
    try verifySQLiteIntegrity(in: f.store.directory)
  }

  @Test func sidebarOpenRoutesAndValidatesCLIArguments() async throws {
    let f = try AgentFixture()
    defer { f.close() }
    let plugin = try sidebarPlugin(f)
    let args = ["widget", "open", "--plugin", plugin.id, "--presentation"]
    _ = try f.call(args + ["workspace"], error: "APP_NOT_RUNNING")
    _ = try f.call(args + ["sheet"], error: "INVALID_REQUEST")
    _ = try f.call(args + ["inline"], error: "INVALID_REQUEST")
    let session = sidebarSession(f)
    let observer = NotificationCenter.default.addObserver(forName: .atlasWidgetOpenRequested, object: nil, queue: .main) { note in
      MainActor.assumeIsolated { session.handleWorkspaceOpen(note) }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let request: [String: AgentValue] = ["plugin": .string(plugin.id), "presentation": .string("workspace")]
    let result = try f.dispatch(AgentWidgetOpen.method, request)
    #expect(result.fields?["presentation"]?.text == "workspace" && result.fields?["card_id"] == .null)
    await Task.yield()
    try await waitForWorkbench("workspace navigation event") { session.area == .workbench }
    #expect(session.workbenches.first?.card.id == "")
    let target = try room("two", plugin: plugin, store: f.store)
    _ = try f.dispatch(AgentWidgetOpen.method, request.merging(["card": .string("two"), "mode": .string("play")]) { _, new in new })
    try await waitForWorkbench("card navigation event") { session.workbenches.first?.card.id == target.id }
    #expect(session.workbenches.first?.card.initialFocusTarget?["room"] == "two")
    #expect(session.workbenches.first?.card.modeOverride == "play")
    let canvas = f.store.canvas(try f.store.createCanvasView(title: "附图").id)
    let remote = try room("remote", plugin: plugin, store: canvas)
    let opened = try f.dispatch(AgentWidgetOpen.method, ["card": .string(remote.id), "presentation": .string("workspace")])
    #expect(opened.fields?["canvas_id"]?.text == canvas.canvasID && opened.fields?["card_id"]?.text == remote.id)
    try await waitForWorkbench("another canvas binding") { session.workbenches.first?.card.id == remote.id }
    var legacy = plugin.manifest
    legacy.widget = .init(entry: "index.html")
    try JSONEncoder().encode(legacy).write(to: plugin.directory.appendingPathComponent("manifest.json"))
    do {
      _ = try f.service.dispatch(.init(method: AgentWidgetOpen.method, workspace: f.store.workspaceID, params: request,
        capability: ""), store: f.store, grant: .full)
      Issue.record("Expected a sidebar capability error")
    } catch let fault as AgentFault {
      #expect(fault.code == "INVALID_REQUEST" && fault.message.contains("widget.sidebar.supported"))
    }
  }

  @Test func sidebarOpenOverLocalSocket() throws {
    let f = try AgentFixture()
    defer { f.service.revoke(); f.close() }
    let plugin = try sidebarPlugin(f)
    f.service.attach(store: f.store)
    try f.service.authorize(.full, for: f.store)
    let result = try f.call(["widget", "open", "--workspace", f.store.workspaceID, "--plugin", plugin.id, "--presentation", "workspace"])
    #expect(result.fields?["plugin_id"]?.text == plugin.id && result.fields?["presentation"]?.text == "workspace")
  }

  private func mountedWebView(_ view: NSView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    return view.subviews.lazy.compactMap(mountedWebView).first
  }

  private func waitForWorkbench(_ label: String, _ condition: () async throws -> Bool) async throws {
    let deadline = Date.now.addingTimeInterval(8)
    while Date.now < deadline {
      if try await condition() { return }
      try await Task.sleep(for: .milliseconds(40))
    }
    throw AtlasStoreError.invalid("Timed out waiting for " + label)
  }

  private func workbenchWindow(_ s: Session) -> (NSView, NSWindow) {
    let host = NSHostingView(rootView: PluginWorkbenchHost(session: s))
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    return (host, window)
  }

  @Test func sidebarMountedWebViewLifetimeAcrossNavigationAndProjects() async throws {
    let f = try AgentFixture()
    defer { f.close() }
    let plugin = try sidebarPlugin(f)
    let s = sidebarSession(f)
    let (host, window) = workbenchWindow(s)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    #expect(mountedWebView(host) == nil)
    s.openSidebarPlugin(plugin)
    try await waitForWorkbench("first WebView") { mountedWebView(host) != nil }
    let original = try #require(mountedWebView(host))
    final class FocusProbe: NSView { override var acceptsFirstResponder: Bool { true } }
    let responder = FocusProbe()
    original.addSubview(responder)
    #expect(window.makeFirstResponder(responder) && PluginWidgetFocusableWebView.hasFocus(in: window))
    for area in [Session.Area.overview, .library, .history] {
      s.area = area
      try await waitForWorkbench("hidden stage") { (original as? PluginWidgetFocusableWebView)?.stageIsActive == false }
      #expect(mountedWebView(host) === original)
      #expect(!PluginWidgetFocusableWebView.hasFocus(in: window))
      s.openSidebarPlugin(plugin)
      try await waitForWorkbench("visible stage") { (original as? PluginWidgetFocusableWebView)?.stageIsActive == true }
      #expect(mountedWebView(host) === original)
    }
    s.store = try AtlasStore(directory: f.root.appendingPathComponent("another-project"))
    try await waitForWorkbench("old project to unmount") { mountedWebView(host) == nil }
    s.openSidebarPlugin(plugin)
    try await waitForWorkbench("new project to mount") { mountedWebView(host) != nil }
    #expect(mountedWebView(host) !== original)
    LocalPluginRegistry.setEnabled(false, pluginID: plugin.id, defaults: f.defaults)
    s.refreshSidebarPlugins(in: f.plugins)
    try await waitForWorkbench("disabled plugin to unmount") { mountedWebView(host) == nil }
    #expect(s.area == .overview)
  }

  @Test func sidebarLiveWebViewRetainsDraftAndReceivesAnchoredFocus() async throws {
    let f = try AgentFixture()
    defer { f.close() }
    let plugin = try sidebarPlugin(f)
    let html = """
      <script>
      window.messages = [];
      LivingAtlasWidget.onMessage(m => messages.push(m));
      window.send = (type, fields) => LivingAtlasWidget.send({protocol: LivingAtlasWidget.version, type, ...fields});
      send('ready');
      </script>
      """
    try Data(html.utf8).write(to: plugin.directory.appendingPathComponent("index.html"))
    let file = f.store.directory.appendingPathComponent("scene.json")
    try Data("{}".utf8).write(to: file)
    let main = try room("one", plugin: plugin, store: f.store)
    let second = try room("two", plugin: plugin, store: f.store)
    let initialMark = try f.store.addBoardReviewMark(targetID: second.id, note: "检查")
    let s = sidebarSession(f)
    let (host, window) = workbenchWindow(s)
    window.appearance = NSAppearance(named: .aqua)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    #expect(mountedWebView(host) == nil)
    s.openSidebarPlugin(plugin)
    try await waitForWorkbench("SwiftUI to mount WKWebView") { mountedWebView(host) != nil }
    let web = try #require(mountedWebView(host))
    try await waitForWorkbench("WebKit ready/init handshake") { (try? await web.evaluateJavaScript("messages[0]?.type") as? String) == "init" }
    let first = try #require(try await web.evaluateJavaScript("messages[0]") as? [String: Any])
    #expect(first["presentation"] as? String == "workspace" && first["cardId"] as? String == main.id)
    #expect((first["params"] as? [String: String])?["mode"] == "edit")
    #expect((first["file"] as? [String: String])?["content"] == "{}")
    #expect((first["hostTheme"] as? [String: String]) == AtlasTheme.current.widgetTheme(for: .light))
    #expect((first["marks"] as? [[String: Any]])?.first?["id"] as? String == initialMark.id)
    let png = try png(.blue)
    _ = try await web.callAsyncJavaScript("""
      window.draft = 'unsaved';
      send('save', {content:'saved', thumbnailsByRoom:{one:thumbnail,two:thumbnail}});
      send('createMark', {kind:'risk',text:'定位',anchor:{room:'two',x:120,y:64}});
      """, arguments: ["thumbnail": "data:image/png;base64," + png.base64EncodedString()], in: nil, contentWorld: .page)
    try await waitForWorkbench("WebKit save/createMark") { try f.store.boardReviewMarks().count == 2 }
    #expect(try f.store.workspaceWidgets().allSatisfy { $0.entry.board?.imageAsset == hash(png) })
    let mark = try #require(try f.store.boardReviewMarks().first { $0.id != initialMark.id })
    #expect(mark.targetID == second.id)
    window.makeFirstResponder(web)
    s.area = .overview
    try await waitForWorkbench("hidden WebView to release focus") { !PluginWidgetFocusableWebView.hasFocus(in: window) }
    #expect(mountedWebView(host) === web)
    window.appearance = NSAppearance(named: .darkAqua)
    try await waitForWorkbench("hidden WebView to receive dark hostTheme") {
      (try? await web.evaluateJavaScript("messages.at(-1)?.hostTheme?.appearance") as? String) == "dark"
    }
    #expect(try await web.evaluateJavaScript("messages.at(-1).type") as? String == "contextChanged")
    #expect(try await web.evaluateJavaScript("messages.at(-1).hostTheme.canvasBg") as? String == "#171B1F")
    let descriptor = try #require(try f.store.boardWidgetDescriptor(entry: second))
    #expect(s.openAnchoredWorkbench(.init(entry: second, title: "", descriptor: descriptor, plugin: plugin,
      initialFocusTarget: mark.anchor), in: f.store))
    try await waitForWorkbench("hot focusTarget in WebKit") { (try? await web.evaluateJavaScript("messages.at(-1)?.type") as? String) == "focusTarget" }
    #expect(try await web.evaluateJavaScript("messages.at(-1).match") as? [String: String] == mark.anchor)
    #expect(try await web.evaluateJavaScript("draft") as? String == "unsaved")
    let latest = try #require(try await web.evaluateJavaScript("messages.findLast(m => m.type === 'contextChanged')") as? [String: Any])
    #expect(latest["cardId"] as? String == second.id)
    #expect((latest["marks"] as? [[String: Any]])?.contains { $0["id"] as? String == mark.id } == true)
    _ = try await web.callAsyncJavaScript("send('resolveMark', {markId:id})", arguments: ["id": mark.id], in: nil, contentWorld: .page)
    try await waitForWorkbench("resolved mark in SQLite") {
      try f.store.boardReviewMarks().first { $0.id == mark.id }?.resolved == true
    }
    #expect(try await web.evaluateJavaScript("messages.filter(m => m.type === 'init').length") as? Int == 1)
    #expect(mountedWebView(host) === web)
    let other = try room("two", plugin: plugin, store: f.store, file: "another.json")
    let otherDescriptor = try #require(try f.store.boardWidgetDescriptor(entry: other))
    s.presentWorkbench(.init(entry: other, title: "", descriptor: otherDescriptor, plugin: plugin,
      initialFocusTarget: ["room": "two"]), in: f.store)
    try await waitForWorkbench("new file binding in the same WebView") {
      (try? await web.evaluateJavaScript("messages.filter(m => m.type === 'init').at(-1).cardId") as? String) == other.id
    }
    #expect(mountedWebView(host) === web)
    LocalPluginRegistry.setEnabled(false, pluginID: plugin.id, defaults: f.defaults)
    s.refreshSidebarPlugins(in: f.plugins)
    try await waitForWorkbench("SwiftUI to dismantle WKWebView") { mountedWebView(host) == nil }
    #expect(s.area == .overview && s.workbenches.isEmpty)
  }
}
