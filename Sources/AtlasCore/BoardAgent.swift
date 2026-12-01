import Foundation
import GRDB

public struct BoardAgentProposal: Codable, Identifiable, Sendable {
  public let id: String
  public let source: String
  public let version: String
  public let title: String
  public let board: String?
  public let structure: BoardStructure

  var destination: BoardDestination? = nil
  var pruneProtected: Bool?
  var relayout: BoardRelayout?
  let newBoardID: String?
  public let focusOnApply: Bool?
  let replacesRelations: Bool?

  init(id: String, source: String, version: String, title: String, board: String?, structure: BoardStructure,
       newBoardID: String? = nil, focusOnApply: Bool? = nil, replacesRelations: Bool? = nil) {
    self.id = id; self.source = source; self.version = version; self.title = title
    self.board = board; self.structure = structure
    self.newBoardID = newBoardID; self.focusOnApply = focusOnApply
    self.replacesRelations = replacesRelations
  }

  static let prefix = "board.pending."
}

extension AtlasStore {
  public func pendingBoardProposals() throws -> [BoardAgentProposal] {
    try canvasDatabase.read { db in
      try String.fetchAll(db, sql: """
        SELECT value_json FROM workspace_settings WHERE key LIKE 'board.pending.%' ORDER BY updated_at,key
        """).map { try JSONDecoder().decode(BoardAgentProposal.self, from: Data($0.utf8)) }
    }
  }

  public func previewBoardProposal(_ proposal: BoardAgentProposal) throws -> BoardSyncPlan {
    let source = try boardSource(id: proposal.source, version: proposal.version)
    if let board = proposal.newBoardID {
      return try canvasDatabase.read { db in
        let destination = try proposal.destination ?? BoardDestination.existing(db, board: proposal.board, fallback: canvasID)
        return try destination.plan { try Self.planBoard(db, source: source, boardID: board, syncing: proposal.board != nil,
          structure: proposal.structure, id: proposal.id, preservesManualLayout: true, replacesRelations: proposal.replacesRelations == true, relayout: proposal.relayout, pruneProtected: proposal.pruneProtected == true) }
      }
    }
    return try canvas(proposal.destination?.id ?? "atlas").planBoard(source: source, updating: proposal.board, structure: proposal.structure)
  }
}
