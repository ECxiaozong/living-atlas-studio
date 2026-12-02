import AtlasIPC
import Foundation

public struct BoardMediaDescriptor: Codable, Equatable, Hashable, Sendable {
  public enum Kind: String, Codable, Hashable, Sendable { case video, audio, web, file }

  public let kind: Kind
  public let source: String
  public let poster: String?
  public let title: String?
  public let durationSeconds: Double?

  public init(kind: Kind, source: String, poster: String? = nil, title: String? = nil, durationSeconds: Double? = nil) {
    self.kind = kind
    self.source = source
    self.poster = poster
    self.title = title
    self.durationSeconds = durationSeconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
  }

  private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm"]
  private static let audioExtensions: Set<String> = ["mp3", "wav", "m4a", "aac", "ogg", "flac"]
  private static let webExtensions: Set<String> = ["html", "htm"]
  public static let extensions = videoExtensions.union(audioExtensions).union(webExtensions).union(["pdf"])

  public static func kind(forExtension ext: String) -> Kind? {
    let ext = ext.lowercased()
    if videoExtensions.contains(ext) { return .video }
    if audioExtensions.contains(ext) { return .audio }
    if webExtensions.contains(ext) { return .web }
    if ext == "pdf" { return .file }
    return nil
  }

  public var preferredSize: CGSize {
    switch kind {
    case .audio: CGSize(width: 340, height: 116)
    case .video, .web: CGSize(width: 340, height: 240)
    case .file: CGSize(width: 340, height: 220)
    }
  }

  public var posterAssetHash: String? {
    guard let poster, poster.utf8.count == 64,
      poster.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
    return poster
  }

  public var webURL: URL? { kind == .file ? nil : BoardBookmark.address(source) }
  public var displayPath: String { webURL?.host ?? source }
  public var fileName: String {
    let path = Self.localPath(source) ?? source
    return (path as NSString).lastPathComponent
  }

  public var displayTitle: String {
    if let title, !title.isEmpty { return title }
    if kind == .file { return fileName }
    if let host = webURL?.host, kind == .web { return host }
    let path = webURL?.path ?? source
    let name = (path as NSString).lastPathComponent
    let decoded = name.removingPercentEncoding ?? name
    return decoded.isEmpty ? source : decoded
  }

  private static let fence = #/^ {0,3}(`{3,}|~{3,})(.*)$/#

  /// The stored Markdown remains the source of truth for syntax, comments and unknown fields.
  public static func parse(_ markdown: String) -> Self? {
    let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
          let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
    if first == last { return link(lines[first].trimmingCharacters(in: .whitespaces)) }
    guard let open = lines[first].wholeMatch(of: fence),
          open.2.trimmingCharacters(in: .whitespaces) == "atlas-media",
          let close = lines[last].wholeMatch(of: fence), close.1.first == open.1.first,
          close.1.count >= open.1.count, close.2.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    var fields: [String: String] = [:]
    for line in lines[(first + 1)..<last] {
      if let end = line.wholeMatch(of: fence), end.1.first == open.1.first,
         end.1.count >= open.1.count, end.2.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
      let pair = line.split(separator: ":", maxSplits: 1)
      guard pair.count == 2 else { continue }
      let key = pair[0].trimmingCharacters(in: .whitespaces)
      let value = pair[1].trimmingCharacters(in: .whitespaces)
      if !value.isEmpty { fields[key] = value }
    }
    guard let kind = fields["kind"].flatMap(Kind.init(rawValue:)) else { return nil }
    let source: String
    switch (fields["file"], fields["url"]) {
    case (let file?, nil) where localPath(file) != nil: source = file
    case (nil, let url?) where kind != .file && BoardBookmark.address(url) != nil: source = url
    default: return nil
    }
    let duration = fields["duration"].flatMap(Double.init)
    return .init(kind: kind, source: source, poster: fields["poster"], title: fields["title"], durationSeconds: duration)
  }

  private static func link(_ markdown: String) -> Self? {
    let line = markdown.replacing(#/\s*<!--\s*atlas:(?:key=)?[\w.\-]+\s*-->\s*$/#, with: "")
    guard let match = line.wholeMatch(of: BoardMarkdownMedia.image), let destination = match.2 ?? match.3 else { return nil }
    let source = String(destination)
    let remote = BoardBookmark.address(source)
    let ext = remote?.pathExtension ?? localPath(source).map { ($0 as NSString).pathExtension }
    let inferred = ext.flatMap(kind(forExtension:))
    let kind = remote != nil && inferred == .file ? nil : inferred
    // Only standalone links are candidates. Known and explicitly referenced images stay image cards.
    guard let kind = kind ?? (remote != nil && !BoardMarkdownMedia.extensions.contains(ext?.lowercased() ?? "") ? .web : nil)
    else { return nil }
    return .init(kind: kind, source: source, title: match.1.isEmpty ? nil : String(match.1))
  }

  var markdown: String {
    let field = webURL == nil ? "file" : "url"
    var lines = ["```atlas-media", "kind: " + kind.rawValue, field + ": " + source]
    if let poster { lines.append("poster: " + poster) }
    if let title { lines.append("title: " + title) }
    if let durationSeconds { lines.append("duration: " + String(durationSeconds)) }
    return (lines + ["```"]).joined(separator: "\n")
  }

  private static func localPath(_ reference: String) -> String? {
    guard !reference.isEmpty, !reference.hasPrefix("//"), !reference.contains(where: \.isNewline),
      !reference.contains("\0") else { return nil }
    if reference.lowercased().hasPrefix("file:") {
      guard let url = URL(string: reference), url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
        url.path.hasPrefix("/"), url.query == nil, url.fragment == nil else { return nil }
      return url.path
    }
    guard !reference.contains("://"), !reference.hasPrefix("~/") else { return nil }
    // Keep literal percent characters valid for Finder paths and decode Markdown escapes.
    return reference
  }

  public static func resolveLocalFile(_ reference: String, workspaceRoot: URL) -> URL? {
    guard workspaceRoot.isFileURL, let path = localPath(reference), !path.contains("\0"), path.utf8.count <= 4096 else { return nil }
    let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let absolute = path.hasPrefix("/")
    let fm = FileManager.default

    func resolved(_ path: String) -> URL? {
      guard absolute || !path.split(separator: "/").contains("..") else { return nil }
      var url = absolute ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
      var missing: [String] = []
      // Foundation resolves symlinks in existing paths. Resolve the nearest existing
      // ancestor as well, so missing files cannot bypass workspace containment.
      while url.path != "/", !fm.fileExists(atPath: url.path) {
        if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil { return nil }
        missing.append(url.lastPathComponent)
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path else { return nil }
        url = parent
      }
      url = url.resolvingSymlinksInPath().standardizedFileURL
      for name in missing.reversed() { url.appendPathComponent(name) }
      guard absolute || url.path == root.path || url.path.hasPrefix(root.path == "/" ? "/" : root.path + "/") else { return nil }
      return url
    }

    guard let literal = resolved(path) else { return nil }
    if !fm.fileExists(atPath: literal.path), !reference.lowercased().hasPrefix("file:"),
       let decoded = path.removingPercentEncoding, decoded != path, !decoded.contains("\0"),
       decoded.hasPrefix("/") == absolute {
      return resolved(decoded)
    }
    return literal
  }
}

public func resolveMediaURL(for media: BoardMediaDescriptor, workspaceRoot: URL) -> URL? {
  if let remote = media.webURL { return remote }
  guard let local = BoardMediaDescriptor.resolveLocalFile(media.source, workspaceRoot: workspaceRoot) else { return nil }
  if media.kind == .web {
    guard BoardMediaDescriptor.kind(forExtension: local.pathExtension) == .web,
      local.deletingLastPathComponent().path != "/" else { return nil }
  }
  return local
}

/// Checks the availability required by a media kind while retaining missing paths for diagnostics.
public func availableMediaURL(for media: BoardMediaDescriptor, workspaceRoot: URL) -> URL? {
  guard let url = resolveMediaURL(for: media, workspaceRoot: workspaceRoot) else { return nil }
  if !url.isFileURL { return url }
  if media.kind == .file {
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
    return URL(fileURLWithPath: url.path, isDirectory: isDirectory.boolValue)
  }
  return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true ? url : nil
}
