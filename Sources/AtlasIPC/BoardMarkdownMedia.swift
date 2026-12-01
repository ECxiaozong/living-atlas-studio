import CryptoKit
import Foundation

public enum BoardMarkdownMedia {
  public static var image: Regex<(Substring, Substring, Substring?, Substring?)> {
    #/!\[([^\]]*)\]\((?:<([^>]+)>|([^\s)]+))(?:\s+"[^"]*")?\)/#
  }
  public static let extensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "tif", "tiff", "svg"]

  public static func references(in markdown: String) -> Set<String> {
    var marker: String?, refs: Set<String> = []
    for raw in markdown.components(separatedBy: .newlines) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if let fence = marker {
        if line.hasPrefix(fence) && line.allSatisfy({ $0 == fence.first }) { marker = nil }
      } else if let fence = raw.prefixMatch(of: #/^\s{0,3}(`{3,}|~{3,})/#) {
        marker = String(fence.1)
      } else {
        for match in line.matches(of: image) {
          if let path = match.2 ?? match.3 { refs.insert(String(path)) }
        }
      }
    }
    return refs
  }

  // Preflight bytes with the caller's file permissions. Only the path and its digest
  // cross the small socket frame. The host verifies the same bytes before importing.
  public static func localImageFiles(in markdown: String, input: String) -> [String: AgentValue] {
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let base = input == "-" ? cwd : URL(fileURLWithPath: input, relativeTo: cwd).deletingLastPathComponent()
    var files: [String: AgentValue] = [:]
    for ref in references(in: markdown) {
      guard !ref.contains("://"), !ref.hasPrefix("//") else { continue }
      let url = URL(fileURLWithPath: ref.removingPercentEncoding ?? ref, relativeTo: base).standardizedFileURL
      guard extensions.contains(url.pathExtension.lowercased()),
        let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        info.isRegularFile == true, let size = info.fileSize, size <= 100_000_000,
        let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
      let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
      files[ref] = .object(["path": .string(url.path), "sha256": .string(hash)])
    }
    return files
  }
}
