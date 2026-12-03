import AtlasCore
import Testing

struct BoardCopyContentTests {
  @Test func parsesFenceLanguageAndPreservesCodeWhitespace() {
    #expect(BoardCopyContent.segments(in: "```bash title=snippet\n  printf 'Ready'  \n\n```\n") ==
      [.codeBlock(language: "bash", code: "  printf 'Ready'  \n")])
    #expect(BoardCopyContent.segments(in: "```\r\n\tline one\r\n  line two\r\n```\r\n") ==
      [.codeBlock(language: nil, code: "\tline one\r\n  line two")])
    #expect(BoardCopyContent.segments(in: "~~~\n~~~") == [.codeBlock(language: nil, code: "")])
  }

  @Test func parsesMultipleBlocksWithMatchingDelimiters() {
    let markdown = "Read first\n\n  ~~~~ sh\n    echo ready\n~~~\n```\n~~~~~ \t\n\nThen run\n```\ncheck\n```\n\nDone"
    #expect(BoardCopyContent.segments(in: markdown) == [
      .prose("Read first\n\n"),
      .codeBlock(language: "sh", code: "    echo ready\n~~~\n```"),
      .prose("\nThen run\n"), .codeBlock(language: nil, code: "check"), .prose("\nDone"),
    ])
    #expect(BoardCopyContent.segments(in: "```\nfirst\n```\n\n```\nsecond\n```") == [
      .codeBlock(language: nil, code: "first"), .codeBlock(language: nil, code: "second"),
    ])
  }

  @Test(arguments: [
    "  First **step**\n\nThen `check`  ",
    "```bash\nunfinished",
    "````bash\nshort closer\n```",
    "```bash\nwrong closer\n~~~",
    "    ```\n    indented code\n    ```",
    "> ```\n> quoted code\n> ```",
    "- Checklist\n\n  ```\n  nested code\n  ```",
    "```invalid`info\ncommand\n```",
  ]) func keepsProseAndIncompleteOrNestedFences(markdown: String) {
    #expect(BoardCopyContent.segments(in: markdown) == [.prose(markdown)])
  }

  @Test func stripsWidgetMetadata() {
    let widget = "```atlas-widget\nplugin: example.checklist\naction: Open checklist\n```"
    #expect(BoardCopyContent.segments(in: widget) == [])
    #expect(BoardCopyContent.segments(in: " \n\(widget)\n```sh\n  check\n```\n   ") ==
      [.codeBlock(language: "sh", code: "  check")])
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: "\(widget)\nReview the first step.") ==
      "Review the first step.")
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: widget, ocr: "OCR text") == "OCR text")
    #expect(BoardCopyContent.isSingleCodePayload(body: "\(widget)\n`check`"))
  }

  @Test func copiesSingleFencedBlockWithoutTrimmingItsCode() {
    let markdown = "\n  ```bash\n  echo ready  \n\n  ```\n "
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: markdown) == "  echo ready  \n")
    #expect(BoardCopyContent.isSingleCodePayload(body: markdown))
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: "```\n```") == "")
    #expect(!BoardCopyContent.isSingleCodePayload(body: "Run this:\n\(markdown)"))
  }

  @Test(arguments: [
    (" \t`echo ready`\n", "echo ready"),
    ("`` wrap `example` ``", "wrap `example`"),
    ("`  padded  `", " padded "),
    ("`   `", "   "),
    ("` leading only`", " leading only"),
    ("``first\n  second``", "first\n  second"),
    ("`contains `` longer run`", "contains `` longer run"),
  ]) func unwrapsSingleInlineSpan(markdown: String, code: String) {
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: markdown) == code)
    #expect(BoardCopyContent.isSingleCodePayload(body: markdown))
  }

  @Test(arguments: ["`first` and `second`", "`unbalanced``", "``", "Use `check`", "```\na\n```\n\n~~~\nb\n~~~"])
  func preservesMarkdownForMixedOrUnbalancedContent(markdown: String) {
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: markdown) == markdown)
    #expect(!BoardCopyContent.isSingleCodePayload(body: markdown))
  }

  @Test func trimsProseAndFallsBackToOCRThenTitle() {
    #expect(BoardCopyContent.segments(in: " \n\t ") == [])
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: " \n# Onboarding\n\n  Check the setup. \t") ==
      "# Onboarding\n\n  Check the setup.")
    #expect(BoardCopyContent.cardCopyText(title: "Checklist", body: " \n", ocr: " \t Recognized text\n") == "Recognized text")
    #expect(BoardCopyContent.cardCopyText(title: " Checklist \n", body: "", ocr: " \t ") == "Checklist")
    #expect(BoardCopyContent.cardCopyText(title: " \t", body: "\n") == "")
  }
}
