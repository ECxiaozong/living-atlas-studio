import Foundation
import Testing

@testable import AtlasCore

@Suite struct AppUpdaterTests {
  @Test func semanticVersionComparesCorrectly() {
    #expect(SemanticVersion("v0.23.1")! > SemanticVersion("0.23.0")!)
    #expect(SemanticVersion("0.23.0")! == SemanticVersion("v0.23.0")!)
    #expect(SemanticVersion("0.23.0-beta.1")! < SemanticVersion("0.23.0")!)
    #expect(SemanticVersion("1.0.0")! > SemanticVersion("0.99.9")!)
    #expect(AppUpdateClient.isNewer(remote: "v0.24.0", current: "0.23.0"))
    #expect(!AppUpdateClient.isNewer(remote: "0.23.0", current: "0.23.0"))
    #expect(!AppUpdateClient.isNewer(remote: "0.22.1", current: "0.23.0"))
  }

  @Test func fetchesManifestVerifiesSHA256StagesAppAndSyncsSkillOverLocalMockHTTP() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent("atlas-updater-\(UUID().uuidString)")
    let serveDir = root.appendingPathComponent("serve", isDirectory: true)
    let buildDir = root.appendingPathComponent("build", isDirectory: true)
    let cacheDir = root.appendingPathComponent("cache", isDirectory: true)
    try fs.createDirectory(at: serveDir, withIntermediateDirectories: true)
    try fs.createDirectory(at: buildDir, withIntermediateDirectories: true)
    defer { try? fs.removeItem(at: root) }

    // Create a minimal valid mock Living Atlas.app bundle and zip it with ditto.
    let mockApp = buildDir.appendingPathComponent("Living Atlas.app", isDirectory: true)
    try fs.createDirectory(at: mockApp.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: mockApp.appendingPathComponent("Contents/MacOS/LivingAtlas"))
    try Data("<plist><dict><key>CFBundleShortVersionString</key><string>0.24.0</string></dict></plist>".utf8)
      .write(to: mockApp.appendingPathComponent("Contents/Info.plist"))

    let zipURL = serveDir.appendingPathComponent("Living-Atlas-0.24.0-arm64.zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", mockApp.path, zipURL.path]
    try ditto.run()
    ditto.waitUntilExit()
    #expect(ditto.terminationStatus == 0)

    let zipData = try Data(contentsOf: zipURL)
    let sha256 = AppUpdateClient.sha256Hex(zipData)

    // Write SKILL.md
    let skillContent = "---\nname: living-atlas-board\n---\n# Updated Skill v0.24.0\n"
    try Data(skillContent.utf8).write(to: serveDir.appendingPathComponent("SKILL.md"))

    // Start local ephemeral Python HTTP server on 127.0.0.1
    let portFile = root.appendingPathComponent("port.txt")
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    server.arguments = ["-c", """
      import http.server, socketserver, sys
      from pathlib import Path
      class Quiet(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *a, **kw): super().__init__(*a, directory=sys.argv[1], **kw)
        def log_message(self, *a): pass
      httpd = socketserver.TCPServer(('127.0.0.1', 0), Quiet)
      Path(sys.argv[2]).write_text(str(httpd.server_address[1]))
      httpd.serve_forever()
      """, serveDir.path, portFile.path]
    try server.run()
    defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }

    var port: Int?
    for _ in 0..<60 {
      if let raw = try? String(contentsOf: portFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
         let p = Int(raw), p > 0 {
        port = p
        break
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    let listenPort = try #require(port)
    let base = URL(string: "http://127.0.0.1:\(listenPort)")!

    let manifest = AppUpdateRelease(
      version: "0.24.0",
      build: 240,
      tag: "v0.24.0",
      publishedAt: "2026-12-01T01:30:00Z",
      minimumMacOS: "14.0",
      downloadURL: base.appendingPathComponent("Living-Atlas-0.24.0-arm64.zip"),
      sha256: sha256,
      sizeBytes: Int64(zipData.count),
      notes: "测试自动更新发行版",
      skillURL: base.appendingPathComponent("SKILL.md")
    )
    try JSONEncoder().encode(manifest).write(to: serveDir.appendingPathComponent("update-manifest.json"))

    let client = AppUpdateClient(
      manifestURL: base.appendingPathComponent("update-manifest.json"),
      fallbackGitHubAPIURL: nil,
      skillURL: base.appendingPathComponent("SKILL.md")
    )

    let fetched = try #require(try await client.fetchLatestRelease())
    #expect(fetched.version == "0.24.0" && fetched.sha256 == sha256)
    #expect(AppUpdateClient.isNewer(remote: fetched.version, current: "0.23.0"))

    let stagedApp = try await client.downloadAndStage(fetched, cacheRoot: cacheDir)
    #expect(stagedApp.lastPathComponent == "Living Atlas.app")
    #expect(fs.fileExists(atPath: stagedApp.appendingPathComponent("Contents/MacOS/LivingAtlas").path))

    // Tampered SHA-256 MUST fail closed
    let badManifest = AppUpdateRelease(
      version: "0.24.1",
      downloadURL: base.appendingPathComponent("Living-Atlas-0.24.0-arm64.zip"),
      sha256: String(repeating: "0", count: 64)
    )
    var rejected = false
    do {
      _ = try await client.downloadAndStage(badManifest, cacheRoot: cacheDir)
    } catch AppUpdateError.checksumMismatch {
      rejected = true
    }
    #expect(rejected)

    // External Skill hot-sync works
    let skillDest = root.appendingPathComponent("skills/SKILL.md")
    let synced = try await client.syncExternalSkill(to: skillDest)
    #expect(synced == skillContent)
    #expect(try String(contentsOf: skillDest, encoding: .utf8) == skillContent)
  }
}
