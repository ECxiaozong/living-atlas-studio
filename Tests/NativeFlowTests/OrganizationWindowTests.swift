import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor @Suite(.serialized) struct OrganizationWindowTests {
  private func capture(_ view: NSView, _ name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["ATLAS_ORGANIZATION_REVIEW"] else {
      return
    }
    let url = URL(fileURLWithPath: folder)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(
      to: url.appendingPathComponent(name + ".png"))
  }
  private func mapPixels(_ view: NSView) throws -> Data {
    let rect = CGRect(
      x: 0, y: view.isFlipped ? 280 : view.bounds.height - 400, width: view.bounds.width,
      height: 120)
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: rect))
    view.cacheDisplay(in: rect, to: rep)
    return try #require(rep.representation(using: .png, properties: [:]))
  }
  private func action(_ label: String, in window: NSWindow) -> Bool {
    var seen = Set<ObjectIdentifier>()
    func locate(_ object: AnyObject) -> Bool {
      guard seen.insert(ObjectIdentifier(object)).inserted,
        let ax = object as? NSAccessibilityProtocol
      else { return false }
      let id = ax.accessibilityLabel() ?? ""
      if id == label { return ax.accessibilityPerformPress() }
      return (ax.accessibilityChildren() ?? []).contains { locate($0 as AnyObject) }
    }
    return locate(window)
  }
  private func click(_ w: NSWindow, _ x: Double, _ y: Double) throws {
    let v = try #require(w.contentView)
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let e = try #require(
        NSEvent.mouseEvent(
          with: kind, location: CGPoint(x: x, y: v.bounds.height - y), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
          context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
      w.sendEvent(e)
    }
  }
  @Test func sameViewportShowsDraftOnlyUntilApplyAndUndo() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let store = try AtlasStore(directory: url)
    struct Fixture: Decodable {
      struct Row: Decodable { let id, question, body: String }
      let records: [Row]
    }
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        "验证/R6整理对照/A-冻结输入.json")
    let input = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file))
    var ids: [String] = []
    for row in input.records.prefix(3) {
      let p = try ChatArchiveParser.pasted(row.question + "\n" + row.body, namespace: "工程冻结 A")
      let r = try store.saveChatImport(p, selected: [p.conversations[0].id])
      let src = try #require(
        store.chatSources(archiveID: r.archiveID, selected: Set(r.completed)).first)
      let e = try ChatArchiveExcerpt.capture(
        src, range: NSRange(location: 0, length: (src.body as NSString).length))
      let plan = try store.proposeChatProjection(
        [.init(kind: .excerpt, title: row.id + " · " + row.question, body: e.exact, sources: [e])],
        permittedVersionIDs: [src.id])
      ids.append("map.content." + (try store.applyChatProjection(plan.id)).changes[0].nodeID)
    }
    let scope = try store.organizationScope(placements: Set(ids), allowed: [.move, .relate])
    let move = OrganizationEdit(
      id: "move", action: .move, target: ids[2], reason: "把进程结束时的恢复条件放在配置变化旁，保留两段原回答。", x: 410,
      y: 222)
    let edge = OrganizationEdit(
      id: "compare", action: .relate, target: ids[1], reason: "两者区分配置变化和进程结束，各自保留适用条件。",
      peer: ids[2], relation: "compares")
    let plan = try store.previewOrganization(scope, edits: [move, edge], title: "状态恢复 · 事件条件对照")
    let host = NSHostingView(rootView: OrganizationDesk(store: store, initialPlanID: plan.id))
    let w = NSWindow(
      contentRect: .init(x: 22, y: 22, width: 1080, height: 840), styleMask: [.titled],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = host
    w.makeKeyAndOrderFront(nil)
    defer {
      w.orderOut(nil)
      w.contentView = nil
      w.close()
    }
    try await Task.sleep(for: .milliseconds(500))
    try capture(host, "02-待决定同相机整理后")
    let later = try mapPixels(host)
    if !action("整理前", in: w) { try click(w, 54, 149) }
    try await Task.sleep(for: .milliseconds(220))
    try capture(host, "01-待决定同相机整理前")
    #expect(try mapPixels(host) != later)
    #expect(try store.organizationPlans().first?.status == "reviewable")
    if !action("应用选中修改", in: w) { try click(w, 72, 753) }
    try await Task.sleep(for: .milliseconds(250))
    try capture(host, "03-应用后历史")
    #expect(try store.organizationPlans().first?.status == "applied")
    if !action("撤回整批", in: w) { try click(w, 66, 753) }
    try await Task.sleep(for: .milliseconds(200))
    #expect(try store.organizationPlans().first?.status == "rolled_back")
    w.setContentSize(CGSize(width: 960, height: 640))
    try await Task.sleep(for: .milliseconds(220))
    try capture(host, "04-撤回后的窄窗口")
  }
}
