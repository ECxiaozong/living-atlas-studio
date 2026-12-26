import AtlasCore
import SwiftUI

extension Session {
  var displayedCitation: PDFAnchor? {
    guard let version = shownPDF?.versionID else { return nil }
    let candidates = [current?.anchor, anchor].compactMap { $0 }.filter { $0.versionID == version }
    if let highlight, candidates.contains(highlight), returnToQuestion { return highlight }
    return candidates.first
  }
}

struct ReadingPaper: View {
  @ObservedObject var s: Session
  let store: AtlasStore
  @Binding var selection: PDFAnchor?
  @ViewState private var lockedVersion: String?
  @ViewState private var unlockChange: UUID?
  @ViewState private var markChange: UUID?
  @ViewState private var zoomRequest: PDFZoomRequest?
  @ViewState private var viewport = CGSize(width: 1200, height: 800)
  @ViewState private var excerpt: (canvas: String, entry: String, batch: String)?
  @ViewState private var dropTarget = false

  var body: some View {
    if s.area == .library {
      HStack(spacing: 14) {
        if !s.docs.isEmpty { documentList }
        // Offset SheetCanvas's default paper inset so the two sheets align at 100% zoom.
        readerCanvas.padding(EdgeInsets(top: -10, leading: -12, bottom: -12, trailing: -14))
      }
      .frame(maxWidth: s.docs.isEmpty ? 1040 : 1040 + 196 + 14)
      .padding(16)
      .frame(maxWidth: .infinity)
      .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
    } else {
      readerCanvas
    }
  }

  private var documentList: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(AtlasL10n.Navigation.原文).font(AtlasTypeface.reading.font(17).weight(.medium))
          .foregroundStyle(AtlasPalette.ink)
        Spacer()
        Button { s.importDocument(update: false) } label: {
          Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: true))
        .accessibilityLabel(AtlasL10n.Library.导入PDF).help(AtlasL10n.Library.导入PDF)
      }
      PaperRule()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 5) {
          ForEach(s.docs) { file in
            let active = file.versionID == s.shownPDF?.versionID
            Button { s.openDocument(file) } label: {
              VStack(alignment: .leading, spacing: 3) {
                Text(file.title).font(AtlasTypeface.reading.font(13.5)).lineLimit(2)
                  .multilineTextAlignment(.leading).foregroundStyle(AtlasPalette.ink)
                Text(AtlasL10n.Library.pdfVersion(String(file.ordinal)))
                  .font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
                  .padding(.horizontal, 5).padding(.vertical, 1).background(AtlasPalette.paperInset, in: Capsule())
              }
              .padding(8).frame(maxWidth: .infinity, alignment: .leading)
              .background(active ? AtlasPalette.blueInk.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 7))
              .overlay {
                if active {
                  RoundedRectangle(cornerRadius: 7).strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.75)
                }
              }
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
              .accessibilityLabel(file.title)
              .accessibilityValue(AtlasL10n.Library.pdfVersion(String(file.ordinal)))
              .accessibilityAddTraits(active ? .isSelected : [])
          }
        }
      }
    }.padding(14).frame(width: 196).frame(maxHeight: .infinity).paperSheet()
  }

  private var readerCanvas: some View {
    SheetCanvas(
      store: store, key: "library", target: s.shownPDF.map { .document($0.id) },
      zoom: s.canvasZoom, zoomChanged: s.zoomCanvas, failure: { s.error = $0 }
    ) { move, reset in
      reader(move: move, reset: reset)
    }
  }

  private func reader(move: @escaping (NSPoint, Bool) -> Void, reset: @escaping () -> Void) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        AtlasKindBadge(kind: .pdf)
        SheetTitle(text: s.shownPDF?.title ?? AtlasL10n.Library.阅读资料, move: move, reset: reset)
        if let file = s.shownPDF {
          Text(AtlasL10n.Library.版本4(String(file.ordinal))).font(.system(size: 12)).foregroundStyle(
            AtlasPalette.umber)
        }
        if let file = s.shownPDF {
          Button(AtlasL10n.Library.将PDF放到画布) {
            s.pageToPlace = Session.PDFPageRequest(file: file, index: nil)
            s.area = .overview
          }.buttonStyle(PaperButton(compact: true))
        }
        Menu {
          if let file = s.shownPDF {
            Button(AtlasL10n.Library.拆出此页到画布) {
              NotificationCenter.default.post(name: .atlasSavePDFPlace, object: store)
              let index = (try? store.readViewState(PDFReadingPlace.self, key: "pdf."+file.versionID))?.page ?? 0
              s.pageToPlace = Session.PDFPageRequest(file: file, index: index)
              s.area = .overview
            }
            Button(AtlasL10n.Library.放大原文) {
              zoomRequest = PDFZoomRequest(action: .zoomIn, versionID: file.versionID)
            }
            Button(AtlasL10n.Library.缩小原文) {
              zoomRequest = PDFZoomRequest(action: .zoomOut, versionID: file.versionID)
            }
            Button(AtlasL10n.Library.适合宽度) {
              zoomRequest = PDFZoomRequest(action: .fitWidth, versionID: file.versionID)
            }
            Divider()
          }
          if !s.docs.isEmpty {
            ForEach(s.docs) { file in Button(file.title) { s.openDocument(file) } }
            Divider()
          }
          Button(AtlasL10n.Library.导入PDF) { s.importDocument(update: false) }
          if s.shownPDF != nil { Button(AtlasL10n.Library.导入新版本) { s.importDocument(update: true) } }
        } label: {
          Image(systemName: "ellipsis.circle").font(.system(size: 16)).foregroundStyle(AtlasPalette.umber)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(AtlasL10n.Library.阅读选项与资料管理).help(
          AtlasL10n.Library.调整原文大小)
      }
      .padding(.horizontal, 19).frame(height: 44).background(AtlasPalette.paperHeader.opacity(0.62))
      PaperRule()
      if let file = s.shownPDF {
        DocumentReader(
          file: file, store: store, focus: s.highlight, focusRequest: s.sourceFocusRequest,
          citation: s.displayedCitation, zoomRequest: zoomRequest, markChange: markChange, locked: { lockedVersion=$0 },
          selected: { anchor in
            guard s.shownPDF?.versionID == file.versionID else { return }
            selection = anchor
          }, failure: { s.error = $0 }
        )
        .id(unlockChange)
        .overlay(alignment: .bottom) {
          if let excerpt, excerpt.canvas == store.canvasID {
            HStack {
              Button {
                s.perform {
                  try s.switchCanvas(excerpt.canvas, jump: .entry(excerpt.entry))
                  self.excerpt = nil
                }
              } label: {
                Label(AtlasL10n.Excerpt.done, systemImage: "arrow.up.right")
              }
              .buttonStyle(AtlasChipButtonStyle(emphasized: true))
              .accessibilityIdentifier("pdf.excerpt.show")
              Button(AtlasL10n.Canvas.撤销Z) {
                s.perform {
                  _ = try store.replayMapEdit(redo: false, expectedBatchID: excerpt.batch)
                  self.excerpt = nil
                }
              }
              .buttonStyle(AtlasChipButtonStyle()).keyboardShortcut("z", modifiers: .command)
            }
            .padding(6).paperSheet(cornerRadius: 10, elevated: true).padding(12)
            .task(id: excerpt.batch) {
              try? await Task.sleep(for: .seconds(10))
              if !Task.isCancelled { self.excerpt = nil }
            }
          }
        }
        .overlay {
          if lockedVersion == file.versionID {
            Button(AtlasL10n.Library.解锁PDF) {
              guard let password = promptPDFPassword(file.title) else{return}
              do {_ = try store.readablePDF(file,password:password);lockedVersion=nil;unlockChange=UUID()}catch{s.error=error.localizedDescription}
            }.buttonStyle(PaperButton(primary:true))
          }
        }
        .padding(.horizontal, 10).padding(.top, 8)
        PaperRule().padding(.horizontal, 16)
        HStack {
          if let selection, selection.versionID == file.versionID {
            PDFExcerptButton {
              s.perform {
                let camera = try store.readViewState(MapCamera.self, key: "map.camera") ?? MapCamera()
                let center = CGPoint(x: (viewport.width / 2 - camera.x) / camera.zoom,
                  y: (viewport.height / 2 - camera.y) / camera.zoom)
                let result = try store.createPDFExcerptCard(documentID: file.id, anchor: selection, at: center)
                excerpt = (store.canvasID, result.entry.id, result.batchID)
              }
            }
          } else {
            Text(AtlasL10n.Library.选择原文中的一段文字).font(.caption)
          }
          Spacer()
          PDFMarkMenu(store:store,file:file,selection:selection,changed:{markChange=UUID()},focus:{s.follow($0)},failure:{s.error=$0},askPage:{s.ask(reference:$0)})
          if s.returnToQuestion {
            Button(AtlasL10n.Library.返回问题) { s.backToQuestion() }.buttonStyle(PaperButton())
          }
          Button(AtlasL10n.Library.选句追问) {
            guard let anchor = selection, anchor.versionID == file.versionID else { return }
            s.beginQuestion(from: anchor)
          }.buttonStyle(PaperButton()).disabled(selection?.versionID != file.versionID)
        }.foregroundStyle(AtlasPalette.blueInk).padding(.horizontal, 18).frame(height: 43)
      } else {
        VStack(spacing: 14) {
          Image(systemName: "book.pages").font(.system(size: 32, weight: .light))
            .foregroundStyle(AtlasPalette.umber)
          Text(AtlasL10n.Library.在这里阅读原文).font(AtlasTypeface.reading.font(23))
          Text(AtlasL10n.Library.导入PDF后).font(.callout).foregroundStyle(AtlasPalette.blueInk)
          Button(AtlasL10n.Library.导入PDF) { s.importDocument(update: false) }.buttonStyle(PaperButton())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AtlasPalette.blueInk.opacity(dropTarget ? 0.07 : 0))
        .overlay {
          RoundedRectangle(cornerRadius: 14)
            .strokeBorder(AtlasPalette.blueInk.opacity(dropTarget ? 0.8 : 0.25),
              style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .padding(18).allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
          guard urls.count == 1, let url = urls.first, url.isFileURL,
            url.pathExtension.lowercased() == "pdf" else { return false }
          s.importPDF(at: url, canvasOrigin: nil, onMap: nil)
          return true
        } isTargeted: { dropTarget = $0 }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).paperSheet()
  }
}
