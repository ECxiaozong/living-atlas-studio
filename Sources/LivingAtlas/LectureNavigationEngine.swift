import CoreGraphics
import Foundation

struct LectureSection: Identifiable, Equatable, Sendable {
  enum Kind: String, Equatable, Sendable { case primary, step }

  let id: String
  let kind: Kind
  let parentID: String?
  let isAlternative: Bool
  let anchorID: String?
  let heading: String
  let shortLabel: String
  let level: Int
  let lineIndex: Int
  let stepHints: Set<Int>
  let keywords: Set<String>
}

enum LectureNavigationEngine {
  /// Preserve zero-based source line numbers, including blank lines and fenced examples.
  private static func lines(_ markdown: String) -> [String] {
    var fence: (marker: Character, length: Int)?
    return markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { raw in
      let item = raw.drop(while: { $0.isWhitespace || $0 == ">" })
      if let open = fence {
        let run = item.prefix(while: { $0 == open.marker })
        if run.count >= open.length && item.dropFirst(run.count).allSatisfy(\.isWhitespace) { fence = nil }
        return ""
      }
      if let marker = item.first, item.hasPrefix("```") || item.hasPrefix("~~~") {
        fence = (marker, item.prefix(while: { $0 == marker }).count)
        return ""
      }
      return item.trimmingCharacters(in: .whitespaces)
    }
  }

  static func primarySections(in sections: [LectureSection]) -> [LectureSection] {
    sections.filter { $0.kind == .primary }
  }

  static func childSteps(of primaryID: String, in sections: [LectureSection]) -> [LectureSection] {
    sections.filter { $0.kind == .step && $0.parentID == primaryID }
  }

  static func anchor(in text: String) -> (text: String, id: String?) {
    guard text.contains("<!--") || text.contains("{#"),
      let match = text.firstMatch(of: #/<!--\s*sec:([\w.:-]+)\s*-->|\{#([\w.:-]+)\}/#)
    else { return (text, nil) }
    var clean = text
    clean.removeSubrange(match.range)
    while clean.last?.isWhitespace == true { clean.removeLast() }
    return (clean, (match.1 ?? match.2).map(String.init))
  }

  private static var alternativeCue: Regex<Substring> {
    #/(?:其他|另(?:一种|外一种)?|换(?:一种|个|种)|备用|拓展)(?:解法|讲法|方法|思路|做法)|(?:解法|讲法|方法|思路|做法|法)\s*[二三四五2-5]|另解|巧解|[Aa]lternative\b/#
  }

  static func isAlternativeTitle(_ title: String) -> Bool {
    title.prefixMatch(of: alternativeCue) != nil
  }

  private static let summaries = ["方法总结", "易错总结", "解题总结", "思路总结", "总结"]

  static func sections(in markdown: String) -> [LectureSection] {
    var result = [LectureSection]()
    var primary: LectureSection?
    for (index, raw) in lines(markdown).enumerated() {
      guard !raw.isEmpty else { continue }
      let (clean, anchorID) = anchor(in: raw)
      let line = clean.trimmingCharacters(in: .whitespaces)
      let heading = line.firstMatch(of: #/^(#{2,3})\s+(.+?)\s*(?:\s+#+)?$/#)
      let level = heading?.1.count ?? 2
      let bold = line.hasPrefix("**") && line.hasSuffix("**") && line.count > 4
      let bracket = line.hasPrefix("【") && line.hasSuffix("】")
      var title = (heading.map { String($0.2) } ?? line)
        .replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
      if heading == nil {
        guard !bold || (title.count <= 26 && !title.contains("$")),
          !title.contains(#/[。！？，；.!?]$/#),
          !title.contains(#/^(?:【(?:图|提醒|注意|易错提醒|破题提问|标准得数|易错坑点)|图\s*\d|示意图|(?:注意|提示)\s*[:：])/#)
        else { continue }
      }
      if title.hasPrefix("【"), title.hasSuffix("】") {
        title = title.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
      }
      guard !title.isEmpty, !["答案解析", "详细解析", "解析"].contains(title) else { continue }
      let question = title.contains(#/^(?:第\s*[一二三四五六七八九十\d]+\s*问|[（(]\s*[一二三四五六七八九十Ⅰ-ⅩIVX\d]+\s*[）)])/#)
      let alternative = isAlternativeTitle(title)
      let summary = summaries.contains(where: title.hasPrefix)
      let step = title.contains(#/^(?:第\s*[一二三四五六七八九十\d]+\s*步|(?:步骤|情形|情况|[Ss]tep)\s*[一二三四五六七八九十\d]+|[①-⑩])/#)
      if heading == nil && !bracket {
        guard bold || !line.contains("**") else { continue }
        // Emphasis alone is not evidence of a section, even for short sentences.
        let named = title.contains(#/^(?:题目分析|思路来源|易错分析|解题思路|证明|解法一|方法一|思路一|小结)$/#)
        guard question || alternative || summary || step || (bold && named) else { continue }
      }

      let child = primary != nil && !alternative && !summary &&
        (step || (level == 3 && (!question || primary?.isAlternative == true)))
      let hints = Hints(title)
      let section = LectureSection(id: "sec-\(result.count)", kind: child ? .step : .primary,
        parentID: child ? primary?.id : nil, isAlternative: child ? primary?.isAlternative == true : alternative,
        anchorID: anchorID, heading: title, shortLabel: label(title), level: level, lineIndex: index,
        stepHints: hints.questions.union(hints.steps), keywords: hints.keywords)
      result.append(section)
      if !child { primary = section }
    }
    return result
  }

  private static func label(_ title: String) -> String {
    if let prefix = title.firstMatch(of: #/^(?:第\s*[一二三四五六七八九十\d]+\s*问|[（(]\s*[一二三四五六七八九十Ⅰ-ⅩIVX\d]+\s*[）)])/#) {
      return String(prefix.0.filter { !$0.isWhitespace }.prefix(8))
    }
    if title.hasPrefix("其他解法") { return "其他解法" }
    if summaries.contains(where: title.hasPrefix) { return "总结" }
    return String(title.prefix(8)).trimmingCharacters(in: .whitespaces)
  }

  /// A question number and a teaching step are independent, even when both equal 1.
  private struct Hints {
    var questions = Set<Int>()
    var steps = Set<Int>()
    var keywords = Set<String>()

    init(_ text: String) {
      if let prefix = text.firstMatch(of: #/^\s*\**([Ⅰ-Ⅹ])(?:\s|[、.：:]|$)/#),
         let n = Self.number(prefix.1) { questions.insert(n) }
      for match in text.matches(of: #/第\s*([一二三四五六七八九十①-⑩Ⅰ-Ⅹ\d]+)\s*([问步])/#) {
        guard let n = Self.number(match.1) else { continue }
        if match.2 == "问" { questions.insert(n) } else { steps.insert(n) }
      }
      if let match = text.firstMatch(of: #/^(\d+)\.\s+/#), let n = Int(match.1) { questions.insert(n) }
      for match in text.matches(of: #/(?:步骤|[Ss]tep)\s*(\d+)/#) {
        if let n = Int(match.1) { steps.insert(n) }
      }
      // Exclude function arguments such as f(1) and f′(2).
      for match in text.matches(of: #/(?:^|[^A-Za-z0-9'′’])[(（]\s*([一二三四五六七八九十Ⅰ-ⅩIVX\d]+)\s*[)）]/#) {
        if let n = Self.number(match.1) { questions.insert(n) }
      }
      for c in text where ("①"..."⑩").contains(c) {
        if let n = c.wholeNumberValue { steps.insert(n) }
      }

      let compact = text.filter { !$0.isWhitespace && $0 != "$" && $0 != "*" }
        .replacingOccurrences(of: "′", with: "'").replacingOccurrences(of: "’", with: "'")
        .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "＝", with: "=")
        .replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
        .replacingOccurrences(of: "\\left", with: "").replacingOccurrences(of: "\\right", with: "")
      for word in ["导数", "求导", "切线", "斜率", "极值", "极大值", "极小值", "单调", "对称", "对称点",
                   "交点", "渐近线", "焦点", "中点", "辅助线", "零点", "最值", "定义域", "值域", "恒成立",
                   "抛物线", "椭圆", "双曲线", "圆心", "距离", "向量", "面积", "不等式", "判别式"]
        where compact.contains(word) { keywords.insert(word) }
      for token in compact.matches(of: #/[A-Za-z](?:'{0,2}\([+\-A-Za-z0-9.]+\)|=[+-]?(?:\d+(?:\.\d+)?|[A-Za-z])|的值)/#) {
        keywords.insert(String(token.0))
      }
    }

    private static let stopPairs: Set<String> = ["步骤", "一个", "可以", "我们", "这里", "然后", "所以"]

    static func phrases(_ text: String) -> Set<String> {
      let clean = text.replacing(#/第\s*[一二三四五六七八九十①-⑩Ⅰ-Ⅹ\d]+\s*[步问]|步骤\s*[一二三四五六七八九十\d]+/#, with: " ")
      var pairs = Set<String>()
      for run in clean.matches(of: #/\p{Han}{2,}/#) {
        for (a, b) in zip(run.0, run.0.dropFirst()) {
          let pair = String([a, b])
          if !stopPairs.contains(pair) { pairs.insert(pair) }
        }
      }
      return pairs
    }

    private static func number(_ value: Substring) -> Int? {
      if value.count == 1, let number = value.first?.wholeNumberValue { return number }
      let roman = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"]
      if let i = roman.firstIndex(of: String(value)) { return i + 1 }
      return Int(value)
    }
  }

  private struct Step {
    let id: String
    let text: String
    let chapter: String
    let done: Bool
  }

  private static func lessonSteps(_ lines: [String], ids: [Int], checked: [String: Bool]) -> [Step] {
    var tasks = [Step]()
    var numbered = [Step]()
    var chapter = ""
    for line in lines {
      if let heading = line.firstMatch(of: #/^#{1,6}\s+(.+)$/#) {
        chapter = String(heading.1)
      } else if let match = line.firstMatch(of: #/^(?:[-*+]|[0-9]+[.)])\s+\[([ xX])\]\s+(.*)$/#) {
        let id = String(ids.indices.contains(tasks.count) ? ids[tasks.count] : tasks.count)
        tasks.append(Step(id: id, text: String(match.2), chapter: chapter, done: checked[id] ?? (match.1 != " ")))
      } else if line.contains(#/^(?:[-*+]\s+)?(?:[①-⑩]|第\s*[一二三四五六七八九十①-⑩\d]+\s*[步问]|\d+[.)]\s)/#) {
        let id = String(numbered.count)
        numbered.append(Step(id: id, text: line, chapter: chapter, done: checked[id] == true))
      }
    }
    return tasks.isEmpty ? numbered : tasks
  }

  static func bestSolutionSection(
    forLessonMarkdown lesson: String, checked: [String: Bool], activeStepID: String?, visibleLessonText: String?,
    in solutionSections: [LectureSection], solutionMarkdown: String
  ) -> String? {
    bestSolutionSection(forLessonMarkdown: lesson, checked: checked, activeStepID: activeStepID,
      visibleLessonText: visibleLessonText, in: solutionSections, solutionMarkdown: solutionMarkdown, stepIDs: [])
  }

  /// Pass pages.lesson.ids when the original note interleaves lesson and solution checkboxes.
  static func bestSolutionSection(
    forLessonMarkdown lesson: String, checked: [String: Bool], activeStepID: String?, visibleLessonText: String?,
    in solutionSections: [LectureSection], solutionMarkdown: String, stepIDs: [Int]
  ) -> String? {
    guard !solutionSections.isEmpty else { return nil }
    let lessonLines = lines(lesson)
    let steps = lessonSteps(lessonLines, ids: stepIDs, checked: checked)
    let active = steps.firstIndex { $0.id == activeStepID }
    let visible = visibleLessonText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let visibleIndex = visible.isEmpty ? nil : steps.firstIndex { $0.text.contains(visible) || visible.contains($0.text) }
    let index = active ?? visibleIndex ?? steps.firstIndex { !$0.done } ?? steps.indices.last
    let stepText = index.map { steps[$0].text } ?? lessonLines.joined(separator: "\n")
    let context = index.map { steps[$0].chapter } ?? ""
    let useVisible = active == nil && !visible.isEmpty
    let (text, marker) = anchor(in: useVisible ? visible : stepText)
    let explicitID = marker ?? (useVisible && visibleIndex != nil ? anchor(in: stepText).id : nil)
    let (chapter, chapterID) = anchor(in: context)
    let focus = Hints(text)
    let parent = Hints(chapter)
    if let explicitID, let target = solutionSections.first(where: { $0.anchorID == explicitID }) {
      return target.id
    }
    let wantsAlternative = text.contains(alternativeCue) || chapter.contains(alternativeCue)
    let phrases = Hints.phrases(text)
    let headings = solutionSections.map { Hints($0.heading) }
    var parentQuestions = [String: Set<Int>]()
    for (section, hints) in zip(solutionSections, headings) where section.kind == .primary {
      parentQuestions[section.id] = hints.questions
    }
    var questions = focus.questions.isEmpty ? parent.questions : focus.questions
    if questions.isEmpty, let index, !useVisible || visibleIndex != nil {
      // Carry context into substeps. A flat solution still follows the current
      // step's own terms instead of sticking to the previous question.
      for previous in steps[..<index].reversed() {
        let mentioned = Hints(previous.text).questions
        if mentioned.isEmpty { continue }
        if solutionSections.contains(where: { section in
          guard let id = section.parentID else { return false }
          return !mentioned.isDisjoint(with: parentQuestions[id] ?? [])
        }) { questions = mentioned }
        break
      }
    }
    // Some older notes introduce a question in the first checkbox (e.g.
    // “Ⅱ 拆导数”) and leave the rest unnumbered. Align *within* that question
    // only if both lists have the same shape. Explicit anchors always win.
    var alignedChild: String?
    if let index, !useVisible, !wantsAlternative, questions.count == 1,
       let parentID = solutionSections.first(where: {
         !$0.isAlternative && parentQuestions[$0.id] == questions
       })?.id {
      let children = childSteps(of: parentID, in: solutionSections)
      let hints = steps.map { Hints($0.text).questions }
      let start = (0...index).last { !hints[$0].isEmpty } ?? 0
      let end = ((index + 1)..<steps.count).first {
        !hints[$0].isEmpty || steps[$0].chapter != chapter
      } ?? steps.count
      if hints[start] == questions, children.count > 1, end - start == children.count,
         steps[start].chapter == chapter {
        alignedChild = children[index - start].id
      }
    }
    let fraction = steps.count > 1 ? Double(index ?? 0) / Double(steps.count - 1) : 0
    let target = fraction * Double(solutionSections.count - 1)
    let source = lines(solutionMarkdown)
    var best: (score: Int, distance: Double, id: String)?

    for (i, section) in solutionSections.enumerated() {
      let start = section.lineIndex + 1
      let end = i + 1 < solutionSections.count ? solutionSections[i + 1].lineIndex : source.count
      let bodyText = start >= 0 && start < end && end <= source.count ? source[start..<end].joined(separator: "\n") : ""
      let body = Hints(bodyText)
      let heading = headings[i]
      let inherited = section.parentID.flatMap { parentQuestions[$0] } ?? []
      let sameQuestion = !questions.isDisjoint(with: heading.questions.union(inherited))
      let sameChapter = !chapter.isEmpty && (chapter == section.heading ||
        (chapterID != nil && section.anchorID == chapterID))
      var score = section.isAlternative == wantsAlternative ? 45 : -45
      if wantsAlternative && section.isAlternative && section.kind == .primary {
        score += 100
      } else if sameQuestion {
        // A question-only cue opens its introduction. Numbered teaching steps
        // can land directly on a matching child even with different numbering.
        score += 80
        if section.kind == .primary && focus.steps.isEmpty {
          score += focus.questions.isEmpty ? 12 : 20
        }
      } else if sameChapter {
        score += 55
      } else if heading.questions.isEmpty && !focus.questions.isDisjoint(with: body.questions) {
        score += 45
      } else if !focus.steps.isDisjoint(with: heading.steps) {
        score += 32
      } else if !focus.steps.isDisjoint(with: body.steps) {
        score += 24
      } else if !parent.keywords.isDisjoint(with: heading.keywords) {
        score += 22
      }
      score += min(12, 4 * focus.keywords.intersection(section.keywords).count)
      score += min(8, 2 * focus.keywords.intersection(body.keywords).count)
      if !phrases.isEmpty {
        score += min(48, 16 * phrases.intersection(Hints.phrases(section.heading)).count)
        score += min(24, 8 * phrases.intersection(Hints.phrases(bodyText)).count)
      }
      if section.id == alignedChild { score += 38 }
      let distance = abs(Double(i) - target)
      if let current = best, current.score > score || (current.score == score && current.distance <= distance) { continue }
      best = (score, distance, section.id)
    }
    return best?.id
  }

  enum Page: String {
    case lesson, solution
    var defaultSize: CGSize {
      self == .lesson ? CGSize(width: 440, height: 520) : CGSize(width: 680, height: 620)
    }
    var key: String { "presenter.size.\(rawValue).v1" }
  }

  struct WindowSizeMemory {
    let defaults: UserDefaults

    func size(for page: Page) -> CGSize {
      guard let values = defaults.array(forKey: page.key) as? [Double], values.count == 2 else { return page.defaultSize }
      return clamped(CGSize(width: values[0], height: values[1]), for: page)
    }

    func save(_ size: CGSize, for page: Page) {
      let value = clamped(size, for: page)
      defaults.set([Double(value.width), Double(value.height)], forKey: page.key)
    }

    private func clamped(_ size: CGSize, for page: Page) -> CGSize {
      CGSize(width: size.width.isFinite ? min(960, max(380, size.width)) : page.defaultSize.width,
        height: size.height.isFinite ? min(900, max(380, size.height)) : page.defaultSize.height)
    }
  }

  static func windowSizeMemory(defaults: UserDefaults = .standard) -> WindowSizeMemory {
    WindowSizeMemory(defaults: defaults)
  }

  static func anchoredFrame(current: NSRect, targetSize: CGSize, in visibleFrame: NSRect) -> NSRect {
    let width = min(visibleFrame.width, max(0, targetSize.width))
    let height = min(visibleFrame.height, max(0, targetSize.height))
    return NSRect(x: max(visibleFrame.minX, min(current.maxX, visibleFrame.maxX) - width),
      y: max(visibleFrame.minY, min(current.maxY, visibleFrame.maxY) - height), width: width, height: height)
  }
}
