import Foundation

enum MarkdownSlashCommand: String, CaseIterable {
  case h2, h3, todo, tip, warning, math, mermaid, table, code, wikilink, cloze, divider, quote, note, toggle, date

  var alias: String { rawValue }

  var title: String {
    typealias L = AtlasL10n.Slash
    switch self {
    case .h2: return L.h2
    case .h3: return L.h3
    case .todo: return L.todo
    case .tip: return L.tip
    case .warning: return L.warning
    case .math: return L.math
    case .mermaid: return L.mermaid
    case .table: return L.table
    case .code: return L.code
    case .wikilink: return L.wikilink
    case .cloze: return L.cloze
    case .quote: return L.quote
    case .note: return L.note
    case .toggle: return L.toggle
    case .date: return L.date
    case .divider: return L.divider
    }
  }

  var symbol: String {
    switch self {
    case .h2: "textformat.size.larger"
    case .h3: "textformat.size.smaller"
    case .todo: "checklist"
    case .tip: "lightbulb"
    case .warning: "exclamationmark.triangle"
    case .math: "function"
    case .mermaid: "point.3.connected.trianglepath.dotted"
    case .table: "tablecells"
    case .code: "chevron.left.forwardslash.chevron.right"
    case .wikilink: "link"
    case .cloze: "lock.shield"
    case .quote: "text.quote"
    case .note: "note.text"
    case .toggle: "chevron.down.square"
    case .date: "calendar"
    case .divider: "minus"
    }
  }

  // Include both languages even when the other catalog is active.
  var keywords: [String] {
    switch self {
    case .h2: ["heading 2", "heading2", "二级标题", "标题2"]
    case .h3: ["heading 3", "heading3", "三级标题", "标题3"]
    case .todo: ["checklist", "task", "待办清单", "任务"]
    case .tip: ["tip callout", "callout", "提示卡片", "建议"]
    case .warning: ["warning callout", "callout", "alert", "警示卡片", "警告"]
    case .math: ["math block", "latex", "equation", "数学公式", "公式"]
    case .mermaid: ["mermaid diagram", "diagram", "flowchart", "流程图", "图表"]
    case .table: ["table", "grid", "表格"]
    case .code: ["code block", "snippet", "代码块", "编程"]
    case .wikilink: ["link", "双向链接", "链接", "卡片链接"]
    case .cloze: ["cloze", "recall", "lock", "blank", "填空", "知识锁", "挖空"]
    case .quote: ["blockquote", "引用块"]
    case .note: ["note callout", "备注卡片"]
    case .toggle: ["toggle details", "折叠块"]
    case .date: ["today", "今日日期"]
    case .divider: ["rule", "hr", "分隔线", "分割线"]
    }
  }

  var template: String { template(now: Date.init) }

  func template(now: () -> Date, timeZone: TimeZone = .current) -> String {
    switch self {
    case .quote: "> "
    case .note: "> [!note]\n> "
    case .toggle: "<details>\n<summary>" + AtlasL10n.Slash.summary + "</summary>\n\n</details>"
    case .date: Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day().format(now())
    case .h2: "## "
    case .h3: "### "
    case .todo: "- [ ] "
    case .tip: "> [!tip]\n> "
    case .warning: "> [!warning]\n> "
    case .math: "$$\n\n$$"
    case .mermaid: "```mermaid\nflowchart LR\n  A[Start] --> B[Next]\n```"
    case .table: AtlasL10n.Slash.headers + "\n| --- | --- |\n|  |  |"
    case .code: "```\n\n```"
    case .wikilink: "[["
    case .cloze: "{{}}"
    case .divider: "---\n"
    }
  }

  var cursorOffsetUTF16: Int {
    switch self {
    case .toggle: return "<details>\n<summary>".utf16.count
    case .math: return 3
    case .code: return 4
    case .mermaid: return (template as NSString).range(of: "Start").location
    case .table: return 2
    case .cloze: return 2
    default: return template.utf16.count
    }
  }
}

enum MarkdownSlashMenu {
  struct ActiveQuery: Equatable {
    let range: NSRange
    let query: String
  }

  static func activeQuery(in text: String, cursorUTF16: Int) -> ActiveQuery? {
    guard cursorUTF16 > 0, cursorUTF16 <= text.utf16.count,
      let caret = String.Index(text.utf16.index(text.utf16.startIndex, offsetBy: cursorUTF16), within: text)
    else { return nil }

    // Bound ordinary typing to the token at the caret. Only scan fences for a viable slash.
    let prefix = text[..<caret]
    for index in prefix.suffix(25).indices.reversed() {
      if text[index].isWhitespace { return nil }
      guard text[index] == "/" else { continue }
      let before = text[..<index]
      if let previous = before.last, ![" ", "\t", "\n", "\r", "\r\n", "　"].contains(previous) { return nil }
      guard BoardWikiLinkAutocomplete.activeQuery(in: text, cursorUTF16: cursorUTF16) == nil,
        !inFence(before) else { return nil }
      return ActiveQuery(range: NSRange(index..<caret, in: text), query: String(text[text.index(after: index)..<caret]))
    }
    return nil
  }

  private static func inFence(_ prefix: Substring) -> Bool {
    guard prefix.contains("```") else { return false }
    var opening = 0
    for line in prefix.split(whereSeparator: \.isNewline) {
      let content = line.drop(while: { $0 == " " || $0 == "\t" || $0 == ">" })
      let ticks = content.prefix(while: { $0 == "`" }).count
      guard ticks >= 3 else { continue }
      let rest = content.dropFirst(ticks)
      if opening == 0 {
        if !rest.contains("`") { opening = ticks }
      } else if ticks >= opening && rest.allSatisfy(\.isWhitespace) {
        opening = 0
      }
    }
    return opening > 0
  }

  static func matching(_ query: String) -> [MarkdownSlashCommand] {
    let key = query.lowercased()
    guard !key.isEmpty else { return MarkdownSlashCommand.allCases }
    var prefix: [MarkdownSlashCommand] = []
    var substring: [MarkdownSlashCommand] = []
    for item in MarkdownSlashCommand.allCases {
      let terms = [item.alias, item.title.lowercased()] + item.keywords
      if terms.contains(where: { $0.hasPrefix(key) }) { prefix.append(item) }
      else if terms.contains(where: { $0.contains(key) }) { substring.append(item) }
    }
    return prefix + substring
  }
}
