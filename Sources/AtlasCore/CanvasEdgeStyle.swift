import Foundation
import GRDB

public struct CanvasEdgeStyle: Codable, Equatable, Sendable {
  public enum Ink: String, Codable, CaseIterable, Sendable {
    case ink, ocean, brass, red, green, gray
    public var hex: String {
      switch self {
      case .ink: "#715644"
      case .ocean: "#315777"
      case .brass: "#A57A36"
      case .red: "#AE5043"
      case .green: "#43765A"
      case .gray: "#75777B"
      }
    }
  }
  public enum Direction: String, Codable, CaseIterable, Sendable { case forward, both, none }
  public var dashed: Bool
  public var ink: Ink
  public var direction: Direction
  public init(dashed: Bool = false, ink: Ink = .ink, direction: Direction = .forward) {
    self.dashed = dashed
    self.ink = ink
    self.direction = direction
  }
}

extension MapEdge {
  public var strokeStyle: CanvasEdgeStyle { style ?? .init(direction: directed ? .forward : .none) }
}

extension AtlasStore {
  public func setEdgeStyle(_ style: CanvasEdgeStyle, for edge: MapEdge) throws {
    try canvasDatabase.write { db in
      guard try String.fetchOne(db, sql: "SELECT current_version_id FROM semantic_relation WHERE id=? AND deleted_at IS NULL",
        arguments: [edge.id]) == edge.relationVersion, edge.relationVersion != nil else {
        throw AtlasStoreError.invalid(CoreL10n.Errors.这条关系没有可修改的版本)
      }
      let edits = try BoardSpatialLayout.setting(db, key: "edge.style." + edge.id, value: writingJSON(style))
      try saveRegionBatch(db, edits, title: CoreL10n.Craft.style)
    }
  }
}
