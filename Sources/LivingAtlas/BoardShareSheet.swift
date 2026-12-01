import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct BoardShareSheet: View {
  let store: AtlasStore
  let selectedRegions: Set<String>
  let viewport: CGRect
  let zoom: CGFloat
  @Environment(\.dismiss) private var dismiss
  @ViewState private var exporter: BoardShareExporter?
  @ViewState private var mode = Mode.album
  @ViewState private var selected = Set<String>()
  @ViewState private var status = ""
  @ViewState private var busy = false

  private enum Mode: CaseIterable {
    case album, pdf, html, single, markdown
    static let visual: [Mode] = [.album, .pdf, .html, .single]
    var label: (String, String, String) {
      switch self {
      case .album: (AtlasL10n.Share.album, AtlasL10n.Share.albumDetail, "photo.stack")
      case .pdf: (AtlasL10n.Share.pdf, AtlasL10n.Share.pdfDetail, "book.pages")
      case .html: (AtlasL10n.Share.html, AtlasL10n.Share.htmlDetail, "safari")
      case .single: (AtlasL10n.Share.single, AtlasL10n.Share.singleDetail, "viewfinder")
      case .markdown: (AtlasL10n.Share.markdown, AtlasL10n.Share.markdownDetail, "doc.text")
      }
    }
  }

  private var preview: String {
    guard let exporter else { return "" }
    switch mode {
    case .album: return AtlasL10n.Share.preview(exporter.plan.pages(selected).count)
    case .pdf: return AtlasL10n.Share.bookPreview(exporter.plan.pages(selected).count)
    case .html: return AtlasL10n.Share.webPreview(exporter.plan.sections.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.count })
    case .single: return selectedRegions.isEmpty ? AtlasL10n.Share.viewport : AtlasL10n.Share.selected
    case .markdown:
      let chosen = exporter.plan.sections.filter { selected.contains($0.id) }
      return AtlasL10n.Share.markdownPreview(chosen.count, chosen.reduce(0) { $0 + $1.count })
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 6) {
          Text(AtlasL10n.Share.title).font(AtlasTypeface.reading.font(24).weight(.semibold))
          Text(preview).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        AtlasArt.compass.resizable().scaledToFit().frame(width: 40, height: 40)
      }
      PaperRule()
      VStack(spacing: 9) {
        LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 9) {
          ForEach(Mode.visual, id: \.self) { option in
            modeButton(option, badge: nil)
          }
        }
        modeButton(.markdown, badge: AtlasL10n.Share.markdownBadge)
      }
      if let exporter, mode != .single {
        Text(AtlasL10n.Share.directory).font(.headline)
        ScrollView {
          LazyVGrid(columns: [.init(.flexible(), alignment: .leading), .init(.flexible(), alignment: .leading)],
            alignment: .leading, spacing: 9) {
            ForEach(exporter.plan.sections) { group in
              Toggle(isOn: Binding(get: { selected.contains(group.id) }, set: {
                if $0 { selected.insert(group.id) } else { selected.remove(group.id) }
                status = ""
              })) {
                Text(group.title).lineLimit(1)
              }.toggleStyle(.checkbox).help(group.title)
            }
          }.padding(4)
        }.frame(height: min(105, max(32, CGFloat((exporter.plan.sections.count + 1) / 2) * 27)))
      }
      PaperRule()
      HStack {
        Button(AtlasL10n.Center.done) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if mode == .single { Button(AtlasL10n.Share.save) { save() } }
        if mode == .markdown {
          Button(AtlasL10n.Share.copyMarkdown) {
            if let exporter {
              run(copiedMessage: AtlasL10n.Share.copiedMarkdown) { _ = try exporter.copyMarkdown(selected: selected) }
            }
          }
          .disabled(exporter == nil || (selected.isEmpty && exporter?.plan.sections.isEmpty == false))
        }
        Button(mode == .single ? AtlasL10n.Share.copy : mode == .markdown ? AtlasL10n.Share.exportMarkdown : AtlasL10n.Share.export) {
          if mode == .single, let exporter {
            run(copiedMessage: AtlasL10n.Share.copied) { try await exporter.copy(selected: selectedRegions, viewport: viewport, zoom: zoom) }
          } else { save() }
        }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(AtlasPalette.blueInk)
          .disabled(exporter == nil || (mode != .single && selected.isEmpty && exporter?.plan.sections.isEmpty == false))
      }
      if busy || !status.isEmpty { Text(busy ? AtlasL10n.Share.busy : status).font(.callout).textSelection(.enabled) }
    }.padding(22).frame(width: 566).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.cream)
      .disabled(busy).interactiveDismissDisabled(busy)
      .task {
        do {
          let share = try BoardShareExporter(store)
          selected = Set(share.plan.sections.map(\.id))
          exporter = share
        } catch { status = error.localizedDescription }
      }
  }

  private func modeButton(_ option: Mode, badge: String?) -> some View {
    let active = mode == option, label = option.label
    return Button {
      mode = option
      status = ""
    } label: {
      HStack(spacing: 11) {
        Image(systemName: label.2).font(.system(size: 20)).frame(width: 27)
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text(label.0).font(AtlasTypeface.reading.font(15).weight(.semibold))
            if let badge {
              Text(badge)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(active ? AtlasPalette.navy : AtlasPalette.blueInk)
                .background(active ? AtlasPalette.gold : AtlasPalette.paperHeader, in: Capsule())
            }
          }
          Text(label.1).font(.caption).lineLimit(2)
        }
        Spacer(minLength: 2)
        if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(AtlasPalette.gold) }
      }.padding(11).frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .foregroundStyle(active ? AtlasPalette.cream : AtlasPalette.ink)
        .background(active ? AtlasPalette.blueInk : AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AtlasPalette.line.opacity(0.7)) }
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
  }

  private func run(copiedMessage: String? = nil, _ action: @escaping @MainActor () async throws -> Void) {
    busy = true
    Task { @MainActor in
      defer { busy = false }
      do {
        try await action()
        status = copiedMessage ?? AtlasL10n.Share.saved
      } catch { status = error.localizedDescription }
    }
  }

  private func save() {
    guard let exporter else { return }
    let name = BoardSharePlan.filename(exporter.plan.title)
    if mode == .album {
      let panel = NSOpenPanel()
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.allowsMultipleSelection = false
      panel.canCreateDirectories = true
      panel.message = AtlasL10n.Share.location
      guard panel.runModal() == .OK, let folder = panel.url else { return }
      var url = folder.appendingPathComponent(name), suffix = 2
      while FileManager.default.fileExists(atPath: url.path) {
        url = folder.appendingPathComponent("\(name) (\(suffix))")
        suffix += 1
      }
      run { try await exporter.album(to: url, selected: selected) }
    } else {
      let panel = NSSavePanel()
      let markdownType = UTType(filenameExtension: "md") ?? .plainText
      let type: UTType = mode == .pdf ? .pdf : mode == .html ? .html : mode == .markdown ? markdownType : .png
      let ext = mode == .markdown ? "md" : (type.preferredFilenameExtension ?? "png")
      panel.allowedContentTypes = [type]
      panel.nameFieldStringValue = name + "." + ext
      guard panel.runModal() == .OK, let url = panel.url else { return }
      run {
        switch mode {
        case .pdf: try await exporter.pdf(to: url, selected: selected)
        case .html: try await exporter.html(to: url, selected: selected)
        case .markdown: _ = try exporter.markdown(to: url, selected: selected)
        case .single: try await exporter.single(selected: selectedRegions, viewport: viewport, zoom: zoom).write(to: url, options: .atomic)
        case .album: break
        }
      }
    }
  }
}
