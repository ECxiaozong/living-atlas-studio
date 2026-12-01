import AppKit
import AtlasCore
import CryptoKit
import SwiftUI
import Testing
import WebKit
@testable import LivingAtlas

@Suite @MainActor struct CanvasMarkdownReturnTests {
  private struct Camera: Codable, Equatable { var x = -7968, y = -7968; var zoom = 1; var overview = false }

  @Test func markdownCitationReturnsToFrozenCanvasVersion() async throws {
    let fm = FileManager.default
    let review = ProcessInfo.processInfo.environment["ATLAS_MARKDOWN_ORIGIN_REVIEW"].map { URL(fileURLWithPath: $0) }
    let root = review ?? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try #require(!fm.fileExists(atPath: root.path))
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { if review == nil { try? fm.removeItem(at: root) } }
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let baseline = package.appendingPathComponent("验证/R3同画布写作")
    let ids = try JSONDecoder().decode([String:String].self, from: Data(contentsOf: baseline.appendingPathComponent("样本定位.json")))
    let sample = root.appendingPathComponent("测试 Atlas")
    try fm.copyItem(at: baseline.appendingPathComponent("样本 Atlas"), to: sample)
    let store = try AtlasStore(directory: sample)
    let ref = try #require(ids["reference"]), quote = try #require(ids["historicalQuote"])
    let pinned = try #require(ids["historyPlacement"]), region = try #require(ids["historyRegion"])
    let doc = try #require(ids["markdown"])
    let query = "queryDraft"
    var scope = AtlasSearchScope(permittedObjects: [doc])
    scope.kinds = [.markdown]
    scope.includeHistory = true
    let index = try AtlasSearchIndex(store: store, cacheDirectory: root.appendingPathComponent("搜索索引"))
    let hit = try #require(try index.matches(query, scope: scope).first { $0.versionID == ids["historicalVersion"] })
    let search = try store.searchSource(hit, scope: scope)
    let match = try #require(search.markdownSelection)
    try #require(match.quote == query)
    let question = "为什么进程结束后还需要重新取回数据？"
    let draft = try store.editCanvasQuestion(store.beginCanvasQuestion(x: 8000, y: 8000, sourcePlacementID: pinned,
      reference: ref), text: question)
    let created = try store.start(question: question, referenceID: ref, canvas: draft)
    let run = try store.finish(created.id, status: .cancelled)
    let frozenQuote = try #require(run.sourceQuote)
    let origin = try #require(try store.atlasMap().entries.first { $0.target == run.turnID })
    if !origin.expanded { try store.toggleMapEntry(origin) }
    try store.setRegionCollapsed(region, collapsed: true)
    try store.saveViewState(Camera(), key: "map.camera")
    var reports: [[String:Any]] = []
    let app = package.appendingPathComponent("dist/Living Atlas.app/Contents/MacOS/LivingAtlas")
    for hasEntrance in [true, false] {
      if !hasEntrance {
        let history = try #require(try store.atlasMap().entries.first { $0.id == pinned })
        try store.removeMapEntries([history])
      }
      let entries = try store.atlasMap().entries
      let source = try #require(try CanvasMarkdownSource.resolve(reference: ref, quote: frozenQuote,
        store: store, from: origin, entries: entries, regions: store.canvasRegions(), visits: []))
      try #require(source.version.id == ids["historicalVersion"] && source.entrance?.id == (hasEntrance ? pinned : nil))
      let found = try #require(try CanvasMarkdownSource.resolve(search: search, store: store, from: origin,
        entries: entries, regions: store.canvasRegions(), visits: []))
      try #require(found.version.id == source.version.id && found.entrance?.id == source.entrance?.id)
      try #require(found.focus == [match] && found.page.blocks[match.block].content.text == search.fullText)
      let host = NSHostingView(rootView: CanvasMarkdownSourceView(source: source, store: store))
      let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host
      window.orderBack(nil)
      defer { window.contentView = nil; window.close() }
      func web(in view: NSView) -> WKWebView? { view as? WKWebView ?? view.subviews.lazy.compactMap { web(in: $0) }.first }
      func visibleHighlight() async throws -> String? {
        let until = Date.now.addingTimeInterval(8)
        while Date.now < until {
          if let reader = web(in: host), let selected = try await reader.evaluateJavaScript("""
            (()=>{const h=CSS.highlights.get('target');if(!h||!h.size)return null;
            const r=[...h][0],rect=r.getBoundingClientRect();
            return rect.bottom>0 && rect.top<innerHeight?r.toString():null;})()
            """) as? String { return selected }
          try await Task.sleep(for: .milliseconds(40))
        }
        return nil
      }
      try #require(try await visibleHighlight() == quote)
      host.rootView = CanvasMarkdownSourceView(source: found, store: store)
      // The same WebKit document applies the newly located term asynchronously.
      let updated = Date.now.addingTimeInterval(5)
      var searchHighlight = try await visibleHighlight()
      while searchHighlight != query && Date.now < updated {
        try await Task.sleep(for: .milliseconds(40))
        searchHighlight = try await visibleHighlight()
      }
      try #require(searchHighlight == query)
      func verifyReturn(in opened: AtlasStore, newTurn: String? = nil) throws {
        let existing = try opened.atlasMap().entries.filter { $0.target != newTurn }
        try #require(existing == entries)
        try #require(try opened.canvasRegions().first { $0.id == region }?.collapsed == true)
        try #require(try opened.readViewState(Camera.self, key: "map.camera") == Camera())
        try #require(try opened.writing(id: doc).currentVersionID == ids["currentVersion"])
        if hasEntrance {
          let state = try opened.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(pinned))
          try #require(state?.pinnedVersion == ids["historicalVersion"])
        }
      }
      if let review {
        let label = hasEntrance ? "固定旧版入口" : "临时历史原文"
        let home = root.appendingPathComponent("用户环境" + label)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        let project = root.appendingPathComponent("窗口项目" + label)
        try fm.copyItem(at: sample, to: project)
        let proc = Process()
        proc.executableURL = app
        let replay = try CanvasStreamReplay()
        defer { replay.close() }
        let startup = Date.now.addingTimeInterval(5)
        while (replay.listener.port?.rawValue ?? 0) == 0 && Date.now < startup { try await Task.sleep(for: .milliseconds(20)) }
        let port = try #require(replay.listener.port)
        try #require(port.rawValue > 0)
        let profile = try ProviderProfile(address: "http://127.0.0.1:" + String(port.rawValue), model: "markdown-source-replay")
        let encoded = try JSONEncoder().encode(profile)
        let prefs = home.appendingPathComponent("Library/Preferences")
        try fm.createDirectory(at: prefs, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["modelProfile":encoded], format: .binary, options: 0)
          .write(to: prefs.appendingPathComponent("local.livingatlas.mac.plist"))
        let profileArg = encoded.map { String(format: "%02x", $0) }.joined()
        proc.arguments = ["-recentAtlas", project.path, "-modelProfile", "<" + profileArg + ">"]
        proc.environment = ProcessInfo.processInfo.environment.merging(
          ["CFFIXED_USER_HOME":home.path, "LIVING_ATLAS_IPC_DIR":home.appendingPathComponent("ipc").path]) { _, new in new }
        proc.standardOutput = FileHandle.nullDevice; proc.standardError = FileHandle.nullDevice
        try proc.run()
        defer { if proc.isRunning { proc.terminate(); proc.waitUntilExit() } }
        @discardableResult func action(_ args: String...) throws -> Data {
          let tool = Process(), pipe = Pipe()
          tool.executableURL = package.appendingPathComponent("Tools/living-ui")
          tool.arguments = ["--pid",String(proc.processIdentifier)] + args
          tool.standardOutput = pipe
          try tool.run()
          let data = pipe.fileHandleForReading.readDataToEndOfFile()
          tool.waitUntilExit()
          try #require(tool.terminationStatus == 0, "窗口操作失败：\(args.first ?? "")")
          return data
        }
        try action("wait", question)
        try action("shortcut", "settings")
        try action("wait", "当前服务 · 127.0.0.1 · markdown-source-replay")
        try action("press", "保存配置并返回")
        try action("shortcut", "search")
        try action("replace", "搜索文字、代码或记得的关系", query)
        try action("press", "含历史版本")
        try action("select-row", "Markdown · 版本 1 · 原文词项匹配")
        try action("press", "打开来源")
        try action("wait", source.title + " · 版本 1")
        try action("wait", hasEntrance ? "返回" : "返回画板")
        let located = try #require(JSONSerialization.jsonObject(with: action("tree")) as? [[String:Any]])
        let searchSheet = located.contains { $0["role"] as? String == "AXSheet" }
        try #require(searchSheet == !hasEntrance)
        try action("shot", review.appendingPathComponent(label + "搜索.png").path)
        try action("press", hasEntrance ? "返回" : "返回画板")
        try action("wait", question)
        try action("press", quote)
        try action("wait", source.title + " · 版本 1")
        let tree = try #require(JSONSerialization.jsonObject(with: action("tree")) as? [[String:Any]])
        let sheet = tree.contains { $0["role"] as? String == "AXSheet" }
        try #require(sheet == !hasEntrance)
        try action("shot", review.appendingPathComponent(label + ".png").path)
        try action("press", hasEntrance ? "返回" : "返回画板")
        try action("wait", question)
        let back = try #require(JSONSerialization.jsonObject(with: action("tree")) as? [[String:Any]])
        try #require(!back.contains { $0["label"] as? String == "返回" })
        try action("press", quote)
        try action("wait", "就引文追问")
        let followup = hasEntrance ? "请解释选句中的内存状态。" : "为什么要重新获取数据？"
        let paragraph = "内存中的对象提供本次会话里的工作状态。进程重建后，先恢复用户的查询条件，再从数据源取得搜索结果。"
        if hasEntrance {
          // Activate the window before reading screen coordinates for the WebKit text.
          try action("shot", review.appendingPathComponent("选句前.png").path)
          let before = try #require(JSONSerialization.jsonObject(with: action("tree")) as? [[String:Any]])
          let w = try #require(before.first { $0["role"] as? String == "AXWindow" }?["screen_rect"] as? [Double])
          let row = try #require(before.first { $0["label"] as? String == paragraph }?["screen_rect"] as? [Double])
          let x = row[0] - w[0], y = row[1] - w[1] + 8
          try action("drag", String(x + 2), String(y), String(x + 130), String(y))
          try action("press", "就选句追问")
        } else {
          try action("press", "就引文追问")
        }
        try action("wait", "引自 " + source.title + " · 版本 1")
        try action("wait", "输入问题")
        try action("type", followup)
        let composing = try #require(JSONSerialization.jsonObject(with: action("tree")) as? [[String:Any]])
        let draftQuote = try #require(composing.compactMap { $0["label"] as? String }.first {
          hasEntrance ? $0.count >= 3 && $0.count < paragraph.count && paragraph.contains($0) : $0 == quote
        })
        if hasEntrance {
          let paper = try #require(composing.first { $0["label"] as? String == paragraph }?["screen_rect"] as? [Double])
          let editor = try #require(composing.first { $0["label"] as? String == "输入问题" }?["screen_rect"] as? [Double])
          try #require(editor[0] >= paper[0] + paper[2], "追问输入框应位于历史原文右侧")
        }
        try action("shot", review.appendingPathComponent(label + "追问.png").path)
        try action("press", "提交问题")
        let deadline = Date.now.addingTimeInterval(12)
        while replay.requests.isEmpty && Date.now < deadline { try await Task.sleep(for: .milliseconds(40)) }
        try #require(replay.requests.count == 1)
        let payload = try #require(JSONSerialization.jsonObject(with: replay.requests[0]) as? [String:Any])
        let messages = try #require(payload["messages"] as? [[String:Any]])
        let input = messages.compactMap { $0["content"] as? String }.joined(separator: "\n")
        try #require(input.contains(draftQuote) && input.contains(followup))
        let answer = "恢复查询条件后，再从数据源获取结果。"
        try replay.emit(answer, to: 0, finish: true)
        try action("wait", "任务")
        try #require(NSRunningApplication(processIdentifier: proc.processIdentifier)?.terminate() == true)
        proc.waitUntilExit()
        try #require(proc.terminationStatus == 0)
        let reopened = try AtlasStore(directory: project)
        let next = try #require(try reopened.runs().first { $0.question == followup })
        let nextRef = try #require(next.sourceReferenceID)
        let passage = try #require(try reopened.resolveWritingSource(nextRef, in: source.version.id))
        try #require(next.status == .completed && next.answer == answer && next.sourceQuote == draftQuote)
        try #require(try reopened.writingSourceTarget(nextRef)?.versionID == source.version.id)
        try #require(passage.map(\.quote).joined(separator: "\n") == draftQuote)
        let old = try reopened.run(created.id)
        try #require(next.turnID != old.turnID && old.sourceReferenceID == ref && old.sourceQuote == quote)
        let updatedMap = try reopened.atlasMap()
        let branch = try #require(updatedMap.entries.first { $0.target == next.turnID })
        try #require(updatedMap.entries.count == entries.count + 1 && branch.regionID == (hasEntrance ? region : nil))
        try verifyReturn(in: reopened, newTurn: next.turnID)
        reports.append(["case":label, "sheet":sheet, "version":source.version.id, "highlight":quote,
                        "placements_before":entries.count, "placements_after":updatedMap.entries.count, "returned_to":question,
                        "new_question":followup, "new_quote":draftQuote, "new_version":source.version.id,
                        "new_branch":branch.id, "replayed_requests":replay.requests.count,
                        "search_query":query, "search_quote":match.quote, "search_sheet":searchSheet,
                        "search_version":found.version.id, "search_block":match.block, "search_offset":match.start])
      }
      try verifyReturn(in: store)
    }
    if let review {
      let digest = SHA256.hash(data: try Data(contentsOf: app)).map { String(format: "%02x", $0) }.joined()
      let report: [String:Any] = ["result":"passed","app_sha256":digest,"cases":reports,"external_model_calls":0]
      try JSONSerialization.data(withJSONObject: report, options:[.prettyPrinted,.sortedKeys])
        .write(to: review.appendingPathComponent("运行.json"))
    }
  }
}
