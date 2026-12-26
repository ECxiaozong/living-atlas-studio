import Foundation
import GRDB
import Testing
@testable import AtlasCore

@Suite struct LecturePluginDecouplingTests {
  private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

  @Test func marketplaceInstallsLectureStudioWithBilingualKeywords() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(LectureStudioPlugin.pluginID == "atlas-lecture-studio")
    let catalog = await PluginMarketplaceRegistry.catalog(from: nil)
    let item = try #require(catalog.items.first { $0.id == LectureStudioPlugin.pluginID })
    try #require(item.downloadUrl == nil)
    let plugin = try await item.install(into: root)
    #expect(plugin.id == LectureStudioPlugin.pluginID)
    #expect(plugin.isWidgetPlugin)
    #expect(plugin.keywords == "lecture classroom blackboard teaching prompter 授课 黑板 网课 提词器 课堂")
  }

  @Test func lectureStudioRequiresInstallationAndEnabledPreference() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    #expect(!LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
    let plugin = try LocalPluginRegistry.installLectureStudio(in: root)
    #expect(LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
    LocalPluginRegistry.setEnabled(false, pluginID: plugin.id, defaults: defaults)
    #expect(!LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
    LocalPluginRegistry.setEnabled(true, pluginID: plugin.id, defaults: defaults)
    #expect(LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
    try LocalPluginRegistry.uninstall(plugin)
    #expect(!LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
  }

  @Test func commandPluginOnlyEnablesItsOwnIDInItsInstallDirectory() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let command = try LocalPluginRegistry.installSamplePlugin(in: root)
    #expect(LocalPluginRegistry.isPluginEnabled(command.id, in: root, defaults: defaults))
    #expect(!LocalPluginRegistry.isPluginEnabled(command.id, in: command.directory, defaults: defaults))
    #expect(!LocalPluginRegistry.isLectureStudioEnabled(in: root, defaults: defaults))
    LocalPluginRegistry.setEnabled(false, pluginID: command.id, defaults: defaults)
    #expect(!LocalPluginRegistry.isPluginEnabled(command.id, in: root, defaults: defaults))
  }

  @Test func classroomControlVisibility() {
    #expect(!BlackboardSettings.shouldExposeClassroomControls(pluginEnabled: false, blackboardEnabled: false))
    #expect(BlackboardSettings.shouldExposeClassroomControls(pluginEnabled: false, blackboardEnabled: true))
    #expect(BlackboardSettings.shouldExposeClassroomControls(pluginEnabled: true, blackboardEnabled: false))
    #expect(BlackboardSettings.shouldExposeClassroomControls(pluginEnabled: true, blackboardEnabled: true))
  }

  @Test func creatingAndReadingOrdinaryCanvasesLeavesBlackboardSettingsAbsent() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    #expect(try store.blackboardSettings().enabled == false)
    let view = try store.createCanvasView(title: "Notes")
    #expect(!view.blackboardMode)
    #expect(try store.canvas(view.id).blackboardSettings().enabled == false)
    let keys = try store.database.read { db in
      try String.fetchAll(db, sql: "SELECT key FROM workspace_settings WHERE key GLOB 'view.canvas.blackboard.*'")
    }
    #expect(keys.isEmpty)
  }

  @Test func savedBlackboardCanBeReopenedAndExitedWithoutPlugin() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let id: String = try {
      let store = try AtlasStore(directory: root)
      return try store.createCanvasView(title: "Class", blackboardMode: true).id
    }()
    let reopened = try AtlasStore(directory: root)
    let canvas = reopened.canvas(id)
    let settings = try canvas.blackboardSettings()
    #expect(settings.enabled)
    #expect(BlackboardSettings.shouldExposeClassroomControls(pluginEnabled: false, blackboardEnabled: settings.enabled))
    try canvas.setBlackboardSettings(.init(false))
    #expect(try canvas.blackboardSettings().enabled == false)
  }
}
