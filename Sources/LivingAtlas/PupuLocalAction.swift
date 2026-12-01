import Foundation

enum PupuLocalAction: Equatable {
  case markdown, share(String), open(String)

  static func match(_ phrase: String) -> Self? {
    let text = phrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    if ["怎么", "如何", "解释", "为什么", "能否", "可以吗"].contains(where: text.contains) { return nil }
    if text.contains("导出") || text.contains("生成开发规格") || text.hasPrefix("export ") {
      if text.contains("markdown") || text.contains("md") || text.contains("文档") || text.contains("开发规格") { return .markdown }
      if text.contains("html") || text.contains("网页") { return .share("html") }
      if text.contains("pdf") || text.contains("画册") { return .share("pdf") }
      if text.contains("png") || text.contains("图片") { return .share("single") }
      if text.contains("图集") || text.contains("画板") { return .share("album") }
    }
    if text.contains("分享画板") { return .share("album") }
    if let intent = AssistantIntent.local(phrase), intent.action == .open { return .open(intent.object) }
    return nil
  }
}
