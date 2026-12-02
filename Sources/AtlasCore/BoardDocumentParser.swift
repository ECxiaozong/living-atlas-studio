import AtlasIPC
import Foundation

public enum BoardDocumentParser {
  private static let headings = #/^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$/#
  private static let bullet = #/^( *)(?:[-+*•◦▪]|\d+[.)、])\s+(.+)$/#
  private static let fence = #/^\s{0,3}(`{3,}|~{3,})\s*(\S*)/#
  private static let image = BoardMarkdownMedia.image
  private static let tagPrefix = #/^\[([^\]]+)\]\s*/#
  private static func tagged(_ raw: String) -> (text: String, tags: [BoardTag]) {
    var text = raw.trimmingCharacters(in: .whitespaces), tags: [BoardTag] = []
    while let token = text.prefixMatch(of: tagPrefix) {
      let name = token.1.uppercased() == "TODO" ? "待定" : String(token.1)
      guard let tag = BoardTag.presets.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
        ?? BoardTag.statusPill(forCell: name) else { break }
      tags = BoardTag.applying(tag, to: tags)
      text = String(text[token.range.upperBound...])
    }
    return (text, tags)
  }
  private static let explicit = #/\s*<!--\s*atlas:(?:key=)?([\w.\-]+)\s*-->\s*$/#

  private static func isPending(_ text: String) -> Bool {
    guard let token = text.prefixMatch(of: tagPrefix) else { return false }
    return token.1.uppercased() == "TODO" || BoardTag.statusPill(forCell: String(token.1))?.name == "待定"
  }

  static func topLevelTitles(in body: String) -> [String] {
    body.split(whereSeparator: \.isNewline).compactMap { line in
      guard let heading = line.wholeMatch(of: headings), heading.1.count == 1 else { return nil }
      return tagged(String(heading.2).replacing(explicit, with: "")).text
    }
  }
  
  public static func parse(_ source: BoardSource, moduleHeadingLevel: Int = 2) throws -> BoardStructure {
    var parser = Parser(source, moduleHeadingLevel: moduleHeadingLevel)
    return try parser.parse()
  }

  private struct Parser {
    let source: BoardSource
    let lines: [Substring]
    let moduleHeadingLevel: Int
    var nodes: [BoardNode] = []
    var counts: [String: Int] = [:]
    var headings: [(level: Int, index: Int)] = []
    var bullets: [(indent: Int, index: Int)] = []
    var module: Int?
    var heading = ""

    init(_ source: BoardSource, moduleHeadingLevel: Int) {
      self.moduleHeadingLevel = moduleHeadingLevel
      self.source = source
      self.lines = source.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    }

    var current: Int? { bullets.last?.index ?? headings.last?.index ?? module }

    mutating func add(_ role: BoardNode.Role, title: String, body: String = "", parent: Int?,
                      line: Int, identity: String? = nil, ref: String? = nil) {
      let explicit = title.firstMatch(of: BoardDocumentParser.explicit).map { String($0.1) }
      let raw = title.replacing(BoardDocumentParser.explicit, with: "")
      let parsed = BoardDocumentParser.tagged(raw)
      // Keep the original implicit presets for older unmarked headings and bullets.
      let tags = parsed.tags.isEmpty ? BoardTag.presets.filter {
        ["核心机制", "P0", "待定", "已定稿", "风险"].contains($0.name) && raw.localizedCaseInsensitiveContains($0.name)
      } : parsed.tags
      let label = String((parsed.text.isEmpty ? raw : parsed.text).prefix(160))
      let parentKey = parent.map { nodes[$0].key }
      let seed = [parentKey ?? "", role.rawValue, identity ?? label].joined(separator: "\u{1f}")
      let serial = counts[seed, default: 0]
      counts[seed] = serial + 1
      let key = explicit.map { "id/" + $0 } ?? role.rawValue + "/" + String(atlasHash(Data(seed.utf8)).prefix(24)) + "/\(serial)"
      nodes.append(.init(key: key, parent: parentKey, role: role, title: label, body: body,
        tags: tags, anchor: .init(heading: String(heading.prefix(400)), line: line,
          quote: String(lines[line].trimmingCharacters(in: .whitespaces).prefix(240)), page: source.pages[line]),
        imageReference: ref))
    }

    mutating func ensureModule(at line: Int) -> Int {
      if let module { return module }
      let title = source.title.isEmpty ? CoreL10n.Status.设计资料 : source.title
      heading = title
      add(.module, title: title, parent: nil, line: line, identity: "intro")
      module = nodes.count - 1
      return nodes.count - 1
    }

    func caption(before line: Int) -> String? {
      var i = line - 1
      while i >= 0 && lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i -= 1 }
      guard i >= 0 else { return nil }
      let text = lines[i].trimmingCharacters(in: .whitespaces)
      if let match = text.wholeMatch(of: BoardDocumentParser.headings) {
        return String(match.2).replacing(BoardDocumentParser.explicit, with: "")
      }
      if let match = text.replacing(BoardDocumentParser.explicit, with: "").wholeMatch(of: #/^\*\*(.+?)\*\*$/#) {
        return String(match.1) + (text.firstMatch(of: BoardDocumentParser.explicit).map { String($0.0) } ?? "")
      }
      return nil
    }

    func isFigureCaption(at line: Int) -> Bool {
      let title = lines[line].trimmingCharacters(in: .whitespaces).replacing(BoardDocumentParser.explicit, with: "")
      guard title.hasPrefix("**"), title.hasSuffix("**") else { return false }
      var next = line + 1
      while next < lines.count && lines[next].trimmingCharacters(in: .whitespaces).isEmpty { next += 1 }
      guard next < lines.count else { return false }
      return lines[next].firstMatch(of: BoardDocumentParser.fence)?.2.lowercased() == "mermaid" ||
        (next + 1 < lines.count && Self.hasTableDivider(lines[next]) && Self.isTableSeparator(String(lines[next + 1])))
    }

    mutating func parse() throws -> BoardStructure {
      var i = 0
      while i < lines.count {
        let raw = String(lines[i])
        let line = raw.trimmingCharacters(in: .whitespaces)
        defer { i += 1 }
        if line.isEmpty { continue }
        if let match = raw.firstMatch(of: BoardDocumentParser.fence), match.range.lowerBound == raw.startIndex {
          let start = i
          let marker = String(match.1)
          while i + 1 < lines.count {
            i += 1
            let next = lines[i].trimmingCharacters(in: .whitespaces)
            if next.hasPrefix(marker) && next.allSatisfy({ $0 == marker.first }) { break }
          }
          let root = ensureModule(at: start)
          if match.2 == "atlas-media" {
            let block = String(source.body[lines[start].startIndex..<lines[i].endIndex])
            if let media = BoardMediaDescriptor.parse(block) {
              add(.media, title: media.displayTitle, body: block, parent: current ?? root,
                line: start, identity: media.kind.rawValue + "/" + media.source)
              continue
            }
          }
          if match.2 == "atlas-widget" {
            let block = lines[start...i].joined(separator: "\n")
            if BoardWidgetDescriptor.extract(from: block).displayMarkdown.isEmpty {
              let lastLine = (0..<start).reversed().first { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
              let image = nodes.indices.last.flatMap { index in
                nodes[index].role == .image && nodes[index].anchor.line == lastLine ? index : nil
              }
              let owner = image ?? current ?? root
              nodes[owner].body += (nodes[owner].body.isEmpty ? "" : "\n\n") + block
              continue
            }
          }
          let diagram = match.2.lowercased() == "mermaid"
          let comment = lines[(start + 1)..<max(start + 1, i)].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
            .firstMatch(of: #/^\s*%%\s*title:\s*(\S.*?)\s*$/#).map { String($0.1) }
          let diagramTitle = comment ?? caption(before: start) ?? CoreL10n.Status.流程图
          add(diagram ? .diagram : .outline, title: diagram ? diagramTitle : (match.2.isEmpty ? CoreL10n.Status.代码 : String(match.2)),
              body: lines[start...i].joined(separator: "\n"), parent: current ?? root, line: start,
              identity: diagram ? "diagram" : "code")
          continue
        }
        if let match = raw.wholeMatch(of: BoardDocumentParser.headings) {
          let level = match.1.count, title = String(match.2)
          bullets.removeAll()
          if level <= moduleHeadingLevel {
            heading = title
            headings.removeAll()
            add(.module, title: title, parent: nil, line: i)
            module = nodes.count - 1
          } else {
            let root = ensureModule(at: i)
            heading = title
            while let last = headings.last, last.level >= level { headings.removeLast() }
            add(.outline, title: title, parent: headings.last?.index ?? root, line: i)
            headings.append((level, nodes.count - 1))
          }
          continue
        }
        let root = ensureModule(at: i)
        if i + 1 < lines.count, Self.hasTableDivider(line), Self.isTableSeparator(String(lines[i + 1])) {
          let start = i
          i += 1
          while i + 1 < lines.count, Self.hasTableDivider(lines[i + 1]) { i += 1 }
          let markdown = lines[start...i].joined(separator: "\n")
          let column = BoardTable(markdown).rows.first?.first
          let title = caption(before: start) ?? column.flatMap { $0.isEmpty ? nil : CoreL10n.Boards.comparison($0) } ?? CoreL10n.Status.数值表
          add(.table, title: title, body: markdown,
              parent: current ?? root, line: start, identity: "table")
          continue
        }
        if isFigureCaption(at: i) { continue }
        let found = Array(line.matches(of: BoardDocumentParser.image))
        if found.count == 1, imageReference(found[0].2 ?? found[0].3) == nil,
           let media = BoardMediaDescriptor.parse(raw) {
          let key = line.firstMatch(of: BoardDocumentParser.explicit).map { String($0.0) } ?? ""
          add(.media, title: media.displayTitle + key, body: raw, parent: current ?? root,
            line: i, identity: media.kind.rawValue + "/" + media.source)
          continue
        }
        if !found.isEmpty {
          for match in found {
            guard let ref = imageReference(match.2 ?? match.3) else { continue }
            let caption = match.1.isEmpty ? CoreL10n.Status.参考图 : String(match.1)
            let key = found.count == 1 ? line.firstMatch(of: BoardDocumentParser.explicit).map { String($0.0) } ?? "" : ""
            add(.image, title: caption + key, body: caption, parent: current ?? root,
                line: i, identity: ref, ref: ref)
          }
          if line.replacing(BoardDocumentParser.image, with: "").replacing(BoardDocumentParser.explicit, with: "").trimmingCharacters(in: .whitespaces).isEmpty { continue }
        }
        if let match = raw.replacingOccurrences(of: "\t", with: "    ").wholeMatch(of: BoardDocumentParser.bullet) {
          let indent = match.1.count
          while let last = bullets.last, last.indent >= indent { bullets.removeLast() }
          let text = String(match.2)
          let parts = Self.splitTitle(text)
          let pending = BoardDocumentParser.isPending(text)
          add(pending ? .note : .outline, title: parts.title, body: parts.body,
              parent: current ?? root, line: i)
          bullets.append((indent, nodes.count - 1))
        } else if BoardDocumentParser.isPending(line) {
          let parts = Self.splitTitle(line)
          add(.note, title: parts.title, body: parts.body, parent: current ?? root, line: i)
        } else {
          let start = i
          while i + 1 < lines.count, Self.continuesParagraph(String(lines[i + 1])), !isFigureCaption(at: i + 1) { i += 1 }
          let paragraph = lines[start...i].joined(separator: "\n")
          if current == root || bullets.isEmpty {
            let owner = current ?? root
            if source.pages.isEmpty {
              nodes[owner].body += (nodes[owner].body.isEmpty ? "" : "\n\n") + paragraph
            } else {
              add(.outline, title: String(line.prefix(42)), body: paragraph, parent: root, line: start)
            }
          } else if let owner = current {
            nodes[owner].body += (nodes[owner].body.isEmpty ? "" : "\n") + paragraph
          }
        }
      }
      return try BoardStructure(nodes: nodes, relations: []).validated(against: source)
    }

    func imageReference(_ sourceText: Substring?) -> String? {
      guard let sourceText else { return nil }
      let key = String(sourceText)
      if source.images[key] != nil { return key }
      return source.images.keys.sorted().first { $0.removingPercentEncoding == key }
    }

    static func splitTitle(_ text: String) -> (title: String, body: String) {
      let explicit = text.firstMatch(of: BoardDocumentParser.explicit).map { String($0.0) } ?? ""
      let clean = text.replacing(BoardDocumentParser.explicit, with: "")
      guard let separator = BoardInlineMarkdown.firstSeparator(in: clean, matching: "：:", limit: 61) else {
        return (clean + explicit, BoardDocumentParser.tagged(clean).text)
      }
      return (String(clean[..<separator]) + explicit, String(clean[clean.index(after: separator)...]).trimmingCharacters(in: .whitespaces))
    }

    static func hasTableDivider<S: StringProtocol>(_ line: S) -> Bool {
      guard line.contains("[[") else { return line.contains("|") }
      return BoardInlineMarkdown.firstSeparator(in: line, matching: "|") != nil
    }

    static func isTableSeparator(_ raw: String) -> Bool {
      let cells = raw.trimmingCharacters(in: CharacterSet(charactersIn: " |\t")).split(separator: "|")
      return !cells.isEmpty && cells.allSatisfy { $0.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/:?-{3,}:?/#) != nil }
    }

    static func continuesParagraph(_ line: String) -> Bool {
      let text = line.trimmingCharacters(in: .whitespaces)
      return !text.isEmpty && !text.hasPrefix("[") && !text.contains("|") &&
        line.wholeMatch(of: BoardDocumentParser.headings) == nil &&
        line.wholeMatch(of: BoardDocumentParser.bullet) == nil &&
        line.firstMatch(of: BoardDocumentParser.fence) == nil && line.firstMatch(of: BoardDocumentParser.image) == nil
    }
  }
}

// Parser bullets without a colon store the same sentence in both fields. Keep the
// source title and sync identity intact while sharing a readable split with layout.
public struct BoardReadingText {
  public let title, summary: String
  let hasWidget: Bool

  public init(title: String, body: String) {
    let widget = BoardWidgetDescriptor.extract(from: body)
    let body = widget.displayMarkdown
    hasWidget = widget.descriptor != nil
    guard body == title else {
      self.title = title
      summary = body
      return
    }
    let end: String.Index
    let start: String.Index
    if let divider = BoardInlineMarkdown.firstSeparator(in: title, matching: "｜") {
      end = divider
      start = title.index(after: divider)
    } else if title.count > 30, let stop = BoardInlineMarkdown.firstSeparator(in: title, matching: "，；。！？", limit: 30) {
      end = title.index(after: stop)
      start = end
    } else {
      self.title = title
      summary = ""
      return
    }
    self.title = String(title[..<end])
    summary = String(title[start...]).trimmingCharacters(in: .whitespaces)
  }
}
