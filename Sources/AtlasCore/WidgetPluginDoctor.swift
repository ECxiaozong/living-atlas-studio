import Foundation

public struct WidgetPluginDoctor: Encodable, Sendable {
  public struct Check: Encodable, Sendable {
    public enum Status: String, Encodable, Sendable { case pass, warn, fail }
    public let name: String
    public let status: Status
    public let detail: String
  }

  public let ok: Bool
  public let pluginId: String
  public let isSymlink: Bool
  public let checks: [Check]

  public static func inspect(pluginID: String, in directory: URL = LocalPluginRegistry.defaultDirectory) -> Self {
    guard LocalPluginRegistry.safeID(pluginID) else {
      return .init(ok: false, pluginId: pluginID, isSymlink: false,
        checks: [.init(name: "pluginId", status: .fail, detail: CoreL10n.Plugins.doctorInvalidID)])
    }
    return diagnose(at: directory.appendingPathComponent(pluginID), expectedID: pluginID)
  }

  public static func diagnose(at location: URL, expectedID: String? = nil) -> Self {
    var pluginID = expectedID ?? ""
    let fs = FileManager.default
    var checks: [Check] = []
    var symlink = false
    func record(_ name: String, _ passed: Bool, _ detail: String) {
      checks.append(.init(name: name, status: passed ? .pass : .fail, detail: detail))
    }
    func report() -> Self {
      .init(ok: !checks.contains { $0.status == .fail }, pluginId: pluginID, isSymlink: symlink, checks: checks)
    }
    symlink = (try? fs.destinationOfSymbolicLink(atPath: location.path)) != nil
    let root = location.resolvingSymlinksInPath().standardizedFileURL
    var isDirectory: ObjCBool = false
    guard fs.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
      record("directory", false, CoreL10n.Plugins.doctorDirectoryMissing(location.path))
      return report()
    }
    record("directory", true, root.path)
    guard let file = LocalPluginRegistry.containedFile("manifest.json", in: root),
      let data = try? Data(contentsOf: file),
      let manifest = try? JSONDecoder().decode(LocalPluginManifest.self, from: data) else {
      record("manifest", false, CoreL10n.Plugins.doctorManifest)
      return report()
    }
    pluginID = expectedID ?? manifest.id
    if !LocalPluginRegistry.safeID(manifest.id) {
      record("pluginId", false, CoreL10n.Plugins.doctorInvalidID)
    }
    record("manifest", true, file.path)
    record("manifest.id", manifest.id == pluginID, CoreL10n.Plugins.doctorManifestID(manifest.id, pluginID))
    let name = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
    record("manifest.name", !name.isEmpty, name.isEmpty ? CoreL10n.Plugins.doctorName : name)
    let versions = WidgetProtocolSpec.manifestVersions
    record("manifest.schemaVersion", versions.contains(manifest.effectiveSchemaVersion),
      "\(manifest.effectiveSchemaVersion) (\(versions.lowerBound)–\(versions.upperBound))")
    record("manifest.capability", manifest.widget != nil || manifest.command != nil, CoreL10n.Plugins.doctorCapability)
    if let command = manifest.command {
      let commandFile = LocalPluginRegistry.containedFile(command, in: root)
      record("command", commandFile != nil, commandFile?.path ?? CoreL10n.Plugins.doctorLocalFile(command))
    }
    guard let widget = manifest.widget else { return report() }
    if let entry = LocalPluginRegistry.containedFile(widget.entry, in: root),
      ["html", "htm"].contains(entry.pathExtension.lowercased()),
      let html = try? String(contentsOf: entry, encoding: .utf8) {
      record("widget.entry", true, entry.path)
      let missing = Set(references(in: html)).sorted().filter { reference in
        guard let path = assetPath(reference, relativeTo: widget.entry) else { return true }
        return LocalPluginRegistry.resolveAsset(path, in: root) == nil
      }
      record("widget.assets", missing.isEmpty, missing.isEmpty ? CoreL10n.Plugins.doctorAssets : missing
        .map(CoreL10n.Plugins.doctorLocalFile).joined(separator: "\n"))
    } else {
      record("widget.entry", false, CoreL10n.Plugins.doctorLocalFile(widget.entry))
    }
    if let url = widget.devUrl {
      let valid = LocalWidgetPluginSpec.developmentURL(url) != nil
      record("widget.devUrl", valid, valid ? url : CoreL10n.Plugins.doctorLoopback(url))
    }
    if let sidebar = widget.sidebar {
      if let mode = sidebar.defaultMode?.trimmingCharacters(in: .whitespacesAndNewlines), !mode.isEmpty {
        record("widget.sidebar.defaultMode", ["play", "edit"].contains(mode), CoreL10n.Plugins.doctorSidebarMode)
      }
      for (field, raw) in [("label", sidebar.label), ("icon", sidebar.icon)] {
        guard let raw else { continue }
        let healthy = !raw.isEmpty && !raw.contains(where: \.isNewline) &&
          (field == "label" ? !raw.trimmingCharacters(in: .whitespaces).isEmpty :
            raw.wholeMatch(of: #/[a-zA-Z0-9]+(?:[.][a-zA-Z0-9]+)*/#) != nil)
        checks.append(.init(name: "widget.sidebar." + field, status: healthy ? .pass : .warn,
          detail: healthy ? raw : CoreL10n.Plugins.doctorSidebarAppearance))
      }
    }
    if let inline = widget.inline {
      for (name, number) in [("minWidth", inline.minWidth), ("minHeight", inline.minHeight)] {
        if let number {
          record("widget.inline." + name, number > 0,
            number > 0 ? String(number) : CoreL10n.Plugins.doctorInlineSize(String(number)))
        }
      }
    }
    return report()
  }

  func requireHealthy() throws {
    let failures = checks.filter { $0.status == .fail }
    guard failures.isEmpty else {
      throw AtlasStoreError.invalid(failures.map { "\($0.name) · \($0.detail)" }.joined(separator: "\n"))
    }
  }

  private static func references(in html: String) -> [String] {
    let tags = #/<!--.*?-->|(?i:<(?:(?:script|style|textarea|title)\b)((?:[^"'>]|"[^"]*"|'[^']*')*)>(?:.*?</(?:script|style|textarea|title)\s*>|(?=$))|<(link|img|source|video|audio|track|embed)\b((?:[^"'>]|"[^"]*"|'[^']*')*)>)/#.dotMatchesNewlines()
    let attributes = #/([^\s=/"'<>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>\x60]+)))?/#
    return html.matches(of: tags).flatMap { tag -> [String] in
      guard let segment = tag.1 ?? tag.3 else { return [] }
      let names: Set<String> = tag.2?.lowercased() == "link" ? ["href"] : ["src", "poster"]
      return segment.matches(of: attributes).compactMap { attribute in
        guard names.contains(attribute.1.lowercased()), let value = attribute.2 ?? attribute.3 ?? attribute.4 else { return nil }
        let reference = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty, !reference.hasPrefix("#"), !reference.hasPrefix("//"),
          reference.firstMatch(of: #/^[A-Za-z][A-Za-z0-9+.-]*:/#) == nil else { return nil }
        return reference.replacingOccurrences(of: "&amp;", with: "&")
      }
    }
  }

  private static func assetPath(_ reference: String, relativeTo entry: String) -> String? {
    let path = String(reference.prefix { $0 != "?" && $0 != "#" })
    guard !path.isEmpty else { return entry.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) }
    let parent = entry.split(separator: "/").dropLast().filter { $0 != "." }
    var parts = path.hasPrefix("/") ? [] : parent.map {
      String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "%"))) ?? String($0)
    }
    for part in path.split(separator: "/") {
      if part == "." { continue }
      if part == ".." {
        guard !parts.isEmpty else { return nil }
        parts.removeLast()
      } else {
        parts.append(String(part))
      }
    }
    return parts.joined(separator: "/")
  }
}
