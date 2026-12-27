import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAJTableExportAndBlackboardPolishTests {
  @Test func boardTableProjectionExportsEscapedMarkdownAndCSV() {
    let rows = [
      BoardTableRow(
        id: "1", target: "t1", title: "箱庭 | 知识锁", kindLabel: "卡片",
        regionID: "r1", regionTitle: "核心机制", primaryStatus: "已定稿",
        customTags: ["涌现", "主动回忆"], linkCount: 4, unresolvedReviewCount: 0,
        wordCount: 128, isSynthesis: false, hasPDFSource: true, isRecallDue: true
      ),
      BoardTableRow(
        id: "2", target: "t2", title: "Notes, \"Quotes\"\nLine2", kindLabel: "卡片",
        regionID: nil, regionTitle: nil, primaryStatus: "风险",
        customTags: [], linkCount: 1, unresolvedReviewCount: 2,
        wordCount: 64, isSynthesis: true, hasPDFSource: false, isRecallDue: false
      )
    ]

    let md = BoardTableProjection.markdownTable(rows, isChinese: true)
    #expect(md.contains("| 标题 | 分组 | 状态 | 标签 | 连接 | 批注 | 字数 |"))
    #expect(md.contains("| [[箱庭 \\| 知识锁]] | 核心机制 |"))
    #expect(md.contains("#涌现 #主动回忆"))
    #expect(md.contains("| 4 | 0 | 128 |"))
    #expect(md.contains("[[Notes, \"Quotes\" Line2]]"))

    let csv = BoardTableProjection.csv(rows, isChinese: false)
    #expect(csv.hasPrefix("Title,Region,Status,Tags,Links,Reviews,Words,RecallDue\n"))
    #expect(csv.contains("箱庭 | 知识锁,核心机制,"))
    #expect(csv.contains(",true\n"))
    #expect(csv.contains("\"Notes, \"\"Quotes\"\"\nLine2\""))
    #expect(csv.contains(",false\n"))
  }
}
