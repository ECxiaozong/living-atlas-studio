import AtlasCore
import Foundation
import Testing

@Suite struct BoardInlineMarkdownTests {
  @Test(arguments: [
    ("Field notes", "card-1", "[[Field notes]]"),
    ("  Field\r\n  notes\t  today  ", "card-1", "[[Field notes today]]"),
    ("[第一轮] [[评审]]", "card-1", "[[第一轮 评审]]"),
    ("A]] | [[B", "card-1", "[[A ｜ B]]"),
    (" \t\n ", "card-1", "[[card-1]]"),
    ("][]", " [Card]\n 2 ", "[[Card 2]]"),
    ("", "[]", "[[Untitled]]"),
  ])
  func wikiLinkProducesOneTarget(title: String, fallback: String, expected: String) {
    let link = BoardInlineMarkdown.wikiLink(title: title, fallback: fallback)
    #expect(link == expected)
    let runs = BoardInlineMarkdown.parse(link)
    #expect(runs.count == 1)
    #expect(runs.first?.link == "#atlas:" + expected.dropFirst(2).dropLast(2))
  }

  @Test func parsesCJKPunctuationAdjacentBoldCases() {
    let cases: [(String, [String])] = [
      (
        "平台探索包含轻量跳跃挑战，难度来自**观察与思考而非考手速**（知道答案后无需反复练手）。",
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
        "**「主角轮廓圆润，背景使用清晰的几何线条」**——保持剪影清晰。",
        ["「主角轮廓圆润，背景使用清晰的几何线条」"]
      ),
      (
        "关卡建立三层高度标尺：**本体低台（~3 格）→ 跳+虾向下打空气（~6 格）→ 河豚乘气流高处**。",
        ["本体低台（~3 格）→ 跳+虾向下打空气（~6 格）→ 河豚乘气流高处"]
      ),
      (
        "角色开局即可**左右行走、普通跳跃约 3 格（不支持二段跳）、并可推普通箱子**。",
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

  @Test func parsesAtlasTargetsAndLeavesLiteralWikiSyntaxAlone() {
    let input = #"[[目标]] [[评审/方案: Draft|自定义别名]] [标签](#AtLaS:review-slug) `[[代码]]` \[[转义]] [[]] [[ |空]]"#
      + "\n[[跨\n行]]"
    let runs = BoardInlineMarkdown.parse(input)
    #expect(runs.filter { $0.link != nil } == [
      .init(text: "目标", link: "#atlas:目标"),
      .init(text: "自定义别名", link: "#atlas:评审/方案: Draft"),
      .init(text: "标签", link: "#AtLaS:review-slug"),
    ])
    #expect(runs.contains { $0.code && $0.text == "[[代码]]" })
    #expect(BoardInlineMarkdown.plainText(input).contains("[[转义]] [[]] [[ |空]]\n[[跨\n行]]"))
    #expect(BoardInlineMarkdown.atlasTarget(from: " \t#ATlas:  评审/方案: Draft \n") == "评审/方案: Draft")
    #expect(BoardInlineMarkdown.atlasTarget(from: "#atlas: \t") == nil)
    #expect(BoardInlineMarkdown.atlasTarget(from: "https://example.com/#atlas:review") == nil)
  }

  @Test func preservesWikiAliasesAcrossSummarySplitsAndTableColumns() {
    let link = "[[分组，方案｜内部补充|评审｜第一轮]]"
    let text = link + "｜下一步"
    let reading = BoardReadingText(title: text, body: text)
    #expect(reading.title == link && reading.summary == "下一步")
    let table = BoardTable("| [[review|评审]] | 笔记 |\n| --- | --- |\n| [[notes\\|会议笔记]] | 完成 |")
    #expect(table.rows == [["[[review|评审]]", "笔记"], ["[[notes|会议笔记]]", "完成"]])
  }

  @Test func importedTableDoesNotConsumeAnAdjacentWikiLinkParagraph() throws {
    let body = """
      # Notes
      | Topic | Status |
      | --- | --- |
      | [[review|Review]] | Done |
      [[other|Next topic]]
      """
    let source = BoardSource(id: "source", version: "revision", title: "Notes", body: body)
    let nodes = try BoardDocumentParser.parse(source).nodes
    let table = try #require(nodes.first { $0.role == .table })
    #expect(table.body.hasSuffix("| [[review|Review]] | Done |"))
    #expect(nodes.filter { $0.role != .table }.contains { $0.body.contains("[[other|Next topic]]") })
  }

  @Test func htmlResolvesOnlyFragmentLinksForAtlasTargets() {
    let input = #"[[评审|打开 <评审>]] [本站](#atlas:card) [资料](https://example.com) [[missing]]"#
    let html = BoardInlineMarkdown.html(input) { ["评审": "#g1", "card": "#card-item"][$0] }
    #expect(html.contains(##"href="#g1">打开 &lt;评审&gt;</a>"##))
    #expect(html.contains(##"href="#card-item">本站</a>"##))
    #expect(html.contains(#"href="https://example.com" target="_blank""#))
    #expect(!html.contains("#atlas:") && html.hasSuffix(" missing"))
    #expect(BoardInlineMarkdown.html("[[目标]]").contains(##"href="#atlas:目标">"##))
    #expect(BoardInlineMarkdown.html("[[目标]]") { _ in "javascript:alert(1)" } == "目标")
  }
}
