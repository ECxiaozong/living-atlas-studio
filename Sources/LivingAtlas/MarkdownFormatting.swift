import Foundation

enum InlineFormat: String, CaseIterable {
  case bold, italic, code, strikethrough, link, wikilink, cloze

  var delimiters: (String, String) {
    switch self {
    case .bold: ("**", "**")
    case .italic: ("*", "*")
    case .code: ("`", "`")
    case .strikethrough: ("~~", "~~")
    case .link: ("[", "](url)")
    case .wikilink: ("[[", "]]")
    case .cloze: ("{{", "}}")
    }
  }
}

enum MarkdownFormatting {
  /// Both ranges use NSTextView's UTF-16 coordinate system, before and after one edit.
  struct Transform {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    init(_ range: NSRange, _ replacement: String, _ selection: NSRange? = nil) {
      self.range = range
      self.replacement = replacement
      self.selection = selection ?? NSRange(location: range.location + replacement.utf16.count, length: 0)
    }
  }

  static func toggleWrap(_ action: InlineFormat, in text: String, range: NSRange) -> Transform {
    let s = text as NSString
    guard Range(range, in: text) != nil else { return Transform(NSRange(location: s.length, length: 0), "") }
    let selected = s.substring(with: range)
    let (left, right) = action.delimiters
    let start = range.location, end = NSMaxRange(range)
    if action == .wikilink && range.length == 0 { return Transform(range, left) }
    if action == .link {
      // A second shortcut can target the placeholder URL, the label, or the whole link.
      let line = s.lineRange(for: range)
      for match in links.matches(in: text, range: line) where
        [match.range, match.range(at: 1), match.range(at: 2)].contains(range) {
        let label = match.range(at: 1)
        return Transform(match.range, s.substring(with: label), .init(location: match.range.location, length: label.length))
      }
    } else {
      let n = left.utf16.count
      func wrapped(_ r: NSRange) -> Bool {
        guard r.location >= 0, NSMaxRange(r) <= s.length, r.length >= n * 2 else { return false }
        let begins = s.substring(with: NSRange(location: r.location, length: n))
        let ends = s.substring(with: NSRange(location: NSMaxRange(r) - n, length: n))
        guard begins == left && ends == right else { return false }
        // Bold alone is not italic. Allow triple stars to lose just one layer.
        if action == .italic {
          func star(_ i: Int) -> Bool { i >= 0 && i < s.length && s.character(at: i) == 42 }
          if star(r.location - 1) && !star(r.location - 2) && star(NSMaxRange(r)) { return false }
          if r.length > 2 && star(r.location + 1) && !star(r.location + 2) { return false }
        }
        return true
      }
      let outer = NSRange(location: start - n, length: range.length + 2 * n)
      if wrapped(outer) {
        return Transform(outer, selected, NSRange(location: outer.location, length: range.length))
      }
      if wrapped(range) {
        let inner = NSRange(location: start + n, length: range.length - 2 * n)
        return Transform(range, s.substring(with: inner), NSRange(location: start, length: inner.length))
      }
    }
    let next = action == .link && range.length > 0
      ? NSRange(location: end + 3, length: 3)
      : NSRange(location: start + left.utf16.count, length: range.length)
    return Transform(range, left + selected + right, next)
  }

  private static let links = try! NSRegularExpression(pattern: #"(?<!!)\[([^\]\r\n]*)\]\(([^)\r\n]*)\)"#)
  private static let list = try! NSRegularExpression(pattern: #"^([ \t]*)(- \[[ xX]\]|[-*+]|([0-9]+)\.)[ \t]+"#)

  static func smartNewline(in text: String, cursorUTF16: Int) -> Transform? {
    let caret = NSRange(location: cursorUTF16, length: 0)
    guard Range(caret, in: text) != nil else { return nil }
    let s = text as NSString
    let line = s.lineRange(for: caret)
    guard let match = list.firstMatch(in: text, options: .anchored, range: line),
      cursorUTF16 >= NSMaxRange(match.range) else { return nil }
    let indent = s.substring(with: match.range(at: 1))
    var marker = s.substring(with: match.range(at: 2))
    let remainder = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(line) - NSMaxRange(match.range))
    if s.substring(with: remainder).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return Transform(match.range, indent)
    }
    if marker.hasPrefix("- [") { marker = "- [ ]" }
    if match.range(at: 3).location != NSNotFound {
      guard let n = Int(s.substring(with: match.range(at: 3))), n < Int.max else { return nil }
      marker = "\(n + 1)."
    }
    return Transform(caret, "\n" + indent + marker + " ")
  }

  static func toggleChecklist(in text: String, range: NSRange) -> Transform {
    editLines(text, range) { line in
      let indent = line.prefix { $0 == " " || $0 == "\t" }
      let body = line.dropFirst(indent.count)
      if body.hasPrefix("- [ ] ") { return indent + "- [x] " + body.dropFirst(6) }
      if body.hasPrefix("- [x] ") || body.hasPrefix("- [X] ") { return indent + "- [ ] " + body.dropFirst(6) }
      return indent + "- [ ] " + body
    } ?? Transform(NSRange(location: text.utf16.count, length: 0), "")
  }

  static func indentListLines(in text: String, range: NSRange, outdent: Bool) -> Transform? {
    editLines(text, range) { line in
      guard list.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil else { return nil }
      if !outdent { return "  " + line }
      if line.hasPrefix("  ") { return String(line.dropFirst(2)) }
      if line.hasPrefix(" ") || line.hasPrefix("\t") { return String(line.dropFirst()) }
      return line
    }
  }

  /// Rewrite only touched lines, keeping original line endings and selection endpoints.
  private static func editLines(_ text: String, _ range: NSRange, change: (String) -> String?) -> Transform? {
    guard Range(range, in: text) != nil else { return nil }
    let s = text as NSString
    let span = s.lineRange(for: range)
    var index = span.location, result = "", first = range.location, last = NSMaxRange(range)
    repeat {
      var end = 0, contents = 0
      s.getLineStart(nil, end: &end, contentsEnd: &contents, for: NSRange(location: index, length: 0))
      let line = s.substring(with: NSRange(location: index, length: contents - index))
      guard let next = change(line) else { return nil }
      let delta = next.utf16.count - line.utf16.count
      let base = span.location + result.utf16.count
      if range.location >= index { first = max(base, first + delta) }
      if NSMaxRange(range) >= index { last = max(base, last + delta) }
      result += next + s.substring(with: NSRange(location: contents, length: end - contents))
      index = end
    } while index < NSMaxRange(span)
    return Transform(span, result, NSRange(location: first, length: last - first))
  }
}
