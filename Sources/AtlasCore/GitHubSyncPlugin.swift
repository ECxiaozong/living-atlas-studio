import Foundation

public enum GitHubSyncPlugin {
  public static let pluginID = "atlas-github-sync"
}

extension LocalPluginRegistry {
  @discardableResult
  public static func installGitHubSyncPlugin(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let copy = CoreL10n.Plugins.self
    let icon = "arrow.triangle.2.circlepath"
    let manifest = LocalPluginManifest(schemaVersion: 2, id: GitHubSyncPlugin.pluginID, name: copy.githubSyncName,
      version: "1.0.0", description: copy.githubSyncSummary, args: nil, icon: icon,
      keywords: "github sync cloud backup git 同步 云同步 备份", timeoutSeconds: nil,
      widget: .init(entry: "index.html", actionLabel: copy.githubSyncName, inline: nil,
        sidebar: .init(supported: true, label: copy.githubSyncShort, icon: icon, keepAlive: true)))
    return try installBundledSample(manifest, in: directory) { folder in
      let english = copy.githubSyncText(language: "en")
      let chinese = copy.githubSyncText(language: "zh-Hans")
      let html = """
        <!doctype html><html lang="\(CoreL10n.language)"><head><meta charset="utf-8">
        <title>\(copy.githubSyncName)</title></head><body>
        <main><section lang="en"><h1>\(english.name)</h1><p>\(english.summary)</p></section>
        <section lang="zh-Hans"><h1>\(chinese.name)</h1><p>\(chinese.summary)</p></section></main></body></html>
        """
      try Data(html.utf8).write(to: folder.appendingPathComponent("index.html"))
    }
  }
}
