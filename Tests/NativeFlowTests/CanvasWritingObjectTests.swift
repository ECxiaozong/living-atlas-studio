import AtlasCore
import SwiftUI
import Testing
import WebKit

@testable import LivingAtlas

@MainActor
struct CanvasWritingObjectTests {
  private func descendants<T: NSView>(_ type: T.Type, of view: NSView) -> [T] {
    ([view as? T].compactMap { $0 }) + view.subviews.flatMap { descendants(type, of: $0) }
  }
  private func awaitValue<T>(line: Int = #line, _ read: () async throws -> T?) async throws -> T {
    let limit = Date.now.addingTimeInterval(8)
    repeat {
      if let v = try await read() { return v }
      try await Task.sleep(for: .milliseconds(35))
    } while Date.now < limit
    throw AtlasStoreError.invalid("第 \(line) 行等待原生控件超时")
  }
  private func body(_ web: WKWebView) async throws -> String {
    try await web.callAsyncJavaScript(
      "return document.querySelector('article')?.innerText || ''", arguments: [:], in: nil,
      contentWorld: .defaultClient) as? String ?? ""
  }
  @Test func composingEditorSurvivesCanvasPanAndReturnsAfterNestedFold() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let session = Session(defaults: defaults)
    try session.open(folder, creating: true)
    let store = try #require(session.store)
    let body = (1...60).map { "第" + String($0) + "段 · 核对正文版本和阅读位置。" }.joined(separator: "\n\n")
    let item = try store.saveWritingDraft(store.createWriting(.markdown), body: body)
    let entry = try #require(store.atlasMap().entries.first { $0.target == item.id })
    let region = try store.createMapRegion(
      title: "阅读", frame: .init(x: 20, y: 20, width: 660, height: 540))
    let nested = try store.createMapRegion(
      title: "笔记", parentID: region,
      frame: .init(x: 40, y: 62, width: 540, height: 435))
    try store.joinMapRegion(placementID: entry.id, regionID: nested, x: 58, y: 106)
    if !entry.expanded {
      try store.toggleMapEntry(try #require(store.atlasMap().entries.first { $0.id == entry.id }))
    }
    try store.saveViewState(
      CanvasWritingState(editing: true), key: CanvasWritingState.key(entry.id))
    struct Camera: Codable {
      var x, y, zoom: Double
      var overview: Bool
    }
    try store.saveViewState(Camera(x: 0, y: 0, zoom: 1, overview: false), key: "map.camera")
    try session.refresh(store)
    let host = NSHostingView(rootView: MapOverview(s: session, store: store))
    let window = NSWindow(
      contentRect: .init(x: 20, y: 20, width: 1040, height: 690),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let editor: CanvasTextView = try await awaitValue {
      descendants(CanvasTextView.self, of: host).first
    }
    #expect(window.makeFirstResponder(editor))
    let end = NSRange(location: editor.string.utf16.count, length: 0)
    editor.setSelectedRange(end)
    editor.setMarkedText(
      "yuan", selectedRange: NSRange(location: 4, length: 0), replacementRange: end)
    let unset = NSRange(location: NSNotFound, length: 0)
    let pan: (Int32) throws -> Void = { dx in
      let point = NSPoint(x: 970, y: 95)
      let target = try #require(host.hitTest(host.superview?.convert(point, from: nil) ?? point))
      let wheel = try #require(
        CGEvent(
          scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
          wheel1: 0, wheel2: dx, wheel3: 0))
      target.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
    }
    try pan(-1200)
    let _: Bool = try await awaitValue {
      (try store.readViewState(Camera.self, key: "map.camera")?.x ?? 0) < -700 ? true : nil
    }
    #expect(window.firstResponder === editor && editor.hasMarkedText())
    #expect(descendants(CanvasTextView.self, of: host).contains { $0 === editor })
    try pan(1200)
    let _: Bool = try await awaitValue {
      (try store.readViewState(Camera.self, key: "map.camera")?.x) == 0 ? true : nil
    }
    func fold() async throws {
      let border: RegionHitSurface = try await awaitValue {
        descendants(RegionHitSurface.self, of: host).first { $0.chrome?.region.id == region }
      }
      #expect(border.accessibilityPerformPress())
    }
    try await fold()
    #expect(try store.canvasRegions().first { $0.id == region }?.collapsed == false)
    #expect(editor.hasMarkedText())
    #expect(try store.writing(id: item.id).draft == body)
    editor.insertText("原句", replacementRange: unset)
    let _: Bool = try await awaitValue {
      try store.canvasRegions().first { $0.id == region }?.collapsed == true ? true : nil
    }
    #expect(try store.writing(id: item.id).draft == body + "原句")
    let _: Bool = try await awaitValue {
      descendants(CanvasTextView.self, of: host).isEmpty ? true : nil
    }
    try await fold()
    let returned: CanvasTextView = try await awaitValue { window.firstResponder as? CanvasTextView }
    #expect(returned !== editor)
    let chosen = (returned.string as NSString).range(of: "第40段")
    returned.setSelectedRange(chosen)
    returned.scrollRangeToVisible(chosen)
    try await Task.sleep(for: .milliseconds(80))
    let top = try #require(returned.enclosingScrollView?.contentView.bounds.minY)
    #expect(top > 100)
    try await fold()
    let _: Bool = try await awaitValue {
      descendants(CanvasTextView.self, of: host).isEmpty ? true : nil
    }
    try await fold()
    let again: CanvasTextView = try await awaitValue { window.firstResponder as? CanvasTextView }
    #expect(again !== returned && again.selectedRange() == chosen)
    #expect(abs((again.enclosingScrollView?.contentView.bounds.minY ?? 0) - top) < 3)
    #expect(try store.writing(id: item.id).draft == body + "原句")
    #expect(try store.runs().isEmpty)
  }

  @Test func regionFoldRestoresExactMarkdownSelectionAndReadingPosition() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root, creating: true)
    let store = try #require(session.store)
    let repeated = "先🗺️读取 **同一段**。"
    let text = Array(repeating: repeated, count: 65).joined(separator: "\n\n")
    let item = try store.publishWriting(store.saveWritingDraft(store.createWriting(.markdown), body: text),
      blocks: WrittenMarkdown.parse(text).blocks.map(\.content))
    let old = try #require(item.currentVersionID)
    let revised = text + "\n\n新版补记"
    _ = try store.publishWriting(store.saveWritingDraft(item, body: revised),
      blocks: WrittenMarkdown.parse(revised).blocks.map(\.content))
    let first = try #require(store.atlasMap().entries.first { $0.target == item.id })
    let region = try store.createMapRegion(title: "核对版本", frame: .init(x: 0, y: 0, width: 780, height: 540))
    try store.joinMapRegion(placementID: first.id, regionID: region, x: 40, y: 80)
    let entry = try #require(store.atlasMap().entries.first { $0.id == first.id })
    if !entry.expanded { try store.toggleMapEntry(entry) }
    try store.saveViewState(CanvasWritingState(pinnedVersion: old), key: CanvasWritingState.key(entry.id))
    struct Camera: Codable { var x, y, zoom: Double; var overview: Bool }
    try store.saveViewState(Camera(x: 25-entry.x, y: 55-entry.y, zoom: 1, overview: false), key: "map.camera")
    try session.refresh(store)
    let window = NSWindow(contentRect: CGRect(x: 20, y: 20, width: 1050, height: 680),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    var host = NSHostingView(rootView: MapOverview(s: session, store: store))
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    func reader() async throws -> WKWebView {
      try await awaitValue {
        guard let web = descendants(WKWebView.self, of: host).first,
          try await body(web).contains("同一段") else { return nil }
        return web
      }
    }
    func js(_ web: WKWebView, _ code: String) async throws -> Any? {
      try await web.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .defaultClient)
    }
    let fold: () async throws -> Void = {
      let border: RegionHitSurface = try await awaitValue {
        descendants(RegionHitSurface.self, of: host).first { $0.chrome?.region.id == region }
      }
      try #require(border.accessibilityPerformPress())
    }
    let original = try await reader()
    _ = try await js(original, """
      const blocks=document.querySelectorAll('article > section');
      blocks[30].scrollIntoView({block:'center'});
      const start=blocks[30].querySelector('strong').firstChild;
      const end=blocks[31].querySelector('p').firstChild;
      getSelection().setBaseAndExtent(end,end.length,start,0);place();
      """)
    let bookmarkKey = "markdown.selection." + CanvasWritingState.positionPrefix(entry.id) + old
    let saved: WritingPreview.Coordinator.SelectionBookmark = try await awaitValue {
      try store.readViewState(WritingPreview.Coordinator.SelectionBookmark.self, key: bookmarkKey)
    }
    #expect(saved.parts.map(\.block) == [30, 31])
    #expect(saved.parts.map(\.quote) == ["同一段。", "先🗺️读取 "])
    #expect(saved.backward)
    let fingerprint = """
      const s=getSelection();if(!s.rangeCount || s.isCollapsed)return '';
      return JSON.stringify([s.anchorNode.parentElement.closest('section').dataset.block,s.anchorOffset,
        s.focusNode.parentElement.closest('section').dataset.block,s.focusOffset,s.toString()]);
      """
    let expected = try #require(try await js(original, fingerprint) as? String)
    let top = try #require(try await js(original, "return scrollY") as? Double)
    try #require(!expected.isEmpty && top > 100)
    try await fold()
    let _: Bool = try await awaitValue { descendants(WKWebView.self, of: host).isEmpty ? true : nil }
    host = NSHostingView(rootView: MapOverview(s: session, store: store))
    window.contentView = host
    try await fold()
    let restored = try await reader()
    #expect(restored !== original)
    let _: Bool = try await awaitValue { try await js(restored, fingerprint) as? String == expected ? true : nil }
    let after = try #require(try await js(restored, "return scrollY") as? Double)
    #expect(abs(after - top) < 3)
    #expect(try await body(restored).contains("新版补记") == false)
    // A second version has the exact same repeated paragraphs but owns its own selection.
    window.contentView = nil
    try store.saveViewState(CanvasWritingState(), key: CanvasWritingState.key(entry.id))
    host = NSHostingView(rootView: MapOverview(s: session, store: store))
    window.contentView = host
    let current = try await reader()
    #expect(try await body(current).contains("新版补记"))
    #expect(try await js(current, fingerprint) as? String == "")
    window.contentView = nil
    try store.saveViewState(CanvasWritingState(pinnedVersion: old), key: CanvasWritingState.key(entry.id))
    host = NSHostingView(rootView: MapOverview(s: session, store: store))
    window.contentView = host
    let back = try await reader()
    let _: Bool = try await awaitValue { try await js(back, fingerprint) as? String == expected ? true : nil }
    // Exercise the DOM keyboard path directly; smoke-overview uses a foreground mouse click.
    _ = try await js(back, """
      getSelection().collapseToEnd();
      document.dispatchEvent(new KeyboardEvent('keyup',{key:'ArrowRight'}));
      """)
    let _: Bool = try await awaitValue {
      try store.readViewState(WritingPreview.Coordinator.SelectionBookmark.self, key: bookmarkKey)?.parts.isEmpty == true ? true : nil
    }
    #expect(try store.runs().isEmpty)
  }

  @Test func mountedEntrancesShareDraftAndTextUndoWhileHistoricalReadingRemainsPinned() async throws
  {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let s = try AtlasStore(directory: root)
    let quote = "当时的原句。"
    let base =
      "# 笔记\n\n" + quote + "\n\n"
      + (1...40).map { "第 \($0) 段：继续核对版本和来源。 " }.joined(separator: "\n\n")
    let parsed = try WrittenMarkdown.parse(base)
    let v1item = try s.publishWriting(
      s.saveWritingDraft(s.createWriting(.markdown), body: base),
      blocks: parsed.blocks.map(\.content))
    let pinned = try #require(v1item.currentVersionID)
    let selected = [
      WritingSelection(block: 1, start: 0, end: quote.unicodeScalars.count, quote: quote)
    ]
    let fixed = try s.captureWritingSource(versionID: pinned, selection: selected)
    let v2text = base + "\n\n当下的正式版本。"
    let item = try s.publishWriting(
      s.saveWritingDraft(v1item, body: v2text),
      blocks: WrittenMarkdown.parse(v2text).blocks.map(\.content))
    let primary = "editor"
    let historical = "old"
    let reader = "current"
    try s.saveViewState(CanvasWritingState(editing: true), key: CanvasWritingState.key(primary))
    try s.saveViewState(
      CanvasWritingState(pinnedVersion: pinned), key: CanvasWritingState.key(historical))
    var focused = false
    let window = NSWindow(
      contentRect: .init(x: 0, y: 0, width: 1720, height: 420), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(
      rootView: HStack {
        CanvasWritingObject(
          store: s, itemID: item.id, placementID: primary, onInteraction: { focused = $0 })
        CanvasWritingObject(store: s, itemID: item.id, placementID: historical)
        CanvasWritingObject(store: s, itemID: item.id, placementID: reader)
      })
    let clip = NSClipView(frame: .init(x: 0, y: 0, width: 1720, height: 420))
    host.frame = clip.bounds
    clip.documentView = host
    window.contentView = clip
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    let field: CanvasTextView = try await awaitValue {
      descendants(CanvasTextView.self, of: host).first
    }
    let historyWeb: WKWebView = try await awaitValue {
      for web in descendants(WKWebView.self, of: host) {
        let value = try await body(web)
        if value.contains(quote) && !value.contains("当下的正式版本") { return web }
      }
      return nil
    }
    let currentWeb: WKWebView = try await awaitValue {
      for web in descendants(WKWebView.self, of: host) where web !== historyWeb {
        if try await body(web).contains("当下的正式版本") { return web }
      }
      return nil
    }
    func scroll(_ web: WKWebView, _ y: Int) async throws {
      _ = try await web.callAsyncJavaScript(
        "scrollTo(0,y);place();return true", arguments: ["y": y], in: nil,
        contentWorld: .defaultClient)
    }
    try await scroll(historyWeb, 650)
    try await scroll(currentWeb, 120)
    let histKey = "markdown.position." + CanvasWritingState.positionPrefix(historical) + pinned
    let currentKey =
      "markdown.position." + CanvasWritingState.positionPrefix(reader)
      + (try #require(item.currentVersionID))
    let hist: WritingPreview.Coordinator.Place = try await awaitValue {
      try s.readViewState(WritingPreview.Coordinator.Place.self, key: histKey)
    }
    let initial: WritingPreview.Coordinator.Place = try await awaitValue {
      try s.readViewState(WritingPreview.Coordinator.Place.self, key: currentKey)
    }
    #expect(hist != initial)
    #expect(window.makeFirstResponder(field))
    field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
    field.setMarkedText(
      "wen", selectedRange: NSRange(location: 3, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(field.hasMarkedText())
    #expect(try s.writing(id: item.id).draft == nil)
    let _: Bool = try await awaitValue { focused ? true : nil }
    // The card moves partially outside its native clip during composition.
    clip.setBoundsOrigin(.init(x: 260, y: 0))
    host.layoutSubtreeIfNeeded()
    #expect(field.hasMarkedText())
    #expect(window.firstResponder === field)
    clip.setBoundsOrigin(.zero)
    field.insertText("新增文字", replacementRange: NSRange(location: NSNotFound, length: 0))
    let _: Bool = try await awaitValue {
      try s.writing(id: item.id).draft?.contains("新增文字") == true ? true : nil
    }
    let _: Bool = try await awaitValue {
      for web in descendants(WKWebView.self, of: host) where web !== historyWeb {
        if try await body(web).contains("新增文字") { return true }
      }
      return nil
    }
    #expect(try await !body(historyWeb).contains("新增文字"))
    field.breakUndoCoalescing()
    #expect(field.localUndo.canUndo)
    field.localUndo.undo()
    let _: Bool = try await awaitValue { try s.writing(id: item.id).draft == v2text ? true : nil }
    #expect(try s.resolveWritingSource(fixed, in: pinned) == selected)
    let stableFocus = try s.readViewState(
      CanvasWritingState.self, key: CanvasWritingState.key(historical))
    #expect(stableFocus?.pinnedVersion == pinned)
    #expect(try s.readViewState(WritingPreview.Coordinator.Place.self, key: histKey) == hist)
  }
}
