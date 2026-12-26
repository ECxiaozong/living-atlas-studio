import AppKit
import Foundation
import SwiftUI
@testable import LivingAtlas
import Testing
@testable import AtlasCore

private final class MarketURLProtocol: URLProtocol {
  static let lock = NSLock()
  private static var responses: [URL: (Data, Int)] = [:]

  static func register(_ data: Data, declaredSize: Int? = nil) -> URL {
    let url = URL(string: "https://example.invalid/" + UUID().uuidString)!
    lock.withLock { responses[url] = (data, declaredSize ?? data.count) }
    return url
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    guard let url = request.url, let (data, size) = Self.lock.withLock({ Self.responses[url] }) else {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
      return
    }
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Length": String(size)])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
}

struct PluginMarketplaceTests {
  private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var plugins: URL { root.appendingPathComponent("plugins") }
    var source: URL { root.appendingPathComponent("development") }
    var manifest: URL { source.appendingPathComponent("manifest.json") }
    var html: URL { source.appendingPathComponent("index.html") }
    let installer = PluginPackageInstaller()
    let session: URLSession

    init() throws {
      let config = URLSessionConfiguration.ephemeral
      config.protocolClasses = [MarketURLProtocol.self]
      session = URLSession(configuration: config)
      try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
      try Data(#"{"id":"test-widget","version":"1.0.0","name":"Test","widget":{"entry":"index.html"}}"#.utf8).write(to: manifest)
      try Data("<html>Test</html>".utf8).write(to: html)
    }

    deinit { session.invalidateAndCancel(); try? FileManager.default.removeItem(at: root) }

    func zip(prefix: String = "", withHTML: Bool = true, extraPath: String? = nil) throws -> URL {
      let zip = root.appendingPathComponent(UUID().uuidString + ".zip")
      var files = [(prefix + "manifest.json", manifest)]
      if withHTML { files.append((prefix + "index.html", html)) }
      if let extraPath { files.append((extraPath, html)) }
      try ProjectZIP.write(files, to: zip) {}
      return zip
    }

    func registry(zip: URL, digest: String, version: String = "1.0.0", id: String = "test-widget") -> Data {
      Data("""
        {"schemaVersion":1,"updatedAt":"2026-12-02","plugins":[{
          "id":"\(id)","version":"\(version)","name":"Test","author":"Kit","summary":"Demo","icon":"timer",
          "tags":[],"capabilities":["inline"],"downloadUrl":"\(zip.absoluteString)","sha256":"\(digest)"}]}
        """.utf8)
    }
  }

  @Test(arguments: ["", "repo-v1/"])
  func acceptsCommonReleaseLayouts(_ prefix: String) throws {
    let f = try Fixture()
    let installed = try f.installer.installFromZip(f.zip(prefix: prefix), into: f.plugins)
    #expect(installed.id == "test-widget" && installed.isWidgetPlugin)
    #expect(try Data(contentsOf: #require(installed.widgetEntry)) == Data(contentsOf: f.html))
    #expect(WidgetPluginDoctor.inspect(pluginID: installed.id, in: f.plugins).ok)
  }

  @Test func failedUpgradePreservesPreviousFilesAndDevelopmentLink() throws {
    let f = try Fixture()
    let original = try LocalPluginRegistry.installFromFolder(f.source, link: true, in: f.plugins)
    let valid = try f.zip()
    #expect(throws: AtlasStoreError.self) {
      try f.installer.installFromZip(valid, into: f.plugins, expectedSHA256: String(repeating: "0", count: 64))
    }
    let missingEntry = try f.zip(withHTML: false)
    do {
      _ = try f.installer.installFromZip(missingEntry, into: f.plugins)
      Issue.record("Expected the doctor to reject a missing HTML file")
    } catch { #expect(error.localizedDescription.contains("widget.entry")) }
    #expect(LocalPluginRegistry.discover(in: f.plugins) == [original])
    let installed = try f.installer.installFromZip(valid, into: f.plugins)
    #expect(!installed.isSymlink && original.isSymlink)
    try Data(#"<link href="missing.css" rel="stylesheet">"#.utf8).write(to: f.html)
    let brokenAssets = try f.zip()
    #expect(throws: AtlasStoreError.self) { try f.installer.installFromZip(brokenAssets, into: f.plugins) }
    #expect(LocalPluginRegistry.discover(in: f.plugins) == [installed])
    #expect(try String(contentsOf: #require(installed.widgetEntry), encoding: .utf8) == "<html>Test</html>")
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.plugins.path) == ["test-widget"])
  }

  @Test func rejectsTraversalAndArchiveLinks() throws {
    let f = try Fixture()
    let traversal = try f.zip(extraPath: "../escape")
    #expect(throws: AtlasStoreError.self) { try f.installer.installFromZip(traversal, into: f.plugins) }

    let link = f.source.appendingPathComponent("linked")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.root)
    let zip = f.root.appendingPathComponent("links.zip")
    let proc = Process()
    proc.currentDirectoryURL = f.source
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    proc.arguments = ["-qy", zip.path, "manifest.json", "index.html", "linked"]
    try proc.run()
    proc.waitUntilExit()
    try #require(proc.terminationStatus == 0)
    #expect(throws: AtlasStoreError.self) { try f.installer.installFromZip(zip, into: f.plugins) }
    #expect(LocalPluginRegistry.discover(in: f.plugins).isEmpty)
  }

  @Test func remoteInstallVerifiesDigestSchemeAndDownloadLimit() async throws {
    let f = try Fixture()
    let data = try Data(contentsOf: f.zip(prefix: "repo-v1/"))
    let url = MarketURLProtocol.register(data)
    let installer = PluginPackageInstaller(session: f.session)
    let plugin = try await installer.installFromURL(url, expectedSHA256: atlasHash(data).uppercased(), into: f.plugins)
    #expect(plugin.version == "1.0.0")
    await #expect(throws: AtlasStoreError.self) { try await installer.installFromURL(url, expectedSHA256: "bad", into: f.plugins) }
    await #expect(throws: AtlasStoreError.self) {
      try await installer.installFromURL(URL(string: "http://example.invalid/plugin.zip")!, into: f.plugins)
    }
    let oversized = MarketURLProtocol.register(data, declaredSize: PluginPackageInstaller.maxPackageBytes + 1)
    await #expect(throws: AtlasStoreError.self) { try await installer.installFromURL(oversized, into: f.plugins) }
    #expect(LocalPluginRegistry.discover(in: f.plugins) == [plugin])
  }

  @Test func registryBindsPackageIdentityAndVersionBeforePublishing() async throws {
    let f = try Fixture()
    let bytes = try Data(contentsOf: f.zip())
    let digest = atlasHash(bytes), zipURL = MarketURLProtocol.register(bytes)
    let registry = f.registry(zip: zipURL, digest: digest)
    let catalog = await PluginMarketplaceRegistry.catalog(from: MarketURLProtocol.register(registry), session: f.session)
    #expect(catalog.loadError == nil)
    #expect(catalog.items.count == PluginMarketplaceRegistry.featured.count + 1)
    let item = try #require(catalog.items.last)
    #expect(item.capabilities == ["inline"] && item.offersUpdate(to: "0.9.0") && !item.offersUpdate(to: "2.0.0"))
    let original = try await item.install(into: f.plugins, session: f.session)
    for (id, version) in [("different", "1.0.0"), ("test-widget", "2.0.0")] {
      let mismatch = try JSONDecoder().decode(PluginMarketplaceRegistry.self,
        from: f.registry(zip: zipURL, digest: digest, version: version, id: id))
      await #expect(throws: AtlasStoreError.self) { try await mismatch.plugins[0].install(into: f.plugins, session: f.session) }
    }
    #expect(LocalPluginRegistry.discover(in: f.plugins) == [original])
    let revisedManifest = try String(contentsOf: f.manifest, encoding: .utf8)
      .replacingOccurrences(of: "1.0.0", with: "1.1.0")
    try Data(revisedManifest.utf8).write(to: f.manifest)
    let revised = try Data(contentsOf: f.zip())
    let update = try JSONDecoder().decode(PluginMarketplaceRegistry.self,
      from: f.registry(zip: MarketURLProtocol.register(revised), digest: atlasHash(revised), version: "1.1.0"))
    let upgraded = try await update.plugins[0].install(into: f.plugins, session: f.session)
    #expect(upgraded.version == "1.1.0" && LocalPluginRegistry.discover(in: f.plugins) == [upgraded])
    let invalid = Data(#"{"schemaVersion":2,"updatedAt":"","plugins":[]}"#.utf8)
    #expect(throws: AtlasStoreError.self) { try JSONDecoder().decode(PluginMarketplaceRegistry.self, from: invalid) }
  }

  @Test func unavailableCommunityFallsBackAndUnknownLengthDownloadsStayBounded() async throws {
    let f = try Fixture()
    let offline = await PluginMarketplaceRegistry.catalog(from: URL(string: "https://example.invalid/offline"), session: f.session)
    #expect(offline.loadError != nil)
    #expect(offline.items.map(\.id) == PluginMarketplaceRegistry.featured.map(\.id))
    let tooLong = MarketURLProtocol.register(Data(repeating: 1, count: 32), declaredSize: 1)
    await #expect(throws: AtlasStoreError.self) { try await PluginHTTPS.fetch(tooLong, limit: 8, session: f.session) }
  }

  @Test func featuredWidgetsInstallOfflineAndPassDoctor() async throws {
    let f = try Fixture()
    #expect(PluginMarketplaceRegistry.featured.first?.id == GitHubSyncPlugin.pluginID)
    for item in PluginMarketplaceRegistry.featured {
      let plugin = try await item.install(into: f.plugins)
      let report = WidgetPluginDoctor.inspect(pluginID: item.id, in: f.plugins)
      #expect(report.ok && report.checks.allSatisfy { $0.status == .pass })
      if item.id == GitHubSyncPlugin.pluginID {
        #expect(plugin.isWidgetPlugin && plugin.isSidebarWorkbenchPlugin && plugin.sidebarKeepAlive)
        #expect(plugin.widget?.inline == nil && plugin.sidebarIcon == "arrow.triangle.2.circlepath")
      }
      if item.id == "atlas-lecture-studio" {
        #expect(plugin.isWidgetPlugin && plugin.isSidebarWorkbenchPlugin && plugin.sidebarKeepAlive)
        #expect(plugin.widget?.inline?.supported == true && plugin.sidebarIcon == "graduationcap")
      }
      if item.id == "atlas-meeting-timer" {
        #expect(plugin.isWidgetPlugin && plugin.isSidebarWorkbenchPlugin && plugin.sidebarKeepAlive)
        #expect(plugin.widget?.inline?.supported == true && plugin.sidebarIcon == "timer")
      }
    }
    #expect(LocalPluginRegistry.discoverWidgets(in: f.plugins).count == 4)
  }

  @MainActor @Test func gitHubWorkbenchMountsOffline() throws {
    struct EmptyVault: GitHubTokenStore {
      func readToken() throws -> String? { nil }
      func writeToken(_ token: String?) throws {}
    }
    let f = try Fixture()
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(false, forKey: "updater.autoCheck")
    let session = Session(defaults: defaults, githubTokenStore: EmptyVault())
    session.store = try AtlasStore(directory: f.root.appendingPathComponent("atlas"))
    let plugin = try LocalPluginRegistry.installGitHubSyncPlugin(in: f.plugins)
    session.refreshSidebarPlugins(in: f.plugins)
    session.openSidebarPlugin(plugin)
    #expect(session.area == .workbench && session.workbenches.first?.card.plugin.id == GitHubSyncPlugin.pluginID)
    let host = NSHostingView(rootView: GitHubSyncWorkbenchView(session: session, close: {}, vault: EmptyVault()))
    host.setFrameSize(NSSize(width: 860, height: 640))
    host.layoutSubtreeIfNeeded()
    #expect(host.fittingSize.height > 36)
  }

  @MainActor @Test func sessionSchedulesGitHubSyncWithoutMountingTheWorkbench() throws {
    struct TestVault: GitHubTokenStore {
      func readToken() throws -> String? { "offline-test-token" }
      func writeToken(_ token: String?) throws {}
    }
    let fixture = try Fixture()
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(false, forKey: "updater.autoCheck")
    GitHubSyncConfig(repository: "example/atlas", autoSyncEnabled: true).save(to: defaults)
    let session = Session(defaults: defaults, githubTokenStore: TestVault())
    try session.open(fixture.root.appendingPathComponent("first"), creating: true)
    #expect(session.githubSync.ready)
    #expect(session.githubSyncCommand == nil && session.githubAutoSyncTask == nil)

    let plugin = try LocalPluginRegistry.installGitHubSyncPlugin(in: fixture.plugins)
    session.refreshSidebarPlugins(in: fixture.plugins)
    let original = try #require(session.githubAutoSyncTask)
    let command = try #require(session.githubSyncCommand)
    #expect(command.id == "cmd.github.sync" && command.title == AtlasL10n.GitHubSync.command)
    #expect(session.workbenches.isEmpty)
    session.githubSync.config.autoSyncIntervalMinutes = 30
    #expect(original.isCancelled)
    let restarted = try #require(session.githubAutoSyncTask)
    session.githubSync.config.autoSyncEnabled = false
    #expect(restarted.isCancelled && session.githubAutoSyncTask == nil)
    #expect(session.githubSyncCommand != nil)
    session.githubSync.config.autoSyncEnabled = true
    session.githubSync.editToken("")
    #expect(!session.githubSync.ready && session.githubSyncCommand == nil && session.githubAutoSyncTask == nil)

    session.githubSync.problem = "first workspace"
    try session.open(fixture.root.appendingPathComponent("second"), creating: true)
    #expect(session.githubSync.ready && session.githubSync.problem == nil)
    #expect(session.githubSync.summary?.workspaceID == session.store?.workspaceID)
    let second = try #require(session.githubAutoSyncTask)
    LocalPluginRegistry.setEnabled(false, pluginID: plugin.id, defaults: defaults)
    session.refreshSidebarPlugins(in: fixture.plugins)
    #expect(second.isCancelled && session.githubSyncCommand == nil)
    LocalPluginRegistry.setEnabled(true, pluginID: plugin.id, defaults: defaults)
    session.refreshSidebarPlugins(in: fixture.plugins)
    let last = try #require(session.githubAutoSyncTask)
    session.store = nil
    #expect(last.isCancelled && session.githubAutoSyncTask == nil && session.githubSyncCommand == nil)
    #expect(session.githubSync.summary == nil)
  }

  @Test func cliInstallsZipAndFolderOffline() throws {
    let f = try Fixture()
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
    for url in [try f.zip(), f.source] {
      let proc = Process(), pipe = Pipe()
      proc.executableURL = cli
      proc.arguments = ["widget", "install", url.path, "--plugins-dir", f.plugins.path]
      proc.standardOutput = pipe
      try proc.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()
      try #require(proc.terminationStatus == 0)
      let receipt = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      #expect(receipt["pluginId"] as? String == "test-widget" && receipt["version"] as? String == "1.0.0")
      #expect((receipt["doctor"] as? [String: Any])?["ok"] as? Bool == true)
    }
  }
}
