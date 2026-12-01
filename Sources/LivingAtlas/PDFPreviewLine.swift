import AtlasCore
import PDFKit
import SwiftUI

/// Overview cards only decode a visible version's first page. The reader keeps its own PDFDocument.
struct PDFPreviewLine: View {
  let file: AtlasPDF
  @ViewState private var text = ""
  @Environment(\.canvasPreviews) private var cache

  var body: some View {
    Text(text).lineLimit(2).font(.system(size: 13))
      .task(id: file.versionID) {
        let key = "book." + file.versionID
        if let saved: String = cache?.value(for: key) { text = saved; return }
        text = ""
        let url = file.url
        let work = Task.detached(priority: .utility) {
          guard !Task.isCancelled, let doc = PDFDocument(url: url) else { return "" }
          let first = doc.page(at: 0)?.string?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
          return first.isEmpty ? AtlasL10n.Library.第1页(String(doc.pageCount)) : String(first.prefix(160))
        }
        let line = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        cache?.insert(line, for: key, cost: max(1, line.utf16.count * 2))
        text = line
      }
  }
}
