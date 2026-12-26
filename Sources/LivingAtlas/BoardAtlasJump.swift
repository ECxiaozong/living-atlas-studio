import AtlasCore
import Foundation

enum BoardAtlasJumpTarget: Equatable, Hashable {
  case region(id: String)
  case card(id: String)
  case board(canvasID: String)
}

enum BoardAtlasJumpResolver {
  static func resolve(_ query: String, regions: [CanvasRegion], entries: [MapEntry],
                      cards: [String: BoardCard], canvases: [AtlasCanvasView] = [],
                      workspace: [BoardWikiTarget] = [], currentCanvasID: String = "atlas") -> BoardAtlasJumpTarget? {
    let key = normalized(query)
    guard !key.isEmpty else { return nil }
    func matches(_ name: String) -> Bool { normalized(name) == key }
    func titleKey(_ title: String) -> String { normalized(BoardInlineMarkdown.plainText(title)) }

    let path = query.split(separator: "/", maxSplits: 1)
    if path.count == 2, let target = workspace.first(where: {
      normalized($0.canvasTitle) == normalized(String(path[0])) && normalized($0.title) == normalized(String(path[1]))
    }) { return .card(id: target.cardID) }

    if let region = regions.first(where: { matches($0.id) }) ?? regions.first(where: { matches($0.title) }) {
      return .region(id: region.id)
    }
    if let entry = entries.first(where: { matches($0.id) })
      ?? entries.first(where: { $0.board?.sourceKey.map(matches) == true }) {
      return .card(id: entry.id)
    }
    let titles = entries.compactMap { entry -> (id: String, title: String, visible: String)? in
      guard let card = cards[entry.target] else { return nil }
      let reading = BoardReadingText(title: card.title, body: card.body)
      return (entry.id, titleKey(card.title), titleKey(reading.title))
    }
    if let entry = titles.first(where: { $0.title == key || $0.visible == key }) {
      return .card(id: entry.id)
    }

    let exact = workspace.filter { matches($0.title) || matches($0.cardID) }
    if let target = exact.first(where: { $0.canvasID == currentCanvasID }) ?? exact.first {
      return .card(id: target.cardID)
    }

    func closest(_ candidates: [(id: String, title: String)]) -> String? {
      candidates.filter { $0.title.contains(key) }
        .min { ($0.title.count, $0.id) < ($1.title.count, $1.id) }?.id
    }
    if let id = closest(regions.map { ($0.id, normalized($0.title)) }) { return .region(id: id) }
    if let id = closest(titles.flatMap { [($0.id, $0.visible), ($0.id, $0.title)] }) { return .card(id: id) }
    if let canvas = canvases.first(where: { matches($0.id) }) ?? canvases.first(where: { matches($0.title) }) {
      return .board(canvasID: canvas.id)
    }
    return nil
  }

  static func normalized(_ value: String) -> String {
    BoardConnectionIndex.normalized(value)
  }
}
