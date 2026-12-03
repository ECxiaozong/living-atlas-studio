import Foundation

public struct BoardReadingStats: Equatable, Sendable {
  public let cjkCount: Int
  public let latinWordCount: Int

  public var totalUnits: Int { cjkCount + latinWordCount }
  public var estimatedMinutes: Int {
    guard totalUnits > 0 else { return 0 }
    return max(1, Int(ceil(Double(cjkCount) / 300 + Double(latinWordCount) / 220)))
  }

  // Match a single East Asian unit or a Latin/digit word, including contractions.
  private static let units = try! NSRegularExpression(pattern:
    #"([\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{sc=Hangul}ーｰ])\p{M}*|[\p{sc=Latin}\p{Nd}][\p{sc=Latin}\p{Nd}\p{M}]*(?:['’][\p{sc=Latin}\p{Nd}][\p{sc=Latin}\p{Nd}\p{M}]*)*"#)

  public init(_ markdown: String) {
    var cjk = 0
    var words = 0
    var fence: (marker: Character, length: Int)?
    for line in markdown.split(whereSeparator: \.isNewline) {
      let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
      if let marker = trimmed.first, marker == "`" || marker == "~" {
        let run = trimmed.prefix { $0 == marker }
        if let open = fence {
          if marker == open.marker, run.count >= open.length,
            trimmed[run.endIndex...].allSatisfy(\.isWhitespace) {
            fence = nil
            continue
          }
        } else if run.count >= 3, marker != "`" || !trimmed[run.endIndex...].contains("`") {
          fence = (marker, run.count)
          continue
        }
      }

      let plain = fence == nil ? BoardInlineMarkdown.plainText(String(line)) : String(line)
      let text = plain.precomposedStringWithCanonicalMapping
      Self.units.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
        guard let match else { return }
        if match.range(at: 1).location == NSNotFound { words += 1 } else { cjk += 1 }
      }
    }
    cjkCount = cjk
    latinWordCount = words
  }

  public init(cardBodies: some Sequence<String>) {
    var cjk = 0
    var words = 0
    for body in cardBodies {
      let card = Self(BoardWidgetDescriptor.extract(from: body).displayMarkdown)
      cjk += card.cjkCount
      words += card.latinWordCount
    }
    cjkCount = cjk
    latinWordCount = words
  }

  public func summary(language: String? = nil) -> String {
    guard totalUnits > 0 else { return "" }
    return CoreL10n.ReadingStats.summary(totalUnits, estimatedMinutes, language: language)
  }

  public static func summary(for markdown: String, language: String? = nil) -> String {
    Self(markdown).summary(language: language)
  }
}
