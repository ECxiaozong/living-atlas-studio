import AtlasCore
import Foundation
import JavaScriptCore

final class WrittenPage {
  struct Block {
    let content: WrittenBlock
    let html: String
  }
  let blocks: [Block]
  init(blocks: [Block]) { self.blocks = blocks }
  var html: String {
    blocks.enumerated().map { "<section data-block=\"\($0.offset)\">\($0.element.html)</section>" }
      .joined()
  }
  // SwiftUI updates the reader during viewport and selection changes. Each parsed page
  // supplies one immutable WebKit document, shared across those updates.
  @MainActor private(set) lazy var previewDocument = AnswerMarkdown.document.replacingOccurrences(
      of: "default-src 'none';", with: "default-src 'none'; img-src atlas-asset:;"
    ).replacingOccurrences(
      of:
        "<article id=\"answer\"></article><button id=\"latest\" type=\"button\" hidden></button>",
      with: """
        <style>html,body{overscroll-behavior:contain}body{padding:6px 8px 12px}article{font-size:15.5px;line-height:1.65}section{overflow-x:auto}section:first-child h1:first-child{font-size:1.12em;color:var(--atlas-ink,#574837);margin-bottom:.5em;padding-bottom:.25em;border-bottom:1px solid rgba(190,168,139,0.32)}a{color:var(--atlas-accent,#2a4c5d);text-underline-offset:3px}
        ::highlight(highlight){background:#f2d891}::highlight(underline){text-decoration:underline solid #ac7945}
        ::highlight(text){text-decoration:underline dotted #735ba7}::highlight(target){background:var(--atlas-selection,#efd394)}
        .illustration{display:inline-block;font-size:.85em;color:#746349}.illustration img{display:block;max-width:100%;height:auto;border-radius:6px}
        .missing::after{content:attr(data-missing-label)}
        @media (prefers-color-scheme:dark){
          ::highlight(highlight){background:var(--atlas-brass);color:var(--atlas-on-accent)}
          ::highlight(underline){text-decoration-color:var(--atlas-brass)}
          ::highlight(text){text-decoration-color:\(WarmObsidian.hex(WarmObsidian.plum))}
          .illustration{color:var(--atlas-secondaryInk)}
        }</style><article>\(html)</article>
        """)
}

@MainActor
enum WrittenMarkdown {
  private static let parser = WrittenParser(labels: AnswerMarkdown.labelScript)
  static func parse(_ source: String, callouts: Bool = true) throws -> WrittenPage {
    try WrittenPage(blocks: parser.parse(source, callouts: callouts).map { .init(content: $0.content, html: $0.html) })
  }
}
