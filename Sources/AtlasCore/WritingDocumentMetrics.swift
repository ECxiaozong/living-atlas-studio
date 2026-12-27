import Foundation

/// Lightweight, code-block-safe document telemetry and heading outline for the Markdown Writing Studio.
public struct WritingDocumentMetrics: Equatable, Sendable {
  public struct Heading: Identifiable, Equatable, Sendable {
    public let id: Int
    public let level: Int
    public let title: String
    public let utf16Offset: Int

    public init(id: Int, level: Int, title: String, utf16Offset: Int = 0) {
      self.id = id
      self.level = level
      self.title = title
      self.utf16Offset = utf16Offset
    }
  }

  public let reading: BoardReadingStats
  public let wikiLinkCount: Int
  public let clozeCount: Int
  public let timestampCount: Int
  public let headings: [Heading]

  public init(_ markdown: String) {
    self.reading = BoardReadingStats(markdown)
    self.clozeCount = RecallClozeParse.parse(markdown)?.clozeCount ?? 0

    var wikiLinks = 0
    var timestamps = 0
    var extractedHeadings: [Heading] = []
    var fence: (marker: Character, length: Int)?

    for (lineIndex, rawLine) in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
      let trimmed = rawLine.drop(while: { $0 == " " || $0 == "\t" })
      if let marker = trimmed.first, marker == "`" || marker == "~" {
        let run = trimmed.prefix { $0 == marker }
        if let open = fence {
          if marker == open.marker, run.count >= open.length,
             trimmed[run.endIndex...].allSatisfy(\.isWhitespace) {
            fence = nil
            continue
          }
        } else if run.count >= 3 {
          fence = (marker, run.count)
          continue
        }
      }
      if fence != nil { continue }

      // ATX Heading (# .. ###### followed by whitespace)
      if trimmed.first == "#" {
        let hashes = trimmed.prefix { $0 == "#" }
        if (1...6).contains(hashes.count) {
          let rest = trimmed[hashes.endIndex...]
          if let first = rest.first, first == " " || first == "\t" {
            let clean = BoardInlineMarkdown.plainText(
              String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
                .replacing(#/\s+#+\s*$/#, with: "")
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
              let offset = rawLine.startIndex.utf16Offset(in: markdown)
              extractedHeadings.append(Heading(id: lineIndex, level: hashes.count, title: clean, utf16Offset: offset))
            }
          }
        }
      }

      // Count wiki links and media timestamps via the shared code/math-safe inline parser
      let lineStr = String(rawLine)
      if lineStr.contains("[") {
        let runs = BoardInlineMarkdown.parse(lineStr)
        var lastLink: String?
        for run in runs where !run.code {
          guard let href = run.link else {
            lastLink = nil
            continue
          }
          if href == lastLink { continue }
          lastLink = href
          if BoardInlineMarkdown.atlasTarget(from: href) != nil {
            wikiLinks += 1
          } else if BoardInlineMarkdown.mediaTimestamp(from: href) != nil {
            timestamps += 1
          }
        }
      }
    }

    self.wikiLinkCount = wikiLinks
    self.timestampCount = timestamps
    self.headings = extractedHeadings
  }
}
