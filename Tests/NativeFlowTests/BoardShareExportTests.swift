import AppKit
import PDFKit
import SwiftUI
import Testing
import WebKit

@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct BoardShareExportTests {
  typealias Fixture = BoardOfficeTests.Fixture

  private func seed(_ f: Fixture, dense: Bool, throughCLI: Bool = true) throws -> AtlasStore {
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
    let artwork = throughCLI ? """
      ~~~mermaid
      flowchart LR
        A[观潮] --> B[辨向] --> C[归港]
      ~~~
      """ : "![沿岸航路](<\(coast.path)>)"
    let markdown = """
      # 潮汐与航路
      - 港湾目标：在落潮前找到通往灯塔的第一条航路。
      \(artwork)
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
    let title = "潮汐海岸 · 航线手册"
    if throughCLI {
      try f.authorize()
      _ = try f.call(["board","create","--title",title,"--markdown","-","--apply"], input: markdown)
      return f.store.canvas(try f.store.activeCanvasID())
    }
    let store = f.store
    let image = try BoardImage.decode(Data(contentsOf: coast), extensionHint: "png")
    let asset = try store.stageAsset(image.bytes, mime: image.mime)
    let source = try store.canvasDatabase.write { db in
      try AtlasStore.createAgentBoardSource(markdown, title: title, db: db, images: [coast.path: asset])
    }
    let structure = try BoardDocumentParser.parse(source, moduleHeadingLevel: 1)
    let plan = try store.planBoard(source: source, structure: structure)
    try store.applyBoard(plan, selected: Set(plan.changes.filter(\.selectedByDefault).map(\.id)), at: .zero)
    return store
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
    #expect(pages.count == 7 && pages[0].name == "00-\(AtlasL10n.Share.overview)")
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
    #expect(other.title == AtlasL10n.Share.other && other.tiles.flatMap(\.entries).map(\.id) == [note.id])
    let only = updated.plan.pages([other.id])
    #expect(only.count == 2 && only[1].name == "01-\(AtlasL10n.Share.other)")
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

  private func inspectWeb(_ url: URL, groupCount: Int, cards: Int,
                          additionalChecks: ((WKWebView) async throws -> Void)? = nil) async throws {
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
    try await additionalChecks?(web)
  }

  private func taggedNote(_ store: AtlasStore, at x: CGFloat, y: CGFloat = -640, title: String, body: String, tag: String) throws -> MapEntry {
    let entry = try store.addBoardNote(at: CGPoint(x: x, y: y), body: body, exact: true)
    try store.editBoardCard(entry, title: title, body: body, tags: [.init(tag, .ochre)])
    return entry
  }

  private func loadOfflineReader(_ html: String, width: CGFloat = 390) async throws -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 600), configuration: configuration)
    web.loadHTMLString(html, baseURL: nil)
    for _ in 0..<100 {
      if !web.isLoading { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(!web.isLoading, "WebKit did not finish loading the offline export")
    return web
  }

  @Test func offlineReaderBackToTopStaysClearOfPager() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let longBody = String(repeating: "A tide gauge records the changing water level.\n\n", count: 65)
    let gauge = try taggedNote(f.store, at: 0, title: "Tide gauge", body: longBody, tag: "待定")
    _ = try f.store.createMapRegion(title: "Harbor", frame: CGRect(x: -20, y: -680, width: 420, height: 500), placementIDs: [gauge.id])
    _ = try taggedNote(f.store, at: 800, title: "Sounding", body: "A short entry.", tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(!html.contains("innerHTML"))
    let web = try await loadOfflineReader(html)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    try #require(try await js("""
      const el = selector => document.querySelector(selector);
      const reader = el('#card-reader'), topButton = el('#reader-top'), next = el('#reader-next');
      const open = () => [...document.querySelectorAll('article')].find(card =>
        card.querySelector('h3').textContent === 'Tide gauge').click();
      const scroll = top => {
        reader.scrollTop = top;
        reader.dispatchEvent(new Event('scroll'));
      };
      const key = (value, options = {}, target = document.activeElement) => {
        const event = new KeyboardEvent('keydown', {key:value, bubbles:true, cancelable:true, ...options});
        if (options.keyCode) Object.defineProperty(event, 'keyCode', {value:options.keyCode});
        return target.dispatchEvent(event);
      };
      open();
      reader.open && reader.scrollTop === 0 && topButton.hidden && topButton.type === 'button' &&
        reader.contains(topButton) && topButton.title !== '' && topButton.title === topButton.getAttribute('aria-label') &&
        topButton.getAttribute('aria-keyshortcuts') === 'T' && !next.disabled
      """))
    #expect(try await js("""
      const scrollHeight = reader.scrollHeight;
      scroll(479);
      reader.scrollTop === 479 && topButton.hidden && topButton.offsetHeight === 0
      """))
    #expect(try await js("""
      const insideReader = () => {
        const button = topButton.getBoundingClientRect(), dialog = reader.getBoundingClientRect();
        return button.top >= dialog.top && button.bottom <= dialog.bottom && button.right <= dialog.right;
      };
      scroll(480);
      reader.scrollTop === 480 && !topButton.hidden && reader.scrollHeight === scrollHeight &&
        topButton.offsetWidth === 44 && topButton.offsetHeight === 44 && insideReader()
      """))
    #expect(try await js("""
      scroll(reader.scrollHeight);
      insideReader() && !topButton.hidden &&
        next.getBoundingClientRect().right < topButton.getBoundingClientRect().left
      """))
    let scrolled = try await web.callAsyncJavaScript("""
      const match = window.matchMedia.bind(window), scrollTo = reader.scrollTo.bind(reader);
      let request;
      reader.scrollTo = options => { request = options; scrollTo(options); };
      for (const reduce of [true, false]) {
        window.matchMedia = query => query === '(prefers-reduced-motion: reduce)' ? {matches:reduce} : match(query);
        for (const start of [160, 520, 600]) {
          scroll(start);
          request = null;
          if (reader.scrollTop !== start || topButton.hidden !== (start < 480)) return false;
          if (start === 600) topButton.click();
          else if (key(start < 480 ? 't' : 'T')) return false;
          if (request?.top !== 0 || request.behavior !== (reduce ? 'instant' : 'smooth')) return false;
          for (let i = 0; i < 50 && (reader.scrollTop !== 0 || !topButton.hidden); i++) {
            await new Promise(resolve => setTimeout(resolve, 20));
          }
          if (reader.scrollTop !== 0 || !topButton.hidden) return false;
        }
      }
      window.matchMedia = match;
      reader.scrollTo = scrollTo;
      return true;
      """, arguments: [:], in: nil, contentWorld: .page)
    #expect(scrolled as? Bool == true)
    #expect(try await js("""
      (() => {
        let calls = 0;
        const scrollTo = reader.scrollTo;
        reader.scrollTo = () => { calls++; };
        scroll(250);
        const modifiers = ['ctrlKey', 'metaKey', 'altKey', 'shiftKey'];
        const ignored = modifiers.every(mod => key('T', {[mod]:true}, reader)) &&
          key('t', {isComposing:true}, reader) && key('t', {keyCode:229}, reader);
        const editing = ['input', 'textarea', 'select', 'div'].every(tag => {
          const field = document.createElement(tag);
          if (tag === 'div') field.contentEditable = 'true';
          if (tag === 'select') field.add(new Option('Sample'));
          reader.append(field);
          field.focus({preventScroll:true});
          const safe = document.activeElement === field && key('t') && key('t', {}, document);
          field.remove();
          return safe;
        });
        const overlay = document.createElement('dialog');
        document.body.append(overlay);
        overlay.showModal();
        const covered = key('t', {}, overlay);
        overlay.close(); overlay.remove();
        const untouched = reader.scrollTop === 250;
        reader.close();
        const closed = key('t', {}, document);
        reader.scrollTo = scrollTo;
        open();
        return ignored && editing && covered && untouched && closed && calls === 0;
      })()
      """))
    #expect(try await js("""
      scroll(600); next.click();
      reader.scrollTop === 0 && topButton.hidden && el('#reader-title').textContent === 'Sounding'
      """))
    let closed = try await web.callAsyncJavaScript("""
      el('#reader-prev').click();
      scroll(600);
      if (topButton.hidden) return false;
      const closed = new Promise(resolve => reader.addEventListener('close', resolve, {once:true}));
      el('#close').click();
      await closed;
      return !reader.open && topButton.hidden;
      """, arguments: [:], in: nil, contentWorld: .page)
    #expect(closed as? Bool == true)
    try #require(try await js("open(); scroll(600); !topButton.hidden && getComputedStyle(topButton).display !== 'none'"))
    web.mediaType = "print"
    #expect(try await js("matchMedia('print').matches && getComputedStyle(topButton).display === 'none'"))
  }

  @Test func offlineZoomReadoutIsAnAccessibleClickAndKeyboardToggle() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    _ = try taggedNote(f.store, at: 0, title: "Tide gauge", body: "Record the gauge height.", tag: "待定")
    _ = try taggedNote(f.store, at: 1200, title: "Sounding", body: "Record the channel depth.", tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(CoreL10n.ShareReader.toggleZoom(language: "en") == "Toggle 100% and fit")
    #expect(CoreL10n.ShareReader.toggleZoom(language: "zh-Hans") == "切换 100% 与全图")

    let web = try await loadOfflineReader(html)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    try #require(try await js("""
      const readout = document.querySelector('output'), viewport = document.querySelector('#viewport');
      const world = document.querySelector('#world'), fit = document.querySelector('#fit');
      const english = document.documentElement.lang.startsWith('en');
      const label = english ? 'Toggle 100% and fit' : '切换 100% 与全图';
      const fitLabel = english ? 'Fit' : '全图';
      const bounds = readout.getBoundingClientRect(), style = getComputedStyle(readout);
      readout.getAttribute('role') === 'button' && readout.getAttribute('tabindex') === '0' &&
        readout.title === label && readout.getAttribute('aria-label') === label &&
        matchMedia('(max-width:640px)').matches && bounds.width >= 44 && bounds.height >= 44 &&
        style.cursor === 'pointer' && style.alignItems === 'center' && style.justifyContent === 'center' &&
        document.elementFromPoint(bounds.left + bounds.width/2, bounds.top + bounds.height/2) === readout
      """))
    #expect(try await js("""
      const nativeMatch = window.matchMedia.bind(window);
      window.matchMedia = query => query === '(prefers-reduced-motion: reduce)' ? {matches:true} : nativeMatch(query);
      const matrix = () => new DOMMatrix(getComputedStyle(world).transform);
      const key = value => readout.dispatchEvent(new KeyboardEvent('keydown', {key:value, bubbles:true, cancelable:true}));
      const at100 = () => readout.textContent === '100%' && matrix().a === 1;
      const atFit = () => readout.textContent === fitLabel && world.style.transform === fitTransform;
      fit.click();
      const fitTransform = world.style.transform, fitted = matrix();
      const center = m => [(viewport.clientWidth / 2 - m.e) / m.a, (viewport.clientHeight / 2 - m.f) / m.d];
      const before = center(fitted);
      readout.click();
      const actual = at100() && center(matrix()).every((value, i) => Math.abs(value - before[i]) < 0.01);
      readout.click();
      const clickFitted = atFit();
      readout.focus();
      fitted.a < 1 && actual && clickFitted && document.activeElement === readout &&
        !key('Enter') && at100() && !key('Enter') && atFit() &&
        !key(' ') && at100() && !key(' ') && atFit()
      """))
    #expect(try await js("""
      world.style.setProperty('--board-width', '80px');
      world.style.setProperty('--board-height', '80px');
      fit.click();
      const fitAt100 = readout.textContent === fitLabel && matrix().a === 1;
      readout.click();
      const reset = at100();
      readout.click();
      fitAt100 && reset && readout.textContent === fitLabel && matrix().a === 1
      """))
    web.mediaType = "print"
    #expect(try await js("matchMedia('print').matches && getComputedStyle(readout).display === 'none'"))
  }

  @Test func offlineShortcutsReferenceOpensClosesAndStaysOutOfPrint() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    _ = try taggedNote(f.store, at: 0, title: "Tide gauge", body: "Coastal observations", tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(!html.contains("innerHTML"))
    let web = try await loadOfflineReader(html, width: 1200)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    try #require(try await js("""
      const el = selector => document.querySelector(selector);
      const help = el('#shortcuts-help'), button = el('#shortcuts-btn'), theme = el('#theme-toggle');
      const close = el('#shortcuts-close'), title = el('#shortcuts-title');
      const key = (key, mods = {}, target = document.activeElement) => target.dispatchEvent(
        new KeyboardEvent('keydown', {key, ...mods, bubbles:true, cancelable:true}));
      const rows = [...help.querySelectorAll('dl > div')];
      const labels = document.documentElement.lang.startsWith('en') ?
        ['Search cards','Fit board','Actual size (100%)','Zoom in / out','Frame matches','Clear filters',
         'Previous / next card','Locate on board','Back to top','Shortcuts'] :
        ['搜索卡片','查看全图','实际大小（100%）','放大／缩小','居中匹配','清除筛选',
         '上一张／下一张','定位到画板','回到顶部','快捷键'];
      const keys = ['/', '0', '1', '+-', 'F', 'R', '[]', 'G', 'T', '?'];
      const size = (el, n) => el.offsetWidth === n && el.offsetHeight === n;
      !help.open && button.type === 'button' && button.getAttribute('aria-keyshortcuts') === '?' &&
        button.title === title.textContent && button.getAttribute('aria-label') === title.textContent &&
        help.getAttribute('aria-labelledby') === title.id && theme.nextElementSibling === button &&
        button.parentElement.matches('.sidebar-head > .sidebar-tools') &&
        getComputedStyle(button.parentElement).gap === '6px' && size(button, 29) && size(theme, 29) &&
        rows.length === keys.length && rows.every((row, i) => row.querySelector('dd').textContent === labels[i] &&
          [...row.querySelectorAll('kbd')].map(chip => chip.textContent).join('') === keys[i])
      """))
    #expect(try await js("""
      button.focus();
      button.click();
      const opened = help.open && document.activeElement === close && help.offsetWidth === 460;
      close.click();
      opened && !help.open && document.activeElement === button
      """))
    #expect(try await js("""
      !key('?', {shiftKey:true}) && help.open &&
        !key('?', {shiftKey:true, repeat:true}) && help.open &&
        !key('?', {shiftKey:true}) && !help.open &&
        !key('?') && help.open && !key('Escape') && !help.open
      """))
    #expect(try await js("""
      button.click();
      const rect = help.getBoundingClientRect();
      help.dispatchEvent(new MouseEvent('click', {bubbles:true, clientX:rect.left+2, clientY:rect.top+2}));
      const stillOpen = help.open;
      help.dispatchEvent(new MouseEvent('click', {bubbles:true, clientX:0, clientY:0}));
      stillOpen && !help.open
      """))
    #expect(try await js("""
      const field = el('#search');
      field.focus();
      const typing = key('?') && key('?', {}, document) && !help.open;
      field.blur();
      typing && ['ctrlKey','altKey','metaKey','isComposing'].every(mod => key('?', {[mod]:true})) && !help.open
      """))
    #expect(try await js("""
      const reader = el('#card-reader');
      el('article').click();
      const openedFromReader = reader.open && !key('?') && help.open;
      const closedHelp = !key('Escape') && !help.open && reader.open;
      el('#close').click();
      openedFromReader && closedHelp && !reader.open
      """))
    web.frame.size.width = 390
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await js("""
      button.click();
      size(button, 44) && size(theme, 44) && size(close, 44) && help.offsetWidth <= 390 * .92 + 1
      """))
    web.mediaType = "print"
    #expect(try await js("""
      matchMedia('print').matches && [button, help].every(element => getComputedStyle(element).display === 'none')
      """))
  }

  @Test func offlineSpotlightFramesOnlyMatchingCards() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    _ = try taggedNote(f.store, at: 0, title: "Tide gauge", body: "Coastal observations", tag: "待定")
    _ = try taggedNote(f.store, at: 1000, title: "Tide chart", body: "Chart legend", tag: "风险")
    _ = try taggedNote(f.store, at: 2600, title: "Weather log", body: "Wind observations", tag: "风险")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    let web = try await loadOfflineReader(html, width: 1200)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    try #require(try await js("""
      const el = selector => document.querySelector(selector);
      const button = el('#frame-matches'), field = el('#search'), fit = el('#fit');
      const viewport = el('#viewport'), world = el('#world'), fitLeft = fit.getBoundingClientRect().left;
      const cards = [...world.querySelectorAll('article')];
      const search = query => { field.value = query; field.dispatchEvent(new Event('input')); };
      const status = name => el('#status-filters [data-filter="' + name + '"]').click();
      const matches = () => cards.filter(card => !card.matches('.status-dim,.search-dim'));
      const frameVisible = () => !button.hidden && getComputedStyle(button).visibility === 'visible';
      const key = (key, mods = {}) => document.dispatchEvent(
        new KeyboardEvent('keydown', {key, ...mods, bubbles:true, cancelable:true}));
      const camera = () => world.style.transform;
      const match = window.matchMedia.bind(window);
      window.matchMedia = query => query === '(prefers-reduced-motion: reduce)' ? {matches:true} : match(query);
      button.hidden && getComputedStyle(button).visibility === 'hidden' &&
        button.getAttribute('aria-keyshortcuts') === 'F' &&
        button.type === 'button' && button.textContent.trim().length > 0 && matches().length === 3
      """))
    #expect(try await js("""
      const hiddenShortcut = shortcut => {
        const before = camera();
        return button.hidden && key(shortcut) && camera() === before;
      };
      search('   '); hiddenShortcut('f')
      """))
    #expect(try await js("search('unlisted passage'); matches().length === 0 && hiddenShortcut('F')"))
    #expect(try await js("""
      status('pending');
      const noSearchMatches = button.hidden && matches().length === 0;
      search('Tide chart');
      const disjointFilters = button.hidden && matches().length === 0;
      search('');
      noSearchMatches && disjointFilters && frameVisible() && matches().length === 1
      """))
    #expect(try await js("""
      const pendingCard = matches()[0], pendingStatus = pendingCard.dataset.status;
      pendingCard.dataset.status = '';
      status('pending');
      const noStatusMatches = button.hidden && matches().length === 0;
      pendingCard.dataset.status = pendingStatus;
      status('pending');
      noStatusMatches && frameVisible() && fit.getBoundingClientRect().left === fitLeft
      """))
    #expect(try await js("""
      const framed = (count, capped, shortcut) => {
        const hits = matches();
        if (!frameVisible() || hits.length !== count) return false;
        if (shortcut) {
          if (key(shortcut)) return false;
        } else button.click();
        const v = viewport.getBoundingClientRect(), boxes = hits.map(card => card.getBoundingClientRect());
        const left = Math.min(...boxes.map(box => box.left)), right = Math.max(...boxes.map(box => box.right));
        const top = Math.min(...boxes.map(box => box.top)), bottom = Math.max(...boxes.map(box => box.bottom));
        const scale = new DOMMatrix(getComputedStyle(world).transform).a;
        return Math.abs((left + right) / 2 - (v.left + v.right) / 2) < 2 &&
          Math.abs((top + bottom) / 2 - (v.top + v.bottom) / 2) < 2 &&
          left >= v.left + 46 && right <= v.right - 46 && top >= v.top + 46 && bottom <= v.bottom - 46 &&
          scale > 0 && (capped ? scale === 1 : scale < 1) &&
          el('output').textContent === Math.round(scale * 100) + '%';
      };
      framed(1, true)
      """))
    #expect(try await js("""
      status('all');
      const unfiltered = button.hidden;
      search('Tide');
      unfiltered && framed(2, false, 'f') && fit.getBoundingClientRect().left === fitLeft
      """))
    #expect(try await js("status('risk'); framed(1, true, 'F') && matches()[0].querySelector('h3').textContent === 'Tide chart'"))
    web.frame.size.width = 390
    try await Task.sleep(for: .milliseconds(50))
    #expect(try await js("frameVisible() && button.offsetWidth >= 44 && button.offsetHeight >= 44"))
    web.mediaType = "print"
    #expect(try await js("match('print').matches && getComputedStyle(button).display === 'none'"))
  }

  @Test func offlineClearFiltersShortcutRestoresTheBoardAndRespectsKeyboardGuards() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    _ = try taggedNote(f.store, at: 0, title: "Tide gauge", body: "Coastal observations", tag: "待定")
    _ = try taggedNote(f.store, at: 800, title: "Tide chart", body: "Chart legend", tag: "风险")
    _ = try taggedNote(f.store, at: 1600, title: "Weather log", body: "Wind observations", tag: "风险")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    let web = try await loadOfflineReader(html)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
    try #require(try await js("""
      const el = selector => document.querySelector(selector);
      const search = el('#search'), results = el('#results'), frame = el('#frame-matches');
      const status = name => el('#status-filters [data-filter="' + name + '"]');
      const setSearch = value => { search.value = value; search.dispatchEvent(new Event('input')); };
      const key = (key, {keyCode, ...mods} = {}, target = document.activeElement) => {
        const event = new KeyboardEvent('keydown', {key, ...mods, bubbles:true, cancelable:true});
        if (keyCode) Object.defineProperty(event, 'keyCode', {value:keyCode});
        return target.dispatchEvent(event);
      };
      const reset = () => status('all').matches('[aria-pressed="true"]') &&
        el('#status-count').textContent === status('all').dataset.matchLabel &&
        search.value === '' && !results.childElementCount && frame.hidden && !el('aside nav').hidden &&
        !el('article.status-dim,article.status-match,article.search-dim,article.search-match');
      const active = () => status('risk').matches('[aria-pressed="true"]') && search.value === 'Tide' &&
        results.childElementCount === 1 && !frame.hidden && el('article.status-dim') && el('article.search-dim');
      const initiallyClear = reset() && key('r') && key('R');
      setSearch('  ');
      const whitespaceIgnored = key('r') && search.value === '  ';
      status('risk').click(); setSearch('Tide');
      initiallyClear && whitespaceIgnored && Boolean(active())
      """))
    #expect(try await js("""
      const ignored = (mods, target) => key('f', mods, target) && key('r', mods, target) && Boolean(active());
      ['ctrlKey','altKey','metaKey','shiftKey','isComposing'].every(mod => ignored({[mod]:true})) &&
        ignored({keyCode:229})
      """))
    #expect(try await js("""
      const fields = [search, ...['textarea','select','div'].map(tag => document.createElement(tag))];
      fields[3].contentEditable = 'true';
      fields.slice(1).forEach(field => document.body.append(field));
      fields[2].append(new Option('Option', 'value'));
      const typing = fields.every(field => {
        field.focus();
        const guarded = document.activeElement === field && ignored({}, field) && ignored({}, document);
        field.blur();
        return guarded;
      });
      fields.slice(1).forEach(field => field.remove());
      typing
      """))
    #expect(try await js("""
      el('#shortcuts-btn').click();
      const help = ignored({});
      el('#shortcuts-close').click();
      el('#results button').click();
      const reader = el('#card-reader').open && ignored({});
      el('#close').click();
      const other = document.createElement('dialog'); document.body.append(other); other.showModal();
      const otherModal = ignored({});
      other.close(); other.remove();
      help && reader && otherModal && Boolean(active())
      """))
    #expect(try await js("""
      !key('R') && reset() && key('r') && key('F') && reset()
      """))
    #expect(try await js("""
      status('risk').click();
      const statusOnly = !key('r') && reset();
      setSearch('unknown');
      const searchOnly = frame.hidden && !key('r') && reset();
      statusOnly && searchOnly
      """))
  }


  @Test func offlineReaderPagingAndHeadingJumps() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let long = try taggedNote(f.store, at: 0, title: "Tide log", body: """
      # First
      ## **Second** <map>
      \(String(repeating: "Field observation\n", count: 50))
      ### First
      \(String(repeating: "End of entry\n", count: 20))
      """, tag: "待定")
    _ = try f.store.createMapRegion(title: "Coast & Inlets", frame: CGRect(x: -20, y: -680, width: 400, height: 500), placementIDs: [long.id])
    _ = try taggedNote(f.store, at: 500, title: "Soundings", body: "Tide record", tag: "风险")
    _ = try taggedNote(f.store, at: 1000, title: "Weather", body: "Rain record", tag: "待定")
    _ = try taggedNote(f.store, at: 1500, title: "Tide table", body: """
      ## One
      ###
      ~~~text
      # Sample
      ~~~
      ### Two
      """, tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(!html.contains("innerHTML"))
    let printStart = try #require(html.range(of: "@media print {")?.upperBound)
    let printEnd = try #require(html[printStart...].range(of: "</style>")?.lowerBound)
    for id in [".reader-toolbar", "#reader-locate", "#reader-pager", "#reader-toc", "#reader-reading-meta", ".code-block-header", ".code-copy-btn"] {
      #expect(html[printStart..<printEnd].range(of: id + #"[^{}]*\{display:none"#, options: .regularExpression) != nil)
    }

    let web = try await loadOfflineReader(html)
    func js(_ script: String) async throws -> Bool {
      try await web.evaluateJavaScript(script) as? Bool == true
    }
    try #require(try await js("""
      const el = s => document.querySelector(s), dialog = el('#card-reader'), toc = el('#reader-toc');
      const pager = el('#reader-pager'), prev = el('#reader-prev'), next = el('#reader-next');
      const position = () => el('#reader-position').textContent, title = () => el('#reader-title').textContent;
      const key = (k, target = document.activeElement) => target.dispatchEvent(
        new KeyboardEvent('keydown', {key:k, bubbles:true, cancelable:true}));
      const search = text => { el('#search').value = text; el('#search').dispatchEvent(new Event('input')); };
      el('[data-filter="pending"]').click(); search('tide'); el('#results button').click();
      dialog.open && title() === 'Tide log' && position() === '1 / 2 · Coast & Inlets'
      """))
    #expect(try await js("""
      const english = document.documentElement.lang.startsWith('en');
      prev.textContent === (english ? '← Prev' : '← 上一张') && next.textContent === (english ? 'Next →' : '下一张 →') &&
      prev.disabled && !next.disabled && !pager.hidden && getComputedStyle(pager).display === 'grid' &&
      getComputedStyle(el('#reader-position')).fontVariantNumeric === 'tabular-nums' && next.offsetHeight >= 44
      """))
    #expect(try await js("""
      const pills = [...toc.querySelectorAll('button.reader-toc-pill')];
      !toc.hidden && pills.map(b => b.textContent).join('|') === 'First|Second <map>|First' &&
      !pills.some(b => b.childElementCount) && !el('#reader-body map')
      """))
    // TOC jumps are immediate in either motion mode and scroll only the reader.
    #expect(try await js("""
      const originalScroll = dialog.scrollTo, originalMatch = window.matchMedia;
      let behavior, reduced = false;
      window.matchMedia = q => q.includes('reduced-motion') ? {matches:reduced} : originalMatch.call(window,q);
      dialog.scrollTo = function(options) {
        behavior = options.behavior; originalScroll.call(this, options);
      };
      pills[1].click(); behavior === 'instant' && pills[1].getAttribute('aria-current') === 'location'
      """))
    #expect(try await js("""
      reduced = true; pills[2].click();
      dialog.scrollTo = originalScroll; window.matchMedia = originalMatch;
      const target = el('#reader-body h3');
      behavior === 'instant' && dialog.scrollTop > 0 &&
      target.getBoundingClientRect().top < dialog.getBoundingClientRect().bottom &&
      toc.querySelectorAll('[aria-current]').length === 1 && pills[2].getAttribute('aria-current') === 'location'
      """))
    #expect(try await js("""
      next.click(); position() === '2 / 2' && title() === 'Tide table' && next.disabled && !prev.disabled &&
      dialog.scrollTop === 0 && toc.hidden && !toc.childElementCount && !toc.offsetHeight
      """))
    #expect(try await js("key(']'); prev.click(); key('['); title() === 'Tide log' && prev.disabled"))
    #expect(try await js("key(']'); title() === 'Tide table' && next.disabled"))
    #expect(try await js("key('['); title() === 'Tide log' && prev.disabled"))
    #expect(try await js("""
      ['input','textarea'].every(tag => {
        const field = document.createElement(tag); dialog.append(field); field.focus();
        const ignored = key(']') && key('g'); field.remove(); return ignored && title() === 'Tide log';
      })
      """))
    #expect(try await js("""
      const gallery = document.createElement('dialog'); document.body.append(gallery); gallery.showModal();
      const ignored = key(']') && key('G'); gallery.close(); gallery.remove(); ignored && title() === 'Tide log'
      """))
    #expect(try await js("search('tide log'); pager.hidden && !pager.offsetHeight && key(']') && title() === 'Tide log'"))
    #expect(try await js("search('no matches'); pager.hidden && !pager.offsetHeight && key(']') && title() === 'Tide log'"))
    #expect(try await js("""
      dialog.close(); search('tide');
      const articles = [...document.querySelectorAll('article')], dim = el('article.status-dim');
      dim.click();
      const index = articles.indexOf(dim);
      position() === (index + 1) + ' / 4' && !pager.hidden
      """))
    #expect(try await js("prev.click(); title() === articles[index-1].querySelector('.card-head h3').textContent"))
    #expect(try await js("""
      const locate = el('.reader-toolbar #reader-locate'), close = el('.reader-toolbar #close');
      locate.textContent === (english ? 'Locate on board' : '定位到画板') && locate.nextElementSibling === close &&
      locate.getAttribute('aria-keyshortcuts') === 'G' && [locate,close].every(b => b.offsetHeight >= 44 && b.offsetWidth >= 44)
      """))
    #expect(try await js("""
      const current = el('article.active');
      const modifiersIgnored = ['ctrlKey','altKey','metaKey'].every(mod =>
        locate.dispatchEvent(new KeyboardEvent('keydown', {key:'g', [mod]:true, bubbles:true, cancelable:true})));
      modifiersIgnored && dialog.open
      """))
    #expect(try await js("""
      window.matchMedia = q => q.includes('reduced-motion') ? {matches:true} : originalMatch.call(window,q);
      locate.click();
      const centered = card => {
        const rect = card.getBoundingClientRect(), view = el('#viewport').getBoundingClientRect();
        return Math.abs(rect.left + rect.width/2 - view.left - view.width/2) < 2 &&
               Math.abs(rect.top + rect.height/2 - view.top - view.height/2) < 2;
      };
      !dialog.open && document.activeElement === current && centered(current)
      """))
    #expect(try await js("""
      search('tide log');
      const solo = el('article.search-match');
      ['g','G'].every(k => {
        solo.click();
        return dialog.open && pager.hidden && !key(k) && !dialog.open && document.activeElement === solo && centered(solo);
      })
      """))
    #expect(try await js("window.matchMedia = originalMatch; key('g') && key(']') && !dialog.open"))
  }

  @Test func offlineReaderTracksHeadingsAndKeepsClampedTOCJumpSelected() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let text = String(repeating: "Record the tide and compare it with the previous survey.\n\n", count: 24)
    let coastal = try taggedNote(f.store, at: 0, title: "Coastal survey", body: """
      # Survey overview

      \(text)## Comparing morning and evening measurements across the entire estuary

      \(text)## Notes on the depth readings at the outer station

      ### Final observations from the coastline
      """, tag: "待定")
    _ = try f.store.createMapRegion(title: "Estuary", frame: CGRect(x: -20, y: -680, width: 420, height: 500), placementIDs: [coastal.id])
    _ = try taggedNote(f.store, at: 800, title: "Inland survey", body: "# Overview\n\n## Log\n\n### Notes", tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(!html.contains("inner" + "HTML"))
    let web = try await loadOfflineReader(html)
    func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }

    try #require(try await js("""
      const el = s => document.querySelector(s), reader = el('#card-reader'), toc = el('#reader-toc');
      const open = title => [...document.querySelectorAll('article')].find(card =>
        card.querySelector('.card-head h3').textContent === title).click();
      const buttons = () => [...toc.querySelectorAll('button.reader-toc-pill')];
      const active = index => {
        const current = toc.querySelectorAll('[aria-current="location"]');
        return current.length === 1 && current[0] === buttons()[index];
      };
      const matchMediaBeforeTOCTest = window.matchMedia.bind(window);
      window.matchMedia = q => q.includes('reduced-motion') ? {matches:true} : matchMediaBeforeTOCTest(q);
      const scroll = top => {
        reader.scrollTo({top, behavior:'instant'});
        reader.dispatchEvent(new Event('scroll'));
      };
      const coords = heading => reader.scrollTop + heading.getBoundingClientRect().top - reader.getBoundingClientRect().top;
      open('Coastal survey');
      const headings = [...el('#reader-body').querySelectorAll('h1, h2, h3')];
      reader.open && !toc.hidden && buttons().length === 4 && reader.scrollTop === 0 && active(0)
      """))
    #expect(try await js("""
      const secondTop = coords(headings[1]);
      scroll(8);
      const nearTop = active(0);
      scroll(Math.floor(secondTop - 58));
      const beforeThreshold = active(0);
      scroll(Math.ceil(secondTop - 55));
      const expectedTop = reader.scrollTop, pill = buttons()[1].getBoundingClientRect(), strip = toc.getBoundingClientRect();
      const observer = new MutationObserver(() => {});
      observer.observe(toc, {subtree:true, attributes:true, attributeFilter:['aria-current']});
      reader.dispatchEvent(new Event('scroll'));
      const stable = observer.takeRecords().length === 0;
      observer.disconnect();
      nearTop && beforeThreshold && active(1) && stable && Math.abs(reader.scrollTop - (secondTop - 55)) <= 2 &&
        reader.scrollTop === expectedTop && toc.scrollLeft > 0 && pill.left >= strip.left - 1 && pill.right <= strip.right + 1
      """))
    #expect(try await js("""
      const bottom = reader.scrollHeight - reader.clientHeight;
      const wouldScrollPastBottom = coords(headings[3]) - 56 > bottom;
      buttons()[3].click();
      const clampedTop = reader.scrollTop;
      reader.dispatchEvent(new Event('scroll'));
      wouldScrollPastBottom && Math.abs(clampedTop - bottom) <= 1 && active(3)
      """))
    #expect(try await js("active(3) && reader.scrollTop === clampedTop"))
    #expect(try await js("scroll(clampedTop - 12); active(1) && reader.scrollTop < clampedTop"))
    #expect(try await js("""
      buttons()[3].click();
      const t = new KeyboardEvent('keydown', {key:'T', bubbles:true, cancelable:true});
      const handled = !reader.dispatchEvent(t);
      handled && reader.scrollTop === 0 && active(0)
      """))
    #expect(try await js("""
      buttons()[3].click();
      reader.dispatchEvent(new Event('scroll'));
      const topButton = el('#reader-top');
      const visible = !topButton.hidden;
      topButton.click();
      visible && reader.scrollTop === 0 && active(0)
      """))
    #expect(try await js("""
      buttons()[3].click();
      el('#reader-next').click();
      el('#reader-title').textContent === 'Inland survey' && reader.scrollTop === 0 && active(0) && toc.scrollLeft === 0
      """))
    let closed = try await web.callAsyncJavaScript("""
      await new Promise(resolve => {
        reader.addEventListener('close', resolve, {once:true});
        reader.close();
      });
      return toc.hidden && !toc.childElementCount;
      """, arguments: [:], in: nil, contentWorld: .page)
    #expect(closed as? Bool == true)
    #expect(try await js("open('Coastal survey'); reader.scrollTop === 0 && active(0)"))
  }

  @Test func offlineReaderFencedCodeExport() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let markdown = """
      ## Samples
      ````text
        <tag> & **literal**
      ```
      ````
      ~~~
      # code, not a heading
      """
    _ = try taggedNote(store, at: 0, title: "Field scripts", body: markdown, tag: "待定")
    let exporter = try BoardShareExporter(store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    let start = try #require(html.range(of: "<article ")?.lowerBound)
    let end = try #require(html[start...].range(of: "</article>")?.upperBound)
    let card = html[start..<end]
    #expect(card.contains("<h2>Samples</h2><pre><code class=\"language-text\">  &lt;tag&gt; &amp; **literal**\n```\n</code></pre>"))
    #expect(card.contains("<pre><code># code, not a heading</code></pre>"))
    #expect(!card.contains("code-copy-btn") && !card.contains("code-block-header"))
    #expect(html.contains("data-copy=\"\(CoreL10n.ShareReader.copyCode)\" data-copied=\"\(CoreL10n.ShareReader.copied)\""))
    #expect(!html.contains("innerHTML"))
  }

  @Test func offlineReaderCodeCopyAndCanvasKeyboardZoom() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let code = "  <tag> & **literal**\n\n\tvalue  \n"
    _ = try taggedNote(f.store, at: 0, title: "Gauge script", body: "````swift\n" + code + "````", tag: "待定")
    _ = try taggedNote(f.store, at: 800, title: "Shell sample", body: "~~~\n\necho tide\n~~~", tag: "待定")
    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    #expect(!html.contains("innerHTML"))
    let web = try await loadOfflineReader(html)
    func js(_ script: String) async throws -> Bool {
      try await web.evaluateJavaScript(script) as? Bool == true
    }
    try #require(try await js("""
      const el = s => document.querySelector(s), reader = el('#card-reader'), body = el('#reader-body');
      const world = el('#world'), viewport = el('#viewport'), button = () => body.querySelector('.code-copy-btn');
      const key = (key, mods = {}, target = document.activeElement) => target.dispatchEvent(
        new KeyboardEvent('keydown', {key, ...mods, bubbles:true, cancelable:true}));
      const camera = () => {
        const m = new DOMMatrixReadOnly(getComputedStyle(world).transform);
        return [(viewport.clientWidth/2-m.e)/m.a, (viewport.clientHeight/2-m.f)/m.d, m.a];
      };
      const before = camera();
      key('1'); const actual = camera();
      const sameCenter = () => camera().slice(0,2).every((n,i) => Math.abs(n-actual[i]) < .01);
      Math.abs(before[0]-actual[0]) < .01 && Math.abs(before[1]-actual[1]) < .01 &&
        actual[2] === 1 && el('output').textContent === '100%'
      """))
    #expect(try await js("""
      !key('+') && sameCenter() && camera()[2] > 1 && !key('-') && sameCenter() && camera()[2] === 1 &&
      !key('=') && camera()[2] > 1 && !key('1') && sameCenter() && camera()[2] === 1 &&
        !key('+', {shiftKey:true}) && sameCenter() && camera()[2] > 1 && !key('1') && camera()[2] === 1
      """))
    #expect(try await js("""
      const shortcuts = ['1', '+', '=', '-'];
      const ignored = (mods, target) => shortcuts.every(k => key(k, mods, target)) && camera()[2] === 1;
      const search = el('#search'); search.focus();
      const typing = ignored({}); search.blur();
      const lightbox = document.createElement('dialog'); document.body.append(lightbox); lightbox.showModal();
      const modal = ignored({}); lightbox.close(); lightbox.remove();
      typing && modal && ['ctrlKey','altKey','metaKey'].every(mod => ignored({[mod]:true})) &&
        ['1', '=', '-'].every(k => key(k, {shiftKey:true})) && camera()[2] === 1
      """))
    try #require(try await js("""
      world.querySelector('article').click();
      reader.open && ignored({}) && !world.querySelector('.code-block-wrap,.code-block-header,.code-copy-btn') &&
        body.querySelector('.code-block-wrap pre code') && !body.querySelector('tag') &&
        body.querySelector('.code-block-header span').textContent === 'swift' &&
        button().offsetHeight >= 44 && button().offsetWidth >= 44
      """))
    let result = try await web.callAsyncJavaScript("""
      const b = button(), width = b.offsetWidth;
      const clipboard = {writeText: async text => { clipboard.value = text; }};
      Object.defineProperty(navigator, 'clipboard', {configurable:true, value:clipboard});
      await b.onclick();
      const success = clipboard.value === expected && b.textContent === body.dataset.copied && b.offsetWidth === width;
      await new Promise(resolve => setTimeout(resolve, 1700));
      return success && b.textContent === body.dataset.copy;
      """, arguments: ["expected": code], in: nil, contentWorld: .page)
    #expect(result as? Bool == true)
    let fallback = try await web.callAsyncJavaScript(#"""
      el('#reader-next').click();
      const b = button();
      if (!b || body.querySelector('.code-block-header span')) return false;
      Object.defineProperty(navigator, 'clipboard', {value:undefined});
      let selected;
      document.execCommand = command => {
        const field = document.activeElement;
        selected = command === 'copy' && field.value.slice(field.selectionStart, field.selectionEnd);
        return true;
      };
      b.focus(); await b.onclick();
      const copied = selected === '\necho tide\n' && document.activeElement === b &&
        !reader.querySelector('textarea') && b.textContent === body.dataset.copied;
      el('#reader-prev').click();
      return copied && body.querySelectorAll('.code-copy-btn').length === 1 && !world.querySelector('.code-copy-btn');
      """#, arguments: [:], in: nil, contentWorld: .page)
    #expect(fallback as? Bool == true)
  }

  @Test(arguments: ["en-US", "zh-Hans"])
  func offlineReaderPagingAndHeadingJumpsShowReadingMeta(language: String) async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let mixed = "# Cafe\u{301}\ncan’t 42 " + String(repeating: "山", count: 410) + "𠮷かなカー한글"
    let notes = [("Survey", mixed), ("Sounding", "tide"), ("Blank", "")]
    for (index, note) in notes.enumerated() {
      _ = try taggedNote(f.store, at: CGFloat(index) * 500, title: note.0, body: note.1, tag: "待定")
    }
    let pixel = try #require(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=="))
    let image = try BoardImage.decode(pixel, extensionHint: "gif")
    try f.store.addBoardImage(image, at: CGPoint(x: 1500, y: -640), exact: true)

    let exporter = try BoardShareExporter(f.store)
    let html = try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)))
    let web = try await loadOfflineReader(html)
    let english = language == "en-US"
    let multiple = english ? "420 words · ~2 min" : "420 字 · 约 2 分钟"
    let single = english ? "1 word · ~1 min" : "1 字 · 约 1 分钟"
    let checks = try await web.evaluateJavaScript("""
      Object.defineProperty(navigator, 'language', {value:'\(language)'});
      const cards = [...document.querySelectorAll('article')];
      const meta = document.querySelector('#reader-reading-meta');
      const turn = key => document.dispatchEvent(new KeyboardEvent('keydown', {key, bubbles:true}));
      function matchesCard(card) {
        const title = card.querySelector('h3').textContent;
        const expected = title === 'Survey' ? '\(multiple)' : title === 'Sounding' ? '\(single)' : '';
        return document.querySelector('#reader-title').textContent === title &&
          meta.textContent === expected && meta.hidden === !expected &&
          (expected ? getComputedStyle(meta).fontVariantNumeric === 'tabular-nums' : meta.offsetHeight === 0);
      }
      const initial = meta.hidden && cards.length === 4 && cards.some(card => card.querySelector('img[alt]'));
      cards[0].click();
      const forward = cards.map((card,i) => { if (i) turn(']'); return matchesCard(card); });
      const backward = cards.slice(0,-1).reverse().map(card => { turn('['); return matchesCard(card); });
      initial && forward.every(Boolean) && backward.every(Boolean)
      """)
    #expect(checks as? Bool == true)
  }

  private func exportV2Sample(_ f: Fixture) async throws -> (file: URL, exporter: BoardShareExporter, sticker: CanvasSketchElement) {
    let store = try seed(f, dense: false, throughCLI: false)
    let pending = try taggedNote(store, at: -700, title: "待定航线", body: "复测航线", tag: "待定")
    let approved = try taggedNote(store, at: -250, title: "定稿航线", body: "确认靠岸点", tag: "已定稿")
    _ = try taggedNote(store, at: 200, title: "风险航线", body: "检查晚间水位 Tide+2", tag: "风险")
    _ = try store.addBoardReviewMark(targetID: pending.id, kind: .question, note: "核对 <潮位>")
    let resolved = try store.addBoardReviewMark(targetID: approved.id, kind: .todo, note: "已处理的批注")
    _ = try store.resolveBoardReviewMark(resolved, resolution: "已完成")
    let emptyRegion = try store.createMapRegion(title: "待补分组", frame: CGRect(x: -1200, y: -450, width: 150, height: 150))
    _ = try store.addBoardReviewMark(targetID: emptyRegion, note: "预留路线分组")
    let sticker = CanvasSketchElement(kind: .text, points: [.init(x: -1100, y: -870)],
      ink: .red, text: "会后重测 <北岸>")
    try store.appendCanvasSketch(sticker)
    let exporter = try BoardShareExporter(store)
    let all = Set(exporter.plan.sections.map(\.id))
    let file = f.root.appendingPathComponent("offline-v2.html")
    try await exporter.html(to: file, selected: all)
    return (file, exporter, sticker)
  }

  @Test func htmlV2EmbedsOfflineDataAndRespectsSelectedGroups() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let (file, exporter, sticker) = try await exportV2Sample(f)
    let source = try String(contentsOf: file, encoding: .utf8)
    #expect(!source.contains("https://") && !source.contains("http://"))
    #expect(source.components(separatedBy: "<img ").count == 3)
    #expect(source.contains("default-src 'none'") && source.contains(":root[data-theme=\"dark\"]"))
    #expect(source.contains("id=\"theme-toggle\"") && source.contains("--canvas:"))
    #expect(source.contains("id=\"status-filters\"") && source.contains("opacity:.22"))
    #expect(source.contains("mark.search-hit{background:color-mix(in srgb,var(--highlight)"))
    let printStart = try #require(source.range(of: "@media print {")?.upperBound)
    let printEnd = try #require(source[printStart...].range(of: "</style>")?.lowerBound)
    let printCSS = source[printStart..<printEnd]
    for selector in ["#search", "#results"] {
      #expect(printCSS.range(of: selector + #"[^{}]*\{display:none"#, options: .regularExpression) != nil)
    }
    #expect(printCSS.contains("#world article{opacity:1"))
    #expect(!source.contains("innerHTML"))
    for status in ["all", "pending", "risk", "finalized"] {
      #expect(source.contains("data-filter=\"\(status)\""))
    }
    #expect(source.contains("data-resolved=\"true\" data-resolution=\"已完成\" hidden"))
    #expect(source.contains("核对 &lt;潮位&gt;") && source.contains("会后重测 &lt;北岸&gt;"))
    #expect(source.contains("data-target=\"review-region-0\""))
    #expect(source.contains("fill=\"\(sticker.ink.hex)\""))

    let other = try #require(exporter.plan.sections.first { $0.id != BoardMarkdownSpecExporter.ungroupedID })
    let partial = f.root.appendingPathComponent("offline-v2-selected.html")
    try await exporter.html(to: partial, selected: [other.id])
    let selectedSource = try String(contentsOf: partial, encoding: .utf8)
    #expect(!selectedSource.contains("核对 &lt;潮位&gt;") && !selectedSource.contains("会后重测 &lt;北岸&gt;"))
    #expect(!selectedSource.contains("data-filter=\"pending\""))
  }

  @Test(.timeLimit(.minutes(1))) func htmlV2SpotlightAnnotationsAndThemesWorkOffline() async throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let (file, exporter, _) = try await exportV2Sample(f)
    let all = Set(exporter.plan.sections.map(\.id))
    try await inspectWeb(file, groupCount: all.count, cards: exporter.plan.map.entries.count) { web in
      func js(_ code: String) async throws -> Bool { try await web.evaluateJavaScript(code) as? Bool == true }
      func waitFor(_ code: String) async throws -> Bool {
        for _ in 0..<40 {
          if try await js(code) { return true }
          try await Task.sleep(for: .milliseconds(50))
        }
        return false
      }

      #expect(try await js("""
        (() => {
          const filters = [...document.querySelectorAll('#status-filters button')];
          const pending = filters.find(b => b.dataset.filter === 'pending');
          if (filters.map(b => b.dataset.filter).join(',') !== 'all,pending,risk,finalized') return false;
          pending.click();
          return pending.getAttribute('aria-pressed') === 'true' &&
            document.querySelector('#status-count').textContent === pending.dataset.matchLabel &&
            pending.querySelector('span').textContent === '1' &&
            document.querySelectorAll('article.status-match').length === 1 &&
            document.querySelector('article.status-match h3').textContent === '待定航线' &&
            document.querySelectorAll('article.status-dim').length === \(exporter.plan.map.entries.count - 1);
        })()
        """))
      #expect(try await waitFor("getComputedStyle(document.querySelector('article.status-dim')).opacity === '0.22'"))
      #expect(try await js("""
        const field = document.querySelector('#search'), list = document.querySelector('#results');
        const key = (target, key, extra = {}) => target.dispatchEvent(new KeyboardEvent('keydown',
          {key, bubbles:true, cancelable:true, ...extra}));
        document.querySelector('#menu').click();
        key(document.body, '/');
        !document.querySelector('aside').hidden && document.activeElement === field
        """))
      #expect(try await js("""
        field.value = 'tIDE+2   航线';
        field.dispatchEvent(new Event('input'));
        list.childElementCount === 0 && !!document.querySelector('article.search-match.status-dim')
        """))
      #expect(try await js("""
        document.querySelector('[data-filter="risk"]').click();
        list.childElementCount === 1 && list.firstChild.textContent === '风险航线' &&
          list.querySelector('mark.search-hit')?.textContent === '航线'
        """))
      #expect(try await js("key(field, 'Enter', {isComposing:true}) && !document.querySelector('dialog').open && key(field, '0')"))
      #expect(try await js("key(field, 'Enter'); document.querySelector('dialog').open && key(field, 'Escape') && !!field.value"))
      #expect(try await js("""
        document.querySelector('#close').click();
        field.focus();
        key(field, 'Escape');
        !field.value && list.childElementCount === 0 && document.activeElement === field &&
          !document.querySelector('article.search-match, article.search-dim') &&
          !!document.querySelector('article.status-dim') &&
          document.querySelector('[data-filter="risk"]').getAttribute('aria-pressed') === 'true'
        """))
      #expect(try await js("key(field, 'Escape'); document.activeElement !== field && !key(document.body, '0')"))
      #expect(try await waitFor("""
        (() => {
          const viewport = document.querySelector('#viewport').getBoundingClientRect();
          const board = document.querySelector('#world').getBoundingClientRect();
          return Math.abs(viewport.x + viewport.width/2 - board.x - board.width/2) < 2 &&
            Math.abs(viewport.y + viewport.height/2 - board.y - board.height/2) < 2 &&
            board.width <= viewport.width && board.height <= viewport.height;
        })()
        """))
      #expect(try await js("""
        (() => {
          const finalized = document.querySelector('[data-filter="finalized"]');
          finalized.click();
          const match = document.querySelector('article.status-match h3')?.textContent === '定稿航线';
          const risk = document.querySelector('[data-filter="risk"]');
          risk.click();
          const riskMatch = document.querySelector('article.status-match h3')?.textContent === '风险航线';
          document.querySelector('[data-filter="all"]').click();
          return match && riskMatch && !document.querySelector('article.status-dim, article.status-match');
        })()
        """))
      #expect(try await js("""
        (() => {
          const root = document.documentElement, button = document.querySelector('#theme-toggle');
          const viewport = document.querySelector('#viewport'), card = document.querySelector('article');
          const light = [getComputedStyle(viewport).backgroundColor, getComputedStyle(card).backgroundColor];
          button.click();
          const dark = root.dataset.theme === 'dark' && getComputedStyle(root).colorScheme === 'dark' &&
            getComputedStyle(viewport).backgroundColor !== light[0] && getComputedStyle(card).backgroundColor !== light[1] &&
            button.getAttribute('aria-label') === button.dataset.lightLabel;
          button.click();
          return dark && !root.dataset.theme && getComputedStyle(viewport).backgroundColor === light[0] &&
            button.getAttribute('aria-label') === button.dataset.darkLabel;
        })()
        """))
      #expect(try await js("""
        (() => {
          const open = document.querySelector('#review-marks li:not([hidden]) button[data-target^="card-"]');
          const resolved = document.querySelector('#review-marks [data-resolved="true"]');
          const groupMark = document.querySelector('#review-marks button[data-target^="review-region-"]');
          const sticker = document.querySelector('#sketch-stickers button');
          if (!document.querySelector('#annotations').open || !open || !resolved?.hidden ||
              resolved.dataset.resolution !== '已完成' || open.querySelector('strong').textContent !== '核对 <潮位>' ||
              document.getElementById(open.dataset.target).querySelector('h3').textContent !== '待定航线' ||
              !groupMark || document.getElementById(groupMark.dataset.target).querySelector('header').textContent !== '待补分组' ||
              sticker?.dataset.ink !== 'red' || sticker.querySelector('strong').textContent !== '会后重测 <北岸>') return false;
          open.click();
          return true;
        })()
        """))
      #expect(try await waitFor("""
        (() => {
          const button = document.querySelector('#review-marks li:not([hidden]) button[data-target^="card-"]');
          const v = document.querySelector('#viewport').getBoundingClientRect();
          const b = document.getElementById(button.dataset.target).getBoundingClientRect();
          return Math.abs(v.x+v.width/2-b.x-b.width/2)<2 && Math.abs(v.y+v.height/2-b.y-b.height/2)<2;
        })()
        """))
      _ = try await web.evaluateJavaScript("document.querySelector('#sketch-stickers button').click()")
      #expect(try await waitFor("""
        (() => {
          const v = document.querySelector('#viewport');
          const w = new DOMMatrix(getComputedStyle(document.querySelector('#world')).transform);
          const {x, y, width, height} = document.querySelector('#sketch-stickers button').dataset;
          const center = w.transformPoint(new DOMPoint(+x + +width/2, +y + +height/2));
          return Math.abs(v.clientWidth/2-center.x)<2 && Math.abs(v.clientHeight/2-center.y)<2;
        })()
        """))
    }
  }

  @Test func meetingActionBriefFiltersMarkdownAndFileExport() throws {
    let f = try Fixture()
    defer { f.cleanUp() }
    let store = f.store
    _ = try taggedNote(store, at: 0, title: "待定航线", body: "核对夹角\n\n保留第二段行动细节", tag: "待定")
    let risk = try taggedNote(store, at: 460, title: "风险航线", body: "检查晚间水位", tag: "风险")
    _ = try taggedNote(store, at: 920, title: "未定稿标识", body: "重画方向标", tag: "未定稿")
    _ = try taggedNote(store, at: 1380, title: "定稿背景", body: "已完成的背景细节", tag: "已定稿")
    let reviewed = try taggedNote(store, at: 1840, title: "评审目标", body: "正文不需要带入纪要", tag: "已定稿")
    _ = try store.addBoardReviewMark(targetID: reviewed.id, kind: .todo, note: "周五前核对障碍")
    let emptyRegion = try store.createMapRegion(title: "待补分组", frame: CGRect(x: -500, y: -450, width: 150, height: 150))
    _ = try store.addBoardReviewMark(targetID: emptyRegion, note: "补充分组的入口图")
    let closed = try store.addBoardReviewMark(targetID: risk.id, note: "已关闭批注")
    _ = try store.resolveBoardReviewMark(closed, resolution: "已确认")
    try store.appendCanvasSketch(CanvasSketchElement(kind: .text, points: [.init(x: -1200, y: -970)],
      ink: .red, text: "自由区域的红字贴纸"))

    let brief = try BoardMarkdownSpecExporter.render(store: store, actionItemsOnly: true)
    let legacy = try BoardMarkdownSpecExporter.render(store: store)
    #expect(brief.pendingOrRiskCount == 3 && brief.openReviewCount == 2)
    #expect(brief.cardCount == legacy.cardCount && brief.regionCount == legacy.regionCount)
    let parts = brief.markdown.components(separatedBy: "---\n")
    let title = try #require(store.canvasViews().first { $0.id == store.canvasID }?.title)
    try #require(parts.count == 3)
    #expect(parts[2].hasPrefix("\n# \(title)\n"))
    for field in ["title:", "canvas_id:", "exported_at:", "region_count:", "card_count:", "cut_count:", "pending_or_risk_count:", "open_review_count:"] {
      #expect(parts[1].contains(field))
    }
    for wanted in [CoreL10n.ActionBrief.title, "[\(BoardTag("待定", .ochre).displayName)]", "保留第二段行动细节",
                   "[\(BoardTag("风险", .terracotta).displayName)]", "[\(CoreL10n.ActionBrief.draftTag)]",
                   "- [ ]", "评审目标", "周五前核对障碍", "补充分组的入口图", "自由区域的红字贴纸"] {
      #expect(brief.markdown.contains(wanted), "\(wanted)")
    }
    for excluded in ["定稿背景", "已完成的背景细节", "正文不需要带入纪要", "已关闭批注", "- [x]"] {
      #expect(!brief.markdown.contains(excluded), "\(excluded)")
    }
    #expect(legacy.markdown.contains("定稿背景") && legacy.markdown.contains("已关闭批注"))

    let exporter = try BoardShareExporter(store)
    let all = Set(exporter.plan.sections.map(\.id))
    let folder = f.root.appendingPathComponent("ActionBrief", isDirectory: true)
    let saved = try exporter.markdownPackage(to: folder, selected: all, actionItemsOnly: true)
    #expect(saved.assetsDir == nil && saved.exportedAssets.isEmpty)
    let written = try String(contentsOf: folder.appendingPathComponent("ActionBrief.md"), encoding: .utf8)
    #expect(written == saved.markdown)
    #expect(written.components(separatedBy: "---\n").last == parts.last)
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
    _ = try f.call(["board","create","--title","海岸探索 · 开发规格","--markdown","-","--apply"], input: md)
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
        .environmentObject(f.session)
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
