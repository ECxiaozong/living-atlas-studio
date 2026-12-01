import AppKit
import AtlasCore
import Combine
import Foundation

struct InstalledUpdateNotice: Equatable, Identifiable {
  let version: String
  let notes: String
  let automatic: Bool

  var id: String { version }
}

@MainActor
final class AppUpdateController: ObservableObject {
  enum State: Equatable {
    case idle
    case checking
    case upToDate
    case available(AppUpdateRelease)
    case downloading(AppUpdateRelease)
    case readyToInstall(AppUpdateRelease, URL)
    case failed(String)
  }

  private enum Keys {
    static let autoCheck = "updater.autoCheck"
    static let autoDownload = "updater.autoDownload"
    static let lastCheck = "updater.lastCheckTimestamp"
    static let lastLaunchedVersion = "updater.lastLaunchedVersion"
    static let pendingInstalledVersion = "updater.pendingInstalledVersion"
    static let pendingInstalledNotes = "updater.pendingInstalledNotes"
    static let dismissedNoticeVersion = "updater.dismissedNoticeVersion"
  }

  @Published private(set) var state: State = .idle
  @Published private(set) var skillSyncStatus: String = ""
  @Published private(set) var recentUpdateNotice: InstalledUpdateNotice?
  @Published var showingReleaseNotes = false
  @Published private(set) var dismissedBannerVersion: String?
  @Published var autoCheck: Bool {
    didSet { defaults.set(autoCheck, forKey: Keys.autoCheck) }
  }
  @Published var autoDownload: Bool {
    didSet { defaults.set(autoDownload, forKey: Keys.autoDownload) }
  }

  let currentVersion: String
  private let defaults: UserDefaults
  private let client: AppUpdateClient
  private let cacheRoot: URL

  var availableRelease: AppUpdateRelease? {
    switch state {
    case .available(let release), .downloading(let release), .readyToInstall(let release, _): release
    default: nil
    }
  }

  init(
    defaults: UserDefaults = .standard,
    client: AppUpdateClient = AppUpdateClient(),
    currentVersion: String? = nil,
    cacheRoot: URL? = nil
  ) {
    self.defaults = defaults
    self.client = client
    self.currentVersion = currentVersion
      ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
      ?? "0.26.2"
    let baseCache = cacheRoot
      ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("LivingAtlas/Updates", isDirectory: true)
      ?? FileManager.default.temporaryDirectory.appendingPathComponent("LivingAtlasUpdates", isDirectory: true)
    self.cacheRoot = baseCache
    self.autoCheck = defaults.object(forKey: Keys.autoCheck) as? Bool ?? true
    self.autoDownload = defaults.object(forKey: Keys.autoDownload) as? Bool ?? true
  }

  private var isTestOrTrial: Bool {
    let env = ProcessInfo.processInfo.environment
    return env["XCTestConfigurationFilePath"] != nil
      || Bundle.main.bundleURL.pathExtension == "xctest"
      || Bundle.main.executableURL?.lastPathComponent == "swiftpm-testing-helper"
      || ProcessInfo.processInfo.arguments.first?.contains(".xctest/") == true
      || env["LIVING_ATLAS_TRIAL_HOME"] != nil
      || env["CFFIXED_USER_HOME"]?.hasPrefix("/") == true
  }

  func startAutomaticChecksIfNeeded() {
    evaluatePostUpdateNoticeIfNeeded()
    guard autoCheck, !isTestOrTrial,
      ProcessInfo.processInfo.environment["LIVING_ATLAS_DISABLE_AUTO_UPDATE"] == nil else { return }
    let last = defaults.double(forKey: Keys.lastCheck)
    let elapsed = Date().timeIntervalSince1970 - last
    guard last == 0 || elapsed >= 12 * 3600 else { return }
    checkForUpdates(manual: false)
  }

  func evaluatePostUpdateNoticeIfNeeded(respectingTestEnvironment: Bool = true) {
    guard !respectingTestEnvironment || !isTestOrTrial else { return }
    let lastLaunchedVersion = defaults.string(forKey: Keys.lastLaunchedVersion)
    defer { defaults.set(currentVersion, forKey: Keys.lastLaunchedVersion) }

    let pendingVersion = defaults.string(forKey: Keys.pendingInstalledVersion)
    let pendingNotes = defaults.string(forKey: Keys.pendingInstalledNotes)
    if pendingVersion != nil || pendingNotes != nil { clearPendingInstallation() }
    guard defaults.string(forKey: Keys.dismissedNoticeVersion) != currentVersion else { return }

    if pendingVersion == currentVersion {
      let notes = pendingNotes ?? ""
      recentUpdateNotice = InstalledUpdateNotice(
        version: currentVersion,
        notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          ? ReleaseNotesCatalog.formattedNotes(for: currentVersion) : notes,
        automatic: true
      )
    } else if let lastLaunchedVersion, lastLaunchedVersion != currentVersion,
      AppUpdateClient.isNewer(remote: currentVersion, current: lastLaunchedVersion) {
      recentUpdateNotice = InstalledUpdateNotice(
        version: currentVersion, notes: ReleaseNotesCatalog.formattedNotes(for: currentVersion), automatic: false
      )
    }
  }

  func dismissRecentUpdateNotice() {
    guard let notice = recentUpdateNotice else { return }
    defaults.set(notice.version, forKey: Keys.dismissedNoticeVersion)
    recentUpdateNotice = nil
  }

  func dismissBanner(for version: String) {
    dismissedBannerVersion = version
  }

  func checkForUpdates(manual: Bool) {
    if case .checking = state { return }
    if case .downloading = state { return }
    if case .readyToInstall = state { return }
    state = .checking
    Task { [weak self] in
      guard let self else { return }
      do {
        let latest = try await self.client.fetchLatestRelease()
        self.defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastCheck)
        guard let latest, AppUpdateClient.isNewer(remote: latest.version, current: self.currentVersion) else {
          self.state = .upToDate
          return
        }
        self.state = .available(latest)
        if !manual && self.autoDownload {
          await self.download(latest)
        }
      } catch {
        if manual {
          self.state = .failed(error.localizedDescription)
        } else {
          self.state = .idle
        }
      }
    }
  }

  func download(_ release: AppUpdateRelease) async {
    guard case .available(let available) = state, available == release else { return }
    state = .downloading(release)
    do {
      let staged = try await client.downloadAndStage(release, cacheRoot: cacheRoot)
      state = .readyToInstall(release, staged)
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  func installAndRelaunch(
    launchSwap: (URL, URL) throws -> Void = { try AppUpdateClient.launchSwapHelper(stagedApp: $0, targetApp: $1) },
    terminate: @MainActor () -> Void = { NSApp.terminate(nil) }
  ) {
    guard case .readyToInstall(let release, let stagedApp) = state else { return }
    defaults.set(release.notes, forKey: Keys.pendingInstalledNotes)
    defaults.set(release.version, forKey: Keys.pendingInstalledVersion)
    do {
      try launchSwap(stagedApp, Bundle.main.bundleURL)
      terminate()
    } catch {
      clearPendingInstallation()
      state = .failed(error.localizedDescription)
    }
  }

  private func clearPendingInstallation() {
    defaults.removeObject(forKey: Keys.pendingInstalledVersion)
    defaults.removeObject(forKey: Keys.pendingInstalledNotes)
  }

  func syncExternalSkill() {
    skillSyncStatus = AtlasL10n.Updates.syncingSkill
    Task { [weak self] in
      guard let self else { return }
      do {
        let dest = FileManager.default.homeDirectoryForCurrentUser
          .appendingPathComponent(".agents/skills/living-atlas-board/SKILL.md")
        _ = try await self.client.syncExternalSkill(to: dest)
        self.skillSyncStatus = AtlasL10n.Updates.skillSynced
      } catch {
        self.skillSyncStatus = error.localizedDescription
      }
    }
  }
}
