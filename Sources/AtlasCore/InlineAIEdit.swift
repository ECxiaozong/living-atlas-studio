import Foundation

public enum InlineAIAction: String, CaseIterable, Identifiable, Sendable {
  case polish, concise, expand, translate, explain, fixGrammar, makeCloze, keyPoints
  public var id: String { rawValue }

  public func title(isChinese: Bool) -> String {
    let text = CoreL10n.InlineAI(language: isChinese ? "zh-Hans" : "en")
    return switch self {
    case .polish: text.polish
    case .concise: text.concise
    case .expand: text.expand
    case .translate: text.translate
    case .explain: text.explain
    case .fixGrammar: text.fixGrammar
    case .makeCloze: text.makeCloze
    case .keyPoints: text.keyPoints
    }
  }
}

public enum InlineAIDiffSegment: Equatable, Sendable {
  case equal(String), deleted(String), inserted(String)
}

public enum InlineAIDiff {
  private static func tokens(_ text: String) -> [String] {
    var result: [String] = []
    var word = ""
    for character in text {
      let scalar = character.unicodeScalars.first!.value
      let cjk = (0x3040...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar)
        || (0xAC00...0xD7AF).contains(scalar) || (0xF900...0xFAFF).contains(scalar)
        || (0x20000...0x323AF).contains(scalar)
      if !cjk && (character.isLetter || character.isNumber) {
        word.append(character)
      } else {
        if !word.isEmpty { result.append(word); word = "" }
        result.append(String(character))
      }
    }
    if !word.isEmpty { result.append(word) }
    return result
  }

  public static func compute(original: String, revised: String) -> [InlineAIDiffSegment] {
    let a = tokens(original), b = tokens(revised)
    // Compare literal bytes so even canonically equivalent edits round-trip.
    func same(_ i: Int, _ j: Int) -> Bool { a[i].utf8.elementsEqual(b[j].utf8) }
    var start = 0, endA = a.count, endB = b.count
    while start < min(endA, endB), same(start, start) { start += 1 }
    while min(endA, endB) > start, same(endA - 1, endB - 1) { endA -= 1; endB -= 1 }

    var result: [InlineAIDiffSegment] = []
    if start > 0 { result.append(.equal(a[..<start].joined())) }
    var i = start, j = start
    // Bound the LCS table for large rewrites. Preserve unchanged ends in every case.
    let width = endB - start + 1, height = endA - start + 1
    if width > 1, height > 1, height <= 2_000_000 / width {
      var lengths = [Int](repeating: 0, count: width * height)
      func index(_ x: Int, _ y: Int) -> Int { (x - start) * width + y - start }
      for x in (start..<endA).reversed() {
        for y in (start..<endB).reversed() {
          let k = index(x, y)
          lengths[k] = same(x, y) ? lengths[k + width + 1] + 1 : max(lengths[k + width], lengths[k + 1])
        }
      }
      while i < endA && j < endB {
        let x = i, y = j
        while i < endA && j < endB && !same(i, j) {
          let k = index(i, j)
          if lengths[k + width] >= lengths[k + 1] { i += 1 } else { j += 1 }
        }
        if x < i { result.append(.deleted(a[x..<i].joined())) }
        if y < j { result.append(.inserted(b[y..<j].joined())) }
        let match = i
        while i < endA && j < endB && same(i, j) { i += 1; j += 1 }
        if match < i { result.append(.equal(a[match..<i].joined())) }
      }
    }
    if i < endA { result.append(.deleted(a[i..<endA].joined())) }
    if j < endB { result.append(.inserted(b[j..<endB].joined())) }
    if endA < a.count { result.append(.equal(a[endA...].joined())) }
    return result
  }
}

public enum InlineAIPromptBuilder {
  public static func prepare(profile: ProviderProfile, selectedText: String, surroundingContext: String,
                             action: InlineAIAction?, customInstruction: String?, isChinese: Bool) throws
    -> PreparedProviderRequest {
    let text = CoreL10n.InlineAI(language: isChinese ? "zh-Hans" : "en")
    let custom = customInstruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let verb = action ?? (custom.isEmpty ? .polish : nil)
    var parts = [verb?.title(isChinese: isChinese), custom].compactMap { $0 }.filter { !$0.isEmpty }
    // Escape embedded delimiters without changing ordinary Markdown, math or wiki links.
    func fenced(_ value: String) -> String {
      value.replacingOccurrences(of: "【待处理片段", with: "&#12304;待处理片段")
        .replacingOccurrences(of: "【上下文", with: "&#12304;上下文")
    }
    if !surroundingContext.isEmpty { parts.append("【上下文开始】\n" + fenced(surroundingContext) + "\n【上下文结束】") }
    parts.append("【待处理片段开始】\n" + fenced(selectedText) + "\n【待处理片段结束】")
    return try PreparedProviderRequest(profile: profile, question: parts.joined(separator: "\n"),
      materials: [], maxOutputTokens: 4000, task: .selection, synthesisPolicy: text.policy)
  }
}
