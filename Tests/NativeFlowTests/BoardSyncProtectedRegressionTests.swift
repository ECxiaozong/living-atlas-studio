import AtlasIPC
import Foundation
import GRDB
import Testing

@testable import AtlasCore

struct BoardSyncProtectedRegressionTests {
  private static let source = """
    # Module <!-- atlas:old -->
    ## Reviewed <!-- atlas:parent -->
    - [核心][待定] Detail: initial <!-- atlas:detail -->
    - Second <!-- atlas:second -->
    ## Empty <!-- atlas:empty -->
    # Other <!-- atlas:other -->
    """

  private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: AtlasStore
    let service = AtlasAgentService()
    let board: String

    init() throws {
      store = try AtlasStore(directory: root)
      let request = AgentRequest(method: "board.create", workspace: store.workspaceID,
        params: ["title": .string("Test"), "markdown": .string(source), "apply": .bool(true)], capability: "")
      let reply = try service.dispatch(request, store: store, grant: .full)
      board = try #require(reply.fields?["board_id"]?.text)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func call(_ method: String, _ params: [String: AgentValue], grant: AtlasAgentGrant = .full) throws -> AgentValue {
      let request = AgentRequest(method: method, workspace: store.workspaceID, params: params, capability: "")
      return try service.dispatch(request, store: store, grant: grant)
    }

    func sync(_ markdown: String, prune: Bool = false, mode: String = "auto", grant: AtlasAgentGrant = .full) throws -> AgentValue {
      try call("board.sync", ["board": .string(board), "markdown": .string(markdown),
        "apply": .bool(true), "prune-protected": .bool(prune), "relayout": .string(mode)], grant: grant)
    }

    func rollback(_ reply: AgentValue) throws {
      let batch = try #require(reply.fields?["batch_id"])
      let result = try call("batch.rollback", ["id": batch])
      #expect(result.fields?["status"] == .string("rolled_back"))
    }

    func cards() throws -> [String: MapEntry] {
      try Dictionary(uniqueKeysWithValues: store.atlasMap().entries.compactMap { entry in
        entry.board?.sourceKey.map { ($0, entry) }
      })
    }

    func card(_ key: String) throws -> MapEntry { try #require(try cards()["id/" + key]) }
    func groups() throws -> [BoardGroupGeometry] { try #require(try store.boardSummaries().first).regions }
    func protectDetail() throws {
      try store.editBoardCard(card("detail"), title: "Edited", body: "Handwritten")
    }
  }

  @Test func pruneProtectedRestoresCardsRegionAndResolvedMarksOnRollback() throws {
    let f = try Fixture()
    try f.protectDetail()
    let mark = try f.store.addBoardReviewMark(targetID: f.card("detail").id, note: "Review")
    _ = try f.store.resolveBoardReviewMark(mark, resolution: "Done")
    let marks = try f.store.boardReviewMarks(), cards = try f.cards(), groups = try f.groups()
    let revision = "# Other <!-- atlas:other -->"
    var grant = AtlasAgentGrant.full
    grant.removeEntrance = false
    let pending = try f.sync(revision, prune: true, grant: grant)
    #expect(pending.fields?["status"] == .string("reviewable"))
    #expect(try f.cards() == cards)
    let pendingID = try #require(pending.fields?["batch_id"])
    #expect(throws: AgentFault.self) { try f.call("batch.apply", ["id": pendingID], grant: grant) }
    let result = try f.call("batch.apply", ["id": pendingID])
    #expect(try f.groups().map(\.key) == ["id/other"])
    #expect(try Set(f.cards().keys) == ["id/other"])
    #expect(try f.store.boardReviewMarks().isEmpty)
    try f.rollback(result)
    #expect(try f.cards() == cards)
    #expect(try f.groups() == groups)
    #expect(try f.store.boardReviewMarks() == marks)
  }

  @Test(arguments: [false, true]) func removedModuleKeepsOnlyRequiredAncestors(prune: Bool) throws {
    let f = try Fixture()
    let empty = try f.card("empty")
    try f.store.moveMapEntries([empty], dx: 4, dy: 8)
    let detail = try f.card("detail")
    try f.store.moveMapEntries([detail], dx: 1_700, dy: 1_600)
    let mark = try f.store.addBoardReviewMark(targetID: detail.id, note: "Keep")
    let result = try f.sync("# Module <!-- atlas:new -->", prune: prune, mode: "all")
    #expect(try Set(f.cards().keys) == ["id/new", "id/old", "id/parent", "id/detail"])
    #expect(try Set(f.groups().map(\.title)).count == 2)
    #expect(try f.store.boardReviewTarget(mark.targetID)?.id == detail.id)
    let retained = try #require(try f.groups().first { $0.key == "id/old" })
    #expect(retained.bounds.height < 600)
    #expect(try f.card("old").y == retained.bounds.y + BoardLayoutEngine.header)
    #expect(try retained.bounds.rect.contains(CanvasFootprint.reserved(f.card("detail"))))
    #expect(result.fields?["layout_warnings"] == .list([]))
  }

  @Test func reparentedBranchCarriesUnchangedDescendantsOutOfRemovedGroup() throws {
    let f = try Fixture()
    try f.protectDetail()
    let before = try f.cards()
    let revision = Self.source.replacingOccurrences(of: "atlas:old", with: "atlas:new")
    let result = try f.sync(revision, prune: true, mode: "all")
    #expect(result.fields?["layout_warnings"] == .list([]))
    #expect(try Set(f.groups().map(\.key)) == ["id/new", "id/other"])
    let region = try f.card("new").regionID
    for key in ["parent", "detail", "second", "empty"] {
      let entry = try f.card(key)
      #expect(entry.regionID == region && entry.board?.moduleKey == "id/new")
    }
    try f.rollback(result)
    #expect(try f.cards() == before)
  }

  @Test(arguments: [true, false]) func fullLayoutPacksProtectedTree(sync: Bool) throws {
    let f = try Fixture()
    try f.protectDetail()
    let detail = try f.card("detail")
    try f.store.moveMapEntries([detail], dx: 1_700, dy: 1_600)
    let before = try f.cards()
    let result = try sync ? f.sync(Self.source, mode: "all")
      : f.call("board.layout", ["board": .string(f.board), "mode": .string("all")])
    #expect(result.fields?["layout_warnings"] == .list([]))
    let group = try #require(try f.groups().first { $0.key == "id/old" })
    let cards = try f.cards().values.filter { $0.regionID == group.id }
    let root = try f.card("old")
    #expect(root.y == group.bounds.y + BoardLayoutEngine.header)
    for member in cards {
      let frame = CanvasFootprint.reserved(member)
      #expect(group.bounds.rect.contains(frame))
      #expect(member.y >= root.y)
      if let parent = cards.first(where: { $0.id == member.board?.parent }) {
        let p = CanvasFootprint.reserved(parent)
        let dx = max(0, frame.minX - p.maxX, p.minX - frame.maxX)
        let dy = max(0, frame.minY - p.maxY, p.minY - frame.maxY)
        #expect(hypot(dx, dy) < 600)
      }
    }
    #expect(try f.store.boardCard(target: detail.target)?.body == "Handwritten")
    try f.rollback(result)
    #expect(try f.cards() == before)
  }

  @Test func syncNormalizesLifecycleWithoutReplacingProtectedContent() throws {
    let f = try Fixture()
    try f.protectDetail()
    let card = try f.card("detail")
    let revised = Self.source.replacingOccurrences(of: "[核心][待定]", with: "[核心][未定稿][已定稿]")
    let result = try f.sync(revised)
    #expect(try f.card("detail").board?.tags.map(\.name) == ["核心", "已定稿"])
    #expect(try f.store.boardCard(target: card.target)?.body == "Handwritten")
    #expect(try f.sync(revised).fields?["status"] == .string("unchanged"))
    try f.rollback(result)
    #expect(try f.card("detail") == card)
  }

  @Test func deleteRegionChecksMarksCanvasAndGrantsAndRollsBackEdges() throws {
    let f = try Fixture()
    try f.protectDetail()
    let detail = try f.card("detail"), peer = try f.card("other")
    let lhs = try #require(try f.store.writing(id: detail.target).currentVersionID)
    let rhs = try #require(try f.store.writing(id: peer.target).currentVersionID)
    try f.store.relate(.writing(id: detail.target, version: lhs), .writing(id: peer.target, version: rhs),
      as: .related_to, reason: "Link", entrances: (detail.id, peer.id))
    let edge = try #require(try f.store.atlasMap().edges.first { $0.relationKind == .related_to })
    let region = try #require(detail.regionID)
    _ = try f.store.addBoardReviewMark(targetID: region, note: "Region")
    _ = try f.store.addBoardReviewMark(targetID: detail.id, note: "Card")
    let cards = try f.cards(), groups = try f.groups(), marks = try f.store.boardReviewMarks()
    var args: [String: AgentValue] = ["board": .string(f.board), "key": .string("old")]
    do {
      _ = try f.call("board.delete-region", args)
      Issue.record("Expected unresolved mark refusal")
    } catch let fault as AgentFault {
      #expect(fault.code == "UNRESOLVED_MARKS")
      #expect(fault.message.contains("2"))
    }
    args["force"] = .bool(true)
    var grant = AtlasAgentGrant.full
    grant.apply = false
    #expect(throws: AgentFault.self) { try f.call("board.delete-region", args, grant: grant) }
    args["canvas"] = .string("wrong")
    #expect(throws: AgentFault.self) { try f.call("board.delete-region", args) }
    #expect(try f.cards() == cards)
    args["canvas"] = .string(f.store.canvasID)
    let result = try f.call("board.delete-region", args)
    #expect(try f.groups().map(\.key) == ["id/other"])
    #expect(try Set(f.cards().keys) == ["id/other"])
    #expect(try f.store.boardReviewMarks().isEmpty)
    #expect(try !f.store.atlasMap().edges.contains(where: { $0.id == edge.id }))
    try f.rollback(result)
    #expect(try f.cards() == cards)
    #expect(try f.groups() == groups)
    #expect(try f.store.boardReviewMarks() == marks)
    #expect(try f.store.atlasMap().edges.contains(where: { $0.id == edge.id }))
    args["key"] = .string(region)
    try f.rollback(f.call("board.delete-region", args))
  }
}
