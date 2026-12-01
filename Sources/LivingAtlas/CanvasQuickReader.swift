import AtlasCore
import SwiftUI

enum CanvasReadingTarget: Identifiable {
  case pdf(CanvasPDFSource)
  case markdown(CanvasMarkdownSource)
  case board(BoardSourceVisit)
  case card(MapEntry)
  case task(String)

  var id: String {
    switch self {
    case .pdf(let source): "pdf.\(source.id)"
    case .markdown(let source): "markdown.\(source.id)"
    case .board(let source): "board.\(source.id)"
    case .card(let entry): "card." + entry.id
    case .task(let id): "task." + id
    }
  }
}

struct CanvasQuickReader<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .frame(minWidth: 540, minHeight: 390)
      .foregroundStyle(AtlasPalette.ink)
      .background(AtlasPalette.paper)
  }
}
