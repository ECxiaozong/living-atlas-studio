import Foundation
import Testing
@testable import AtlasCore

@Suite struct WaveTMediaTimestampTests {
  @Test func parsesAndFormatsMediaTimestampsSafely() {
    let runs = BoardInlineMarkdown.parse(
      "Jump to [04:12] or [1:02:15], ignore `[09:30]`, ignore [04:12](https://example.com), ignore [12:99] and $[01:05]$."
    )
    let timestamps = runs.compactMap { run -> (String, Double)? in
      guard let link = run.link, let secs = BoardInlineMarkdown.mediaTimestamp(from: link) else { return nil }
      return (run.text, secs)
    }
    #expect(timestamps.count == 2)
    #expect(timestamps[0].0 == "[04:12]" && timestamps[0].1 == 252)
    #expect(timestamps[1].0 == "[1:02:15]" && timestamps[1].1 == 3735)

    // Standard Markdown link using timestamp as label must stay a normal URL link
    #expect(runs.contains { $0.text == "04:12" && $0.link == "https://example.com" })
    // Code span must stay literal code
    #expect(runs.contains { $0.code && $0.text == "[09:30]" && $0.link == nil })

    #expect(BoardInlineMarkdown.formatMediaTimestamp(252) == "04:12")
    #expect(BoardInlineMarkdown.formatMediaTimestamp(3735) == "1:02:15")
    #expect(BoardInlineMarkdown.formatMediaTimestamp(0) == "00:00")

    let html = BoardInlineMarkdown.html("Listen at [04:12] for {{key claim}}.")
    #expect(html.contains("<span class=\"atlas-time\" data-seconds=\"252\">[04:12]</span>"))
    #expect(html.contains("<mark class=\"atlas-cloze\">key claim</mark>"))
  }
}
