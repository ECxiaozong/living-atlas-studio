import Foundation

public enum BoardInlineMarkdown {
  static func oneLine(_ text: String) -> String {
    text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  public static func wikiLink(title: String, fallback: String) -> String {
    func target(_ text: String) -> String {
      oneLine(text)
        .replacingOccurrences(of: "[", with: "")
        .replacingOccurrences(of: "]", with: "")
        .replacingOccurrences(of: "|", with: "｜")
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    let name = [title, fallback].lazy.map(target).first { !$0.isEmpty } ?? "Untitled"
    return "[[\(name)]]"
  }

  public struct Run: Equatable, Sendable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var strikethrough: Bool
    public var code: Bool
    public var cloze: Bool
    public var link: String?

    public init(
      text: String,
      bold: Bool = false,
      italic: Bool = false,
      strikethrough: Bool = false,
      code: Bool = false,
      cloze: Bool = false,
      link: String? = nil
    ) {
      self.text = text
      self.bold = bold
      self.italic = italic
      self.strikethrough = strikethrough
      self.code = code
      self.cloze = cloze
      self.link = link
    }
  }

  private struct Style: Equatable {
    var bold = false
    var italic = false
    var strikethrough = false
    var cloze = false
    var link: String? = nil
  }

  /// Fast single-pass inline Markdown parser that intentionally avoids CommonMark's
  /// CJK punctuation flanking pitfalls (e.g. `**「...」**——`, `来自**...**（`).
  public static func parse(_ input: String) -> [Run] {
    guard !input.isEmpty else { return [] }
    let normalized = normalizeListBullets(input)
    guard hasPotentialMarkup(normalized) else { return [Run(text: normalized)] }
    var runs: [Run] = []
    parseSegment(Array(normalized), style: Style(), into: &runs)
    return mergeAdjacent(runs)
  }

  /// Returns visible text with Markdown delimiters removed (useful for layout sizing).
  public static func plainText(_ input: String) -> String {
    guard !input.isEmpty else { return "" }
    let normalized = normalizeListBullets(input)
    guard hasPotentialMarkup(normalized) else { return normalized }
    return parse(normalized).map(\.text).joined()
  }

  public static func atlasTarget(from link: String) -> String? {
    let prefix = "#atlas:"
    let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.prefix(prefix.count).lowercased() == prefix else { return nil }
    let target = trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
    return target.isEmpty ? nil : target
  }

  public static func mediaTimestamp(from link: String) -> Double? {
    let prefix = "#atlas-time:"
    let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.prefix(prefix.count).lowercased() == prefix else { return nil }
    guard let value = Double(trimmed.dropFirst(prefix.count)), value.isFinite, value >= 0 else { return nil }
    return value
  }

  public static func formatMediaTimestamp(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
  }

  static func firstSeparator<S: StringProtocol>(in text: S, matching separators: String, limit: Int? = nil) -> String.Index? {
    let prefix = limit.map { text.prefix($0) } ?? text[...]
    guard let first = prefix.firstIndex(where: { separators.contains($0) }) else { return nil }
    guard text[..<first].contains(where: { "[\\`".contains($0) }) else { return first }
    let chars = Array(text)
    var i = 0
    let end = min(chars.count, limit ?? chars.count)
    while i < end {
      if chars[i] == "[", let (_, _, next) = matchLink(chars, from: i) ?? matchWikiLink(chars, from: i) {
        i = next
      } else if chars[i] == "\\", i + 1 < chars.count, isEscapable(chars[i + 1]) {
        i += 2
      } else if chars[i] == "`" {
        let ticks = chars[i...].prefix { $0 == "`" }.count
        i = (findCodeClosing(chars, from: i + ticks, tickCount: ticks) ?? i) + ticks
      } else {
        if separators.contains(chars[i]) { return text.index(text.startIndex, offsetBy: i) }
        i += 1
      }
    }
    return nil
  }

  /// Renders inline Markdown into XSS-safe HTML spans (`<strong>`, `<em>`, `<del>`, `<code>`, `<a>`).
  public static func html(_ input: String, atlasHref: ((String) -> String?)? = nil) -> String {
    guard !input.isEmpty else { return "" }
    return parse(input).map { run in
      var chunk = escapeHTML(run.text).replacingOccurrences(of: "\n", with: "<br>")
      if run.code {
        chunk = "<code>\(chunk)</code>"
      } else {
        if run.strikethrough { chunk = "<del>\(chunk)</del>" }
        if run.italic { chunk = "<em>\(chunk)</em>" }
        if run.bold { chunk = "<strong>\(chunk)</strong>" }
        if run.cloze { chunk = "<mark class=\"atlas-cloze\">\(chunk)</mark>" }
        if let href = run.link {
          if let seconds = mediaTimestamp(from: href) {
            chunk = "<span class=\"atlas-time\" data-seconds=\"\(Int(seconds.rounded(.down)))\">\(chunk)</span>"
          } else if let target = atlasTarget(from: href) {
            let fragment = atlasHref == nil ? "#atlas:" + target : atlasHref?(target)
            if let fragment, fragment.hasPrefix("#") {
              chunk = "<a class=\"atlas-jump\" href=\"\(escapeHTML(fragment))\">\(chunk)</a>"
            }
          } else if let safe = safeURL(href) {
            chunk = "<a href=\"\(escapeHTML(safe))\" target=\"_blank\" rel=\"noopener noreferrer\">\(chunk)</a>"
          }
        }
      }
      return chunk
    }.joined()
  }

  private static func hasPotentialMarkup(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
      switch scalar {
      case "*", "_", "~", "`", "[", "\\", "{":
        return true
      default:
        continue
      }
    }
    return false
  }

  private static func normalizeListBullets(_ input: String) -> String {
    guard input.contains("\n") || input.hasPrefix("- ") || input.hasPrefix("* ") else { return input }
    let lines = input.split(separator: "\n", omittingEmptySubsequences: false)
    var changed = false
    let mapped = lines.map { line -> String in
      let s = String(line)
      var idx = s.startIndex
      while idx < s.endIndex && s[idx] == " " { idx = s.index(after: idx) }
      let indent = s[..<idx]
      let rest = s[idx...]
      if rest.hasPrefix("- ") || rest.hasPrefix("* ") {
        changed = true
        var content = String(rest.dropFirst(2))
        // Keep capture identity in the editable Markdown, out of the rendered list.
        if content.hasSuffix(" -->"), let marker = content.range(of: " <!-- inbox:", options: .backwards) {
          content.removeSubrange(marker.lowerBound...)
        }
        return String(indent) + "• " + content
      }
      return s
    }
    return changed ? mapped.joined(separator: "\n") : input
  }

  private static func parseSegment(_ chars: [Character], style: Style, into runs: inout [Run]) {
    var i = 0
    let count = chars.count
    var plain = ""

    func flushPlain() {
      guard !plain.isEmpty else { return }
      runs.append(Run(
        text: plain,
        bold: style.bold,
        italic: style.italic,
        strikethrough: style.strikethrough,
        code: false,
        cloze: style.cloze,
        link: style.link
      ))
      plain.removeAll(keepingCapacity: true)
    }

    while i < count {
      let c = chars[i]

      // Backslash escape for Markdown punctuation
      if c == "\\", i + 1 < count, isEscapable(chars[i + 1]) {
        plain.append(chars[i + 1])
        i += 2
        continue
      }

      // Inline code span: `...` or ``...``
      if c == "`" {
        var tickCount = 1
        while i + tickCount < count && chars[i + tickCount] == "`" { tickCount += 1 }
        if let closeStart = findCodeClosing(chars, from: i + tickCount, tickCount: tickCount) {
          let raw = String(chars[(i + tickCount)..<closeStart])
          let trimmed = (raw.count >= 2 && raw.first == " " && raw.last == " " && !raw.allSatisfy { $0 == " " })
            ? String(raw.dropFirst().dropLast()) : raw
          if !trimmed.isEmpty {
            flushPlain()
            runs.append(Run(
              text: trimmed,
              bold: style.bold,
              italic: style.italic,
              strikethrough: style.strikethrough,
              code: true,
              link: style.link
            ))
            i = closeStart + tickCount
            continue
          }
        }
        for _ in 0..<tickCount { plain.append("`") }
        i += tickCount
        continue
      }

      // Skip LaTeX math spans ($...$ and $$...$$) verbatim so braces inside math never trigger cloze.
      if c == "$", let mathEnd = skipMathSpan(chars, from: i) {
        plain.append(contentsOf: chars[i..<mathEnd])
        i = mathEnd
        continue
      }

      // Keep standard Markdown link precedence for labels that contain brackets.
      if c == "[", style.link == nil, let (labelSlice, url, nextIndex) = matchLink(chars, from: i) {
        flushPlain()
        var nested = style
        nested.link = url
        parseSegment(Array(labelSlice), style: nested, into: &runs)
        i = nextIndex
        continue
      }

      if c == "[", style.link == nil, let (label, url, next) = matchWikiLink(chars, from: i) {
        flushPlain()
        runs.append(.init(text: String(label).trimmingCharacters(in: .whitespaces), bold: style.bold,
          italic: style.italic, strikethrough: style.strikethrough, cloze: style.cloze, link: url))
        i = next
        continue
      }

      if c == "[", style.link == nil, let (label, seconds, next) = matchMediaTimestamp(chars, from: i) {
        flushPlain()
        runs.append(.init(text: label, bold: style.bold, italic: style.italic,
          strikethrough: style.strikethrough, cloze: style.cloze, link: "#atlas-time:\(Int(seconds))"))
        i = next
        continue
      }

      // Archival cloze span: {{term}} (non-nested, no newlines or braces inside)
      if c == "{", !style.cloze, let (inner, next) = matchCloze(chars, from: i) {
        flushPlain()
        var nested = style
        nested.cloze = true
        parseSegment(Array(inner), style: nested, into: &runs)
        i = next
        continue
      }

      // Bold + italic: ***text***
      if c == "*", i + 2 < count, chars[i + 1] == "*", chars[i + 2] == "*",
        !(style.bold && style.italic),
        let close = findDelimitedClosing(chars, from: i + 3, delimiter: "***", requireWordBoundary: false)
      {
        flushPlain()
        var nested = style
        nested.bold = true
        nested.italic = true
        parseSegment(Array(chars[(i + 3)..<close]), style: nested, into: &runs)
        i = close + 3
        continue
      }

      // Bold: **text**
      if c == "*", i + 1 < count, chars[i + 1] == "*", !style.bold,
        let close = findDelimitedClosing(chars, from: i + 2, delimiter: "**", requireWordBoundary: false)
      {
        flushPlain()
        var nested = style
        nested.bold = true
        parseSegment(Array(chars[(i + 2)..<close]), style: nested, into: &runs)
        i = close + 2
        continue
      }

      // Bold: __text__ (avoid matching snake_case identifiers)
      if c == "_", i + 1 < count, chars[i + 1] == "_", !style.bold,
        (i == 0 || !isASCIIWord(chars[i - 1])),
        let close = findDelimitedClosing(chars, from: i + 2, delimiter: "__", requireWordBoundary: true)
      {
        flushPlain()
        var nested = style
        nested.bold = true
        parseSegment(Array(chars[(i + 2)..<close]), style: nested, into: &runs)
        i = close + 2
        continue
      }

      // Strikethrough: ~~text~~
      if c == "~", i + 1 < count, chars[i + 1] == "~", !style.strikethrough,
        let close = findDelimitedClosing(chars, from: i + 2, delimiter: "~~", requireWordBoundary: false)
      {
        flushPlain()
        var nested = style
        nested.strikethrough = true
        parseSegment(Array(chars[(i + 2)..<close]), style: nested, into: &runs)
        i = close + 2
        continue
      }

      // Italic: *text* (never span double asterisks or spaces at boundary)
      if c == "*", (i + 1 >= count || chars[i + 1] != "*"), !style.italic,
        let close = findSingleItalicClosing(chars, from: i + 1)
      {
        flushPlain()
        var nested = style
        nested.italic = true
        parseSegment(Array(chars[(i + 1)..<close]), style: nested, into: &runs)
        i = close + 1
        continue
      }

      plain.append(c)
      i += 1
    }

    flushPlain()
  }

  private static func matchMediaTimestamp(_ chars: [Character], from start: Int) -> (String, Double, Int)? {
    guard start + 5 < chars.count, chars[start] == "[" else { return nil }
    var j = start + 1
    let limit = min(chars.count, start + 11)
    while j < limit && chars[j] != "]" {
      guard chars[j].isASCII && (chars[j].isNumber || chars[j] == ":") else { return nil }
      j += 1
    }
    guard j < limit, chars[j] == "]" else { return nil }
    let next = j + 1
    // Never hijack standard Markdown links `[04:12](url)` or reference links `[04:12][id]`.
    if next < chars.count, chars[next] == "(" || chars[next] == "[" { return nil }
    let raw = String(chars[(start + 1)..<j])
    let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2 || parts.count == 3 else { return nil }
    guard let secPart = parts.last, secPart.count == 2, let seconds = Int(secPart), (0..<60).contains(seconds) else {
      return nil
    }
    let total: Int
    if parts.count == 2 {
      guard (1...3).contains(parts[0].count), let minutes = Int(parts[0]), minutes >= 0 else { return nil }
      total = minutes * 60 + seconds
    } else {
      guard (1...2).contains(parts[0].count), parts[1].count == 2,
            let hours = Int(parts[0]), let minutes = Int(parts[1]),
            hours >= 0, (0..<60).contains(minutes) else { return nil }
      total = hours * 3600 + minutes * 60 + seconds
    }
    return ("[\(raw)]", Double(total), next)
  }

  private static func isEscapable(_ c: Character) -> Bool {
    switch c {
    case "*", "_", "~", "`", "\\", "[", "]", "(", ")":
      return true
    default:
      return false
    }
  }

  private static func isASCIIWord(_ c: Character) -> Bool {
    guard let s = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
    return (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || (s >= "0" && s <= "9") || s == "_"
  }

  private static func findCodeClosing(_ chars: [Character], from start: Int, tickCount: Int) -> Int? {
    var j = start
    while j < chars.count {
      if chars[j] == "`" {
        var run = 1
        while j + run < chars.count && chars[j + run] == "`" { run += 1 }
        if run == tickCount { return j }
        j += run
      } else {
        j += 1
      }
    }
    return nil
  }

  private static func findDelimitedClosing(
    _ chars: [Character],
    from start: Int,
    delimiter: String,
    requireWordBoundary: Bool
  ) -> Int? {
    let delim = Array(delimiter)
    let dLen = delim.count
    guard start < chars.count else { return nil }
    // Do not match if immediately preceded by whitespace inside the span (e.g. `a ** b ** c`)
    if chars[start].isWhitespace || chars[start] == "\n" { return nil }

    var j = start
    while j + dLen <= chars.count {
      if chars[j] == "\\", j + 1 < chars.count {
        j += 2
        continue
      }
      if chars[j] == "`" {
        var tickCount = 1
        while j + tickCount < chars.count && chars[j + tickCount] == "`" { tickCount += 1 }
        if let close = findCodeClosing(chars, from: j + tickCount, tickCount: tickCount) {
          j = close + tickCount
          continue
        }
        j += tickCount
        continue
      }
      if chars[j] == "\n" && j + 1 < chars.count && chars[j + 1] == "\n" {
        // Never match across blank paragraph breaks
        return nil
      }
      var matched = true
      for k in 0..<dLen where chars[j + k] != delim[k] {
        matched = false
        break
      }
      if matched && j > start {
        let prev = chars[j - 1]
        if !prev.isWhitespace && prev != "\n" {
          if !requireWordBoundary || (j + dLen >= chars.count || !isASCIIWord(chars[j + dLen])) {
            return j
          }
        }
      }
      j += 1
    }
    return nil
  }

  private static func findSingleItalicClosing(_ chars: [Character], from start: Int) -> Int? {
    guard start < chars.count else { return nil }
    if chars[start].isWhitespace || chars[start] == "\n" || chars[start] == "*" { return nil }
    var j = start
    while j < chars.count {
      if chars[j] == "\\", j + 1 < chars.count {
        j += 2
        continue
      }
      if chars[j] == "`" {
        var tickCount = 1
        while j + tickCount < chars.count && chars[j + tickCount] == "`" { tickCount += 1 }
        if let close = findCodeClosing(chars, from: j + tickCount, tickCount: tickCount) {
          j = close + tickCount
          continue
        }
        j += tickCount
        continue
      }
      if chars[j] == "\n" { return nil }
      if chars[j] == "*" {
        // Skip `**` pairs inside italic (e.g. `*foo **bar** baz*`)
        if j + 1 < chars.count && chars[j + 1] == "*" {
          j += 2
          continue
        }
        if j > start && !chars[j - 1].isWhitespace {
          return j
        }
      }
      j += 1
    }
    return nil
  }

  /// Use the same escapes, code spans and alias grammar as the rendered card.
  static func wikiMentions(in text: String) -> [(query: String, offset: Int)] {
    let chars = Array(text)
    var mentions: [(String, Int)] = []
    var i = 0
    while i + 1 < chars.count {
      if chars[i] == "\\", isEscapable(chars[i + 1]) { i += 2; continue }
      if chars[i] == "`" {
        var end = i + 1
        while end < chars.count, chars[end] == "`" { end += 1 }
        let count = end - i
        i = findCodeClosing(chars, from: end, tickCount: count).map { $0 + count } ?? end
        continue
      }
      if chars[i] == "[", let (_, link, next) = matchWikiLink(chars, from: i),
        let query = atlasTarget(from: link) {
        mentions.append((query, i))
        i = next
      } else { i += 1 }
    }
    return mentions
  }

  private static func matchWikiLink(_ chars: [Character], from start: Int) -> (ArraySlice<Character>, String, Int)? {
    guard start + 1 < chars.count, chars[start + 1] == "[" else { return nil }
    let content = start + 2
    var end = content
    while end < chars.count, !chars[end].isNewline, !"[]".contains(chars[end]) { end += 1 }
    guard end + 1 < chars.count, chars[end] == "]", chars[end + 1] == "]" else { return nil }
    let separator = chars[content..<end].firstIndex(of: "|")
    let target = chars[content..<(separator ?? end)]
    let query = String(target).trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return nil }
    let alias = separator.map { chars[($0 + 1)..<end] } ?? target
    return (alias.allSatisfy(\.isWhitespace) ? target : alias, "#atlas:" + query, end + 2)
  }

  private static func matchLink(_ chars: [Character], from start: Int) -> (ArraySlice<Character>, String, Int)? {
    guard start < chars.count && chars[start] == "[" else { return nil }
    var j = start + 1
    var bracketDepth = 0
    while j < chars.count {
      if chars[j] == "\\", j + 1 < chars.count { j += 2; continue }
      if chars[j] == "\n" { return nil }
      if chars[j] == "[" { bracketDepth += 1 }
      else if chars[j] == "]" {
        if bracketDepth == 0 { break }
        bracketDepth -= 1
      }
      j += 1
    }
    guard j < chars.count, j > start + 1, j + 1 < chars.count, chars[j + 1] == "(" else { return nil }
    let labelSlice = chars[(start + 1)..<j]
    var k = j + 2
    var parenDepth = 0
    while k < chars.count {
      if chars[k] == "\n" { return nil }
      if chars[k] == "(" { parenDepth += 1 }
      else if chars[k] == ")" {
        if parenDepth == 0 { break }
        parenDepth -= 1
      }
      k += 1
    }
    guard k < chars.count, k > j + 2 else { return nil }
    let destination = String(chars[(j + 2)..<k]).trimmingCharacters(in: .whitespaces)
    let url = destination.hasPrefix("<") && destination.hasSuffix(">") ? String(destination.dropFirst().dropLast()) : destination
    guard !url.isEmpty else { return nil }
    return (labelSlice, url, k + 1)
  }

  static func skipMathSpan(_ chars: [Character], from start: Int) -> Int? {
    let n = chars.count
    guard start < n, chars[start] == "$" else { return nil }
    // Display math: $$...$$
    if start + 1 < n, chars[start + 1] == "$" {
      var j = start + 2
      while j + 1 < n {
        if chars[j] == "\\", j + 1 < n { j += 2; continue }
        if chars[j] == "$", chars[j + 1] == "$" { return j > start + 2 ? j + 2 : nil }
        j += 1
      }
      return nil
    }
    // Inline math: $...$ (must not open with whitespace or close after whitespace/newline)
    guard start + 1 < n, !chars[start + 1].isWhitespace, chars[start + 1] != "\n" else { return nil }
    var j = start + 1
    while j < n {
      if chars[j] == "\\", j + 1 < n { j += 2; continue }
      if chars[j] == "\n" { return nil }
      if chars[j] == "$", j > start + 1, !chars[j - 1].isWhitespace {
        // Avoid matching currency like `$10 and $20` only when closing `$` is followed by ASCII digit
        if j + 1 < n, chars[j + 1].isASCII, chars[j + 1].isNumber { return nil }
        return j + 1
      }
      j += 1
    }
    return nil
  }

  private static func matchCloze(_ chars: [Character], from start: Int) -> (ArraySlice<Character>, Int)? {
    guard start + 1 < chars.count, chars[start] == "{", chars[start + 1] == "{" else { return nil }
    let content = start + 2
    var end = content
    while end < chars.count, !chars[end].isNewline, chars[end] != "{", chars[end] != "}" { end += 1 }
    guard end + 1 < chars.count, chars[end] == "}", chars[end + 1] == "}" else { return nil }
    let slice = chars[content..<end]
    guard !String(slice).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    return (slice, end + 2)
  }

  private static func mergeAdjacent(_ runs: [Run]) -> [Run] {
    var result: [Run] = []
    result.reserveCapacity(runs.count)
    for run in runs where !run.text.isEmpty {
      if let last = result.last,
        last.bold == run.bold,
        last.italic == run.italic,
        last.strikethrough == run.strikethrough,
        last.code == run.code,
        last.cloze == run.cloze,
        last.link == run.link
      {
        result[result.count - 1].text += run.text
      } else {
        result.append(run)
      }
    }
    return result
  }

  private static func safeURL(_ raw: String) -> String? {
    guard let url = URL(string: raw),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https" || scheme == "mailto"
    else { return nil }
    return url.absoluteString
  }

  private static func escapeHTML(_ value: String) -> String {
    value
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
  }
}
