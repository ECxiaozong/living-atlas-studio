import Foundation

public struct PluginMarketplaceRegistry: Decodable, Sendable {
  public struct Item: Decodable, Identifiable, Sendable {
    public let id, name, version, author, summary, icon: String
    public let tags, capabilities: [String]
    public let downloadUrl: URL?
    public let sha256: String?
    public let homepage: URL?

    public func offersUpdate(to installed: String) -> Bool {
      guard let offered = SemanticVersion(version) else { return false }
      return SemanticVersion(installed).map { $0 < offered } ?? installed.isEmpty
    }

    @discardableResult
    public func install(into directory: URL = LocalPluginRegistry.defaultDirectory, session: URLSession = .shared,
                        verifying: @escaping @Sendable () async -> Void = {}) async throws -> LocalPlugin {
      if let downloadUrl {
        return try await PluginPackageInstaller(session: session).installRemote(downloadUrl, digest: sha256,
          into: directory, listing: self, verifying: verifying)
      }
      switch id {
      case GitHubSyncPlugin.pluginID: return try LocalPluginRegistry.installGitHubSyncPlugin(in: directory)
      case LectureStudioPlugin.pluginID: return try LocalPluginRegistry.installLectureStudio(in: directory)
      case "atlas-meeting-timer": return try LocalPluginRegistry.installMeetingTimer(in: directory)
      case "sample-grid-widget": return try LocalPluginRegistry.installSampleWidgetPlugin(in: directory)
      case "board-summary": return try LocalPluginRegistry.installSamplePlugin(in: directory)
      default: throw AtlasStoreError.invalid(CoreL10n.Plugins.registryInvalid)
      }
    }
  }

  public let schemaVersion: Int
  public let updatedAt: String
  public let plugins: [Item]

  public static let featured: [Item] = [
    bundled(GitHubSyncPlugin.pluginID, CoreL10n.Plugins.githubSyncName, CoreL10n.Plugins.githubSyncSummary, "arrow.triangle.2.circlepath", ["workspace", "sync"]),
    bundled(LectureStudioPlugin.pluginID, CoreL10n.Lecture.studioName, CoreL10n.Lecture.studioSummary, "graduationcap", ["inline", "sheet", "workspace"]),
    bundled("atlas-meeting-timer", CoreL10n.Plugins.timerName, CoreL10n.Plugins.timerSummary, "timer", ["inline", "sheet", "workspace"]),
    bundled("sample-grid-widget", CoreL10n.Plugins.sampleWidgetName, CoreL10n.Plugins.sampleWidgetDescription, "square.grid.3x3", ["sheet"]),
    bundled("board-summary", CoreL10n.Plugins.sampleCommandName, CoreL10n.Plugins.sampleCommandDescription, "chart.bar.doc.horizontal", ["command"]),
  ]

  private static func bundled(_ id: String, _ name: String, _ summary: String, _ icon: String, _ capabilities: [String]) -> Item {
    .init(id: id, name: name, version: "1.0.0", author: CoreL10n.Plugins.studioAuthor, summary: summary, icon: icon,
      tags: [], capabilities: capabilities, downloadUrl: nil, sha256: nil, homepage: nil)
  }

  public init(from decoder: Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    schemaVersion = try fields.decode(Int.self, forKey: .schemaVersion)
    updatedAt = try fields.decode(String.self, forKey: .updatedAt)
    plugins = try fields.decode([Item].self, forKey: .plugins)
    var seen = Set<String>()
    guard schemaVersion == 1, plugins.allSatisfy({ item in
      LocalPluginRegistry.safeID(item.id) && seen.insert(item.id.lowercased()).inserted &&
        !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && SemanticVersion(item.version) != nil &&
        item.downloadUrl.map(PluginHTTPS.allowed) == true && item.homepage.map(PluginHTTPS.allowed) != false &&
        item.sha256.map { $0.wholeMatch(of: #/[0-9a-fA-F]{64}/#) != nil } != false
    }) else { throw AtlasStoreError.invalid(CoreL10n.Plugins.registryInvalid) }
  }

  private enum CodingKeys: String, CodingKey { case schemaVersion, updatedAt, plugins }

  public struct Catalog: Sendable {
    public let items: [Item]
    public let loadError: String?
  }

  public static func catalog(from url: URL?, session: URLSession = .shared) async -> Catalog {
    guard let url else { return Catalog(items: featured, loadError: nil) }
    do {
      let items = try await communityItems(from: url, session: session)
      return Catalog(items: featured + items, loadError: nil)
    } catch {
      return Catalog(items: featured, loadError: error.localizedDescription)
    }
  }

  private static func communityItems(from url: URL, session: URLSession) async throws -> [Item] {
    let data = try await PluginHTTPS.fetch(url, limit: 1024 * 1024, session: session)
    let registry: Self
    do { registry = try JSONDecoder().decode(Self.self, from: data) }
    catch { throw AtlasStoreError.invalid(CoreL10n.Plugins.registryInvalid) }
    let reserved = Set(featured.map { $0.id.lowercased() })
    return registry.plugins.filter { !reserved.contains($0.id.lowercased()) }
  }
}
