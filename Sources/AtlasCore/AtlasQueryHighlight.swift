import Foundation

public enum AtlasQueryHighlight {
  static let matchOptions: String.CompareOptions = [.caseInsensitive, .widthInsensitive]

  /// Returns whole-character ranges in the original text, coalescing touching matches.
  public static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
    guard !text.isEmpty, !query.isEmpty else { return [] }
    let terms = Set<Substring>(query.split(whereSeparator: \.isWhitespace)).sorted { $0.count > $1.count }
    var matches: [Range<String.Index>] = []
    for term in terms {
      var start = text.startIndex
      while start < text.endIndex,
        let match = text.range(of: term, options: matchOptions, range: start..<text.endIndex),
        !match.isEmpty {
        matches.append(characterRange(containing: match, in: text))
        // The next occurrence can start inside this one (e.g. "ana" in "banana").
        start = text.unicodeScalars.index(after: match.lowerBound)
      }
    }

    var merged: [Range<String.Index>] = []
    for match in matches.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = merged.last, match.lowerBound <= last.upperBound {
        merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, match.upperBound)
      } else {
        merged.append(match)
      }
    }
    return merged
  }

  private static func characterRange(containing match: Range<String.Index>, in text: String) -> Range<String.Index> {
    var lower = match.lowerBound
    var upper = match.upperBound
    while String.Index(lower, within: text) == nil { text.unicodeScalars.formIndex(before: &lower) }
    while String.Index(upper, within: text) == nil { text.unicodeScalars.formIndex(after: &upper) }
    return lower..<upper
  }
}
