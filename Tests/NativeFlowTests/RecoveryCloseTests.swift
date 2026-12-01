import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

@MainActor
struct RecoveryCloseTests {
  private func waitForObserver(_ window: NSWindow) async throws {
    func mounted(_ view: NSView) -> Bool {
      if view is ProjectCloseObserver.Hook, view.window === window { return true }
      return view.subviews.contains(where: mounted)
    }
    let limit = Date.now.addingTimeInterval(6)
    while let view = window.contentView, Date.now < limit {
      view.layoutSubtreeIfNeeded()
      if mounted(view) { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw AtlasStoreError.invalid("测试窗口未挂载项目关闭观察器。")
  }

  @Test func closingWorkspaceWindowAndReceivingTerminationSaveChangedDrafts() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = tmp.appendingPathComponent("points")
    defaults.set(root.path, forKey: RecoveryPolicy.rootKey)
    let s = Session(defaults: defaults)
    try s.open(tmp.appendingPathComponent("Atlas"), creating: true)
    let store = try #require(s.store)
    try store.saveDraft("第一次关窗")
    let win = NSWindow(
      contentRect: NSRect(x: 20, y: 20, width: 400, height: 280), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    win.contentView = NSHostingView(
      rootView: ProjectCloseObserver { s.saveRecoveryPointsOnClose() })
    win.orderBack(nil)
    try await waitForObserver(win)
    win.close()
    let first = try #require(store.recoveryPoints(at: root).first)
    try store.saveDraft("退出应用时已保存")
    let center = NotificationCenter()
    let second = NSWindow(
      contentRect: NSRect(x: 30, y: 30, width: 400, height: 280), styleMask: [.titled],
      backing: .buffered, defer: false)
    second.isReleasedWhenClosed = false
    second.contentView = NSHostingView(
      rootView: ProjectCloseObserver(center: center, save: { s.saveRecoveryPointsOnClose() }))
    second.orderBack(nil)
    try await waitForObserver(second)
    center.post(name: NSApplication.willTerminateNotification, object: nil)
    let latest = try #require(store.recoveryPoints(at: root).first)
    #expect(latest != first)
    let restoredDir = tmp.appendingPathComponent("恢复")
    let restoredID = try AtlasStore.restoreProject(from: latest, to: restoredDir)
    defer { try? AtlasSearchIndex.removeCache(for: restoredDir, workspaceID: restoredID) }
    let recovered = try AtlasStore(directory: restoredDir)
    #expect(try recovered.loadDraft().text == "退出应用时已保存")
    second.contentView = nil
    second.close()
    win.contentView = nil
  }
}
