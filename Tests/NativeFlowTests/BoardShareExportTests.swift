import AppKit
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BoardShareExportTests {
  typealias Fixture = BoardOfficeTests.Fixture

  private func seed(_ f: Fixture, dense: Bool) throws -> AtlasStore {
    let coast = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/LivingAtlas/Art/world-cape.png")
    let activities = [
      ("浮升", ["迎风面：沿灯塔的背风坡寻找第一处上升气流。", "起飞点：潮石上的纹路标出可站立的范围。", "视野：在最高点同时看见码头与返航浮标。", "落脚：让潮池边缘保留安全落点。", "回收：回到原平台时保留尚未使用的航标。", "反馈：风铃停止摆动时，提示气流即将减弱。"]),
      ("破障", ["蓄力：在浅礁外圈完成一次完整的试探。", "裂纹：根据石纹判断可拆除的礁石。", "潮窗：退潮后的短窗口允许走近外礁。", "旁路：失败后可以绕回旧船坞重新尝试。", "掉落：碎石只在第一次通过时记入图鉴。", "复查：记录击碎前后露出的水道宽度。"]),
      ("滑行", ["起步：贴近浮标迎浪侧，借第一道浪加速。", "转向：沿双色航标之间的水纹缓慢转弯。", "交接：进入静水区时平稳退出滑行。", "返程：涨潮时原有捷径成为新的返航通道。", "去重：重复经过浮标只保留第一次记录。", "终点：从灯塔回望三条航线的交汇处。"])
    ]
    let lanes = activities.map { name, items in
      "## " + name + "\n" + items.map { "- " + $0 }.joined(separator: "\n")
    }.joined(separator: "\n")
    let markdown = """
      # 潮汐与航路
      - 港湾目标：在落潮前找到通往灯塔的第一条航路。
      ~~~mermaid
      flowchart LR
        A[观潮] --> B[辨向] --> C[归港]
      ~~~
      # 三项能力与去重
      \(dense ? lanes : "- 浮升：复核潮石的安全落点。")
      # 海岸地貌
      ![近岸地形](<\(coast.path)>)
      # 潮位对照
      | 时刻 | 路况 | 信号 |
      | --- | --- | --- |
      | 低潮 | 浅礁露出 | 风铃 |
      | 高潮 | 渡口开放 | 航灯 |
      # 灯塔手记
      - 守望者：退潮之后，旧石阶才会重新露出水面。
      # 试玩记录
      - 返航：从码头走到灯塔，记录首次迷失方向的位置。
      """.replacingOccurrences(of: "~~~", with: String(repeating: "\u{60}", count: 3))
    try f.authorize()
    _ = try f.call(["board","create","--title","潮汐海岸 · 航线手册","--markdown","-","--apply"], input: markdown)
    return f.store.canvas(try f.store.activeCanvasID())
  }

  private func bitmap(_ url: URL) throws -> NSBitmapImageRep {
    try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
  }

  @Test func sixSectionsProduceSevenRetinaPNGs() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = try seed(f, dense: false)
    _ = try store.createMapRegion(title: "留白", frame: CGRect(x: -500, y: -500, width: 120, height: 140))
    let export = try BoardShareExporter(store)
    let groups = export.plan.sections, selected = Set(groups.map(\.id))
    #expect(groups.count == 6)
    let pages = export.plan.pages(selected)
    #expect(pages.count == 7 && pages[0].name == "00-总览导图")
    let dir = f.root.appendingPathComponent("album")
    try await export.album(to: dir, selected: selected)
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: dir.path)) == Set(pages.map { $0.name + ".png" }))
    for page in pages {
      let png = try bitmap(dir.appendingPathComponent(page.name + ".png"))
      #expect(png.pixelsWide >= 1240 && png.pixelsWide < 4000 && png.pixelsHigh < 3100)
    }
    let note = try store.addBoardNote(at: .init(x: -800, y: 200), body: "</script><script>单独阅读</script>")
    let updated = try BoardShareExporter(store)
    let other = try #require(updated.plan.sections.last)
    #expect(other.title == "其他卡片" && other.tiles.flatMap(\.entries).map(\.id) == [note.id])
    let only = updated.plan.pages([other.id])
    #expect(only.count == 2 && only[1].name == "01-其他卡片")
    let html = f.root.appendingPathComponent("selection.html")
    try await updated.html(to: html, selected: [other.id])
    let source = try String(contentsOf: html, encoding: .utf8)
    #expect(source.contains("&lt;script&gt;") && !source.contains("近岸地形"))
  }

  @Test func wholeCardsSurviveWideTallAndDenseSplits() {
    let entries = (0..<36).map { i in MapEntry(id: "p\(i)", kind: "content", target: "c\(i)",
      x: Double(i % 6) * 770 - 1800, y: Double(i / 6) * 420 - 300, expanded: false) }
    let frames = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, CanvasFootprint.displayed($0)) })
    let tiles = BoardSharePlan.split(entries, frames)
    #expect(tiles.count >= 2)
    #expect(tiles.flatMap(\.entries).map(\.id).sorted() == entries.map(\.id).sorted())
    let stacked = Dictionary(uniqueKeysWithValues: entries.prefix(2).map { ($0.id, frames[entries[0].id]!) })
    #expect(BoardSharePlan.split(Array(entries.prefix(2)), stacked).count == 2)
    for tile in tiles {
      #expect(tile.world.width <= 1900 && tile.world.height <= 1400 && tile.entries.count <= 12)
      #expect(tile.entries.allSatisfy { tile.world.contains(frames[$0.id]!) })
    }
  }

  @Test func bookWebsiteClipboardAndContinuationPages() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = try seed(f, dense: true)
    let exporter = try BoardShareExporter(store), plan = exporter.plan
    let all = Set(plan.sections.map(\.id)), pages = plan.pages(all)
    let group = try #require(plan.sections.first { $0.title == "三项能力与去重" })
    let detail = pages.filter { $0.section?.id == group.id }
    #expect(group.count >= 20)
    try #require(detail.count == 2)
    let cardIDs = detail.compactMap(\.tile).flatMap(\.entries).map(\.id).sorted()
    #expect(cardIDs == plan.map.entries.filter { $0.regionID == group.id }.map(\.id).sorted())
    let album = f.root.appendingPathComponent("atlas"), pdf = f.root.appendingPathComponent("book.pdf")
    let html = f.root.appendingPathComponent("board.html")
    try await exporter.album(to: album, selected: all)
    try await exporter.pdf(to: pdf, selected: all)
    try await exporter.html(to: html, selected: all)
    let doc = try #require(PDFDocument(url: pdf))
    #expect(doc.pageCount == pages.count)
    for (i, page) in pages.enumerated() {
      let pdfPage = try #require(doc.page(at: i)), bounds = pdfPage.bounds(for: .mediaBox)
      let png = try bitmap(album.appendingPathComponent(page.name + ".png"))
      #expect(bounds.width * 2 == CGFloat(png.pixelsWide) && bounds.height * 2 == CGFloat(png.pixelsHigh))
      #expect(!(pdfPage.string ?? "").isEmpty)
      if let tile = page.tile {
        #expect(CGFloat(png.pixelsWide) >= tile.world.width * 2 + 104)
        #expect(tile.entries.allSatisfy { tile.world.contains(plan.frames[$0.id]!) })
      }
    }
    let source = try String(contentsOf: html, encoding: .utf8)
    #expect(!source.contains("https://") && !source.contains("http://"))
    #expect(source.contains("<table>") && source.contains("data:image/svg+xml;base64,"))
    for entry in plan.map.entries {
      let card = try #require(plan.cards[entry.target])
      #expect(source.contains(card.title))
      if entry.board?.imageAsset != nil {
        let rawBytes = try store.readBoardImage(placement: entry.id).bytes
        #expect(source.contains("alt=\"\(card.title)\" src=\"data:image/"))
        #expect(source.contains("data:image/jpeg;base64,") || source.contains(rawBytes.base64EncodedString()))
      }
    }
    let paste = NSPasteboard.withUniqueName()
    defer { paste.releaseGlobally() }
    for selection in [Set<String>(), [group.id]] {
      try await exporter.copy(selected: selection, viewport: CGRect(x: 100, y: -50, width: 900, height: 600), zoom: 0.8, to: paste)
      let bytes = try #require(paste.data(forType: .png)), image = try #require(NSBitmapImageRep(data: bytes))
      #expect(image.pixelsWide > 0 && (selection.isEmpty ? image.pixelsWide == 1440 : image.pixelsWide > 1440))
    }
    try BoardOfficeTests().assertSQLite(store)
    try await inspectWeb(html, groupCount: all.count, cards: plan.map.entries.count)
    if let output = ProcessInfo.processInfo.environment["ATLAS_V22_SHOTS"] {
      let out = URL(fileURLWithPath: output)
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      let files = [(album.appendingPathComponent(pages[0].name + ".png"), "02-图集总览页_00总览导图.png"),
        (album.appendingPathComponent(detail[0].name + ".png"), "03-超大分组自动拆页_第1页.png"),
        (album.appendingPathComponent(detail[1].name + ".png"), "04-超大分组自动拆页_第2页.png"),
        (pdf, "示例导出画册.pdf"), (html, "示例交互画板.html")]
      for (src, name) in files { try Data(contentsOf: src).write(to: out.appendingPathComponent(name), options: .atomic) }
      let native = BoardOfficeTests(), session = f.session
      session.area = .overview
      let window = native.nativeWindow(Workspace().environmentObject(session)
        .defaultAppStorage(f.defaults).preferredColorScheme(.light))
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      try await native.settle(window)
      session.openBoardShare()
      try await native.settle(window, 650)
      let sheet = try #require(window.attachedSheet)
      try native.capture(sheet, "01-分享导出弹窗", environment: "ATLAS_V22_SHOTS")
      window.endSheet(sheet)
    }
  }

  private func inspectWeb(_ url: URL, groupCount: Int, cards: Int) async throws {
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 760))
    let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = web
    let app = NSApplication.shared, policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    web.loadFileURL(url, allowingReadAccessTo: url)
    for _ in 0..<150 {
      if (try? await web.evaluateJavaScript("document.querySelector('output')?.textContent") as? String)?.isEmpty == false { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    #expect(try await js("document.querySelectorAll('nav button').length === \(groupCount) && document.querySelectorAll('article').length === \(cards)"))
    #expect(try await js("document.querySelectorAll('img').length >= 2 && [...document.images].every(i=>i.complete && i.naturalWidth>0)"))
    #expect(try await js("document.querySelector('#search').value='浮升'; document.querySelector('#search').dispatchEvent(new Event('input'));document.querySelector('#results button').click(); document.querySelector('dialog').open"))
    #expect(try await js("document.querySelector('#close').click();const q=document.querySelector('#search');q.value='';q.dispatchEvent(new Event('input'));document.querySelector('#menu').click();document.querySelector('aside').hidden"))
    #expect(try await js("""
      (() => { const v=document.querySelector('#viewport'), world=document.querySelector('#world'), before=world.style.cssText;
        v.dispatchEvent(new WheelEvent('wheel',{ctrlKey:true,deltaY:-10,clientX:510,clientY:310,cancelable:true}));
        const zoomed=world.style.cssText;
        v.dispatchEvent(new WheelEvent('wheel',{deltaY:5.5,deltaX:7.2,cancelable:true}));
        return before!==zoomed && zoomed!==world.style.cssText; })()
      """))
    _ = try await web.evaluateJavaScript("document.querySelector('#menu').click();document.querySelectorAll('nav button')[1].click()")
    let centered = """
      (() => { const v=document.querySelector('#viewport').getBoundingClientRect(), b=document.querySelector('#g1').getBoundingClientRect();
        return Math.abs(v.x+v.width/2-b.x-b.width/2)<2 && Math.abs(v.y+v.height/2-b.y-b.height/2)<2; })()
      """
    for _ in 0..<40 {
      if try await js(centered) { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    let geometry = try await web.evaluateJavaScript("JSON.stringify([document.visibilityState,document.querySelector('#world').style.cssText,...['#viewport','#g1'].map(s=>document.querySelector(s).getBoundingClientRect().toJSON())])") as? String
    #expect(try await js(centered), "\(geometry ?? "")")

    if let output = ProcessInfo.processInfo.environment["ATLAS_V22_SHOTS"] {
      let image = try await web.takeSnapshot(configuration: nil)
      let data = try #require(image.tiffRepresentation)
      let rep = try #require(NSBitmapImageRep(data: data))
      #expect(rep.pixelsWide == Int(web.bounds.width * 2))
      try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: output)
        .appendingPathComponent("05-交互HTML画板渲染预览.png"))
    }
  }

  @Test func agentMarkdownSpecExportsCutGuardMermaidImagesMarksAndClipboard() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let coast = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/LivingAtlas/Art/world-cape.png")
    let md = """
      # 三项能力与去重 <!-- atlas:abilities -->
      ## 河豚浮风弹 <!-- atlas:puffer -->
      - [核心][已定稿] 上浮：按住鼓气成球在水中上浮。 <!-- atlas:float -->
      - [砍项] 水平冲刺：与手枪虾职责重叠，明确砍掉。 <!-- atlas:cut-dash -->
      ## 手枪虾破冲光火 <!-- atlas:shrimp -->
      - [联动] 后拳滑行：浮出水面后向后出拳推进。 <!-- atlas:slide -->
      - [待定][风险] 刺池出口：试玩时复测落点能见度。 <!-- atlas:risk-exit -->
      ~~~mermaid
      %% title: 刺池接力
      flowchart LR
        A[河豚上浮] --> B[切换手枪虾] --> C[后拳滑行]
      ~~~
      **能力边界对比**
      | 能力 | 移动方向 | 解锁 |
      | --- | --- | --- |
      | 河豚 | 垂直 | 水面出口 |
      | 手枪虾 | 水平 | 脆壳障碍 |
      # 世界观与地形 <!-- atlas:world -->
      海图师沿着退潮后浮现的石阶寻找失落的港图，完整段落必须保留不被拆碎。
      ![近岸地形草图](<\(coast.path)>)
      """.replacingOccurrences(of: "~~~", with: String(repeating: "\u{60}", count: 3))
    try f.authorize()
    _ = try f.call(["board","create","--title","鲸鱼体内探索 · 开发规格","--markdown","-","--apply"], input: md)
    let store = f.store.canvas(try f.store.activeCanvasID())
    let map = try store.atlasMap()
    let floatEntry = try #require(map.entries.first { $0.board?.sourceKey == "id/float" })
    let slideEntry = try #require(map.entries.first { $0.board?.sourceKey == "id/slide" })
    let riskEntry = try #require(map.entries.first { $0.board?.sourceKey == "id/risk-exit" })
    let (floatVer, slideVer): (String, String) = try store.canvasDatabase.read { db in
      let a = try String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [floatEntry.target]) ?? ""
      let b = try String.fetchOne(db, sql: "SELECT current_version_id FROM content_node WHERE id=?", arguments: [slideEntry.target]) ?? ""
      return (a, b)
    }
    try store.relate(.writing(id: floatEntry.target, version: floatVer), .writing(id: slideEntry.target, version: slideVer), as: .supports, reason: "上浮衔接后拳滑行")
    _ = try store.addBoardReviewMark(targetID: riskEntry.id, kind: .risk, note: "确认出口视觉提示")
    let approvedMark = try store.addBoardReviewMark(targetID: floatEntry.id, kind: .question, note: "是否允许空中二次充气")
    _ = try store.resolveBoardReviewMark(approvedMark, resolution: "落地前仅限一次")

    let exporter = try BoardShareExporter(store)
    let all = Set(exporter.plan.sections.map(\.id))
    let specURL = f.root.appendingPathComponent("示例Agent开发规格.md")
    let result = try exporter.markdown(to: specURL, selected: all)
    let content = try String(contentsOf: specURL, encoding: .utf8)

    #expect(result.regionCount == 2 && result.cutCount == 1 && result.pendingOrRiskCount == 1 && result.openReviewCount == 1)
    #expect(content.hasPrefix("---\n"))
    #expect(content.contains("cut_count: 1"))
    #expect(content.contains("## 已砍项（请勿实现）"))
    #expect(content.contains("水平冲刺"))
    #expect(content.contains("## 已定稿与核心约束"))
    #expect(content.contains("## 待定与风险项"))
    #expect(content.contains("## 会议评审记录"))
    #expect(content.contains("确认出口视觉提示"))
    #expect(content.contains("落地前仅限一次"))
    #expect(content.contains("```mermaid"))
    #expect(content.contains("| 河豚 | 垂直 | 水面出口 |"))
    #expect(content.contains("海图师沿着退潮后浮现的石阶寻找失落的港图"))
    #expect(content.contains("## 跨卡片连线关系"))
    #expect(content.contains("上浮衔接后拳滑行"))
    let assetsDir = try #require(result.assetsDir)
    #expect(result.exportedAssets.count == 1)
    #expect(FileManager.default.fileExists(atPath: URL(fileURLWithPath: assetsDir).appendingPathComponent(result.exportedAssets[0]).path))
    #expect(content.contains("./示例Agent开发规格_assets/\(result.exportedAssets[0])"))

    // Clipboard copy works cleanly
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    _ = try exporter.copyMarkdown(selected: all, to: pasteboard)
    let copiedText = try #require(pasteboard.string(forType: .string))
    #expect(copiedText.contains("## 已砍项（请勿实现）") && copiedText.contains("```mermaid"))

    // CLI export --format markdown works cleanly via AgentService
    let cliSpec = store.directory.appendingPathComponent("cli-spec.md")
    let cliReply = try f.call(["board","export","--format","markdown","--output",cliSpec.path])
    #expect(cliReply.fields?["format"] == .string("markdown"))
    #expect(cliReply.fields?["cut_count"]?.integer == 1)
    #expect(FileManager.default.fileExists(atPath: cliSpec.path))

    if let shots = ProcessInfo.processInfo.environment["ATLAS_V221_SHOTS"] {
      let outDir = URL(fileURLWithPath: shots)
      try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
      _ = try exporter.markdown(to: outDir.appendingPathComponent("示例Agent开发规格.md"), selected: all)

      let host = NSHostingView(rootView: BoardShareSheet(store: store, selectedRegions: [], viewport: .zero, zoom: 1)
        .environment(\.colorScheme, .light))
      let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 566, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host
      window.makeKeyAndOrderFront(nil)
      defer { window.orderOut(nil); window.contentView = nil; window.close() }
      for _ in 0..<12 {
        try await Task.sleep(for: .milliseconds(40))
      }
      let size = host.fittingSize
      window.setContentSize(size)
      host.frame = CGRect(origin: .zero, size: size)
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(80))
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      rep.size = host.bounds.size
      host.cacheDisplay(in: host.bounds, to: rep)
      try #require(rep.representation(using: .png, properties: [:])).write(to: outDir.appendingPathComponent("01-分享弹窗含Agent规格Markdown.png"), options: .atomic)
    }
  }

  @Test func htmlModernFidelityAndOpaque8BitPNGSnapshot() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = try seed(f, dense: true)
    // Add a yellow sticky note with tags and long body to verify note styling, inline header stamps & non-clipping min-height
    let note = try store.addBoardNote(at: CGPoint(x: 90, y: 90), body: "待定事项：核对**水下规则与呼吸解释**的交互边界。", exact: true)
    try store.editBoardCard(note, title: "水下规则与呼吸解释", body: "待定事项：核对**水下规则与呼吸解释**的交互边界。",
      tags: [.init("待定", .ochre), .init("核心", .slate)])

    let exporter = try BoardShareExporter(store)
    let all = Set(exporter.plan.sections.map(\.id))
    let htmlURL = f.root.appendingPathComponent("modern.html")
    try await exporter.html(to: htmlURL, selected: all)
    let html = try String(contentsOf: htmlURL, encoding: .utf8)

    // 1. Header inline stamps & min-height (no clipping footer / overflow:hidden truncation)
    #expect(html.contains("<div class=\"card-head\"><h3>"))
    #expect(html.contains("class=\"stamp\" style=\"--stamp:"))
    #expect(html.contains("min-height:"))
    #expect(!html.contains("<footer>"))

    // 2. Vertical same-column trunk lines instead of cross-card S-curves
    #expect(html.contains("class=\"trunk\""))

    // 3. Yellow sticky note card class preserved
    #expect(html.contains("class=\"card-note\""))
    #expect(html.contains("<strong>水下规则与呼吸解释</strong>"))

    // 4. Modern GPU transform zoom (no legacy world.style.zoom) & raster compression to JPEG for large opaque PNG
    #expect(html.contains("translate3d("))
    #expect(!html.contains("world.style.zoom"))
    #expect(html.contains("data:image/jpeg;base64,"))

    // 5. Offscreen snapshot PNG is opaque 8-bit RGB (no 16-bit RGBA bloat)
    let (pngData, _, _, _) = try await BoardSnapshotRenderer.render(store, width: 1600)
    let src = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
    let cg = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(cg.bitsPerComponent == 8)
    #expect(cg.alphaInfo == .none || cg.alphaInfo == .noneSkipLast || cg.alphaInfo == .noneSkipFirst)
    print("v25-B1 snapshot 1600w opaque 8-bit PNG size=\(pngData.count / 1024)KB bpc=\(cg.bitsPerComponent) bpp=\(cg.bitsPerPixel)")
  }

  @Test func allFormatsExportsCleanFolderAndFinderCompatibleZipArchive() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = try seed(f, dense: false)
    let exporter = try BoardShareExporter(store)
    let all = Set(exporter.plan.sections.map(\.id))

    // 1. Export as a single folder containing all 4 formats
    let folder = f.root.appendingPathComponent("全部格式交付", isDirectory: true)
    try await exporter.allFormats(to: folder, selected: all, asZip: false)
    let fm = FileManager.default
    #expect(fm.fileExists(atPath: folder.appendingPathComponent("Markdown/Markdown.md").path))
    #expect(fm.fileExists(atPath: folder.appendingPathComponent("全部格式交付.html").path))
    #expect(fm.fileExists(atPath: folder.appendingPathComponent("全部格式交付.pdf").path))
    let pngs = try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("PNG图集").path)
      .filter { $0.hasSuffix(".png") }
    #expect(!pngs.isEmpty)

    // 2. Export as a ZIP archive and verify clean extraction with all 4 formats intact
    let zipURL = f.root.appendingPathComponent("全部格式打包.zip")
    try await exporter.allFormats(to: zipURL, selected: all, asZip: true)
    #expect(fm.fileExists(atPath: zipURL.path))
    let extracted = f.root.appendingPathComponent("unzipped", isDirectory: true)
    try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzip.arguments = ["-x", "-k", zipURL.path, extracted.path]
    try unzip.run()
    unzip.waitUntilExit()
    #expect(unzip.terminationStatus == 0)
    let inner = extracted.appendingPathComponent("全部格式打包", isDirectory: true)
    #expect(fm.fileExists(atPath: inner.appendingPathComponent("Markdown/Markdown.md").path))
    #expect(fm.fileExists(atPath: inner.appendingPathComponent("全部格式打包.html").path))
    #expect(fm.fileExists(atPath: inner.appendingPathComponent("全部格式打包.pdf").path))
    let zippedPNGs = try fm.contentsOfDirectory(atPath: inner.appendingPathComponent("PNG图集").path)
      .filter { $0.hasSuffix(".png") }
    #expect(zippedPNGs.count == pngs.count)
  }
}
