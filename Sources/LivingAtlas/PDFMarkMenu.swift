import AtlasCore
import PDFKit
import SwiftUI

struct PDFMarkMenu: View {
  let store: AtlasStore
  let file: AtlasPDF
  let selection: PDFAnchor?
  let changed: () -> Void
  let focus: (PDFAnchor) -> Void
  let failure: (String) -> Void
  var askPage: ((String) -> Void)? = nil
  @ViewState private var marks = [AtlasTextMark]()
  @ViewState private var showing = false
  @ViewState private var newComment: PDFAnchor?
  @ViewState private var text = ""
  @ViewState private var edit: AtlasTextMark?
  @ViewState private var inkSheet: InkSurface?
  @ViewState private var pagePicker = false
  @ViewState private var pageIndex = 1
  @ViewState private var pageCount = 1
  var body: some View {
    Menu(AtlasL10n.Library.批注) {
      Button(AtlasL10n.Library.高亮选句) { add(.highlight) }.disabled(selection?.versionID != file.versionID)
      Button(AtlasL10n.Library.划线选句) { add(.underline) }.disabled(selection?.versionID != file.versionID)
      Button(AtlasL10n.Library.写文字批注) {
        newComment = selection
        text = ""
        showing = true
      }.disabled(selection?.versionID != file.versionID)
      Divider()
      if let askPage {
        Button(AtlasL10n.Library.引用当前页追问) {
          do {
            NotificationCenter.default.post(name: .atlasSavePDFPlace, object: store)
            let place = try store.readViewState(PDFReadingPlace.self, key: "pdf." + file.versionID)
            let ref = try store.capturePDFPage(versionID: file.versionID, page: place?.page ?? 0)
            askPage(ref)
          } catch { failure(error.localizedDescription) }
        }
      }
      Button(AtlasL10n.Library.手写页面) {
        do { pageCount = try store.readablePDF(file).pageCount } catch {
          failure(error.localizedDescription)
          return
        }
        let place = try? store.readViewState(PDFReadingPlace.self, key: "pdf." + file.versionID)
        pageIndex = min(
          pageCount, max(1, (selection?.segments.first?.pageIndex ?? place?.page ?? 0) + 1))
        pagePicker = true
      }
      Button(AtlasL10n.Library.查看文档批注) {
        newComment = nil
        load()
        showing = true
      }
    }.menuStyle(.borderlessButton).fixedSize()
      .sheet(item: $inkSheet) { InkDesk(store: store, surface: $0, changed: changed) }
      .sheet(isPresented: $pagePicker) {
        VStack(alignment: .leading, spacing: 14) {
          Text(AtlasL10n.Library.手写PDF("\(file.ordinal)"))
            .font(AtlasTypeface.reading.font(18).weight(.medium))
          PaperRule()
          Stepper(AtlasL10n.Library.第页2("\(pageIndex)", "\(pageCount)"), value: $pageIndex, in: 1...max(1, pageCount))
            .font(AtlasTypeface.reading.font(14))
          HStack(spacing: 8) {
            Spacer()
            Button(AtlasL10n.Library.取消) { pagePicker = false }
              .buttonStyle(AtlasChipButtonStyle())
              .keyboardShortcut(.cancelAction)
            Button(AtlasL10n.Library.打开版面) {
              do {
                let surface = try store.pdfInkSurface(version: file.versionID, page: pageIndex - 1)
                pagePicker = false
                DispatchQueue.main.async { inkSheet = surface }
              } catch { failure(error.localizedDescription) }
            }
            .buttonStyle(PaperButton(primary: true, compact: true))
            .keyboardShortcut(.defaultAction)
          }
        }
        .padding(20)
        .frame(width: 340)
        .background(AtlasPalette.paper)
        .foregroundStyle(AtlasPalette.ink)
      }
      .sheet(isPresented: $showing) {
        if let newComment {
          AtlasCommentSheet(title: AtlasL10n.Library.文字批注, quote: newComment.quote, text: $text,
            cancel: { showing = false }) {
            try store.markPDF(newComment, kind: .text, text: text)
            changed()
            showing = false
          }
        } else {
          VStack(alignment: .leading, spacing: 12) {
            AtlasSheetHeader(file.title + AtlasL10n.Library.批注2, icon: "text.bubble")
            if marks.isEmpty {
              Text(AtlasL10n.Library.暂无批注)
                .font(.system(size: 13))
                .foregroundStyle(AtlasPalette.umber)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
              ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                  ForEach(marks) { m in
                    VStack(alignment: .leading, spacing: 6) {
                      Text(m.kind.label + AtlasL10n.Library.版本3("\(m.ordinal)"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AtlasPalette.umber)
                      Text(m.quote)
                        .font(AtlasTypeface.reading.font(13.5))
                        .lineLimit(3)
                      if !m.text.isEmpty {
                        Text(m.text)
                          .font(AtlasTypeface.reading.font(13))
                          .foregroundStyle(AtlasPalette.umber)
                      }
                      HStack(spacing: 8) {
                        Button(AtlasL10n.Library.返回原句) {
                          do {
                            let anchor = try store.pdfMarkAnchor(m)
                            showing = false
                            focus(anchor)
                          } catch { failure(error.localizedDescription) }
                        }
                        .buttonStyle(PaperButton(compact: true))
                        if m.kind == .text {
                          Button(AtlasL10n.Library.修改批注) { edit = m }
                            .buttonStyle(AtlasChipButtonStyle(emphasized: true))
                        }
                      }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                      RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
                    }
                  }
                }
              }
            }
            HStack {
              Spacer()
              Button(AtlasL10n.Library.关闭) { showing = false }
                .buttonStyle(PaperButton(compact: true))
                .keyboardShortcut(.cancelAction)
            }
          }
          .padding(20)
          .frame(width: 468)
          .frame(minHeight: 240, maxHeight: 480)
          .background(AtlasPalette.paper)
          .foregroundStyle(AtlasPalette.ink)
          .sheet(item: $edit) { mark in
            EditWrittenComment(mark: mark) { text in
              try store.editComment(mark, text: text)
              load()
              changed()
            }
          }
        }
      }
  }
  private func load() {
    do { marks = try store.textMarks(documentID: file.id) } catch {
      failure(error.localizedDescription)
    }
  }
  private func add(_ kind: TextMarkKind, anchor: PDFAnchor? = nil) {
    guard let a = anchor ?? selection, a.versionID == file.versionID else { return }
    do {
      try store.markPDF(a, kind: kind, text: text)
      changed()
      showing = false
    } catch { failure(error.localizedDescription) }
  }
}

extension DocumentReader.Coordinator {
  func displayTextMarks(_ file: AtlasPDF, change: UUID?, in view: PDFView) {
    guard let store, let document = view.document,
      marksDocument !== document || lastMarkChange != change
    else { return }
    do {
      let next=try store.pdfMarkLayers(for:file,in:document)
      for mark in installedMarks { mark.page?.removeAnnotation(mark) }
      for (page, mark) in next { page.addAnnotation(mark) }
      installedMarks = next.map(\.1)
      marksDocument = document
      lastMarkChange = change
    } catch { failure?(error.localizedDescription) }
  }
}

struct PDFExcerptButton: View {
  var shortcutEnabled = true
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Label(AtlasL10n.Excerpt.create, systemImage: "quote.bubble").lineLimit(1)
    }
    .buttonStyle(PaperButton(primary: true, compact: true))
    .keyboardShortcut(shortcutEnabled ? KeyboardShortcut("e", modifiers: [.option, .command]) : nil)
    .accessibilityIdentifier("pdf.excerpt.toCard")
  }
}

struct PDFCitationPill: View {
  let entryID: String
  let source: PDFExcerptSource
  let open: () -> Void
  var body: some View {
    Button(action: open) {
      HStack(spacing: 3) {
        Image(systemName: "doc.text")
        Text(verbatim: AtlasL10n.Excerpt.page(source.pageIndex + 1)).monospacedDigit()
      }
      .font(.system(size: 11, weight: .semibold)).foregroundStyle(AtlasPalette.umber)
      .padding(.horizontal, 7).padding(.vertical, 3)
      .background(AtlasPalette.gold.opacity(0.13), in: Capsule(style: .circular))
      .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line) }
      .fixedSize()
    }
    .buttonStyle(.plain).help(AtlasL10n.Library.返回原句)
    .accessibilityIdentifier("card.pdf.citation." + entryID)
  }
}
