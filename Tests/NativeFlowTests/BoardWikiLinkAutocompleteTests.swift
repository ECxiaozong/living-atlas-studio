import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

struct BoardWikiLinkAutocompleteTests {
  private typealias Picker = BoardWikiLinkAutocomplete

  @Test func recognizesOnlyAnOpenTargetAtTheCaret() throws {
    for (text, query) in [("[[", ""), ("[[架构", "架构"), ("[[  架构 ", "架构")] {
      let active = try #require(Picker.activeQuery(in: text, cursorUTF16: text.utf16.count))
      #expect(active.range == NSRange(location: 0, length: text.utf16.count))
      #expect(active.query == query)
    }
    for text in ["[", "[[done]]", "[[target|alias", "[[two\nlines", "[[two\r\nlines", "[[two\u{2028}lines"] {
      #expect(Picker.activeQuery(in: text, cursorUTF16: text.utf16.count) == nil)
    }
    let prefix = "前一行 [[完成]]\n"
    let text = prefix + "[[笔记，继续"
    let cursor = prefix.utf16.count + 3
    let active = try #require(Picker.activeQuery(in: text, cursorUTF16: cursor))
    #expect(active.query == "笔")
    #expect(active.range == NSRange(location: prefix.utf16.count, length: 3))
    #expect(Picker.activeQuery(in: text, cursorUTF16: -1) == nil)
    #expect(Picker.activeQuery(in: text, cursorUTF16: text.utf16.count + 1) == nil)
    #expect(Picker.activeQuery(in: "[[😀", cursorUTF16: 3) == nil)
  }

  @Test func replacesOnlyTheActiveRangeIncludingAnAdjacentClosingPair() throws {
    let prefix = "🧑🏽‍💻 笔记 "
    let suffix = " 保留 [[别处]]"
    let candidate = BoardWikiLinkSuggestion(id: "region", title: "架构🌐", kind: .region)
    for closing in ["", "]]"] {
      let text = prefix + "[[ 架" + closing + suffix
      let active = try #require(Picker.activeQuery(in: text, cursorUTF16: (prefix + "[[ 架").utf16.count))
      #expect(active.query == "架")
      let applied = Picker.apply(candidate, in: text, range: active.range)
      #expect(applied.text == prefix + "[[架构🌐]]" + suffix)
      #expect(applied.cursorUTF16 == (prefix + "[[架构🌐]]").utf16.count)
    }
  }

  @Test func ranksMatchesAcrossKindsAndUsesVisibleCardTitles() {
    func region(_ title: String) -> CanvasRegion {
      .init(id: title, viewID: "canvas", title: title, topicID: nil, parentID: nil, frame: .zero,
        collapsed: false, revision: 1)
    }
    let card = MapEntry(id: "placement", kind: "content", target: "content", x: 0, y: 0, expanded: false)
    let regions = ["A café", "Ｃａｆｅ map", "Café"].map(region)
    let results = Picker.suggestions(query: "cafe", regions: regions, cards: [card], title: { _ in "Café card" })
    #expect(results.map(\.title) == ["Café", "Ｃａｆｅ map", "Café card", "A café"])
    #expect(results.map(\.kind) == [.region, .region, .card, .region])
    #expect(results[2].id == card.id)
    let many = (0..<12).map { region("Map " + String($0)) }
    #expect(Picker.suggestions(query: "", regions: many, cards: []).count == 8)
    #expect(Picker.suggestions(query: "unknown", regions: many, cards: []).isEmpty)
  }
}
