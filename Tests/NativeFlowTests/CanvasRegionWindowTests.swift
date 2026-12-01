import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor @Suite(.serialized) struct CanvasRegionWindowTests {
  private func mouse(
    _ window: NSWindow, _ type: NSEvent.EventType, _ point: CGPoint, eventNumber: Int = 1
  ) throws {
    let height = try #require(window.contentView?.bounds.height)
    let event = try #require(
      NSEvent.mouseEvent(
        with: type, location: CGPoint(x: point.x, y: height - point.y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: eventNumber, clickCount: 1,
        pressure: type == .leftMouseUp ? 0 : 1))
    window.sendEvent(event)
  }

  private func click(_ win: NSWindow, _ point: CGPoint) throws {
    try mouse(win, .leftMouseDown, point)
    try mouse(win, .leftMouseUp, point, eventNumber: 2)
  }
  private func capture(_ host: NSView, _ name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["ATLAS_REGION_REVIEW"] else { return }
    let target = URL(fileURLWithPath: folder)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])?.write(
      to: target.appendingPathComponent(name + ".png"))
  }

  @Test func dragBorderFoldAndRestoreNestedReadersInMapWindow() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let suite = "atlas-region-review-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = Session(defaults: defaults)
    try session.open(url, creating: true)
    let s = try #require(session.store)
    func run(_ question: String, _ body: String) throws -> AtlasRun {
      let new = try s.start(question: question)
      _ = try s.append(body, to: new.id)
      return try s.finish(new.id, status: .completed)
    }
    let l = try run("配置变化会清空 ViewModel 吗？", "同一作用域内，旋转后的界面仍可读取已有对象。")
    let r = try run("进程结束后，哪些数据需要重新读取？", "进程结束后，ViewModel 中的对象也随之释放。")
    try s.relate(l, r, as: .compares, reason: "对照配置变化和进程结束对内存对象的影响。")
    let entries = try s.atlasMap().entries
    let left = try #require(entries.first { $0.target == l.turnID })
    let right = try #require(entries.first { $0.target == r.turnID })
    let outer = try s.createMapRegion(
      title: "哪些变化发生了", frame: CGRect(x: 60, y: 64, width: 520, height: 438))
    let nested = try s.createMapRegion(
      title: "配置变化", parentID: outer, frame: CGRect(x: 106, y: 154, width: 362, height: 230))
    try s.joinMapRegion(placementID: left.id, regionID: nested, x: 127, y: 224)
    try s.moveMapEntries([right], dx: 665 - right.x, dy: 243 - right.y)
    try session.refresh(s)
    let host = NSHostingView(rootView: MapOverview(s: session, store: s).background { MapGround() })
    let win = NSWindow(
      contentRect: CGRect(x: 20, y: 20, width: 1024, height: 660), styleMask: [.titled],
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    win.contentView = host
    win.makeKeyAndOrderFront(nil)
    defer {
      win.orderOut(nil)
      win.contentView = nil
      win.close()
    }
    try await Task.sleep(for: .milliseconds(350))
    try capture(host, "01-真实地域与独立问题")
    func surface(_ view: NSView, for id: String) -> RegionHitSurface? {
      if let v = view as? RegionHitSurface, v.chrome?.region.id == id { return v }
      for child in view.subviews { if let found = surface(child, for: id) { return found } }
      return nil
    }
    let rim = try #require(surface(host, for: outer))
    func nativePoint(_ at: CGPoint) -> CGPoint {
      let p = rim.convert(at, to: nil)
      return CGPoint(x: p.x, y: host.bounds.height - p.y)
    }
    let top = nativePoint(.zero).y
    let leftEdge = nativePoint(.zero).x
    #expect(abs(rim.bounds.width - 520 * 0.82) < 1)
    let interior = CGPoint(x: leftEdge + 28, y: top + 88)
    try mouse(win, .leftMouseDown, interior)
    try mouse(win, .leftMouseDragged, CGPoint(x: interior.x + 20, y: interior.y + 22))
    try mouse(win, .leftMouseUp, CGPoint(x: interior.x + 20, y: interior.y + 22))
    #expect(try s.canvasRegions().first { $0.id == outer }?.frame.minX == 60)
    let x = leftEdge + rim.bounds.width - 3
    let point = CGPoint(x: x, y: top + 126)
    let delta = CGSize(width: 56, height: 27)
    let pWindow = CGPoint(x: point.x, y: host.bounds.height - point.y)
    let nativeHit = host.hitTest(host.superview?.convert(pWindow, from: nil) ?? pWindow)
    let borderReceivedPointer = nativeHit === rim
    #expect(borderReceivedPointer)
    try mouse(win, .leftMouseDown, point)
    for part in 1...5 {
      try mouse(
        win, .leftMouseDragged,
        CGPoint(
          x: point.x + delta.width * Double(part) / 5, y: point.y + delta.height * Double(part) / 5),
        eventNumber: part + 1)
    }
    try mouse(
      win, .leftMouseUp, CGPoint(x: point.x + delta.width, y: point.y + delta.height),
      eventNumber: 8)
    try await Task.sleep(for: .milliseconds(180))
    let resized = try #require(s.canvasRegions().first { $0.id == outer })
    #expect(resized.frame.minX == 60)
    #expect(abs(resized.frame.width - 520 - delta.width / 0.82) < 1)
    #expect(try s.atlasMap().entries.first { $0.id == left.id }?.x == 127)
    let titlePoint = nativePoint(CGPoint(x: 43, y: 13))
    try mouse(win, .leftMouseDown, titlePoint)
    try mouse(win, .leftMouseDragged, CGPoint(x: titlePoint.x + delta.width, y: titlePoint.y + delta.height))
    try mouse(win, .leftMouseUp, CGPoint(x: titlePoint.x + delta.width, y: titlePoint.y + delta.height))
    try await Task.sleep(for: .milliseconds(180))
    let moved = try #require(s.canvasRegions().first { $0.id == outer })
    let dx = moved.frame.minX - 60
    #expect(abs(dx - delta.width / 0.82) < 1)
    let movedEntry = try #require(s.atlasMap().entries.first { $0.id == left.id })
    #expect(abs(movedEntry.x - 127 - dx) < 1)
    #expect(try s.atlasMap().entries.first { $0.id == right.id }?.x == 665)
    let toggle = nativePoint(CGPoint(x: 18, y: 13))
    try click(win, toggle)
    try await Task.sleep(for: .milliseconds(220))
    #expect(try s.canvasRegions().first { $0.id == outer }?.collapsed == true)
    #expect(try CanvasRegionTree(s.canvasRegions()).collapsedOwner(of: nested) == outer)
    #expect(try s.atlasMap().edges.filter { !$0.history }.count == 1)
    try capture(host, "02-折叠地域与原关系端点")
    try click(win, toggle)
    try await Task.sleep(for: .milliseconds(180))
    #expect(try s.canvasRegions().first { $0.id == outer }?.collapsed == false)
    #expect(try CanvasRegionTree(s.canvasRegions()).collapsedOwner(of: nested) == nil)

    let doubleClick: (CGPoint) throws -> Void = { point in
      let location = CGPoint(x: point.x, y: host.bounds.height - point.y)
      let target = try #require(host.hitTest(host.superview?.convert(location, from: nil) ?? location) as? MapSurface)
      let event = try #require(NSEvent.mouseEvent(
        with: .leftMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 2, pressure: 1))
      target.mouseDown(with: event)
    }
    // Previously selected region, then a global double click and an unselected region interior.
    try click(win, nativePoint(CGPoint(x: 60, y: 12)))
    struct Camera: Codable { var x = 22.0, y = 24.0 }
    let formerCamera = try s.readViewState(Camera.self, key: "map.camera") ?? Camera()
    try doubleClick(CGPoint(x: 950, y: 580))
    try await Task.sleep(for: .milliseconds(690))
    let global = try #require(s.canvasDrafts().first)
    #expect(global.regionID == nil && global.topicID == nil && global.referenceID == nil)
    // Opening the global draft frames it. Pan back to a visible, unoccupied part of the region.
    let after = try #require(try s.readViewState(Camera.self, key: "map.camera"))
    func surfaceBelow(_ view: NSView) -> MapSurface? {
      if let surface = view as? MapSurface { return surface }
      return view.subviews.compactMap(surfaceBelow).first
    }
    let canvas = try #require(surfaceBelow(host))
    canvas.pan?(formerCamera.x-after.x, formerCamera.y-after.y)
    try await Task.sleep(for: .milliseconds(150))
    try doubleClick(nativePoint(CGPoint(x: 24, y: 72)))
    try await Task.sleep(for: .milliseconds(150))
    let local = try #require(s.canvasDrafts().first { $0.id != global.id })
    #expect(local.regionID == outer && local.topicID == moved.topicID && local.referenceID == nil)
    for (draft, title) in [(global, "全局恢复问题"), (local, "地域恢复问题")] {
      let ready = try s.editCanvasQuestion(draft, text: title)
      let submitted = try s.start(question: title, canvas: ready)
      let map = try s.atlasMap()
      let placed = try #require(map.entries.first { $0.target == submitted.turnID })
      #expect(placed.regionID == draft.regionID)
      #expect(try s.topicIDsForPlacement(placed.id) == Set([draft.topicID].compactMap { $0 }))
      #expect(!map.edges.contains { $0.to == submitted.turnID })
    }
  }
}
