import AtlasCore
import SwiftUI

struct CanvasCitationList: Identifiable {
  let id = UUID()
  let citations: [CanvasCitation]
  var focused = false
}

struct CanvasCitationPanel: View {
  let store: AtlasStore
  let citations: [CanvasCitation]
  var focused = false
  var remove: ((CanvasCitation) -> Void)?
  @Environment(\.dismiss) private var dismiss
  @ViewState private var selected: CanvasCitation?
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: selected?.title ?? AtlasL10n.Canvas.附加引用材料,
        subtitle: selected.map { AtlasL10n.Canvas.版本("\($0.ordinal)") }, icon: "paperclip") {
        if selected != nil {
          Button(AtlasL10n.Canvas.返回材料列表) { selected = nil }.buttonStyle(AtlasChipButtonStyle())
        }
        Button(AtlasL10n.Canvas.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
      }
      if let selected {
        CanvasCitationDetail(store: store, citation: selected).id(selected.id)
      } else if citations.isEmpty {
        VStack(spacing: 12) {
          AtlasCompassEmblem(size: 40, icon: "paperclip")
          Text(AtlasL10n.Canvas.还没有附加材料).foregroundStyle(AtlasPalette.umber)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(citations, content: citationCard)
          }
        }
      }
    }.padding(20).frame(minWidth: 540, minHeight: 365).background(AtlasPalette.paper)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
      }
      .onAppear { if focused { selected = citations.first } }
  }

  private func citationCard(_ item: CanvasCitation) -> some View {
    AtlasSectionCard {
      HStack(spacing: 7) {
        switch item.kind {
        case .answer: AtlasStamp(title: AtlasL10n.Canvas.回答, ink: AtlasPalette.blueInk)
        case .pdf: AtlasKindBadge(kind: .pdf)
        case .markdown: AtlasKindBadge(kind: .markdown)
        }
        AtlasStamp(title: AtlasL10n.Canvas.版本("\(item.ordinal)"))
        Spacer()
        if let remove {
          Button(AtlasL10n.Canvas.移除) { remove(item) }.buttonStyle(AtlasChipButtonStyle())
            .accessibilityLabel(AtlasL10n.Canvas.移除引用(item.title))
        }
      }
      Button { selected = item } label: {
        HStack(spacing: 6) {
          Text(item.title).font(AtlasTypeface.reading.font(15).weight(.medium)).lineLimit(2)
          Image(systemName: "arrow.up.left.square").font(.system(size: 11))
        }.foregroundStyle(AtlasPalette.blueInk)
      }
      .buttonStyle(.plain)
      .help(AtlasL10n.Canvas.查看引用原文)
      if !item.quote.isEmpty {
        AtlasQuoteCallout(text: item.quote, lineLimit: nil).textSelection(.enabled)
      }
    }
  }
}

struct CanvasCitationDetail: View {
  let store: AtlasStore
  let reference, versionID, quote: String
  let kind: CanvasCitation.Kind
  var wholeDocument = false

  init(store: AtlasStore, citation: CanvasCitation) {
    self.store = store
    (reference, versionID, quote, kind) = (citation.id, citation.versionID, citation.quote, citation.kind)
  }

  init(store: AtlasStore, endpoint: CanvasRelationSource.Endpoint, kind: CanvasCitation.Kind) {
    self.store = store
    (reference, versionID, quote, self.kind) = (endpoint.id, endpoint.versionID, endpoint.quote, kind)
    wholeDocument = endpoint.selector == "whole"
  }

  private enum Content {
    case pdf(AtlasPDF, PDFAnchor?)
    case answer(AnswerExcerpt)
    case markdown(WrittenPage, [WritingSelection]?, [String: String])
  }
  @ViewState private var lockedFile: AtlasPDF?
  @ViewState private var content: Content?
  @ViewState private var issue: String?
  var body: some View {
    VStack(alignment: .leading) {
      if let issue {
        AtlasQuoteCallout(text: quote, lineLimit: nil).textSelection(.enabled)
        Text(issue).foregroundStyle(AtlasPalette.terracotta)
        if let file = lockedFile {
          Button(AtlasL10n.Canvas.解锁PDF) {
            guard let password = promptPDFPassword(file.title) else { return }
            do {
              _ = try store.readablePDF(file, password: password)
              loadSource()
            } catch { self.issue = error.localizedDescription }
          }.buttonStyle(PaperButton(compact: true))
        }
      } else if let content {
        switch content {
        case .pdf(let file, let anchor):
          DocumentReader(
            file: file, store: store, placementID: "citation." + reference, remembersPlace: false,
            focus: anchor, citation: anchor, locked: { _ in lockedFile = file; issue = AtlasL10n.Canvas.这份PDF已加密 },
            selected: { _ in }, failure: { issue = $0 })
        case .answer(let excerpt):
          SourceText(bodyText: excerpt.body, initial: excerpt.nativeRange, changed: { _ in })
        case .markdown(let page, let selection, let links):
          WritingPreview(
            imageStore: store, imageVersion: versionID, onFailure: { issue = $0 },
            imageLinks: links, page: page, marks: [], focus: selection, onSelect: { _ in })
        }
      } else {
        ProgressView()
      }
    }.onAppear(perform: loadSource)
  }

  private func loadSource() {
    issue = nil
    lockedFile = nil
    do {
      switch kind {
      case .pdf:
        let anchor = try store.canvasPDFAnchor(reference: reference)
        guard wholeDocument || anchor?.versionID == versionID else {
          throw missing()
        }
        let file = try store.pdf(versionID: versionID)
        do {
          let doc = try store.readablePDF(file)
          if let anchor { _ = try anchor.selection(in: doc) }
        } catch PDFUnlockError.required {
          lockedFile = file
          issue = AtlasL10n.Canvas.这份PDF已加密
          return
        }
        content = .pdf(file, anchor)
      case .answer:
        guard let excerpt = try store.canvasAnswerExcerpt(reference: reference) else {
          throw missing()
        }
        content = .answer(excerpt)
      case .markdown:
        guard let target = try store.writingSourceTarget(reference), target.versionID == versionID else { throw missing() }
        let version = try store.markdownVersion(versionID, documentID: target.documentID)
        let selection = try store.resolveWritingSource(reference, in: versionID)
        guard wholeDocument || selection != nil else { throw missing() }
        content = try .markdown(
          WrittenMarkdown.parse(version.body, callouts: version.supportsCallouts), selection,
          store.writingImageLinks(version: version.id))
      }
    } catch { issue = error.localizedDescription }
  }
  private func missing() -> AtlasStoreError { .invalid(AtlasL10n.Canvas.无法定位提问当时的原句) }
}
