import AtlasCore
import Foundation
import Testing

struct AtlasQueryHighlightTests {
  private func fragments(_ text: String, _ query: String) -> [String] {
    AtlasQueryHighlight.matchRanges(in: text, query: query).map { String(text[$0]) }
  }

  @Test func emptyInputsAndMissingTerms() {
    #expect(fragments("", "地图").isEmpty)
    #expect(fragments("地图", "").isEmpty)
    #expect(fragments("地图", " \t\n　").isEmpty)
    #expect(fragments("地图", "river").isEmpty)
  }

  @Test func repeatedTermsAcrossScriptsAppearInTextOrder() {
    #expect(fragments("Atlas · 地图 · ATLAS · 地图", "　地图\tatlas\n地图 ") ==
      ["Atlas", "地图", "ATLAS", "地图"])
  }

  @Test func ignoresCaseAndWidthButPreservesDiacriticsAndOriginalText() {
    #expect(fragments("ＡｔＬａｓ / atlas / ＡＴＬＡＳ", "aTlAs") == ["ＡｔＬａｓ", "atlas", "ＡＴＬＡＳ"])
    #expect(fragments("Cafe Café", "ＣＡＦＥ") == ["Cafe"])
  }

  @Test func mergesAdjacentNestedAndOverlappingTerms() {
    #expect(fragments("abcdef / abc", "ef bcd abc b") == ["abcdef", "abc"])
    #expect(fragments("地图Atlas", "atlas 地图") == ["地图Atlas"])
    #expect(fragments("banana / ana", "ana") == ["anana", "ana"])
  }

  @Test func rangesPreserveGraphemesAndMapToAttributedText() {
    let text = "🇨🇦 Cafe\u{301} 👩🏽‍💻 / CAFÉ"
    let ranges = AtlasQueryHighlight.matchRanges(in: text, query: "café 👩🏽‍💻 🇨🇦")
    let attributed = AttributedString(text)
    #expect(ranges.map { String(text[$0]) } == ["🇨🇦", "Cafe\u{301}", "👩🏽‍💻", "CAFÉ"])
    for range in ranges {
      #expect(text.indices.contains(range.lowerBound))
      #expect(range.upperBound == text.endIndex || text.indices.contains(range.upperBound))
      #expect(Range(range, in: attributed) != nil)
    }
  }

  @Test func isolatedVariationSelectorsDoNotAbsorbTheLineBreak() {
    let selector = "\u{FE0F}"
    #expect(fragments(selector + "\r\n" + selector, selector) == [selector, selector])
  }
}
