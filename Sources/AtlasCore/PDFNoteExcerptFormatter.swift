import Foundation

public enum PDFNoteExcerptFormatter {
  public static func markdown(quote: String, documentTitle: String, pageNumber: Int) -> String {
    let text = quote.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return "" }
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .map { $0.isEmpty ? ">" : "> " + $0 }
    let title = BoardInlineMarkdown.oneLine(documentTitle)
      .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "*", with: "\\*")
    return (lines + ["> — *\(title)*, p. \(max(1, pageNumber))"]).joined(separator: "\n")
  }
}
