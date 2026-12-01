import Foundation
import GRDB

public struct BoardWidgetDescriptor: Equatable, Sendable {
  public let pluginID: String
  public let action: String?
  public let title: String?
  public let file: String?
  public let devURL: URL?
  public let params: [String: String]

  public func resolvedFile(in workspace: URL) -> URL? {
    guard let file, !file.contains("\0") else { return nil }
    let expanded = (file as NSString).expandingTildeInPath
    let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : workspace.appendingPathComponent(expanded)
    return url.resolvingSymlinksInPath().standardizedFileURL
  }

  public func hasSameBinding(as other: Self) -> Bool {
    pluginID == other.pluginID && file == other.file && devURL == other.devURL
  }

  public var thumbnailKeys: [String] {
    let room = params["room"].flatMap { $0.isEmpty ? nil : $0 }
    let key = params["key"].flatMap { $0.isEmpty ? nil : $0 }
    let view = params["view"].flatMap { $0.isEmpty ? nil : $0 }
    var keys = [room, key, view].compactMap { $0 }
    if room == nil, key == nil, view == nil || view == "world" {
      keys += ["__world__", "world"]
    }
    return keys
  }

  private static let reserved: Set<String> = ["plugin", "action", "title", "file", "dev_url"]
  private static let fence = #/^ {0,3}(`{3,}|~{3,})(.*)$/#
  private static let field = #/^([^:]*?)(:)([ \t]*)(.*?)([ \t]*)$/#

  private struct Block {
    let range: Range<String.Index>
    let closing: String.Index
    let newline: String
    let fields: [String: (value: Substring, spacing: Substring)]
    var descriptor: BoardWidgetDescriptor? {
      func value(_ name: String) -> String? {
        guard let value = fields[name]?.value, !value.isEmpty else { return nil }
        return String(value)
      }
      guard let pluginID = value("plugin") else { return nil }
      return .init(pluginID: pluginID, action: value("action"), title: value("title"), file: value("file"),
        devURL: LocalWidgetPluginSpec.developmentURL(value("dev_url")),
        params: fields.filter { !BoardWidgetDescriptor.reserved.contains($0.key) }.mapValues { String($0.value) })
    }
  }

  public static func extract(from markdown: String) -> (descriptor: BoardWidgetDescriptor?, displayMarkdown: String) {
    let blocks = blocks(in: markdown)
    guard !blocks.isEmpty else { return (nil, markdown) }
    let display = replacing(in: markdown, edits: blocks.map { ($0.range, "") })
    return (blocks.lazy.compactMap(\.descriptor).first, display.trimmingCharacters(in: .newlines))
  }

  public static func updating(markdown: String, params: [String: String]) -> String {
    guard !params.isEmpty, let block = blocks(in: markdown).first(where: { $0.descriptor != nil }) else { return markdown }
    var edits: [(Range<String.Index>, String)] = []
    var newFields = ""
    for (key, value) in params.sorted(by: { $0.key < $1.key }) {
      guard validKey(key), key == key.trimmingCharacters(in: .whitespaces),
        !reserved.contains(key), !value.contains(where: \.isNewline) else { continue }
      if let field = block.fields[key] {
        guard field.value != value else { continue }
        let spacing = field.value.isEmpty && field.spacing.isEmpty ? " " : ""
        edits.append((field.value.startIndex..<field.value.endIndex, spacing + value))
      } else {
        newFields += key + ": " + value + block.newline
      }
    }
    if !newFields.isEmpty { edits.append((block.closing..<block.closing, newFields)) }
    return replacing(in: markdown, edits: edits.sorted { $0.0.lowerBound < $1.0.lowerBound })
  }

  private static func validKey(_ key: String) -> Bool {
    !key.isEmpty && !key.hasPrefix("#") && !key.contains(":") && !key.contains(where: \.isNewline) &&
      key.firstMatch(of: fence) == nil
  }

  private static func blocks(in markdown: String) -> [Block] {
    guard markdown.contains("atlas-widget") else { return [] }
    var result: [Block] = []
    var opening: (start: String.Index, marker: Substring, widget: Bool, newline: String)?
    var fields: [String: (value: Substring, spacing: Substring)] = [:]
    for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let newline = line.endIndex < markdown.endIndex ? String(markdown[line.endIndex]) : ""
      if let active = opening {
        if let match = line.wholeMatch(of: fence), match.1.first == active.marker.first,
          match.1.count >= active.marker.count, match.2.trimmingCharacters(in: .whitespaces).isEmpty {
          if active.widget {
            let end = newline.isEmpty ? line.endIndex : markdown.index(after: line.endIndex)
            result.append(Block(range: active.start..<end, closing: line.startIndex, newline: active.newline, fields: fields))
          }
          opening = nil
          fields.removeAll(keepingCapacity: true)
        } else if active.widget, let match = line.wholeMatch(of: field) {
          let key = match.1.trimmingCharacters(in: .whitespaces)
          if validKey(key) { fields[key] = (match.4, match.3) }
        }
      } else if let match = line.wholeMatch(of: fence), match.1.first != "`" || !match.2.contains("`") {
        opening = (line.startIndex, match.1, match.2.trimmingCharacters(in: .whitespaces) == "atlas-widget", newline)
      }
    }
    return result
  }

  private static func replacing(in markdown: String, edits: [(Range<String.Index>, String)]) -> String {
    var result = ""
    var start = markdown.startIndex
    for (range, replacement) in edits {
      result += markdown[start..<range.lowerBound]
      result += replacement
      start = range.upperBound
    }
    result += markdown[start...]
    return result
  }
}

public struct BoardWidgetPlacement: Sendable {
  public let entry: MapEntry
  public let title: String
  public let descriptor: BoardWidgetDescriptor

  public static func matching(_ query: String, in cards: [Self]) -> Self? {
    cards.first { $0.entry.id == query }
      ?? cards.first { $0.descriptor.params["room"] == query || $0.descriptor.params["key"] == query }
      ?? cards.first { $0.title == query }
      ?? cards.first { $0.title.localizedCaseInsensitiveContains(query) }
  }
}

extension AtlasStore {
  public func boardWidgets() throws -> [BoardWidgetPlacement] {
    try canvasDatabase.read(Self.boardWidgets)
  }

  static func boardWidgets(_ db: Database) throws -> [BoardWidgetPlacement] {
    let cards = try boardCards(db)
    return try mapEntries(db).compactMap { entry in
      guard let card = cards[entry.target], entry.board != nil,
        let descriptor = BoardWidgetDescriptor.extract(from: card.body).descriptor else { return nil }
      return .init(entry: entry, title: card.title, descriptor: descriptor)
    }
  }
}
