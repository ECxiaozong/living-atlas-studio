import AtlasCore
import Foundation
import Testing

@Suite struct BoardInlineMarkdownTests {
  @Test func parsesCJKPunctuationAdjacentBoldCases() {
    let cases: [(String, [String])] = [
      (
        "二维横版鲸鱼体内探索解谜，平台跳跃承担轻挑战，难度来自**观察与思考而非考手速**（知道答案后无需反复练手）。",
        ["观察与思考而非考手速"]
      ),
      (
        "首版能力收敛至 **手枪虾 + 河豚 + 章鱼**，让多解与知识锁自然涌现。",
        ["手枪虾 + 河豚 + 章鱼"]
      ),
      (
        "能力**只在发动时表现**，无需永久挂上器官；**河豚是例外**，整体鼓起为气球态。",
        ["只在发动时表现", "河豚是例外"]
      ),
      (
        "**「可爱来自主角小河马，不安来自环境对它的反应」**——保持小河马圆润可读。",
        ["「可爱来自主角小河马，不安来自环境对它的反应」"]
      ),
      (
        "关卡建立三层高度标尺：**本体低台（~3 格）→ 跳+虾向下打空气（~6 格）→ 河豚乘气流高处**。",
        ["本体低台（~3 格）→ 跳+虾向下打空气（~6 格）→ 河豚乘气流高处"]
      ),
      (
        "小河马开局即可**左右行走、普通跳跃约 3 格（不支持二段跳）、并可推普通箱子**。",
        ["左右行走、普通跳跃约 3 格（不支持二段跳）、并可推普通箱子"]
      ),
    ]

    for (input, expectedBolds) in cases {
      let runs = BoardInlineMarkdown.parse(input)
      let actualBolds = runs.filter(\.bold).map(\.text)
      #expect(actualBolds == expectedBolds)
      let plain = BoardInlineMarkdown.plainText(input)
      #expect(!plain.contains("**"))
    }
  }

  @Test func parsesCodeItalicStrikeLinksAndEscapes() {
    let input = "使用 `atlas board sync --relayout` 同步，支持 *斜体*、***粗斜体***、~~旧方案~~ 与 [文档](https://example.com/guide) 以及 \\*转义\\*。"
    let runs = BoardInlineMarkdown.parse(input)
    #expect(runs.contains(where: { $0.code && $0.text == "atlas board sync --relayout" }))
    #expect(runs.contains(where: { $0.italic && !$0.bold && $0.text == "斜体" }))
    #expect(runs.contains(where: { $0.italic && $0.bold && $0.text == "粗斜体" }))
    #expect(runs.contains(where: { $0.strikethrough && $0.text == "旧方案" }))
    #expect(runs.contains(where: { $0.link == "https://example.com/guide" && $0.text == "文档" }))
    #expect(BoardInlineMarkdown.plainText(input).contains("*转义*"))
  }

  @Test func preservesCodeAsterisksUnclosedDelimitersAndIdentifiers() {
    let codeAsterisk = "公式 `a ** b * c` 保留原样"
    let runs1 = BoardInlineMarkdown.parse(codeAsterisk)
    #expect(runs1.contains(where: { $0.code && $0.text == "a ** b * c" }))
    #expect(!runs1.contains(where: { $0.bold || $0.italic }))

    let unclosed = "保留 **未闭合 与 3 * 4 和 snake_case_id"
    let runs2 = BoardInlineMarkdown.parse(unclosed)
    #expect(runs2.allSatisfy { !$0.bold && !$0.italic })
    #expect(BoardInlineMarkdown.plainText(unclosed) == unclosed)
  }

  @Test func normalizesListBulletsAndRendersSafeHTML() {
    let list = "- 第一条：**重点**\n- 第二条：~~废弃~~"
    #expect(BoardInlineMarkdown.plainText(list) == "• 第一条：重点\n• 第二条：废弃")

    let xss = "**<script>alert(1)</script>** [点我](javascript:alert(1)) [官网](https://example.org)"
    let html = BoardInlineMarkdown.html(xss)
    #expect(html.contains("<strong>&lt;script&gt;alert(1)&lt;/script&gt;</strong>"))
    #expect(!html.contains("javascript:"))
    #expect(html.contains("<a href=\"https://example.org\""))
  }
}
