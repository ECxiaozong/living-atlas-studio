import Foundation
import GRDB
import Testing

@testable import AtlasCore

struct WaveCSearchAndOutlineTests {
  @Test func looseHeaderIsNotSearchableButRealTitlesAndTagsAre() {
    let region = CanvasRegion(id: "r", viewID: "canvas", title: "分组研究", topicID: nil,
      parentID: nil, frame: .zero, collapsed: false, revision: 1)
    func entry(_ id: String, in region: String? = nil, tags: [BoardTag] = []) -> MapEntry {
      MapEntry(id: id, kind: "content", target: id, topic: region, x: 0, y: 0,
        expanded: false, standaloneTags: tags)
    }
    let entries = [entry("a", in: "r"), entry("b"), entry("c", tags: [.init("石英", .ochre)])]
    let outline = BoardOutline(regions: [region], entries: entries, reviewMarks: []) {
      $0.id == "b" ? "Loose ends" : "样本"
    }
    for term in ["未分组卡片", "Loose Cards", "卡片", "Cards", CoreL10n.Outline.looseCards] {
      #expect(outline.filtered(by: term).sections.isEmpty)
    }
    #expect(outline.filtered(by: "分组").navigableItems == [.region("r"), .card("a")])
    #expect(outline.filtered(by: "loose").navigableItems == [.card("b")])
    #expect(outline.filtered(by: "石英").navigableItems == [.card("c")])
  }

  private func addDocument(_ text: String, name: String, to store: AtlasStore) throws -> String {
    let block = WrittenBlock(kind: "paragraph", start: 0, end: text.unicodeScalars.count, text: text)
    return try store.importMarkdown(from: store.directory.appendingPathComponent(name + ".md"),
      original: Data(text.utf8), blocks: [block]).id
  }

  @Test func paraphraseFindsConstraintInFinalWindow() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("Atlas"))
    let filler = "沿途记录植被分布，绘制河谷等高线，整理采集的岩石标本。"
    let rule = "山洞里栖息着大量蝙蝠，入口处设有保护野生动物的警示牌。为了避免惊扰夜间活动的蝙蝠，进入洞穴的游客一律不得使用闪光灯拍照，强光会干扰它们的正常觅食。请在入洞前关闭相机的自动补光功能。"
    let body = String(repeating: filler, count: 28) + rule
    #expect((820...880).contains(body.count))
    let target = try addDocument(body, name: "野外手记", to: store)
    let others = ["夜间观察星座，需要携带望远镜。", "动物园里展出了多种珍稀鸟类。",
      "摄影作品展览开放至周末，凭票入场。", "登山鞋的鞋带怎么系才能防滑？", "天黑以后河边禁止露营。"]
    for (i, text) in others.enumerated() {
      _ = try addDocument(text, name: "简讯\(i)", to: store)
    }
    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("cache"))
    let query = "为什么给蝙蝠摄影时不能开闪光？"
    let hits = try index.matches(query)
    let hit = try #require(hits.first)
    #expect(hit.objectID == target)
    #expect(hit.reason == CoreL10n.Status.本机语义匹配)
    #expect(hit.start > 600 && hit.text.contains(rule))
    let source = try store.searchSource(hit, scope: .init())
    let range = try #require(source.range)
    #expect((source.fullText as NSString).substring(with: range) == hit.text)
    #expect(try index.matches(query, limit: 3) == Array(hits.prefix(3)))
    try store.excludeSearchObject(target)
    #expect(try index.matches(query).allSatisfy { $0.objectID != target })
  }

  @Test func versionThreeSidecarIsResetAndRepopulatedWithoutChangingWorkspace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root.appendingPathComponent("Atlas"))
    let target = try addDocument("陶器的釉色取决于窑温。", name: "笔记", to: store)
    let workspace = store.directory.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: workspace)
    let cache = root.appendingPathComponent("cache")
    do {
      let index = try AtlasSearchIndex(store: store, cacheDirectory: cache)
      #expect(try index.rebuild() > 0)
    }
    let db = try DatabaseQueue(path: cache.appendingPathComponent("index.sqlite").path)
    try db.write { db in
      try db.execute(sql: "PRAGMA user_version=3; UPDATE search_chunk SET embedding=zeroblob(2048)")
    }
    let reopened = try AtlasSearchIndex(store: store, cacheDirectory: cache)
    try db.read { db throws -> Void in
      #expect(try Int.fetchOne(db, sql: "PRAGMA user_version") == 4)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM search_chunk") == 0)
    }
    #expect(try reopened.matches("釉色").first?.objectID == target)
    #expect(try Data(contentsOf: workspace) == before)
  }
}
