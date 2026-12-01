import Foundation
import GRDB
import Testing

@testable import AtlasCore

struct CanvasRegionTests {
  let frame = CGRect(x: 40, y: 50, width: 630, height: 400)
  private func prepare(_ url: URL) throws -> (AtlasStore, MapEntry) {
    let db = try AtlasStore(directory: url)
    let run = try db.start(question: "为什么进程恢复后要重新查询？")
    _ = try db.append("进程结束后，ViewModel 中的对象也随之释放。", to: run.id)
    _ = try db.finish(run.id, status: .completed)
    return (db, try #require(db.atlasMap().entries.first))
  }
  private func count(_ store: AtlasStore, _ table: String) throws -> Int {
    try store.database.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM " + table) ?? 0
    }
  }
  @Test func defaultRegionsKeepDistinctFramesAndNearbyBranchesStayInTheRightColumn() throws {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let store = try AtlasStore(directory: scratch)
    _ = try store.addMapTopic("状态恢复")
    _ = try store.addMapTopic("搜索体验")
    let regions = try store.canvasRegions()
    #expect(regions.count == 2 && !regions[0].frame.intersects(regions[1].frame))
    let source = CGRect(x: 100, y: 0, width: 420, height: 500)
    let size = CanvasFootprint.question
    let right = CGPoint(x: source.maxX + CanvasFootprint.columnGap, y: 0)
    let origin = CanvasFootprint.nearSource(source, size: size,
      obstacles: [source, CGRect(origin: right, size: size)])
    #expect(origin.x == right.x && origin.y == size.height + CanvasFootprint.rowGap)
  }

  @Test func explicitJoinExistingMembershipUndoAndExitAcrossViews() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let (s, e) = try prepare(url)
    let a = try s.createMapRegion(title: "变化事件", frame: frame)
    let topicA = try #require(s.canvasRegions().first { $0.id == a }?.topicID)
    let b = try s.createMapRegion(title: "数据寿命", parentID: a, frame: frame.offsetBy(dx: 50, dy: 50))
    let topicB = try #require(s.canvasRegions().first { $0.id == b }?.topicID)
    #expect(a != topicA && b != topicB)
    // Moving through a region and resizing its border both keep membership and parent unchanged.
    try s.moveMapEntries([e], dx: 96, dy: 71)
    try s.resizeMapRegion(a, frame: frame.insetBy(dx: -200, dy: -70))
    #expect(try s.topicIDsForPlacement(e.id).isEmpty)
    #expect(try s.atlasMap().entries.first?.regionID == nil)
    try s.joinMapRegion(placementID: e.id, regionID: a, x: 120, y: 140)
    #expect(try s.topicIDsForPlacement(e.id) == [topicA])
    try s.replayMapEdit(redo: false)
    #expect(try s.topicIDsForPlacement(e.id).isEmpty)
    #expect(try s.atlasMap().entries.first?.regionID == nil)
    try s.replayMapEdit(redo: true)
    let twin = try s.copyMapEntrance(placementID: e.id, regionID: b)
    let a2 = try s.createMapRegion(
      title: "续页", topicID: topicA, frame: frame.offsetBy(dx: 800, dy: 0))
    let ref = try s.copyMapEntrance(placementID: e.id, regionID: a2)
    #expect(try s.topicIDsForPlacement(ref) == [topicA, topicB])
    try s.replayMapEdit(redo: false)
    #expect(try s.topicIDsForPlacement(e.id) == [topicA, topicB])
    try s.replayMapEdit(redo: true)
    try s.leaveMapRegion(placementID: ref)
    #expect(try s.topicIDsForPlacement(e.id) == [topicA, topicB])
    let refEntry = try #require(s.atlasMap().entries.first { $0.id == ref })
    try s.removeMapEntries([refEntry])
    #expect(try s.topicIDsForPlacement(e.id) == [topicA, topicB])
    try s.replayMapEdit(redo: false)
    try s.database.write { db in
      try db.execute(sql: "INSERT INTO canvas_view(id,title) VALUES ('second','另一视图')")
    }
    let a3 = try s.createMapRegion(
      title: "另一视图的事件", topicID: topicA, frame: frame, viewID: "second")
    try s.database.write { db in
      try db.execute(
        sql:
          "INSERT INTO placement(id,view_id,target_kind,turn_id,parent_region_id,x,y,width,height,display_mode) VALUES ('another','second','turn',?,?,28,61,270,160,'reading')",
        arguments: [e.target, a3])
    }
    #expect(
      Set(try s.departurePlacements(placementID: e.id, topicID: topicA)) == [e.id, "another"])
    let menuTopics = try s.placementTopics()
    #expect(menuTopics[e.id] == [topicA, topicB] && menuTopics[twin] == menuTopics[e.id])
    #expect(menuTopics["another"] == nil)
    try s.leaveMapTopic(placementID: e.id, topicID: topicA)
    #expect(try s.topicIDsForPlacement(twin) == [topicB])
    #expect(try s.atlasMap().entries.first { $0.id == twin }?.regionID == b)
    #expect(try s.atlasMap().entries.first { $0.id == ref }?.regionID == nil)
    #expect(try s.departurePlacements(placementID: e.id, topicID: topicA).isEmpty)
    try s.replayMapEdit(redo: false)
    #expect(
      Set(try s.departurePlacements(placementID: e.id, topicID: topicA)) == [e.id, "another"])
    #expect(try count(s, "semantic_relation") == 0)
    #expect(try count(s, "inquiry_turn") == 1)
  }

  @Test func nestedMixedSelectionMovesOnceAndReopensCollapsedWithSameReadingState() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let (a, b, twin, topic): (String, String, String, String) = try {
      let (s, e) = try prepare(url)
      let a = try s.createMapRegion(title: "材料", frame: frame)
      let b = try s.createMapRegion(
        title: "笔记", parentID: a, frame: frame.offsetBy(dx: 80, dy: 120))
      let twin = try s.copyMapEntrance(placementID: e.id, regionID: b)
      let topic = try #require(s.canvasRegions().first { $0.id == b }?.topicID)
      try s.database.write { db in
        try db.execute(
          sql:
            "UPDATE placement SET reader_state_json='{\u{22}page\u{22}:8}',width=603,height=710,display_mode='reading',x=999,y=888 WHERE id=?",
          arguments: [twin])
        try db.execute(sql: "INSERT INTO canvas_view(id,title) VALUES ('second','另一视图')")
      }
      let differentView = try s.createMapRegion(
        title: "另一视图", topicID: topic, frame: frame, viewID: "second")
      #expect(throws: AtlasStoreError.self) { try s.setRegionParent(a, parentID: b) }
      #expect(throws: AtlasStoreError.self) { try s.setRegionParent(a, parentID: a) }
      #expect(throws: AtlasStoreError.self) { try s.setRegionParent(b, parentID: differentView) }
      let start = try s.canvasRegions()
      try s.moveCanvasSelection(regionIDs: [a, b], placementIDs: [twin], dx: 81, dy: -31)
      #expect(
        try s.canvasRegions().enumerated().allSatisfy { i, r in
          r.frame == start[i].frame.offsetBy(dx: 81, dy: -31)
        })
      #expect(try s.atlasMap().entries.first { $0.id == twin }?.x == 1080)
      #expect(try s.atlasMap().entries.first { $0.id == e.id }?.x == e.x)
      try s.replayMapEdit(redo: false)
      #expect(try s.atlasMap().entries.first { $0.id == twin }?.x == 999)
      #expect(try s.canvasRegions().map(\.frame) == start.map(\.frame))
      try s.replayMapEdit(redo: true)
      try s.setRegionCollapsed(b, collapsed: true)
      try s.setRegionCollapsed(a, collapsed: true)
      return (a, b, twin, topic)
    }()
    let reopened = try AtlasStore(directory: url)
    let collapsed = try reopened.canvasRegions()
    let tree = CanvasRegionTree(collapsed)
    #expect(tree.collapsedOwner(of: b) == a)
    #expect(tree.hides(try #require(collapsed.first { $0.id == b })))
    #expect(tree.collapsedOwner(of: nil) == nil)
    try reopened.setRegionCollapsed(a, collapsed: false)
    #expect(try CanvasRegionTree(reopened.canvasRegions()).collapsedOwner(of: b) == b)
    try reopened.setRegionCollapsed(b, collapsed: false)
    let reader = try reopened.database.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM placement WHERE id=?", arguments: [twin])
    }
    #expect(reader?["reader_state_json"] as String? == "{\u{22}page\u{22}:8}")
    #expect(reader?["width"] as Int? == 603)
    #expect(reader?["height"] as Int? == 710)
    #expect(reader?["display_mode"] as String? == "reading")
    #expect(reader?["x"] as Int? == 1080)
    #expect(try reopened.topicIDsForPlacement(twin) == [topic])
    #expect(try count(reopened, "semantic_relation") == 0)
  }
  @Test func undoConflictsRemainAtomicAndLegacyRegionKeepsItsHandle() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let (s, e) = try prepare(url)
    try s.database.write { db in
      try db.execute(
        sql: "INSERT INTO topic(id,title,created_at) VALUES ('legacy','旧主题','2026-11-18')")
      try db.execute(
        sql:
          "INSERT INTO region(id,view_id,topic_id,x,y,width,height) VALUES ('legacy','atlas','legacy',40,20,580,340)"
      )
    }
    try s.addMapEntrance(e, to: "legacy")
    let copy = try #require(s.atlasMap().entries.first { $0.regionID == "legacy" })
    let nested = try s.createMapRegion(
      title: "旧主题的另一个地域", topicID: "legacy", parentID: "legacy", frame: frame)
    let nestedEntry = try s.copyMapEntrance(placementID: e.id, regionID: nested)
    try s.moveCanvasSelection(
      regionIDs: ["legacy", nested], placementIDs: [nestedEntry], dx: 15, dy: 3)
    let before = try s.canvasRegions().map(\.frame)
    try s.database.write { db in
      try db.execute(
        sql: "UPDATE placement SET x=x+9,layout_revision=layout_revision+1 WHERE id=?",
        arguments: [copy.id])
    }
    #expect(throws: AtlasStoreError.self) { try s.replayMapEdit(redo: false) }
    #expect(try s.canvasRegions().map(\.frame) == before)
    #expect(try s.atlasMap().entries.first { $0.id == nestedEntry }?.x == frame.minX + 24 + 15)
    #expect(throws: AtlasStoreError.self) {
      try s.leaveMapTopic(placementID: e.id, topicID: "legacy", expectedEntrances: [copy.id])
    }
    #expect(try s.topicIDsForPlacement(e.id) == ["legacy"])
  }

}
