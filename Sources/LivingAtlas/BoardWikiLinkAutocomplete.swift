import AtlasCore
import Foundation

struct BoardWikiLinkSuggestion: Equatable {
  enum Kind { case region, card }
  let id: String
  let title: String
  let kind: Kind

  var canvasTitle: String? = nil
  var useCardID = false
  var subtitle: String { canvasTitle ?? (kind == .region ? AtlasL10n.BoardJump.region : AtlasL10n.Board.卡片) }
  var insertion: String {
    guard let canvasTitle else { return "[[" + title + "]]" }
    let target = useCardID ? id : "\(canvasTitle)/\(title)"
    return "[[\(target)|\(title)]]"
  }
}

enum BoardWikiLinkAutocomplete {
  private static let delimiters = CharacterSet(charactersIn: "[]|").union(.newlines)

  static func activeQuery(in text: String, cursorUTF16: Int) -> (range: NSRange, query: String)? {
    let source = text as NSString
    guard cursorUTF16 >= 2, cursorUTF16 <= source.length,
      Range(NSRange(location: cursorUTF16, length: 0), in: text) != nil else { return nil }
    let delimiter = source.rangeOfCharacter(from: delimiters, options: .backwards,
      range: NSRange(location: 0, length: cursorUTF16))
    guard delimiter.location != NSNotFound, delimiter.location > 0 else { return nil }
    let start = delimiter.location - 1
    guard source.substring(with: NSRange(location: start, length: 2)) == "[[" else { return nil }
    let query = source.substring(with: NSRange(location: start + 2, length: cursorUTF16 - start - 2))
    let closed = source.length - cursorUTF16 >= 2 &&
      source.substring(with: NSRange(location: cursorUTF16, length: 2)) == "]]"
    return (NSRange(location: start, length: cursorUTF16 - start + (closed ? 2 : 0)),
      query.trimmingCharacters(in: .whitespaces))
  }

  struct Targets {
    private struct Candidate {
      let name: String
      let item: BoardWikiLinkSuggestion
      var boardName: String? = nil
    }
    private let candidates: [Candidate]

    init(regions: [CanvasRegion], cards: [MapEntry], titles: [String: BoardCard],
         workspace: [BoardWikiTarget] = [], currentCanvasID: String = "atlas") {
      let local = Dictionary(uniqueKeysWithValues: workspace.filter { $0.canvasID == currentCanvasID }
        .map { ($0.cardID, $0.title) })
      var boards: [String: Set<String>] = [:]
      for target in workspace {
        boards[BoardAtlasJumpResolver.normalized(target.canvasTitle), default: []].insert(target.canvasID)
      }
      self.init(regions: regions, cards: cards, otherBoards: workspace.filter { $0.canvasID != currentCanvasID },
                ambiguous: Set(boards.filter { $0.value.count > 1 }.keys)) { entry in
        guard let card = titles[entry.target] else { return local[entry.id] }
        return BoardInlineMarkdown.plainText(BoardReadingText(title: card.title, body: card.body).title)
      }
    }

    fileprivate init(regions: [CanvasRegion], cards: [MapEntry], otherBoards: [BoardWikiTarget] = [],
                     ambiguous: Set<String> = [], title: (MapEntry) -> String?) {
      var rows: [Candidate] = []
      func add(_ id: String, _ title: String, _ kind: BoardWikiLinkSuggestion.Kind) {
        let name = BoardAtlasJumpResolver.normalized(title)
        guard !name.isEmpty, title.rangeOfCharacter(from: delimiters) == nil else { return }
        rows.append(.init(name: name, item: .init(id: id, title: title, kind: kind)))
      }
      for region in regions { add(region.id, region.title, .region) }
      for card in cards {
        if let name = title(card) { add(card.id, name, .card) }
      }
      rows.sort { lhs, rhs in
        if lhs.item.kind != rhs.item.kind { return lhs.item.kind == .region }
        return (lhs.name, lhs.item.id) < (rhs.name, rhs.item.id)
      }
      // Title-only links cannot distinguish targets sharing a normalized title.
      var seen = Set<String>()
      rows = rows.filter { seen.insert($0.name).inserted }
      for target in otherBoards {
        let name = BoardAtlasJumpResolver.normalized(target.title)
        guard !name.isEmpty, target.title.rangeOfCharacter(from: delimiters) == nil,
          seen.insert(target.canvasID + "/" + name).inserted else { continue }
        let board = BoardAtlasJumpResolver.normalized(target.canvasTitle)
        let useID = board.isEmpty || ambiguous.contains(board) || target.canvasTitle.contains("/")
          || target.canvasTitle.rangeOfCharacter(from: delimiters) != nil
        rows.append(.init(name: name, item: .init(id: target.cardID, title: target.title,
          kind: .card, canvasTitle: target.canvasTitle, useCardID: useID), boardName: board))
      }
      candidates = rows
    }

    func suggestions(_ query: String) -> [BoardWikiLinkSuggestion] {
      let key = BoardAtlasJumpResolver.normalized(query)
      if key.isEmpty { return candidates.prefix(8).map(\.item) }
      var ranked = Array(repeating: [BoardWikiLinkSuggestion](), count: 6)
      for row in candidates {
        let board = row.boardName
        let base = board == nil ? 0 : 3
        let rank: Int
        if row.name == key { rank = base }
        else if row.name.hasPrefix(key) { rank = base + 1 }
        else if row.name.contains(key) || (board.map { ($0 + row.name).contains(key) } ?? false) {
          rank = base + 2
        } else { continue }
        if ranked[rank].count < 8 { ranked[rank].append(row.item) }
      }
      return Array(ranked.joined().prefix(8))
    }
  }

  static func suggestions(query: String, regions: [CanvasRegion], cards: [MapEntry],
    title: (MapEntry) -> String? = { $0.board?.sourceKey ?? $0.id }) -> [BoardWikiLinkSuggestion] {
    Targets(regions: regions, cards: cards, title: title).suggestions(query)
  }

  static func apply(_ suggestion: BoardWikiLinkSuggestion, in text: String, range: NSRange)
    -> (text: String, cursorUTF16: Int) {
    guard let target = Range(range, in: text) else { return (text, min(max(0, range.location), text.utf16.count)) }
    return (text.replacingCharacters(in: target, with: suggestion.insertion),
      range.location + suggestion.insertion.utf16.count)
  }
}
