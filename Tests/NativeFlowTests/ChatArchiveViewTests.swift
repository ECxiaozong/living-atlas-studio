import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct ChatArchiveViewTests {
  private func text(in view: NSView) -> NSTextView? {
    if let view = view as? NSTextView, view.accessibilityLabel() == "原消息正文" { return view }
    for child in view.subviews { if let found = text(in: child) { return found } }
    return nil
  }

  private func capture(_ view: NSView, name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["ATLAS_CHAT_REVIEW"] else { return }
    let destination = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: image)
    let png = try #require(image.representation(using: .png, properties: [:]))
    try png.write(to: destination.appendingPathComponent(name + ".png"))
  }

  private func click(in window: NSWindow, at pointFromTop: CGPoint) throws {
    let view = try #require(window.contentView)
    let point = CGPoint(x: pointFromTop.x, y: view.bounds.height - pointFromTop.y)
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(
        NSEvent.mouseEvent(
          with: kind, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
      window.sendEvent(event)
    }
  }

  @Test func appliedProjectionOpensExactOriginalAndForwardsUserSelectedReference() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
        "首版设计原型/资料/样本")
    let parsed = try ChatArchiveParser.preview(
      file: samples.appendingPathComponent("聊天导出样本.zip"), namespace: "项目合成样本")
    let conversation = try #require(parsed.conversations.first { $0.title == "屏幕旋转与进程恢复" })
    let receipt = try store.saveChatImport(parsed, selected: [conversation.id])
    let messages = try store.chatSources(archiveID: receipt.archiveID, selected: [conversation.id])
    let message = try #require(messages.first { $0.externalID == "m2" })
    let excerpt = try ChatArchiveExcerpt.capture(
      message, range: (message.body as NSString).range(of: "可保存一个小而明确的查询键，再按当前数据重新查询。"))
    let plan = try store.proposeChatProjection(
      [
        ChatProjectionItem(
          kind: .excerpt, title: "进程结束后的查询依据", body: excerpt.exact, sources: [excerpt])
      ], permittedVersionIDs: [message.id])
    let applied = try store.applyChatProjection(plan.id)
    var forwarded: String?
    let view = NSHostingView(
      rootView: ChatArchiveImportView(
        store: store, projectionNodeID: applied.changes[0].nodeID, onQuestion: { forwarded = $0 }))
    let window = NSWindow(
      contentRect: NSRect(x: 20, y: 20, width: 820, height: 600), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderBack(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
      window.close()
    }
    try await Task.sleep(for: .milliseconds(500))
    try capture(view, name: "01-已应用转换与原句入口")
    try click(in: window, at: CGPoint(x: 170, y: 244))
    try await Task.sleep(for: .milliseconds(300))
    let original = try #require(text(in: view))
    #expect(
      (original.string as NSString).substring(with: original.selectedRange()) == excerpt.exact)
    try capture(view, name: "02-定位到原档消息与选段")
    let newRange = (message.body as NSString).range(of: "旧对象就不能再承担恢复工作")
    original.setSelectedRange(newRange)
    try await Task.sleep(for: .milliseconds(180))
    let rect = original.convert(original.visibleRect, to: nil)
    try click(in: window, at: CGPoint(x: 85, y: view.bounds.height - rect.minY + 23))
    try await Task.sleep(for: .milliseconds(180))
    let ref = try #require(forwarded)
    let origins = try store.chatOrigins(referenceID: ref)
    #expect(origins == [try ChatArchiveExcerpt.capture(message, range: newRange)])
  }
}
