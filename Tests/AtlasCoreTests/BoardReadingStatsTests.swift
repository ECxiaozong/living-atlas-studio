import Testing
@testable import AtlasCore

struct BoardReadingStatsTests {
  @Test(arguments: ["", "  \n\t", "## **…** 📝"])
  func emptyText(_ text: String) {
    let stats = BoardReadingStats(text)
    #expect(stats.totalUnits == 0)
    #expect(stats.estimatedMinutes == 0)
    #expect(BoardReadingStats.summary(for: text, language: "zh-Hans").isEmpty)
    #expect(BoardReadingStats.summary(for: text, language: "en").isEmpty)
  }

  @Test func countsIdeographsKanaAndHangulIndividually() {
    let stats = BoardReadingStats("山𠀀 かな カード 한글")
    #expect(stats.cjkCount == 9)
    #expect(stats.latinWordCount == 0)
    #expect(stats.estimatedMinutes == 1)
  }

  @Test func countsLatinAndDigitsAcrossPunctuationAndWhitespace() {
    let stats = BoardReadingStats("Cafe\u{301}, don't re-read v2. 42!")
    #expect(stats.cjkCount == 0)
    #expect(stats.latinWordCount == 6)
    #expect(BoardReadingStats.summary(for: "field", language: "en") == "1 word · ~1 min")
    #expect(BoardReadingStats.summary(for: "field notes", language: "en") == "2 words · ~1 min")
  }

  @Test func weightsMixedScriptsBeforeRounding() {
    let oneMinute = String(repeating: "山", count: 150) + String(repeating: "field ", count: 110)
    let stats = BoardReadingStats(oneMinute)
    #expect(stats.cjkCount == 150 && stats.latinWordCount == 110)
    #expect(stats.totalUnits == 260)
    #expect(stats.estimatedMinutes == 1)
    #expect(BoardReadingStats(oneMinute + "记").estimatedMinutes == 2)
    #expect(BoardReadingStats(String(repeating: "field ", count: 221)).estimatedMinutes == 2)
  }

  @Test func aggregatesCardBodiesBeforeRoundingAndResetsMarkdownContextBetweenCards() {
    let bodies = [String(repeating: "山", count: 150), String(repeating: "field ", count: 110)]
    let stats = BoardReadingStats(cardBodies: bodies)
    #expect(stats.cjkCount == 150 && stats.latinWordCount == 110)
    #expect(stats.estimatedMinutes == 1)
    #expect(BoardReadingStats(cardBodies: bodies + ["图"]).estimatedMinutes == 2)

    let independent = BoardReadingStats(cardBodies: ["```\nfield", "[map](https://example.org)"])
    #expect(independent.totalUnits == 2)
    for empty in [[], ["", "## … 📝", "```atlas-widget\nplugin: timer\n```"]] {
      #expect(BoardReadingStats(cardBodies: empty).summary().isEmpty)
    }
  }

  @Test func countsVisibleMarkdownAndFencedContent() {
    let stats = BoardReadingStats("""
      ## **Field** _notes_
      [map 山](https://example.org/atlas_(survey)) and `log`
      ```swift
      let x = 2
      ```
      """)
    #expect(stats.cjkCount == 1)
    #expect(stats.latinWordCount == 8)
  }

  @Test func formatsBilingualSummary() {
    let text = String(repeating: "山", count: 420)
    #expect(BoardReadingStats.summary(for: text, language: "zh-Hans") == "420 字 · 约 2 分钟")
    #expect(BoardReadingStats.summary(for: text, language: "en") == "420 words · ~2 min")
  }
}
