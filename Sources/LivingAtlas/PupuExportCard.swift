import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct PupuExportCard: View {
  let session: Session
  let store: AtlasStore
  @ViewState private var exporter: BoardShareExporter?
  @ViewState private var exportedURL: URL?
  @ViewState private var copied = false
  @ViewState private var error = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Image(systemName: "doc.text.fill")
          .font(.system(size: 13))
          .foregroundStyle(AtlasPalette.blueInk)
          .frame(width: 26, height: 26)
          .background(AtlasPalette.blueInk.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
        VStack(alignment: .leading, spacing: 2) {
          Text(AtlasL10n.Collaborator.exportReady)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AtlasPalette.ink)
          if let exporter {
            Text(AtlasL10n.Share.markdownPreview(exporter.plan.sections.count, exporter.plan.sections.reduce(0) { $0 + $1.count }))
              .font(.system(size: 11.5))
              .foregroundStyle(AtlasPalette.umber)
          }
        }
        Spacer(minLength: 0)
      }
      Text(AtlasL10n.Collaborator.exportDetail)
        .font(.system(size: 11.5))
        .foregroundStyle(AtlasPalette.umber)
      if let exporter, !exporter.plan.sections.isEmpty {
        Text(exporter.plan.sections.map(\.title).joined(separator: " · "))
          .font(.system(size: 11.5))
          .foregroundStyle(AtlasPalette.ink.opacity(0.86))
          .lineLimit(3)
          .padding(.horizontal, 9).padding(.vertical, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AtlasPalette.paperHeader.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
      }
      if let exporter {
        VStack(alignment: .leading, spacing: 7) {
          Button(AtlasL10n.Collaborator.saveMarkdown) { save(exporter) }
            .buttonStyle(PaperButton(primary: true, compact: true))
          HStack(spacing: 6) {
            Button(copied ? AtlasL10n.Collaborator.copied : AtlasL10n.Collaborator.copyFull) {
              do { _ = try exporter.copyMarkdown(selected: Set(exporter.plan.sections.map(\.id))); copied = true; error = "" }
              catch { self.error = error.localizedDescription }
            }.buttonStyle(PaperButton(compact: true))
            Button {
              session.shareFormat = "markdown"; session.shareBoard = true
            } label: {
              Text(AtlasL10n.Collaborator.openExport)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).frame(height: 27)
            }.buttonStyle(AssistantGhostStyle(pill: true))
          }
        }
      }
      if let url = exportedURL {
        HStack(spacing: 6) {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(AtlasPalette.sage)
          Text(AtlasL10n.Share.exported(url.lastPathComponent))
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 4)
          Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
            Text(AtlasL10n.Share.reveal)
              .font(.system(size: 11, weight: .medium))
              .padding(.horizontal, 8).frame(height: 22)
          }.buttonStyle(AssistantGhostStyle(pill: true))
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(AtlasPalette.sage.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
      }
      if !error.isEmpty { Text(error).foregroundStyle(AtlasPalette.terracotta).font(.caption) }
    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).paperSheet(cornerRadius: 12, elevated: true)
    .task(id: store.canvasID) {
      exporter = try? BoardShareExporter(store)
    }
    .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(2)); copied = false } }
  }

  private func save(_ exporter: BoardShareExporter) {
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = BoardSharePlan.filename(exporter.plan.title)
    guard panel.runModal() == .OK, let rawURL = panel.url else { return }
    let folder = rawURL.pathExtension.lowercased() == "md" ? rawURL.deletingPathExtension() : rawURL
    do { _ = try exporter.markdownPackage(to: folder, selected: Set(exporter.plan.sections.map(\.id))); exportedURL = folder; error = "" }
    catch { self.error = error.localizedDescription }
  }
}

struct PupuShareCard: View {
  let session: Session
  let format: String
  var body: some View {
    let description: String = switch format {
    case "html": AtlasL10n.Share.html + " · " + AtlasL10n.Share.htmlDetail
    case "pdf": AtlasL10n.Share.pdf + " · " + AtlasL10n.Share.pdfDetail
    case "single": AtlasL10n.Share.single + " · " + AtlasL10n.Share.singleDetail
    default: AtlasL10n.Share.album + " · " + AtlasL10n.Share.albumDetail
    }
    VStack(alignment: .leading, spacing: 9) {
      Label(description, systemImage: "square.and.arrow.up").font(.callout)
      Button(AtlasL10n.Collaborator.openExport) { session.shareFormat = format; session.shareBoard = true }
        .buttonStyle(PaperButton(primary: true, compact: true))
    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).paperSheet(cornerRadius: 12, elevated: true)
  }
}
