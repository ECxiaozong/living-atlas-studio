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
}
