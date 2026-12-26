import AtlasCore
import Foundation
import Testing
@testable import LivingAtlas

@MainActor @Suite(.serialized) struct WaveB1SettingsAndOnboardingTests {
  private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  private let suite = UUID().uuidString

  @Test func presetsPreservePastedKey() throws {
    var draft = APIModelDraft()
    #expect(draft.model == "deepseek-chat")
    #expect(!draft.dirty)
    draft.secret = "mock-paste"
    draft.address = "https://example.invalid/v1"
    #expect(draft.secret == "mock-paste")
    #expect(draft.needsKeyConfirmation)
    let cases: [(APIProviderPreset, String, String)] = [
      (.deepSeek, "https://api.deepseek.com/v1", "deepseek-chat"),
      (.openAI, "https://api.openai.com/v1", "gpt-4o-mini"),
      (.gemini, "https://generativelanguage.googleapis.com/v1beta/openai", "gemini-2.5-flash"),
      (.ollama, "http://127.0.0.1:11434/v1", "qwen2.5:7b")
    ]
    for (preset, address, model) in cases {
      draft.select(preset)
      #expect(draft.needsKeyConfirmation == (preset != .deepSeek))
      #expect(draft.preset == preset)
      #expect(try draft.parsed().endpoint.absoluteString == address + "/chat/completions")
      draft.select(.custom)
      #expect(draft.preset == .custom)
      #expect(draft.address == address)
      #expect(draft.model == model)
      #expect(draft.secret == "mock-paste")
    }
  }

  @Test func profileSaveSurvivesClosingSettings() async throws {
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let inbox = GlobalInboxController(environment: ["LIVING_ATLAS_TRIAL_HOME": root.path], recognizeImage: nil)
    let session = Session(defaults: defaults, inbox: inbox)
    var draft = APIModelDraft()
    draft.select(.ollama)
    #expect(draft.dirty)
    await #expect(throws: URLError.self) {
      _ = try await draft.testAndSave(in: session) { _ in throw URLError(.cannotConnectToHost) }
    }
    #expect(session.profile == nil)
    #expect(defaults.data(forKey: "lastAPIProfile") == nil)
    draft = try await draft.testAndSave(in: session) { profile in
      #expect(profile.model == "qwen2.5:7b")
      #expect(session.profile == nil)
    }
    #expect(!draft.dirty)
    let profile = try #require(Session(defaults: defaults, inbox: inbox).profile)
    #expect(profile == session.profile)
    #expect(APIModelDraft(profile: profile).preset == .ollama)
    draft.model = ""
    #expect(throws: ServiceError.self) { try draft.save(in: session) }
    #expect(session.profile == profile)
  }

  @Test func offlineStarterHasAnchorsAndSeparateCardFrames() throws {
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let environment = ["LIVING_ATLAS_TRIAL_HOME": root.path]
    let parent = Session.projectRoot(environment: environment)
    #expect(parent.path.hasPrefix(root.path + "/"))
    #expect(Session.projectRoot(environment: [:]).path == FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Documents/Living Atlas").path)
    let session = Session(defaults: defaults, inbox: GlobalInboxController(environment: environment, recognizeImage: nil),
      atlasParent: parent) { _ in Issue.record("Unexpected credential lookup"); return nil }
    session.openFirstAtlas()
    #expect(session.folder?.deletingLastPathComponent().path == parent.resolvingSymlinksInPath().path)
    session.exploreStarterAtlas()
    try #require(session.error.isEmpty, "\(session.error)")
    #expect(session.profile == nil)
    let store = try #require(session.store)
    #expect(store.directory.lastPathComponent == "示例图谱 · Living Atlas")
    let notes = try store.writings()
    try #require(notes.count == 1)
    let note = notes[0]
    #expect(note.kind == .markdown)
    let version = try #require(note.currentVersionID)
    let body = try store.markdownVersion(version, documentID: note.id).body
    let runs = try store.runs()
    #expect(runs.count == 2)
    #expect(Set(runs.compactMap(\.sourceQuote)).count == 2)
    for run in runs {
      #expect(run.status == .completed && run.reason == "supplied")
      #expect(!run.question.isEmpty && !run.answer.isEmpty)
      let quote = try #require(run.sourceQuote)
      #expect(!quote.isEmpty && body.contains(quote))
      let ref = try #require(run.sourceReferenceID)
      #expect(try store.writingSourceTarget(ref)?.versionID == version)
    }
    let map = try store.atlasMap()
    #expect(map.entries.count == 3)
    let groups = try store.canvasRegions()
    try #require(groups.count == 1)
    let group = groups[0]
    let members = map.entries.filter { $0.regionID == group.id }
    #expect(Set(members.map(\.target)) == Set(runs.map(\.turnID)))
    let camera = try #require(try store.readViewState(MapCamera.self, key: "map.camera"))
    #expect(!camera.overview)
    let viewport = CGRect(x: -camera.x / camera.zoom, y: -camera.y / camera.zoom,
      width: 928 / camera.zoom, height: 620 / camera.zoom)
    #expect(viewport.contains(group.frame))
    for (index, card) in map.entries.enumerated() {
      let frame = CanvasFootprint.reserved(card)
      #expect(card.expanded)
      #expect(viewport.contains(frame))
      #expect(card.target == note.id ? !group.frame.intersects(frame) : group.frame.contains(frame))
      for other in map.entries.dropFirst(index + 1) {
        #expect(!frame.intersects(CanvasFootprint.reserved(other)))
      }
    }
    let edges = map.edges.filter { $0.relationKind == .supports }
    try #require(edges.count == 1)
    #expect(Set([edges[0].from, edges[0].to]) == Set(runs.map(\.turnID)))
    try store.renameMapRegion(group.id, title: "My edits")
    session.exploreStarterAtlas()
    #expect(try session.store?.canvasRegions().first?.title == "My edits")
    #expect(session.runs.count == 2)
  }

  @Test func trialInboxesStaySeparate() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    func controller(_ home: String) -> GlobalInboxController {
      GlobalInboxController(environment: ["LIVING_ATLAS_TRIAL_HOME": root.appendingPathComponent(home).path],
        recognizeImage: nil)
    }
    let first = controller("first")
    #expect(first.store.directory.path == root.resolvingSymlinksInPath().appendingPathComponent("first/Inbox").path)
    try first.save(body: "First trial")
    #expect(controller("second").notes.isEmpty)
    #expect(controller("first").notes.map(\.body) == ["First trial"])
  }

  @Test func shortcutsAndInlineCodeRequirePluginCapabilities() throws {
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    func shortcuts() -> Int { SettingsCenterView.lectureShortcuts(defaults: defaults, directory: root).count }
    #expect(shortcuts() == 0)
    let sidebar = try LocalPluginRegistry.installGitHubSyncPlugin(in: root)
    #expect(!PluginManagerPanel.supportsCardCode(sidebar))
    let lecture = try LocalPluginRegistry.installLectureStudio(in: root)
    #expect(PluginManagerPanel.supportsCardCode(lecture))
    #expect(shortcuts() == 6)
    LocalPluginRegistry.setEnabled(false, pluginID: lecture.id, defaults: defaults)
    #expect(shortcuts() == 0)
  }
}
