import AppKit
import PDFKit
import SwiftUI

struct BoardPDFPreviewSheet: View {
  let url: URL
  let title: String
  let pdf: PDFView
  let close: () -> Void
  @ViewState private var page = 1

  var body: some View {
    let count = pdf.document?.pageCount ?? 0
    VStack(spacing: 0) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 26, icon: "doc.richtext")
        Text(title)
          .font(.system(size: 15, weight: .semibold, design: .serif))
          .lineLimit(1).truncationMode(.middle)
        if count > 0 {
          Text(AtlasL10n.Media.pagePosition(page, count))
            .font(.system(size: 11, weight: .medium)).monospacedDigit().fixedSize()
            .foregroundStyle(AtlasPalette.umber)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 99, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 99, style: .continuous)
                .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7)
            }
        }
        Spacer(minLength: 8)
        HStack(spacing: 2) {
          tool(AtlasL10n.Lightbox.zoomOut, icon: "minus.magnifyingglass") {
            pdf.autoScales = false
            pdf.zoomOut(nil)
          }
          tool(AtlasL10n.Lightbox.fit, icon: "arrow.up.left.and.arrow.down.right") { pdf.autoScales = true }
          tool(AtlasL10n.Lightbox.zoomIn, icon: "plus.magnifyingglass") {
            pdf.autoScales = false
            pdf.zoomIn(nil)
          }
        }
        .disabled(count == 0)
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
          Label(AtlasL10n.Media.revealInFinder, systemImage: "folder")
        }
        .buttonStyle(.borderless)
        Button {
          NSWorkspace.shared.open(url)
        } label: {
          Label(AtlasL10n.Media.openFileExternally, systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.borderless)
        tool(AtlasL10n.Media.close, icon: "xmark", action: close).keyboardShortcut(.cancelAction)
      }
      .font(.system(size: 12))
      .foregroundStyle(AtlasPalette.ink)
      .padding(.horizontal, 18).padding(.vertical, 9)
      .background(AtlasPalette.paperHeader)
      .overlay(alignment: .bottom) { Rectangle().fill(AtlasPalette.line.opacity(0.6)).frame(height: 1) }

      if count > 0 {
        PDFHost(pdf: pdf).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Text(AtlasL10n.Media.pdfUnavailable).foregroundStyle(AtlasPalette.umber)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(AtlasPalette.paper)
    .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: pdf)) { _ in
      guard let document = pdf.document, let current = pdf.currentPage else { return }
      let index = document.index(for: current)
      if index < document.pageCount { page = index + 1 }
    }
  }

  private func tool(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .help(title).accessibilityLabel(title)
  }

  private struct PDFHost: NSViewRepresentable {
    let pdf: PDFView
    func makeNSView(context: Context) -> PDFView { pdf }
    func updateNSView(_ view: PDFView, context: Context) {
      view.backgroundColor = context.environment.colorScheme == .dark
        ? AtlasTheme.srgb(WarmObsidian.paperHeader)
        : AtlasTheme.current.nativeColor(.inset) ?? AtlasTheme.srgb(0xF5EFE1)
    }
  }
}
