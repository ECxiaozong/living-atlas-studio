import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor @Suite(.serialized)
struct WaveAZWritingClozeProgressAndMilestoneTests {
  private let ui = WaveQNeighborhoodJournalGridUITests()

  @Test func writingPreviewReportsLiveClozeProgressFromZeroToComplete() async throws {
    let md = "# 知识锁自测\n\n箱庭用 {{认知突破}} 替代数值钥匙，并借助 {{结构同构}} 促成跨界迁移。"
    let page = try WrittenMarkdown.parse(md)

    var reports: [(Int, Int)] = []
    var readyWeb: WKWebView?

    try await ui.withWindow(
      WritingPreview(
        clozeStudy: true,
        onClozeProgress: { revealed, total in reports.append((revealed, total)) },
        page: page,
        marks: [],
        focus: nil,
        onReady: { web in readyWeb = web },
        onSelect: { _ in }
      )
      .frame(width: 720, height: 480)
    ) { _ in
      for _ in 0..<40 where readyWeb == nil {
        try await Task.sleep(for: .milliseconds(50))
      }
      let web = try #require(readyWeb)
      try await Task.sleep(for: .milliseconds(200))

      #expect(reports.last?.0 == 0 && reports.last?.1 == 2)

      _ = try await web.evaluateJavaScript("document.querySelectorAll('mark.atlas-cloze')[0].click()")
      try await Task.sleep(for: .milliseconds(120))
      #expect(reports.last?.0 == 1 && reports.last?.1 == 2)

      _ = try await web.evaluateJavaScript("document.querySelectorAll('mark.atlas-cloze')[1].click()")
      try await Task.sleep(for: .milliseconds(120))
      #expect(reports.last?.0 == 2 && reports.last?.1 == 2)

      // Toggle second blank back to hidden -> 1/2
      _ = try await web.evaluateJavaScript("document.querySelectorAll('mark.atlas-cloze')[1].click()")
      try await Task.sleep(for: .milliseconds(120))
      #expect(reports.last?.0 == 1 && reports.last?.1 == 2)
    }
  }
}
