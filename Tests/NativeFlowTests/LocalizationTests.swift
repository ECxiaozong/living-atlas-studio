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

  private func resourceBundle(_ target: String) throws -> Bundle {
    let products = Bundle.module.bundleURL.deletingLastPathComponent()
    return try #require(Bundle(url: products.appendingPathComponent("LivingAtlasMac_\(target).bundle")))
  }

  private func table(_ bundle: Bundle, _ language: String) throws -> [String: String] {
    let resources = try #require(bundle.resourceURL)
    let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
    return try #require(plist as? [String: String])
  }

  @Test(arguments: ["LivingAtlas", "AtlasCore", "AtlasIPC"])
  func packagedEnglishMatchesDevelopmentKeys(_ target: String) throws {
    let bundle = try resourceBundle(target)
    let chinese = try table(bundle, "zh-Hans")
    let english = try table(bundle, "en")
    #expect(!chinese.isEmpty)
    #expect(english.keys == chinese.keys)
    let locale = Locale(identifier: "en_US")
    if target == "LivingAtlas" {
      let group = try #require(english["collaborator.group"])
      let hit = try #require(english["collaborator.cacheHit"])
      #expect(String(format: group, locale: locale, "Design", 3) == "Group: Design · Cards: 3")
      #expect(String(format: hit, locale: locale, 80) == "Cache hit rate: 80%")
      #expect(chinese["collaborator.open"] == "打开噗噗")
      #expect(english["outline.title"] == "Board Outline")
      #expect(chinese["outline.title"] == "画板大纲")
      let counts = try #require(english["outline.totals"])
      #expect(String(format: counts, locale: locale, 2, 7) == "Regions 2 · Cards 7")
    } else {
      if target == "AtlasCore" {
        #expect(english["shareReader.previous"] == "← Prev" && english["shareReader.next"] == "Next →")
        #expect(chinese["shareReader.previous"] == "← 上一张" && chinese["shareReader.next"] == "下一张 →")
        #expect(english["outline.looseCards"] == "Loose Cards")
        #expect(chinese["outline.looseCards"] == "未分组卡片")
      }
      let manifest = try #require(english["plugins.doctorManifestID"])
      #expect(String(format: manifest, locale: locale, "abc", "xyz") == "The manifest ID is abc and the folder name is xyz.")
      #expect(english["cli.layoutHelp"]?.hasPrefix("auto arranges groups") == true)
    }
  }

  @Test func boardTerminologyInMenusAndFeedback() throws {
    let english = try resourceBundle("LivingAtlas").preferredLocalizations.first == "en"
    #expect(AtlasL10n.Navigation.画布操作帮助 == (english ? "Board Help" : "画板操作帮助"))
    #expect(AtlasL10n.Board.同步设计画板 == (english ? "Sync Board Structure" : "同步画板结构"))
    #expect(AtlasL10n.Canvas.展开为设计画板 == (english ? "Expand into Board" : "展开为画板"))
    #expect(AtlasL10n.Collaborator.open == (english ? "Open Pupu" : "打开噗噗"))
    #expect(AtlasL10n.Collaborator.group("Design", 3) == (english ? "Group: Design · Cards: 3" : "分组：Design（含 3 张卡片）"))
  }

  @Test func swiftPackageBundlesResolveDisplayTextAndFormattedValues() throws {
    let english = try resourceBundle("LivingAtlas").preferredLocalizations.first == "en"
    #expect(try AtlasL10n.verifyResources() > 0)
    #expect(try CoreL10n.verifyResources() > 0)
    #expect(MapRelation.related_to.rawValue == "related_to")
    #expect(MapRelation.related_to.label == (english ? "Related" : "相关"))
    #expect(AtlasL10n.Feedback.removedCards(3) == (english ? "Removed 3 cards · Press ⌘Z to undo" : "已移出 3 张卡片 · 按 ⌘Z 撤销"))
    #expect(AtlasL10n.Settings.backupContents(2, "12 MB").contains(english ? "Attachments: 2 (12 MB)" : "2 个附件（12 MB）"))
    #expect(AgentFault.denied.code == "CAPABILITY_DENIED")
  }

  @Test func englishOfflineCommandsPreserveTitles() throws {
    #expect(PupuLocalAction.match("Export the board as Markdown") == .markdown)
    #expect(PupuLocalAction.match("How do I export as Markdown?") == nil)
    #expect(AssistantIntent.local("Open Field Notes")?.object == "Field Notes")
    #expect(AssistantIntent.local("Organize Field Notes")?.action == .organize)
    let move = try #require(AssistantIntent.local("Move Field Notes to the right of Sources"))
    #expect(move.object == "Field Notes" && move.relativeTo == "Sources" && move.position == .right)
  }
}
