import AppKit
import CoreText
import GRDB
import PDFKit
import Testing

@testable import AtlasCore

/// Opt-in. Only creates a fresh benchmark Atlas, never opens a personal project for writing.
@Suite struct MediumAtlasPerformance {
  private struct Volume {
    let tier: String
    let books, pagesPerBook, archives, turns, writings, topics, placements, relations, searchChunks: Int

    init(tier: String) {
      self.tier = tier
      let small = tier == "S", multiplier = tier == "L" ? 5 : 1
      books = 2 * multiplier
      pagesPerBook = small ? 32 : 500
      archives = small ? 2 : 100 * multiplier
      turns = small ? 4 : 50 * multiplier
      writings = small ? 90 : 1898 * multiplier
      topics = small ? 10 : 100 * multiplier
      placements = small ? 150 : 3000 * multiplier
      relations = small ? 200 : 6000 * multiplier
      searchChunks = small ? 1112 : 30000 * multiplier
    }
  }
  private func addPDFs(_ store: AtlasStore, in root: URL, volume: Volume) throws {
    let font = CTFontCreateWithName("Helvetica" as CFString, 15, nil)
    for book in 1...volume.books {
      let url = root.appendingPathComponent("Recovery-\(book).pdf")
      var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
      let cg = try #require(CGContext(url as CFURL, mediaBox: &bounds, nil))
      for page in 1...volume.pagesPerBook {
        cg.beginPDFPage(nil)
        cg.textPosition = CGPoint(x: 48, y: 710)
        let text = NSAttributedString(string: "Restoring a saved query. Volume \(book), page \(page).",
          attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        CTLineDraw(CTLineCreateWithAttributedString(text), cg)
        cg.endPDFPage()
      }
      cg.closePDF()
      _ = try store.importPDF(at: url, canvasOrigin: CGPoint(x: 440 * book, y: 48))
    }
  }

  private func addArchive(_ store: AtlasStore, volume: Volume) throws {
    for group in 0..<volume.archives {
      var mapping: [String: Any] = [:]
      for n in 0..<100 {
        let id = "m\(n)"
        mapping[id] = ["id": id, "parent": n == 0 ? NSNull() as Any : "m\(n-1)",
          "children": n == 99 ? [] : ["m\(n+1)"],
          "message": ["id": id, "author": ["role": n.isMultiple(of: 2) ? "user" : "assistant"],
            "content": ["content_type": "text", "parts": ["档案 \(group) 消息 \(n)：应用启动时读取已提交的搜索条件。"]]]]
      }
      let archive: [[String: Any]] = [["id": "c\(group)", "title": "状态笔记 \(group)", "mapping": mapping]]
      let bytes = try JSONSerialization.data(withJSONObject: archive, options: [.sortedKeys])
      let preview = try ChatArchiveParser.preview(bytes: bytes, filename: "chat-\(group).json", namespace: volume.tier + " 合成集")
      _ = try store.saveChatImport(preview, selected: Set(preview.conversations.map(\.id)))
    }
  }

  private func populate(_ store: AtlasStore, root: URL, volume: Volume) throws {
    try addPDFs(store, in: root, volume: volume)
    try addArchive(store, volume: volume)
    for n in 0..<volume.turns {
      let run = try store.start(question: "实验 \(n) 为什么恢复输入？")
      _ = try store.append("保留查询条件，再读取结果。记录 \(n)。", to: run.id)
      _ = try store.finish(run.id, status: .completed)
    }
    var refs: [(String,String)] = []
    for n in 0..<volume.writings {
      var parts: [WrittenBlock] = []
      var lines: [String] = []
      var offset = 0
      for index in 0..<(6 + (n % 1898 < 1412 ? 1 : 0)) {
        let line = index == 0 ? "状态恢复实验 \(n)" :
          "第 \(index) 段记录实验 \(n) 的输入。恢复搜索词时使用 savedStateHandle，然后重新查询。"
        parts.append(.init(kind: "paragraph", start: offset, end: offset + line.unicodeScalars.count, text: line))
        lines.append(line)
        offset += line.unicodeScalars.count + 2
      }
      let origin = CGPoint(x: (n % 38) * 520, y: (n / 38) * 390)
      let item = try store.createWriting(.markdown, canvasOrigin: origin)
      let draft = try store.saveWritingDraft(item, body: lines.joined(separator: "\n\n"))
      let published = try store.publishWriting(draft, blocks: parts)
      refs.append((try #require(published.currentVersionID), lines[0]))
    }
    for n in 0..<volume.topics {
      _ = try store.createMapRegion(title: "主题 \(n)", frame: CGRect(x: (n % 10) * 2000,
        y: (n / 10) * 2000, width: 1800, height: 1800))
    }
    let originals = try store.atlasMap().entries
    let regions = try store.canvasRegions()
    let stamp = "2026-11-20T00:00:00Z"
    try store.database.write { db in
      for n in 0..<(volume.placements - originals.count) {
        let entry = originals[n % originals.count]
        try AtlasStore.place(db, MapEntry(id: "bench-copy-\(n)", kind: entry.kind, target: entry.target,
          topic: regions[n % regions.count].id, x: Double(n % 50) * 510, y: Double(n / 50 + 60) * 390, expanded: false))
      }
      for (n, ref) in refs.enumerated() {
        try db.execute(sql: """
          INSERT INTO reference_snapshot(id,source_kind,document_version_id,quote_snapshot,created_at)
          VALUES (?,'document',?,?,?)
          """, arguments: ["ref-\(n)", ref.0, ref.1, stamp])
        try db.execute(sql: """
          INSERT INTO source_anchor(id,reference_id,segment_order,document_block_id,selector_type,
            offset_unit,start_offset,end_offset,text_sha256)
          SELECT ?,?,0,id,'text','unicode_code_points',0,length(plain_text),text_sha256
          FROM document_block WHERE document_version_id=? AND ordinal=0
          """, arguments: ["anchor-\(n)","ref-\(n)",ref.0])
      }
      for n in 0..<volume.relations {
        let edge = "edge-\(n)", version = edge + "-v1"
        let a = "ref-\(n % refs.count)", b = "ref-\((n + 1 + n / refs.count) % refs.count)"
        try db.execute(sql: "INSERT INTO semantic_relation(id,current_version_id,created_at) VALUES (?,?,?)",
                       arguments: [edge, version, stamp])
        try db.execute(sql: """
          INSERT INTO relation_version(id,relation_id,ordinal,from_reference_id,to_reference_id,relation_type,
          direction,epistemic_kind,explanation,actor_kind,created_at)
          VALUES (?,?,1,?,?,'compares','undirected','synthesis',?,'user',?)
          """, arguments: [version,edge,a,b,"比较两处恢复策略 \(n)。",stamp])
        for ref in [a,b] { try db.execute(sql: "INSERT INTO relation_evidence VALUES (?,?,'context')", arguments: [version, ref]) }
      }
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_MEDIUM_REVIEW"] != nil))
  func mediumAtlasLocalOperations() throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["ATLAS_MEDIUM_REVIEW"])).standardizedFileURL
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try #require(try fm.contentsOfDirectory(atPath: root.path).isEmpty, "请指定空的独立输出目录")
    let tier = env["ATLAS_BENCH_TIER"] ?? "M"
    try #require(["S", "M", "L"].contains(tier), "样本规模可选 S、M 或 L")
    let volume = Volume(tier: tier)
    let atlas = root.appendingPathComponent(tier + " Atlas")
    if let source = env["ATLAS_MEDIUM_COPY"] {
      let input = URL(fileURLWithPath: source).standardizedFileURL.resolvingSymlinksInPath()
      try #require(!root.resolvingSymlinksInPath().path.hasPrefix(input.path + "/"))
      try fm.copyItem(at: input, to: atlas)
    }
    let store = try AtlasStore(directory: atlas)
    if env["ATLAS_MEDIUM_COPY"] == nil { try populate(store, root: root, volume: volume) }
    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("索引"))
    func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
    let start = clock()
    let chunks = try index.rebuild()
    let rebuild = clock() - start
    let map = try store.atlasMap()
    let pages = try store.pdfs().map { try store.readablePDF($0).pageCount }.reduce(0,+)
    let size = try store.database.read { db -> [String:Int] in
      func count(_ table: String) throws -> Int { try Int.fetchOne(db, sql: "SELECT count(*) FROM " + table) ?? -1 }
      try #require(Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
      return ["content": try count("content_node") + count("document"), "placements": map.entries.count,
        "relations": try count("semantic_relation"), "topics": map.topics.count, "messages": try count("import_message"),
        "pdf_pages": pages, "search_chunks": chunks]
    }
    try #require(size == ["content": volume.books + 2 * volume.turns + volume.writings,
      "placements": volume.placements, "relations": volume.relations, "topics": volume.topics,
      "messages": 100 * volume.archives, "pdf_pages": volume.books * volume.pagesPerBook,
      "search_chunks": volume.searchChunks], "实际样本规模：\(size)")
    let ids = Set(map.entries.prefix(100).map(\.id))
    let positions = Dictionary(uniqueKeysWithValues: map.entries.map { ($0.id, $0) })
    var timings: [String:[Double]] = [:], failures: [String:[String]] = [:]
    func measure(_ name: String, _ action: () throws -> Bool) {
      let begin = clock()
      do {
        let correct = try action()
        timings[name,default:[]].append(clock() - begin)
        if !correct { failures[name,default:[]].append("结果不符") }
      } catch {
        timings[name,default:[]].append(clock() - begin)
        failures[name,default:[]].append(error.localizedDescription)
      }
    }
    var rankedHits = [String: [String]]()
    for n in 0..<20 {
      measure("map_snapshot") { try store.atlasMap().edges.count == volume.relations }
      for (key, query) in [("short_chinese","搜索词"), ("code","savedStateHandle")] {
        measure(key) {
          let hits = try index.matches(query, limit: 20)
          if n == 0 {
            rankedHits[key] = hits.map { [$0.id, $0.locator, String($0.start), String($0.end), $0.sourceSHA].joined(separator: "|") }
          }
          return hits.count == 20
        }
      }
      measure("move_100") {
        try store.moveCanvasSelection(regionIDs: [], placementIDs: ids, dx: n.isMultiple(of: 2) ? 11 : -11, dy: 0)
        return true
      }
      let current = try store.atlasMap().entries
      let operations = try store.database.read { db in
        try Int.fetchOne(db, sql: """
          SELECT count(*) FROM change_operation WHERE batch_id=(
            SELECT id FROM change_batch WHERE status='applied' ORDER BY rowid DESC LIMIT 1)
          """)
      }
      let correctPosition = current.count == positions.count && current.allSatisfy { e in
        guard let old = positions[e.id] else { return false }
        return e.x == old.x + (ids.contains(e.id) && n.isMultiple(of: 2) ? 11 : 0) && e.y == old.y
      }
      if !correctPosition || operations != 100 {
        failures["move_100", default: []].append("第 \(n + 1) 次的坐标或批次操作数不符")
      }
    }
    let permitted = Set(try index.matches("搜索词", limit: 20).prefix(3).map(\.objectID))
    let scoped = try index.matches("搜索词", scope: .init(permittedObjects: permitted), limit: 20)
    try #require(permitted.count == 3 && Set(scoped.map(\.objectID)) == permitted)
    let denied = try index.matches("搜索词", scope: .init(permittedObjects: []), limit: 20)
    try #require(denied.isEmpty)
    var results: [String:Any] = [:]
    for (key, times) in timings {
      let ordered = times.sorted()
      results[key] = ["raw_ms": times, "p50_ms":ordered[9], "p95_ms":ordered[18], "max_ms":ordered[19],
                      "failures": failures[key] ?? []]
    }
    #if DEBUG
    let build = "debug"
    #else
    let build = "release"
    #endif
    let sqliteVersion = try store.database.read { db in try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "" }
    let report: [String:Any] = ["ranked_hits": rankedHits, "tier": tier, "workspace_id": store.workspaceID, "sqlite_version":sqliteVersion, "size":size, "index_rebuild_ms":rebuild, "measurements":results,
      "process":build + " Swift Testing / AtlasCore", "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
      "system":ProcessInfo.processInfo.operatingSystemVersionString]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(
      to: root.appendingPathComponent("测量.json"), options: .atomic)
    #expect(failures.isEmpty)
  }
}
