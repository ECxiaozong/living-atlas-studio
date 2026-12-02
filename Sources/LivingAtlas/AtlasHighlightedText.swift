import AtlasCore
import SwiftUI

extension Text {
  init(_ text: String, highlighting query: String) {
    let ranges = AtlasQueryHighlight.matchRanges(in: text, query: query)
    guard !ranges.isEmpty else {
      self.init(verbatim: text)
      return
    }
    var attributed = AttributedString(text)
    for range in ranges {
      if let selection = Range(range, in: attributed) {
        attributed[selection].backgroundColor = AtlasPalette.gold.opacity(0.28)
        attributed[selection].foregroundColor = AtlasPalette.ink
      }
    }
    self.init(attributed)
  }
}
