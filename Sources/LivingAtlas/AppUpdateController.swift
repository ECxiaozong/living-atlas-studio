import AppKit
import AtlasCore
import Combine
import Foundation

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
  }

  @Published private(set) var state: State = .idle
  @Published private(set) var skillSyncStatus: String = ""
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
  private var checkTask: Task<Void, Never>?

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
      ?? "0.26.1"
    let baseCache = cacheRoot
      ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("LivingAtlas/Updates", isDirectory: true)
      ?? FileManager.default.temporaryDirectory.appendingPathComponent("LivingAtlasUpdates", isDirectory: true)
    self.cacheRoot = baseCache
    self.autoCheck = defaults.object(forKey: Keys.autoCheck) as? Bool ?? true
    self.autoDownload = defaults.object(forKey: Keys.autoDownload) as? Bool ?? true
  }

  func startAutomaticChecksIfNeeded() {
    guard autoCheck else { return }
    let env = ProcessInfo.processInfo.environment
    // Never hit the public internet automatically during automated tests or trial sandboxes.
    guard env["XCTestConfigurationFilePath"] == nil,
      env["LIVING_ATLAS_TRIAL_HOME"] == nil,
      env["LIVING_ATLAS_DISABLE_AUTO_UPDATE"] == nil else { return }
    let last = defaults.double(forKey: Keys.lastCheck)
    let elapsed = Date().timeIntervalSince1970 - last
    guard last == 0 || elapsed >= 12 * 3600 else { return }
    checkForUpdates(manual: false)
  }

  func checkForUpdates(manual: Bool) {
    checkTask?.cancel()
    state = .checking
    checkTask = Task { [weak self] in
      guard let self else { return }
      do {
        let latest = try await self.client.fetchLatestRelease()
        self.defaults.set(Date().timeIntervalSince1970, forKey: Keys.lastCheck)
        guard let latest, AppUpdateClient.isNewer(remote: latest.version, current: self.currentVersion) else {
          self.state = .upToDate
          return
        }
        self.state = .available(latest)
        if self.autoDownload || manual {
          await self.download(latest)
        }
      } catch is CancellationError {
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
    state = .downloading(release)
    do {
      let staged = try await client.downloadAndStage(release, cacheRoot: cacheRoot)
      state = .readyToInstall(release, staged)
    } catch {
      state = .failed(error.localizedDescription)
    }
  }

  func installAndRelaunch() {
    guard case .readyToInstall(_, let stagedApp) = state else { return }
    do {
      try AppUpdateClient.launchSwapHelper(stagedApp: stagedApp, targetApp: Bundle.main.bundleURL)
      NSApp.terminate(nil)
    } catch {
      state = .failed(error.localizedDescription)
    }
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
