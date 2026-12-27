import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAGHTMLShareObsidianAndSkillTests {
  @Test func exportedHTMLIncludesArchivalClozeAndTimestampStyles() async throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    _ = try f.store.quickCaptureCard(
      title: "知识锁机制",
      body: "用 {{认知突破}} 替代数值钥匙，参见 [04:12]。",
      status: BoardTag("已定稿", .sage),
      at: .zero
    )
    let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("WaveAG-\(UUID().uuidString).html")
    defer { try? FileManager.default.removeItem(at: outFile) }
    _ = try await BoardShareExporter.export(f.store, format: "html", to: outFile)
    let html = try String(contentsOf: outFile, encoding: .utf8)
    #expect(html.contains("mark.atlas-cloze{"))
    #expect(html.contains("span.atlas-time{"))
    #expect(html.contains("<mark class=\"atlas-cloze\">认知突破</mark>"))
    #expect(html.contains("<span class=\"atlas-time\" data-seconds=\"252\">[04:12]</span>"))
  }

  @Test func obsidianVaultMarksKnowledgeLockedCardsOnly() throws {
    let f = try BoardProjectionFixture()
    defer { f.cleanUp() }
    let locked = try f.store.quickCaptureCard(title: "锁定概念", body: "{{关键原理}}", at: .zero)
    let normal = try f.store.quickCaptureCard(title: "普通笔记", body: "一般记录", at: CGPoint(x: 320, y: 0))
    _ = try f.store.lockCardForRecall(placementID: locked.id)

    let lockedNote = try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: locked.id)
    let normalNote = try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: normal.id)
    #expect(lockedNote.contains("\nrecall_locked: true\n"))
    #expect(!normalNote.contains("recall_locked"))
  }

  @Test func bundledBoardSkillDocumentsEmergentCLIAndMCPTools() throws {
    let packageRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let skillURL = packageRoot.appendingPathComponent("Resources/Skills/living-atlas-board/SKILL.md")
    let skill = try String(contentsOf: skillURL, encoding: .utf8)
    #expect(skill.contains("atlas board bridges"))
    #expect(skill.contains("atlas board recall"))
    #expect(skill.contains("atlas board essay"))
    #expect(skill.contains("board_bridges"))
    #expect(skill.contains("board_recall"))
    #expect(skill.contains("board_essay"))
  }
}
