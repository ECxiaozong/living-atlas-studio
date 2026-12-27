import AtlasCore
import Foundation
import Testing
@testable import LivingAtlas

@MainActor
struct AppUpdateNoticeTests {
  private let lastLaunched = "updater.lastLaunchedVersion"
  private let pendingVersion = "updater.pendingInstalledVersion"
  private let pendingNotes = "updater.pendingInstalledNotes"
  private let dismissedNotice = "updater.dismissedNoticeVersion"
  private let currentVersion = "0.30.0"

  @Test func freshInstallRecordsVersionWithoutShowingNotice() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let updater = AppUpdateController(defaults: defaults, currentVersion: currentVersion)

    updater.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)

    #expect(updater.recentUpdateNotice == nil)
    #expect(defaults.string(forKey: lastLaunched) == currentVersion)
  }

  @Test func inAppUpdatePreservesReleaseNotesThroughInstallAndRelaunch() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-notice-\(suite)")
    defer { try? FileManager.default.removeItem(at: directory) }

    let archive = try makeArchive(in: directory)
    let release = AppUpdateRelease(
      version: currentVersion,
      downloadURL: URL(string: "https://updates.invalid/release.zip")!,
      sha256: AppUpdateClient.sha256Hex(archive),
      notes: "## 本次更新\n\n- 新增升级前后的更新日志。"
    )
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [UpdateNoticeHTTP.self]
    UpdateNoticeHTTP.responses = [
      "/manifest.json": try JSONEncoder().encode(release),
      "/release.zip": archive,
    ]
    defer { UpdateNoticeHTTP.responses = [:] }
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let client = AppUpdateClient(manifestURL: URL(string: "https://updates.invalid/manifest.json")!,
      fallbackGitHubAPIURL: nil, session: session)
    let previous = AppUpdateController(defaults: defaults, client: client, currentVersion: "0.26.2",
      cacheRoot: directory.appendingPathComponent("cache"))
    previous.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)

    previous.checkForUpdates(manual: true)
    for _ in 0..<100 {
      if previous.state != .checking { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(previous.state == .available(release))
    #expect(previous.availableRelease == release)
    #expect(previous.autoDownload)
    await previous.download(release)
    guard case .readyToInstall(let stagedRelease, let stagedApp) = previous.state else {
      Issue.record("Expected the downloaded release to be ready, got \(previous.state)")
      return
    }
    #expect(stagedRelease == release)
    previous.dismissBanner(for: release.version)
    #expect(previous.dismissedBannerVersion == release.version)
    #expect(previous.availableRelease == release)

    var didLaunch = false
    var didTerminate = false
    previous.installAndRelaunch(launchSwap: { app, _ in
      #expect(app == stagedApp)
      #expect(defaults.string(forKey: pendingVersion) == release.version)
      #expect(defaults.string(forKey: pendingNotes) == release.notes)
      didLaunch = true
    }, terminate: { didTerminate = true })
    #expect(didLaunch && didTerminate)

    let upgraded = AppUpdateController(defaults: defaults, currentVersion: currentVersion)
    upgraded.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)
    #expect(upgraded.recentUpdateNotice == InstalledUpdateNotice(
      version: currentVersion, notes: release.notes, automatic: true))
    #expect(defaults.string(forKey: lastLaunched) == currentVersion)
    #expect(defaults.object(forKey: pendingVersion) == nil)
    #expect(defaults.object(forKey: pendingNotes) == nil)

    upgraded.dismissRecentUpdateNotice()
    #expect(upgraded.recentUpdateNotice == nil)
    #expect(defaults.string(forKey: dismissedNotice) == currentVersion)
    let relaunched = AppUpdateController(defaults: defaults, currentVersion: currentVersion)
    relaunched.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)
    #expect(relaunched.recentUpdateNotice == nil)
  }

  @Test func manuallyReplacedAppShowsBuiltInHighlights() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("0.26.2", forKey: lastLaunched)
    let updater = AppUpdateController(defaults: defaults, currentVersion: currentVersion)

    updater.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)

    let notice = try #require(updater.recentUpdateNotice)
    #expect(notice.version == currentVersion)
    #expect(!notice.automatic)
    #expect(notice.notes == ReleaseNotesCatalog.formattedNotes(for: currentVersion))
    #expect(notice.notes.contains(AtlasL10n.Changelog.v0300RichMedia))
    #expect(defaults.string(forKey: lastLaunched) == currentVersion)
  }

  @Test func blankRemoteNotesFallBackToCatalogAndNormalTestLaunchLeavesDefaultsUntouched() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "updater.autoCheck")
    defaults.set("0.26.2", forKey: lastLaunched)
    defaults.set(currentVersion, forKey: pendingVersion)
    defaults.set(" \n", forKey: pendingNotes)
    let updater = AppUpdateController(defaults: defaults, currentVersion: currentVersion)

    updater.startAutomaticChecksIfNeeded()
    #expect(updater.recentUpdateNotice == nil)
    #expect(defaults.string(forKey: lastLaunched) == "0.26.2")
    #expect(defaults.string(forKey: pendingVersion) == currentVersion)
    updater.evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: false)
    #expect(updater.recentUpdateNotice == InstalledUpdateNotice(
      version: currentVersion, notes: ReleaseNotesCatalog.formattedNotes(for: currentVersion), automatic: true))
  }

  @Test func catalogHasCurrentAndRecentReleasesInOrder() {
    #expect(ReleaseNotesCatalog.entries.map(\.version) == ["0.74.0", "0.73.0", "0.72.0", "0.71.0", "0.70.0", "0.69.0", "0.68.0", "0.67.0", "0.66.0", "0.65.0", "0.64.0", "0.63.0", "0.62.0", "0.61.0", "0.60.0", "0.59.0", "0.58.0", "0.57.0", "0.56.0", "0.55.0", "0.54.0", "0.53.0", "0.52.0", "0.51.0", "0.50.0", "0.49.0", "0.48.0", "0.47.0", "0.46.0", "0.45.0", "0.44.0", "0.43.0", "0.42.0", "0.41.0", "0.40.0", "0.39.0", "0.38.0", "0.37.0", "0.36.0", "0.35.0", "0.34.0", "0.33.0", "0.32.0", "0.31.1", "0.31.0", "0.30.0", "0.29.0", "0.28.0", "0.27.0", "0.26.6", "0.26.5", "0.26.4", "0.26.3", "0.26.2", "0.26.1", "0.26.0"])
    #expect(ReleaseNotesCatalog.entries.map(\.date) == ["2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-27", "2026-12-26", "2026-12-26", "2026-12-26", "2026-12-26", "2026-12-26", "2026-12-26", "2026-12-26", "2026-12-02", "2026-12-02", "2026-12-02", "2026-12-02", "2026-12-02", "2026-12-02", "2026-12-01", "2026-12-01", "2026-12-01", "2026-12-01", "2026-11-30"])
    #expect(ReleaseNotesCatalog.entries.map { $0.highlights.count } == [2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 2, 4, 2, 2, 3, 6, 3, 3, 1, 6, 4, 2, 2])
    #expect(ReleaseNotesCatalog.entry(for: "v0.74.0") == ReleaseNotesCatalog.entries.first)
    #expect(ReleaseNotesCatalog.entry(for: "0.55.1") == nil)
  }

  private func makeArchive(in directory: URL) throws -> Data {
    let app = directory.appendingPathComponent("Living Atlas.app")
    let contents = app.appendingPathComponent("Contents")
    let macOS = contents.appendingPathComponent("MacOS")
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try Data().write(to: macOS.appendingPathComponent("LivingAtlas"))
    try Data().write(to: contents.appendingPathComponent("Info.plist"))
    let archive = directory.appendingPathComponent("release.zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", app.path, archive.path]
    try ditto.run()
    ditto.waitUntilExit()
    try #require(ditto.terminationStatus == 0)
    return try Data(contentsOf: archive)
  }
}

private final class UpdateNoticeHTTP: URLProtocol {
  static var responses: [String: Data] = [:]

  override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "updates.invalid" }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, let body = Self.responses[url.path],
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
      return
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
