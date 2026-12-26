import Foundation

public struct BoardNeighborhoodNode: Identifiable, Equatable, Sendable {
  public let id, title: String
  public let hop: Int
  public let isCrossBoard: Bool
  public let canvasID: String
  public let relationLabel: String?
  public let isBacklink: Bool
}

public struct BoardNeighborhoodEdge: Identifiable, Equatable, Sendable {
  public let id, fromID, toID: String
  public let label: String?
  public let isBacklink: Bool
}

public struct BoardNeighborhoodResult: Equatable, Sendable {
  public let rootID: String
  public let depth: Int
  public let hop1, hop2, includedIDs: Set<String>
  public let nodes: [BoardNeighborhoodNode]
  public let edges: [BoardNeighborhoodEdge]
}

public enum BoardNeighborhood {
  public static func compute(rootID: String, depth: Int, entries: [MapEntry], edges: [MapEdge],
                             endpoints: [String: MapEntry], titles: (MapEntry) -> String,
                             wikiLinksByCard: [String: Set<String>] = [:], canvasID: String = "atlas") -> BoardNeighborhoodResult {
    let depth = min(2, max(1, depth))
    let local = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    var links: [BoardNeighborhoodEdge] = []
    var adjacent: [String: [BoardNeighborhoodEdge]] = [:]
    var seen = Set<String>()
    func add(_ link: BoardNeighborhoodEdge) {
      guard link.fromID != link.toID, local[link.fromID] != nil, local[link.toID] != nil,
            seen.insert(link.id).inserted else { return }
      links.append(link)
      adjacent[link.fromID, default: []].append(link)
      adjacent[link.toID, default: []].append(link)
    }
    for edge in edges.sorted(by: { $0.id < $1.id }) {
      guard let (a, b) = edge.entrances(defaults: endpoints) else { continue }
      add(.init(id: edge.id, fromID: a.id, toID: b.id, label: edge.label, isBacklink: false))
    }
    for source in wikiLinksByCard.keys.sorted() {
      for target in (wikiLinksByCard[source] ?? []).sorted() {
        add(.init(id: "wiki:\(source):\(target)", fromID: source, toID: target, label: nil, isBacklink: true))
      }
    }
    var levels: [Set<String>] = [[rootID], [], []]
    var included: Set<String> = [rootID]
    var nodes: [BoardNeighborhoodNode] = []
    var via: [String: BoardNeighborhoodEdge] = [:]
    for hop in 0...depth {
      for id in levels[hop].sorted() {
        let edge = via[id]
        nodes.append(.init(id: id, title: local[id].map(titles) ?? id, hop: hop,
          isCrossBoard: false, canvasID: canvasID, relationLabel: edge?.label, isBacklink: edge?.isBacklink == true))
        guard hop < depth else { continue }
        for link in adjacent[id] ?? [] {
          let next = id == link.fromID ? link.toID : link.fromID
          if included.insert(next).inserted {
            levels[hop + 1].insert(next)
            via[next] = link
          }
        }
      }
    }
    return .init(rootID: rootID, depth: depth, hop1: levels[1], hop2: levels[2], includedIDs: included,
      nodes: nodes, edges: links.filter { included.contains($0.fromID) && included.contains($0.toID) })
  }
}
