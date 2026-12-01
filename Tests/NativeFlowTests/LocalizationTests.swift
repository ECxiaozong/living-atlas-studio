import AtlasCore
import AtlasIPC
import Foundation
import Testing
@testable import LivingAtlas

struct LocalizationTests {
  @Test func catalogsAndTypedAccessorsAgree() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [root.appendingPathComponent("Tools/校验文案.py").path]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
  }

  @Test func boardTerminologyInMenusAndFeedback() {
    #expect(AtlasL10n.Navigation.画布操作帮助 == "画板操作帮助")
    #expect(AtlasL10n.Board.同步设计画板 == "同步画板结构")
    #expect(AtlasL10n.Canvas.展开为设计画板 == "展开为画板")
    #expect(AtlasL10n.Collaborator.open == "打开 AI 助手")
    #expect(AtlasL10n.Collaborator.group("机制", 3) == "分组：机制（含 3 张卡片）")
  }

  @Test func swiftPackageBundlesResolveDisplayTextAndFormattedValues() throws {
    #expect(try AtlasL10n.verifyResources() > 0)
    #expect(try CoreL10n.verifyResources() > 0)
    #expect(MapRelation.related_to.rawValue == "related_to")
    #expect(MapRelation.related_to.label == "相关")
    #expect(AtlasL10n.Feedback.removedCards(3) == "已移出 3 张卡片 · 按 ⌘Z 撤销")
    #expect(AtlasL10n.Settings.backupContents(2, "12 MB").contains("2 个附件（12 MB）"))
    #expect(AgentFault.denied.code == "CAPABILITY_DENIED")
  }
}
