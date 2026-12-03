import Foundation

public enum BoardCopyContent {
  public enum Segment: Equatable, Sendable {
    case prose(String)
    case codeBlock(language: String?, code: String)
  }

  private static let fence = #/^ {0,3}(`{3,}|~{3,})(.*)$/#
  private static let listMarker = #/^( {0,3}(?:[-+*]|[0-9]{1,9}[.)]))([ \t]+|$)/#

  public static func segments(in markdown: String) -> [Segment] {
    parse(BoardWidgetDescriptor.extract(from: markdown).displayMarkdown)
  }

  public static func cardCopyText(title: String, body: String, ocr: String? = nil) -> String {
    let display = BoardWidgetDescriptor.extract(from: body).displayMarkdown
    let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty { return singleCode(in: display, trimmed: trimmed) ?? trimmed }
    if let ocr = ocr?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty { return ocr }
    return title.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  public static func isSingleCodePayload(body: String) -> Bool {
    let display = BoardWidgetDescriptor.extract(from: body).displayMarkdown
    return singleCode(in: display, trimmed: display.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
  }

  private static func parse(_ markdown: String) -> [Segment] {
    var result: [Segment] = []
    var proseStart = markdown.startIndex
    var opening: (lineStart: String.Index, codeStart: String.Index, marker: Substring, language: String?)?
    var listIndent: Int?

    func appendProse(upTo end: String.Index) {
      let prose = markdown[proseStart..<end]
      if prose.contains(where: { !$0.isWhitespace }) { result.append(.prose(String(prose))) }
    }

    for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if opening == nil {
        if line.allSatisfy(\.isWhitespace) { continue }
        if let listIndent, line.prefix(while: { $0 == " " }).count >= listIndent { continue }
        if let list = line.prefixMatch(of: listMarker) {
          let padding = list.2.count
          listIndent = list.1.count + ((1...4).contains(padding) ? padding : 1)
          continue
        }
        listIndent = nil
      }
      guard let match = line.wholeMatch(of: fence) else { continue }
      let nextLine = line.endIndex == markdown.endIndex ? line.endIndex : markdown.index(after: line.endIndex)
      let marker = match.1
      let info = match.2
      if let active = opening {
        guard marker.first == active.marker.first, marker.count >= active.marker.count,
          info.allSatisfy({ $0 == " " || $0 == "\t" }) else { continue }
        appendProse(upTo: active.lineStart)
        let end = line.startIndex == active.codeStart ? line.startIndex : markdown.index(before: line.startIndex)
        result.append(.codeBlock(language: active.language, code: String(markdown[active.codeStart..<end])))
        opening = nil
        proseStart = nextLine
      } else if marker.first != "`" || !info.contains("`") {
        opening = (line.startIndex, nextLine, marker, info.split(whereSeparator: \.isWhitespace).first.map(String.init))
      }
    }
    appendProse(upTo: markdown.endIndex)
    return result
  }

  private static func singleCode(in display: String, trimmed: String) -> String? {
    let parts = parse(display)
    if parts.count == 1, case .codeBlock(_, let code) = parts[0] { return code }

    let delimiter = trimmed.prefix(while: { $0 == "`" })
    guard !delimiter.isEmpty else { return nil }
    var position = delimiter.endIndex
    while let start = trimmed[position...].firstIndex(of: "`") {
      let run = trimmed[start...].prefix(while: { $0 == "`" })
      position = run.endIndex
      guard run.count == delimiter.count else { continue }
      guard position == trimmed.endIndex else { return nil }
      let content = trimmed[delimiter.endIndex..<start]
      if content.first == " ", content.last == " ", content.contains(where: { $0 != " " }) {
        return String(content.dropFirst().dropLast())
      }
      return String(content)
    }
    return nil
  }
}
