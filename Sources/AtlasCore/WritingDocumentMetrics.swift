import Foundation

/// Lightweight, code-block-safe document telemetry, navigable token spans, and heading outline for the Markdown Writing Studio.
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

  public struct Span: Equatable, Sendable {
    public let location: Int
    public let length: Int

    public init(location: Int, length: Int) {
      self.location = location
      self.length = length
    }
  }

  public let reading: BoardReadingStats
  public let wikiLinkSpans: [Span]
  public let clozeSpans: [Span]
  public let timestampSpans: [Span]
  public let headings: [Heading]

  public var wikiLinkCount: Int { wikiLinkSpans.count }
  public var clozeCount: Int { clozeSpans.count }
  public var timestampCount: Int { timestampSpans.count }

  public init(_ markdown: String) {
    self.reading = BoardReadingStats(markdown)
    self.clozeSpans = RecallClozeParse.utf16Spans(in: markdown).map { Span(location: $0.location, length: $0.length) }

    var extractedWikiLinks: [Span] = []
    var extractedTimestamps: [Span] = []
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

      let lineBaseUTF16 = rawLine.startIndex.utf16Offset(in: markdown)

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
              extractedHeadings.append(Heading(id: lineIndex, level: hashes.count, title: clean, utf16Offset: lineBaseUTF16))
            }
          }
        }
      }

      // Scan wiki links (`[[...]]` or `[label](#atlas:...)`) and media timestamps (`[mm:ss]`)
      // with exact UTF-16 spans while skipping inline code spans, backslash escapes, and LaTeX math.
      if rawLine.contains("[") {
        let chars = Array(rawLine)
        let n = chars.count
        var utf16At = [Int](repeating: 0, count: n + 1)
        for idx in 0..<n {
          utf16At[idx + 1] = utf16At[idx] + chars[idx].utf16.count
        }
        var i = 0
        while i < n {
          let ch = chars[i]
          if ch == "\\", i + 1 < n {
            i += 2
            continue
          }
          if ch == "`" {
            let ticks = chars[i...].prefix { $0 == "`" }.count
            i = BoardInlineMarkdown.findCodeClosing(chars, from: i + ticks, tickCount: ticks).map { $0 + ticks } ?? (i + ticks)
            continue
          }
          if ch == "$", let end = BoardInlineMarkdown.skipMathSpan(chars, from: i) {
            i = end
            continue
          }
          if ch == "[" {
            if let (_, href, next) = BoardInlineMarkdown.matchWikiLink(chars, from: i),
               BoardInlineMarkdown.atlasTarget(from: href) != nil {
              extractedWikiLinks.append(Span(location: lineBaseUTF16 + utf16At[i], length: utf16At[next] - utf16At[i]))
              i = next
              continue
            }
            if let (_, href, next) = BoardInlineMarkdown.matchLink(chars, from: i) {
              if BoardInlineMarkdown.atlasTarget(from: href) != nil {
                extractedWikiLinks.append(Span(location: lineBaseUTF16 + utf16At[i], length: utf16At[next] - utf16At[i]))
              } else if BoardInlineMarkdown.mediaTimestamp(from: href) != nil {
                extractedTimestamps.append(Span(location: lineBaseUTF16 + utf16At[i], length: utf16At[next] - utf16At[i]))
              }
              i = next
              continue
            }
            if let (_, _, next) = BoardInlineMarkdown.matchMediaTimestamp(chars, from: i) {
              extractedTimestamps.append(Span(location: lineBaseUTF16 + utf16At[i], length: utf16At[next] - utf16At[i]))
              i = next
              continue
            }
          }
          i += 1
        }
      }
    }

    self.wikiLinkSpans = extractedWikiLinks
    self.timestampSpans = extractedTimestamps
    self.headings = extractedHeadings
  }
}
