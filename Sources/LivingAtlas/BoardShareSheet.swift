import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct BoardShareSheet: View {
  @EnvironmentObject private var session: Session
  let store: AtlasStore
  let selectedRegions: Set<String>
  var initialFormat: String? = nil
  let viewport: CGRect
  let zoom: CGFloat
  @Environment(\.dismiss) private var dismiss
  @ViewState private var citationStyle = AcademicCitationStyle.apa
  @ViewState private var sources: [AcademicCitationSource]?
  @ViewState private var phoneShare = false
  @ViewState private var exporter: BoardShareExporter?
  @ViewState private var mode = Mode.album
  @ViewState private var packageAsZip = false
  @ViewState private var actionItemsOnly = false
  @ViewState private var selected = Set<String>()
  @ViewState private var status = ""
  @ViewState private var busy = false
  @ViewState private var exportedURL: URL?
  @ViewState private var boardOnly = true
  @ViewState private var failed = false

  private enum Mode: String, CaseIterable {
    case album, pdf, html, single, markdown, all, citations
    static let visual: [Mode] = [.album, .pdf, .html, .single]
    var label: (String, String, String) {
      switch self {
      case .citations: (AtlasL10n.Exploration.citations, AtlasL10n.Exploration.citationDetail, "text.quote")
      case .album: (AtlasL10n.Share.album, AtlasL10n.Share.albumDetail, "photo.stack")
      case .pdf: (AtlasL10n.Share.pdf, AtlasL10n.Share.pdfDetail, "book.pages")
      case .html: (AtlasL10n.Share.html, AtlasL10n.Share.htmlDetail, "safari")
      case .single: (AtlasL10n.Share.single, AtlasL10n.Share.singleDetail, "viewfinder")
      case .markdown: (AtlasL10n.Share.markdown, AtlasL10n.Share.markdownDetail, "doc.text")
      case .all: (AtlasL10n.Share.all, AtlasL10n.Share.allDetail, "shippingbox")
      }
    }
  }

  private var preview: String {
    guard let exporter else { return "" }
    switch mode {
    case .citations: return AtlasL10n.Exploration.citationDetail
    case .album: return AtlasL10n.Share.preview(exporter.plan.pages(selected).count)
    case .pdf: return AtlasL10n.Share.bookPreview(exporter.plan.pages(selected).count)
    case .html: return AtlasL10n.Share.webPreview(exporter.plan.sections.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.count })
    case .single: return selectedRegions.isEmpty ? AtlasL10n.Share.viewport : AtlasL10n.Share.selected
    case .markdown:
      if actionItemsOnly { return CoreL10n.ActionBrief.title }
      let chosen = exporter.plan.sections.filter { selected.contains($0.id) }
      return AtlasL10n.Share.markdownPreview(chosen.count, chosen.reduce(0) { $0 + $1.count })
    case .all:
      let chosen = exporter.plan.sections.filter { selected.contains($0.id) }
      let base = AtlasL10n.Share.allPreview(chosen.count, chosen.reduce(0) { $0 + $1.count })
      return packageAsZip ? base + " " + AtlasL10n.Share.allZipPreview : base
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .center, spacing: 12) {
        AtlasCompassEmblem(size: 36, icon: "square.and.arrow.up")
        VStack(alignment: .leading, spacing: 3) {
          Text(AtlasL10n.Share.title)
            .font(.system(size: 21, weight: .medium, design: .serif))
            .accessibilityAddTraits(.isHeader)
          Text(preview).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
      }
      PaperRule()
      ScrollView {
        shareOptions.padding(.horizontal, 2)
      }
      .scrollBounceBehavior(.basedOnSize)
      PaperRule()
      HStack {
        Button(AtlasL10n.Center.done) { dismiss() }.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
        Spacer()
        if mode == .single { Button(AtlasL10n.Share.save) { save() }.buttonStyle(PaperButton(compact: true)) }
        if mode == .markdown {
          Button(AtlasL10n.Share.copyMarkdown) {
            if let exporter {
              let brief = actionItemsOnly
              run(copiedMessage: brief ? AtlasL10n.Share.copiedActionBrief : AtlasL10n.Share.copiedMarkdown) {
                _ = try exporter.copyMarkdown(selected: selected, actionItemsOnly: brief)
              }
            }
          }
          .buttonStyle(PaperButton(compact: true))
          .disabled(exporter == nil || (selected.isEmpty && exporter?.plan.sections.isEmpty == false))
        }
        if mode == .citations {
          citationActions
        } else {
          standardAction
        }
      }
      if busy || !status.isEmpty { feedback }
    }.padding(22).frame(width: 566).frame(minHeight: 420, idealHeight: 584, maxHeight: 620).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.cream)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
          .allowsHitTesting(false)
      }
      .disabled(busy).interactiveDismissDisabled(busy)
      .sheet(isPresented: $phoneShare) {
        BoardLANShareSheet(session: session, store: store, center: CGPoint(x: viewport.midX, y: viewport.midY))
      }
      .task {
        do {
          if let initialFormat, let initial = Mode(rawValue: initialFormat) { mode = initial }
          let share = try BoardShareExporter(store)
          selected = Set(share.plan.sections.map(\.id))
          exporter = share
        } catch { status = error.localizedDescription }
      }
  }

  private var standardAction: some View {
    Button(
      mode == .single ? AtlasL10n.Share.copy
        : mode == .markdown ? AtlasL10n.Share.exportMarkdown
        : mode == .all ? (packageAsZip ? AtlasL10n.Share.exportAllZip : AtlasL10n.Share.exportAll)
        : AtlasL10n.Share.export
    ) {
      if mode == .single, let exporter {
        run(copiedMessage: AtlasL10n.Share.copied) { try await exporter.copy(selected: selectedRegions, viewport: viewport, zoom: zoom) }
      } else { save() }
    }.keyboardShortcut(.defaultAction).buttonStyle(PaperButton(primary: true, compact: true))
      .disabled(exporter == nil || (mode != .single && selected.isEmpty && exporter?.plan.sections.isEmpty == false))
  }

  private var feedback: some View {
    HStack(spacing: 8) {
      if busy {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
          .foregroundStyle(failed ? AtlasPalette.terracotta : AtlasPalette.sage)
      }
      Text(busy ? AtlasL10n.Share.busy : status).textSelection(.enabled)
      Spacer()
      if let url = exportedURL { Button(AtlasL10n.Share.reveal) { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(PaperButton(compact: true)) }
    }
    .font(.system(size: 12.5, weight: .medium))
    .padding(.horizontal, 12).padding(.vertical, 9)
    .background((failed ? AtlasPalette.terracotta : busy ? AtlasPalette.blueInk : AtlasPalette.sage).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
    .overlay {
      RoundedRectangle(cornerRadius: 9)
        .strokeBorder((failed ? AtlasPalette.terracotta : busy ? AtlasPalette.blueInk : AtlasPalette.sage).opacity(0.28), lineWidth: 1)
    }
  }

  private var formatted: String { AcademicCitationFormatter.formatAll(sources ?? [], style: citationStyle) }

  private var citationActions: some View {
    HStack {
      Button(AtlasL10n.Exploration.copy) {
        NSPasteboard.general.clearContents()
        failed = !NSPasteboard.general.setString(formatted, forType: .string)
        exportedURL = nil
        status = failed ? AtlasL10n.Canvas.无法写入剪贴板 : AtlasL10n.Exploration.copied
      }.buttonStyle(PaperButton(compact: true)).accessibilityIdentifier("share.citations.copy")
      Button(citationStyle == .bibtex ? AtlasL10n.Exploration.exportBib : AtlasL10n.Exploration.exportText) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = citationStyle == .bibtex ? "references.bib" : "references.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let content = formatted
        run(url: url) { try content.write(to: url, atomically: true, encoding: .utf8) }
      }.keyboardShortcut(.defaultAction).buttonStyle(PaperButton(primary: true, compact: true))
        .accessibilityIdentifier("share.citations.export")
    }.disabled(sources?.isEmpty != false)
  }

  private var citationPreview: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSegmentedControl(
        selection: $citationStyle,
        options: [
          .init(value: AcademicCitationStyle.apa, title: AtlasL10n.Exploration.apa, accessibilityID: "share.citations.style.apa"),
          .init(value: AcademicCitationStyle.mla, title: AtlasL10n.Exploration.mla, accessibilityID: "share.citations.style.mla"),
          .init(value: AcademicCitationStyle.chicago, title: AtlasL10n.Exploration.chicago, accessibilityID: "share.citations.style.chicago"),
          .init(value: AcademicCitationStyle.bibtex, title: AtlasL10n.Exploration.bibtex, accessibilityID: "share.citations.style.bibtex")
        ]
      )
      .accessibilityIdentifier("share.citations.style")
      .onChange(of: citationStyle) { _, _ in status = ""; failed = false; exportedURL = nil }
      AtlasSegmentedControl(
        selection: $boardOnly,
        options: [
          .init(value: true, title: AtlasL10n.Table.current, accessibilityID: "share.citations.scope.current"),
          .init(value: false, title: AtlasL10n.Table.entire, accessibilityID: "share.citations.scope.entire")
        ],
        compact: true
      )
      .frame(maxWidth: 260)
      .accessibilityIdentifier("share.citations.scope")
      .onChange(of: boardOnly) { _, _ in sources = nil; status = ""; failed = false; exportedURL = nil }
      if let sources {
        Text(sources.isEmpty ? AtlasL10n.Exploration.noSources : formatted)
          .font(citationStyle == .bibtex ? .system(.callout, design: .monospaced) : AtlasTypeface.reading.font(13.5))
          .lineSpacing(4)
          .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          .padding(14)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.75)
              .allowsHitTesting(false)
          }
          .accessibilityIdentifier("share.citations.preview")
      } else { ProgressView().controlSize(.small) }
    }
    .task(id: boardOnly) {
      do {
        let result = try await Task.detached(priority: .utility) { [store, boardOnly] in try store.academicCitationSources(boardOnly: boardOnly) }.value
        if !Task.isCancelled { sources = result }
      } catch {
        if !Task.isCancelled { failed = true; status = error.localizedDescription; sources = [] }
      }
    }
  }

  private var shareOptions: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Text(AtlasL10n.Share.documents).font(.headline)
        LazyVGrid(columns: [.init(.flexible(), spacing: 9), .init(.flexible())], spacing: 9) {
          modeButton(.markdown, badge: AtlasL10n.Share.markdownBadge)
          modeButton(.html, badge: nil)
          modeButton(.all, badge: nil)
          modeButton(.citations, badge: nil)
        }
        if mode == .citations { citationPreview }
        LazyVGrid(columns: [.init(.flexible(), spacing: 9), .init(.flexible())], spacing: 9) {
          quickTool(AtlasL10n.Share.vault, detail: AtlasL10n.Share.vaultDetail,
                    icon: "folder.badge.plus", tint: AtlasPalette.blueInk, action: exportVault)
          quickTool(AtlasL10n.LAN.entry, detail: AtlasL10n.LAN.previewDetail,
                    icon: "qrcode", tint: AtlasPalette.gold) { phoneShare = true }
        }
        if session.classroomControlsVisible {
          HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
              Text(AtlasL10n.Classroom.handout).font(.headline).accessibilityIdentifier("share.classroom.handout")
              Text(AtlasL10n.Classroom.handoutDetail).font(.caption).foregroundStyle(AtlasPalette.umber)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(AtlasL10n.Classroom.pdfShort) { saveHandout(.pdf) }
            Button(AtlasL10n.Classroom.htmlShort) { saveHandout(.html) }
          }.buttonStyle(PaperButton(compact: true)).padding(10).paperSheet(cornerRadius: 9)
        }
        Text(AtlasL10n.Share.albums).font(.headline).padding(.top, 3)
        LazyVGrid(columns: [.init(.flexible()), .init(.flexible()), .init(.flexible())], spacing: 9) {
          ForEach([Mode.album, .pdf, .single], id: \.self) { option in modeButton(option, badge: nil) }
        }
      }
      if mode == .all {
        Button {
          packageAsZip.toggle()
          status = ""; exportedURL = nil
        } label: {
          HStack(spacing: 8) {
            Image(systemName: packageAsZip ? "checkmark.square.fill" : "square")
              .font(.system(size: 14))
              .foregroundStyle(packageAsZip ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.75))
            Text(AtlasL10n.Share.packageAsZip)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(AtlasPalette.ink)
            Text(AtlasL10n.Share.packageAsZipHint)
              .font(.caption)
              .foregroundStyle(AtlasPalette.umber)
            Spacer()
          }
          .padding(.horizontal, 11).padding(.vertical, 8)
          .background(packageAsZip ? AtlasPalette.blueInk.opacity(0.08) : AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8))
          .overlay {
            RoundedRectangle(cornerRadius: 8)
              .strokeBorder(packageAsZip ? AtlasPalette.blueInk.opacity(0.45) : AtlasPalette.line.opacity(0.65), lineWidth: 1)
          }
        }.buttonStyle(.plain)
      }
      if mode == .markdown {
        Toggle(AtlasL10n.Share.actionItemsOnly, isOn: $actionItemsOnly)
          .toggleStyle(AtlasCheckRow())
          .font(.system(size: 12.5))
          .tint(AtlasPalette.blueInk)
          .padding(.horizontal, 11).padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8))
          .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.line.opacity(0.65)) }
          .onChange(of: actionItemsOnly) { _, _ in status = ""; exportedURL = nil }
      }
      if let exporter, mode != .single, mode != .citations {
        HStack {
          Text(AtlasL10n.Share.directory).font(.headline)
          Spacer()
          Text(AtlasL10n.Share.selectedCount(selected.count, exporter.plan.sections.count)).font(.caption).foregroundStyle(AtlasPalette.umber)
          Button {
            selected = selected.count == exporter.plan.sections.count ? [] : Set(exporter.plan.sections.map(\.id))
            status = ""; exportedURL = nil
          } label: {
            Text(selected.count == exporter.plan.sections.count ? AtlasL10n.Share.deselectAll : AtlasL10n.Share.selectAll)
              .font(.system(size: 11.5, weight: .medium))
              .padding(.horizontal, 9).frame(height: 24)
          }.buttonStyle(AssistantGhostStyle(pill: true))
        }
        LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 7) {
          ForEach(exporter.plan.sections) { group in
            let picked = selected.contains(group.id)
            Button {
              if picked { selected.remove(group.id) } else { selected.insert(group.id) }
              status = ""; exportedURL = nil
            } label: {
              HStack(spacing: 7) {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                  .font(.system(size: 13.5))
                  .foregroundStyle(picked ? AtlasPalette.blueInk : AtlasPalette.umber.opacity(0.7))
                Text(group.title)
                  .font(.system(size: 12.5, weight: picked ? .medium : .regular))
                  .foregroundStyle(AtlasPalette.ink)
                  .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(group.count)")
                  .font(.system(size: 10.5))
                  .monospacedDigit()
                  .foregroundStyle(AtlasPalette.umber)
              }
              .padding(.horizontal, 9).padding(.vertical, 7)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(picked ? AtlasPalette.blueInk.opacity(0.08) : AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8))
              .overlay {
                RoundedRectangle(cornerRadius: 8)
                  .strokeBorder(picked ? AtlasPalette.blueInk.opacity(0.45) : AtlasPalette.line.opacity(0.65), lineWidth: 1)
              }
            }.buttonStyle(.plain).help(group.title)
          }
        }.padding(2)
      }
    }
  }

  private func quickTool(_ title: String, detail: String, icon: String, tint: Color,
                         action: @escaping () -> Void) -> some View {
    let surface = RoundedRectangle(cornerRadius: 9, style: .continuous)
    let badge = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: icon)
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(tint)
          .frame(width: 30, height: 30)
          .background(AtlasPalette.paper, in: badge)
          .overlay { badge.strokeBorder(AtlasPalette.line, lineWidth: 0.5) }
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(AtlasPalette.ink)
          Text(detail).font(.caption).foregroundStyle(AtlasPalette.umber)
        }.lineLimit(1)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold)).foregroundStyle(AtlasPalette.umber.opacity(0.6))
      }
      .padding(9)
      .background(AtlasPalette.paperInset, in: surface)
      .overlay { surface.strokeBorder(AtlasPalette.line, lineWidth: 0.5) }
      .contentShape(surface)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(title))
    .accessibilityHint(Text(detail))
  }

  private func modeButton(_ option: Mode, badge: String?) -> some View {
    let active = mode == option, label = option.label
    return Button {
      guard !active else { return }
      mode = option
      failed = false
      exportedURL = nil
      sources = nil
      status = ""
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        HStack { Image(systemName: label.2).font(.system(size: 16)); Spacer(); if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(AtlasPalette.gold) } }
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 7) {
            Text(label.0).font(AtlasTypeface.reading.font(13).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            if let badge {
              Text(badge)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(active ? AtlasPalette.shadowInk : AtlasPalette.blueInk)
                .background(active ? AtlasPalette.gold : AtlasPalette.paperHeader, in: Capsule(style: .circular))
            }
          }
          Text(label.1).font(.caption).lineLimit(2)
        }
      }.padding(10).frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .foregroundStyle(AtlasPalette.ink)
        .background(active ? AtlasPalette.blueInk.opacity(0.08) : AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(active ? AtlasPalette.blueInk.opacity(0.7) : AtlasPalette.line.opacity(0.7), lineWidth: active ? 1.5 : 1) }
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
      .accessibilityIdentifier("share.mode." + option.rawValue)
  }

  private func run(copiedMessage: String? = nil, url: URL? = nil, _ action: @escaping @MainActor () async throws -> Void) {
    busy = true
    failed = false
    exportedURL = nil
    Task { @MainActor in
      defer { busy = false }
      do {
        try await action()
        exportedURL = url
        status = copiedMessage ?? url.map { AtlasL10n.Share.exported($0.lastPathComponent) } ?? AtlasL10n.Share.saved
      } catch { failed = true; status = error.localizedDescription }
    }
  }

  private func saveHandout(_ format: ClassroomPanels.Format) {
    guard let (url, options) = ClassroomPanels.destination(format, store: store, mode: .completeHandout) else { return }
    run(url: url) { try await ClassroomPanels.export(store, to: url, options: options) }
  }

  private func exportVault() {
    busy = true
    Task { @MainActor in
      defer { busy = false }
      do {
        guard let report = try await ObsidianVaultPanel.export(store: store) else { return }
        failed = false
        exportedURL = report.indexFile
        status = AtlasL10n.Share.vaultDone(report.boardCount, report.cardNoteCount, report.assetCount)
      } catch {
        failed = true
        exportedURL = nil
        status = error.localizedDescription
      }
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
      run(url: url) { try await exporter.album(to: url, selected: selected) }
    } else if mode == .markdown {
      let panel = NSSavePanel()
      panel.canCreateDirectories = true
      panel.nameFieldStringValue = name
      guard panel.runModal() == .OK, let rawURL = panel.url else { return }
      let folder = rawURL.pathExtension.lowercased() == "md" ? rawURL.deletingPathExtension() : rawURL
      let brief = actionItemsOnly
      run(url: folder) { _ = try exporter.markdownPackage(to: folder, selected: selected, actionItemsOnly: brief) }
    } else if mode == .all {
      let panel = NSSavePanel()
      panel.canCreateDirectories = true
      if packageAsZip {
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = name + ".zip"
      } else {
        panel.nameFieldStringValue = name
      }
      guard panel.runModal() == .OK, let rawURL = panel.url else { return }
      let target: URL = packageAsZip
        ? (rawURL.pathExtension.lowercased() == "zip" ? rawURL : rawURL.appendingPathExtension("zip"))
        : (rawURL.pathExtension.lowercased() == "zip" ? rawURL.deletingPathExtension() : rawURL)
      let zipFlag = packageAsZip
      run(url: target) { try await exporter.allFormats(to: target, selected: selected, asZip: zipFlag) }
    } else {
      let panel = NSSavePanel()
      let type: UTType = mode == .pdf ? .pdf : mode == .html ? .html : .png
      let ext = type.preferredFilenameExtension ?? "png"
      panel.allowedContentTypes = [type]
      panel.nameFieldStringValue = name + "." + ext
      guard panel.runModal() == .OK, let url = panel.url else { return }
      run(url: url) {
        switch mode {
        case .pdf: try await exporter.pdf(to: url, selected: selected)
        case .html: try await exporter.html(to: url, selected: selected)
        case .single: try await exporter.single(selected: selectedRegions, viewport: viewport, zoom: zoom).write(to: url, options: .atomic)
        case .album, .markdown, .all, .citations: break
        }
      }
    }
  }
}

@MainActor enum ObsidianVaultPanel {
  static func export(store: AtlasStore) async throws -> ObsidianVaultExportReport? {
    let panel = NSSavePanel()
    panel.title = AtlasL10n.Share.vault
    panel.canCreateDirectories = true
    let title = (try? store.projectArchiveSummary().title) ?? store.directory.lastPathComponent
    panel.nameFieldStringValue = AtlasL10n.Share.vaultName(BoardSharePlan.filename(title))
    let scope = NSPopUpButton()
    scope.addItems(withTitles: [AtlasL10n.Share.vaultWorkspace, AtlasL10n.Share.vaultCurrent])
    let notes = NSButton(checkboxWithTitle: AtlasL10n.Share.vaultNotes, target: nil, action: nil)
    let reviews = NSButton(checkboxWithTitle: AtlasL10n.Share.vaultReviews, target: nil, action: nil)
    notes.state = .on
    reviews.state = .on
    let options = NSStackView(views: [scope, notes, reviews])
    options.orientation = .vertical
    options.alignment = .leading
    options.frame.size = options.fittingSize
    panel.accessoryView = options
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    let selection = ObsidianVaultExportOptions(scope: scope.indexOfSelectedItem == 0 ? .entireWorkspace : .currentBoard,
      splitCardNotes: notes.state == .on, includeReviewCallouts: reviews.state == .on)
    let report = try await Task.detached(priority: .userInitiated) {
      try ObsidianVaultExporter.export(store: store, to: url, options: selection)
    }.value
    NSWorkspace.shared.activateFileViewerSelecting([report.indexFile])
    return report
  }
}
