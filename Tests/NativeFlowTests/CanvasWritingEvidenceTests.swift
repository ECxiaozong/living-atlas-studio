import AtlasCore
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

@MainActor
struct CanvasWritingEvidenceTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["ATLAS_CANVAS_WRITING_REVIEW"] != nil))
  func prepareMixedCanvas() async throws {
    let destination = URL(
      fileURLWithPath: try #require(
        ProcessInfo.processInfo.environment["ATLAS_CANVAS_WRITING_REVIEW"]))
    let outputFolder = destination.appendingPathComponent("样本 Atlas")
    try #require(!FileManager.default.fileExists(atPath: outputFolder.path))
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let review = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("验证")
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let baseline = tmp.appendingPathComponent("R2")
    try FileManager.default.copyItem(
      at: review.appendingPathComponent("R2共享画布/样本 Atlas"), to: baseline)
    let folder = tmp.appendingPathComponent("混合样本")
    let archive = tmp.appendingPathComponent("base.latlas")
    try AtlasStore(directory: baseline).exportProject(to: archive)
    let restoredID = try AtlasStore.restoreProject(from: archive, to: folder)
    defer { try? AtlasSearchIndex.removeCache(for: folder, workspaceID: restoredID) }
    var owner: AtlasStore? = try AtlasStore(directory: folder)
    var s: AtlasStore { owner! }
    let quote = "进程结束后，ViewModel 中的对象也随之释放。"
    let source = """
      # 我的状态恢复理解

      ## 一、进程与状态
      \(quote)

      内存中的对象提供本次会话里的工作状态。进程重建后，先恢复用户的查询条件，再从数据源取得搜索结果。

      | 界面状态 | 恢复策略 |
      | --- | --- |
      | 用户输入到一半的词 | 作为草稿保留 |
      | 已提交的查询 | 保存并按需重新搜索 |
      | 搜索结果列表 | 从数据源重新读取 |

      ```kotlin
      val draft = savedStateHandle.get<String>("queryDraft")
      val query = savedStateHandle.get<String>("query")
      ```

      ## 二、尚未提交的输入
      看到搜索框有文字，不代表用户已经发起搜索。重开时需要区分草稿与最近一次提交。

      ## 三、阅读位置
      当两个主题引用同一笔记时，分别记录阅读到的段落和查看的版本。
      """
    let parsed = try WrittenMarkdown.parse(source)
    let item = try s.publishWriting(
      s.saveWritingDraft(s.createWriting(.markdown), body: source),
      blocks: parsed.blocks.map(\.content))
    let v1 = try #require(item.currentVersionID)
    let block = try #require(parsed.blocks.firstIndex(where: { $0.content.text == quote }))
    let selection = [
      WritingSelection(block: block, start: 0, end: quote.unicodeScalars.count, quote: quote)
    ]
    let ref = try s.captureWritingSource(versionID: v1, selection: selection)
    try s.markWriting(versionID: v1, selection: selection, kind: .text, text: "对照两侧的查询条件与重取结果。")
    var web: WKWebView?
    let window = NSWindow(
      contentRect: .init(x: 0, y: 0, width: 600, height: 420), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: WritingPreview(
        page: parsed, marks: [], focus: nil, onReady: { web = $0 }, onSelect: { _ in }))
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let limit = Date.now.addingTimeInterval(8)
    while web == nil && Date.now < limit { try await Task.sleep(for: .milliseconds(25)) }
    let snap = try await WritingDesk.snapshot(try #require(web))
    let surface = try s.markdownInkSurface(
      version: v1, png: snap.0, width: snap.1.width, height: snap.1.height, viewport: snap.2)
    _ = try s.addInk(
      surface: surface.id, points: [.init(x: 4, y: 32), .init(x: 8, y: 36), .init(x: 12, y: 26)])
    let updated = source + "\n\n## 四、复核\n版本 2 追加了重开时的核对项。"
    let current = try s.publishWriting(
      s.saveWritingDraft(item, body: updated),
      blocks: WrittenMarkdown.parse(updated).blocks.map(\.content))
    let ideaText = "草稿和提交应分开恢复\n\n保留草稿方便继续输入；提交记录才决定是否重新查询。"
    let idea = try s.publishWriting(
      s.saveWritingDraft(s.createWriting(.idea), body: ideaText),
      blocks: WrittenMarkdown.parse(ideaText).blocks.map(\.content))
    let runs = try s.runs()
    let candidate = runs.first(where: {
      $0.status == .completed && $0.provider?.contains("api.deepseek.com") == true
        && $0.answer.count > 500 && $0.retryOf == nil
    })
    let answer = try #require(candidate)
    let originalPDF = try #require(runs.compactMap(\.anchor).first)
    try s.markPDF(originalPDF, kind: .highlight, text: "")
    let entries = try s.atlasMap().entries
    let region = try s.createMapRegion(
      title: "状态恢复工作台", frame: .init(x: 1150, y: 0, width: 2380, height: 1300))
    let historyRegion = try s.createMapRegion(
      title: "历史版本核对", frame: .init(x: 1150, y: 1370, width: 740, height: 620))
    func position(_ entry: MapEntry, x: Double, y: Double, size: CGSize) throws {
      try s.joinMapRegion(placementID: entry.id, regionID: region, x: x, y: y)
      let placed = try #require(try s.atlasMap().entries.first(where: { $0.id == entry.id }))
      try s.resizeMapEntry(placed, width: size.width, height: size.height)
      let resized = try #require(try s.atlasMap().entries.first(where: { $0.id == entry.id }))
      if !resized.expanded { try s.toggleMapEntry(resized) }
    }
    let md = try #require(entries.first(where: { $0.target == item.id }))
    let ideaEntry = try #require(entries.first(where: { $0.target == idea.id }))
    let pdf = try #require(entries.first(where: { $0.kind == "document" && $0.target != item.id }))
    let qa = try #require(entries.first(where: { $0.target == answer.turnID }))
    try position(pdf, x: 1190, y: 80, size: .init(width: 530, height: 520))
    try position(md, x: 1760, y: 80, size: .init(width: 640, height: 520))
    try position(qa, x: 2450, y: 80, size: .init(width: 650, height: 650))
    try s.saveViewState([qa.id: answer.id], key: "map.shown-runs")
    try s.saveViewState([pdf.id: originalPDF], key: "map.source-highlights")
    try position(ideaEntry, x: 1760, y: 680, size: .init(width: 640, height: 330))
    let second = try s.copyMapEntrance(placementID: md.id, regionID: historyRegion)
    try s.joinMapRegion(placementID: second, regionID: historyRegion, x: 1200, y: 1440)
    try s.saveViewState(CanvasWritingState(pinnedVersion: v1), key: CanvasWritingState.key(second))
    var questions = [String]()
    for (i, q) in ["搜索结果为什么适合重新读取？", "如果用户还没有提交，重开时应保留什么？"].enumerated() {
      let base = try s.beginCanvasQuestion(x: 1200 + Double(i) * 400, y: 1080, regionID: region)
      let draft = try s.editCanvasQuestion(base, text: q)
      let run = try s.start(question: q, canvas: draft)
      _ = try s.finish(run.id, status: .cancelled)
      questions.append(run.turnID)
    }
    struct Camera: Codable {
      let x, y, zoom: Double
      let overview: Bool
    }
    try s.saveViewState(Camera(x: -820, y: 0, zoom: 0.70, overview: false), key: "map.camera")
    let m = s.workspaceID
    owner = nil
    do {
      let reopened = try AtlasStore(directory: folder)
      #expect(try reopened.resolveWritingSource(ref, in: v1) == selection)
      #expect(try reopened.textMarks(documentID: item.id).count == 1)
      #expect(try reopened.inkPaths(surface: surface.id).count == 1)
      #expect(try reopened.atlasMap().entries.filter { $0.target == item.id }.count == 2)
    }
    try FileManager.default.copyItem(at: folder, to: outputFolder)
    let record: [String: String] = [
      "workspace": m, "markdown": item.id, "currentVersion": try #require(current.currentVersionID),
      "historicalVersion": v1, "followPlacement": md.id, "historyPlacement": second,
      "historicalQuote": quote, "reference": ref, "inkSurface": surface.id, "idea": idea.id,
      "deepseekRun": answer.id, "deepseekTurn": answer.turnID, "pdf": pdf.target, "region": region,
      "historyRegion": historyRegion, "independentQuestion1": questions[0],
      "independentQuestion2": questions[1],
    ]
    try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
      .write(to: destination.appendingPathComponent("样本定位.json"))
  }
}
