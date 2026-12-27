import AtlasIPC
import Foundation
import Testing
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAFRecallExportAndMilestoneTests {
  @Test func recallDeckExporterProducesValidMarkdownAndAnkiTSV() {
    let now = Date()
    let c1 = RecallCard(
      canvasID: "c1", placementID: "p1", target: "t1",
      title: "箱庭知识锁",
      prompt: "核心机制：[…] 替代数值钥匙",
      answer: "核心机制：**知识锁** 替代数值钥匙\n支持 <HTML> & 跨界类比",
      clozeSource: "核心机制：{{知识锁}} 替代数值钥匙",
      pdfExcerpt: nil,
      dueAt: now.addingTimeInterval(-60),
      createdAt: now.addingTimeInterval(-3600)
    )
    let c2 = RecallCard(
      canvasID: "c1", placementID: "p2", target: "t2",
      title: "探索稳态回路",
      prompt: "探索稳态回路",
      answer: "正负反馈维持动态平衡\t无死锁",
      clozeSource: nil,
      pdfExcerpt: PDFExcerptSource(documentID: "doc1", documentVersionID: "v1", referenceID: "ref1", pageIndex: 4),
      intervalDays: 21,
      dueAt: now.addingTimeInterval(86400 * 7),
      createdAt: now.addingTimeInterval(-7200)
    )

    let md = RecallDeckExporter.markdown(cards: [c1, c2], title: "核心概念复习单", isChinese: true, asOf: now)
    #expect(md.contains("# 核心概念复习单"))
    #expect(md.contains("共 **2** 张 · 待复习 **1** 张 · 已掌握 **1** 张"))
    #expect(md.contains("## 1. 箱庭知识锁 (`待复习 · 填空`)"))
    #expect(md.contains("<details>"))
    #expect(md.contains("[[箱庭知识锁]]"))
    #expect(md.contains("## 2. 探索稳态回路 (`已排期`)"))

    let tsv = RecallDeckExporter.ankiTSV(cards: [c1, c2])
    let lines = tsv.split(separator: "\n", omittingEmptySubsequences: true)
    #expect(lines.count == 5)
    #expect(lines[0] == "#separator:tab")
    #expect(lines[1] == "#html:true")
    #expect(lines[2] == "#columns:Front\tBack\tTags")

    let row1 = lines[3].split(separator: "\t", omittingEmptySubsequences: false)
    #expect(row1.count == 3)
    #expect(row1[0].contains("[…]"))
    #expect(row1[1].contains("&lt;HTML&gt; &amp;"))
    #expect(row1[1].contains("<br>"))
    #expect(row1[2] == "living-atlas cloze")

    let row2 = lines[4].split(separator: "\t", omittingEmptySubsequences: false)
    #expect(row2.count == 3)
    #expect(!row2[1].contains("\t"))
    #expect(row2[2] == "living-atlas pdf-excerpt")
  }

  @Test func headlessBoardRecallExportsMarkdownAndAnkiViaCLIAndMCP() throws {
    let f = try Wave1CLITests.Fixture()
    _ = try f.create()
    do {
      let store = try AtlasStore(directory: f.project)
      let card = try store.quickCaptureCard(
        title: "知识锁与涌现",
        body: "所有透镜共享同一份 {{空间卡片}}，零孤岛联动。",
        status: BoardTag("核心", .slate),
        at: .zero
      )
      _ = try store.lockCardForRecall(placementID: card.id, now: Date().addingTimeInterval(-120))
    }

    let mdOut = try f.run(["--project", f.project.path, "board", "recall", "--due-only", "--format", "markdown"])
    let mdText = String(decoding: mdOut, as: UTF8.self)
    #expect(mdText.contains("知识锁与涌现"))
    #expect(mdText.contains("<details>"))

    let ankiOut = try f.run(["--project", f.project.path, "board", "recall", "--due-only", "--format", "anki"])
    let ankiText = String(decoding: ankiOut, as: UTF8.self)
    #expect(ankiText.contains("#separator:tab"))
    #expect(ankiText.contains("living-atlas cloze"))

    // MCP tools/call with format: "anki"
    let initReq = #"{"jsonrpc":"2.0","method":"initialize","id":1}"# + "\n"
    let callReq = #"{"jsonrpc":"2.0","method":"tools/call","id":2,"params":{"name":"board_recall","arguments":{"project_dir":"# +
      String(decoding: try JSONEncoder().encode(f.project.path), as: UTF8.self) + #","due_only":true,"format":"anki"}}}"# + "\n"
    let raw = try f.run(["mcp"], input: initReq + callReq)
    let lines = String(decoding: raw, as: UTF8.self).split(separator: "\n")
    #expect(lines.count == 2)
    let resp = try JSONDecoder().decode(AgentValue.self, from: Data(lines[1].utf8))
    #expect(resp.fields?["result"]?.fields?["isError"] == .bool(false))
  }
}
