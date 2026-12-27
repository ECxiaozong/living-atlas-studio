import AtlasCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct PendingPDFNoteExcerpt: Identifiable {
  let id = UUID()
  let title: String
  let markdown: String
}

struct WritingDesk: View {
  let store: AtlasStore
  var initialReferenceID: String? = nil
  var initialItemID: String? = nil
  var onQuestion: ((String) -> Void)? = nil
  var onOpenCard: ((String, String) -> Void)? = nil
  var placeInCanvas: ((WritingItem) throws -> Void)? = nil
  var canvasItemID: String? = nil
  var placementID: String? = nil
  var canvasZoom: Double = 1
  var editorFocus: CanvasEditorFocus? = nil
  var addSelection: ((String,[WritingSelection]) -> Void)? = nil
  var onSelectText: (() -> Void)? = nil
  var onInteraction: ((Bool) -> Void)? = nil
  var questionPrompt: CanvasQuestionPrompt? = nil
  var onVisibleVersion: ((String?, String?) -> Void)? = nil
  var hideSidebar = false
  var pendingExcerpt: PendingPDFNoteExcerpt? = nil
  @ViewState private var confirmation: UUID?
  @ViewState private var composing = false
  @ViewState private var selecting = false
  @ViewState private var editorActive = false
  @ViewState private var items = [WritingItem]()
  @ViewState private var current: WritingItem?
  @ViewState private var versions = [WritingVersion]()
  @ViewState private var history: WritingVersion?
  @ViewState private var source = ""
  @ViewState private var editing = true
  @ViewState private var noteStyle = false
  @ViewState private var page = WrittenPage(blocks: [])
  @ViewState private var selection = [WritingSelection]()
  @ViewState private var selectionWasRestored = false
  @ViewState private var allMarks = [AtlasTextMark]()
  @ViewState private var visibleMarks = [WritingPreview.Mark]()
  @ViewState private var target: [WritingSelection]?
  struct SelectedComment: Identifiable {
    let id = UUID()
    let version: String
    let selection: [WritingSelection]
  }
  @ViewState private var annotationTarget: SelectedComment?
  @ViewState private var comment = ""
  @ViewState private var editingMark: AtlasTextMark?
  @ViewState private var listingMarks = false
  @ViewState private var showingOutline = false
  @ViewState private var showingBacklinks = false
  @ViewState private var backlinks = [BoardBacklink]()
  @ViewState private var clozeStudy = false
  @ViewState private var clozeRevealed = 0
  @ViewState private var clozeTotal = 0
  @ViewState private var editorJump: AtlasEditorJump?
  @ViewState private var linkJumpIndex = 0
  @ViewState private var clozeJumpIndex = 0
  @ViewState private var timestampJumpIndex = 0
  @ViewState private var problem: String?
  @ViewState private var unsaved = false

  @ViewState private var previewWeb: WKWebView?
  @ViewState private var inkSheet: InkSurface?
  @ViewState private var imageLinks = [String: String]()
  @ViewState private var imageVersion: String?
  @ViewState private var surfaces = [InkSurface]()
  private var version: String? {
    history?.id ?? (current?.draft == nil ? current?.currentVersionID : nil)
  }
  private var promptText: String? {
    guard questionPrompt != nil, !editing, history == nil, let current, current.kind == .question else { return nil }
    return CanvasQuestionPrompt.text(title: current.displayTitle, body: source)
  }

  private func deskItems() throws -> [WritingItem] {
    let writings = try store.writings()
    return canvasItemID == nil ? writings.filter { $0.kind != .question } : writings
  }

  var body: some View {
    HStack(spacing: 14) {
      if canvasItemID == nil && !hideSidebar {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 8) {
            AtlasCompassEmblem(size: 26, icon: "doc.richtext")
            Text(AtlasL10n.Library.笔记)
              .font(.system(size: 16, weight: .semibold, design: .serif))
              .foregroundStyle(AtlasPalette.ink)
            if !items.isEmpty {
              Text(items.count.formatted())
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(AtlasPalette.umber)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.65) }
            }
            Spacer(minLength: 2)
            Menu {
              Button(AtlasL10n.Library.新卡片) { create(.markdown) }
              Divider()
              Button(AtlasL10n.Library.导入Markdown) { importDocument() }
            } label: {
              Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AtlasPalette.blueInk)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasChipButtonStyle(emphasized: true)).fixedSize()
            .accessibilityLabel(AtlasL10n.Library.新建笔记)
          }
          PaperRule()
          ScrollView {
            VStack(alignment: .leading, spacing: 5) {
              ForEach(items) { item in
                let isSelected = item.id == current?.id
                Button {
                  run { try open(item) }
                } label: {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle).font(AtlasTypeface.reading.font(13.5).weight(isSelected ? .medium : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(
                      item.kind.label + (item.draft == nil ? "" : AtlasL10n.Library.草稿)
                    ).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
                  }.padding(.leading, 11).padding(.trailing, 8).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      isSelected ? AtlasPalette.blueInk.opacity(0.09) : .clear,
                      in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                      if isSelected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                          .strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.75)
                      }
                    }
                    .overlay(alignment: .leading) {
                      if isSelected {
                        RoundedRectangle(cornerRadius: 2)
                          .fill(AtlasPalette.gold)
                          .frame(width: 2.5)
                          .padding(.vertical, 6)
                          .padding(.leading, 2.5)
                      }
                    }
                }.buttonStyle(.plain)
              }
            }
          }
        }
        .padding(14).frame(width: 204).frame(maxHeight: .infinity)
        .overlay(alignment: .top) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.50), AtlasPalette.gold.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .paperSheet()
      }
      VStack(alignment: .leading, spacing: placementID == nil ? 10 : 4) {
        if let current {
          if placementID == nil {
            HStack {
              if hideSidebar {
                Menu {
                  ForEach(items) { item in
                    Button(item.displayTitle) { run { try open(item) } }
                  }
                  Divider()
                  Button(AtlasL10n.Library.导入Markdown) { importDocument() }
                } label: { Image(systemName: "book.closed") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(AtlasL10n.Library.笔记)
                Button { create(.markdown) } label: { Image(systemName: "plus") }
                  .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Library.新建笔记)
              }
              Text(current.displayTitle)
                .font(.system(size: 19, weight: .semibold, design: .serif))
                .lineLimit(1)
              Spacer()
              if let placeInCanvas {
                Button { run { try flush(); try placeInCanvas(current) } } label: {
                  if hideSidebar { Image(systemName: "map") } else { Text(AtlasL10n.Boards.current) }
                }
                  .accessibilityLabel(AtlasL10n.Boards.current).help(AtlasL10n.Boards.current)
                  .buttonStyle(AtlasChipButtonStyle())
              }
              versionMenu(current)
            }
          }
          HStack(spacing: placementID == nil ? 6 : 4) {
            if let placementID {
              versionMenu(current)
              if current.kind == .markdown {
                Button {
                  run {
                    try store.saveViewState(!noteStyle, key: "map.writing.style." + placementID)
                    noteStyle.toggle()
                  }
                } label: {
                  Image(systemName: noteStyle ? "doc.richtext" : "note")
                }
                .buttonStyle(AtlasChipButtonStyle())
                .accessibilityLabel(noteStyle ? AtlasL10n.Library.切换为Markdown样式 : AtlasL10n.Library.切换为便签样式)
                .help(noteStyle ? AtlasL10n.Library.切换为Markdown样式 : AtlasL10n.Library.切换为便签样式)
              }
            }
            let format = current.kind == .markdown ? " Markdown" : AtlasL10n.Library.正文
            Button(editing ? AtlasL10n.Library.预览 : (history == nil ? AtlasL10n.Library.编辑 : AtlasL10n.Library.查看) + format) {
              run {
                if editing {
                  try preview()
                } else {
                  editing = true
                  clozeStudy = false
                  clozeRevealed = 0
                  clozeTotal = 0
                  selection = []
                  target = nil
                }
                try remember()
              }
            }
            .buttonStyle(AtlasChipButtonStyle())
            if !editing, current.kind == .markdown, !RecallClozeParse.utf16Spans(in: source).isEmpty {
              let spanCount = RecallClozeParse.utf16Spans(in: source).count
              let total = clozeTotal > 0 ? clozeTotal : spanCount
              let completed = clozeStudy && total > 0 && clozeRevealed >= total
              Button {
                clozeStudy.toggle()
                clozeRevealed = 0
                clozeTotal = spanCount
              } label: {
                HStack(spacing: 4.5) {
                  Image(systemName: completed ? "checkmark.circle.fill" : (clozeStudy ? "eye.slash.fill" : "eye.slash"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(completed ? AtlasPalette.sage : (clozeStudy ? AtlasPalette.ochre : AtlasPalette.umber))
                  Text(clozeStudy && total > 0 ? "\(AtlasL10n.Share.clozeStudy) · \(clozeRevealed)/\(total)" : AtlasL10n.Share.clozeStudy)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(completed ? AtlasPalette.sage : (clozeStudy ? AtlasPalette.ink : AtlasPalette.umber))
                }
                .padding(.horizontal, 8.5).padding(.vertical, 4)
                .background(
                  completed ? AtlasPalette.sage.opacity(0.14) : (clozeStudy ? AtlasPalette.gold.opacity(0.16) : AtlasPalette.paperInset),
                  in: Capsule(style: .circular)
                )
                .overlay {
                  Capsule(style: .circular).strokeBorder(
                    completed ? AtlasPalette.sage.opacity(0.55) : (clozeStudy ? AtlasPalette.gold.opacity(0.62) : AtlasPalette.line.opacity(0.5)),
                    lineWidth: (completed || clozeStudy) ? 1.0 : 0.75
                  )
                }
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("writing.desk.clozeStudy")
              .accessibilityValue(clozeStudy && total > 0 ? "\(clozeRevealed)/\(total)" : "")
              .accessibilityAddTraits(clozeStudy ? .isSelected : [])
            }
            if history == nil && (placementID == nil || current.draft != nil) {
              Button(AtlasL10n.Library.保存为版本) { publish() }
                .buttonStyle(PaperButton(primary: true, compact: true))
                .disabled(
                  current.draft == nil
                    || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if current.kind == .markdown {
              if placementID != nil || hideSidebar {
                Menu {
                  Button(AtlasL10n.Library.文字批注2("\(allMarks.count)")) { listingMarks.toggle() }
                  Divider()
                  inkChoices
                } label: {
                  AtlasMenuPillLabel(title: AtlasL10n.Library.批注, compact: true)
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
                .accessibilityLabel(AtlasL10n.Library.批注)
              } else {
                Button(AtlasL10n.Library.批注3("\(allMarks.count)")) { listingMarks.toggle() }
                  .buttonStyle(AtlasChipButtonStyle())
                Menu { inkChoices } label: {
                  AtlasMenuPillLabel(title: AtlasL10n.Library.手写, compact: true)
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
                .accessibilityLabel(AtlasL10n.Library.手写)
              }
            }
            Spacer()
          }
          .opacity(placementID != nil && !editing ? 0.84 : 1.0)
          if placementID == nil { Divider() }
          if editing {
            if history != nil {
              ScrollView {
                Text(source).font(AtlasTypeface.code.font(14)).textSelection(.enabled).frame(
                  maxWidth: .infinity, alignment: .leading)
              }
            } else if let placementID {
              CanvasSourceEditor(
                text: source, store: store, placementID: placementID, focus: editorFocus,
                failure: { problem = $0 }, saveBeforeHiding: { text in
                  if text != source { saveDraft(text) }
                  if unsaved { run { try flush() } }
                  return !unsaved
                }, onEdit: saveDraft, onFocus: { editorActive = $0 },
                onComposition: { composing = $0 }, onInsertImageData: insertImage)
            } else {
              AtlasPlainTextEditor(text: source, accessibilityLabel: AtlasL10n.Library.Markdown源码, wikiLinkTargets: {
                try? .init(regions: store.canvasRegions(), cards: store.atlasMap().entries, titles: store.boardCards())
              }, onInsertImageData: insertImage, jumpRequest: editorJump, onEdit: saveDraft)
              .id(current.id)
            }
          } else if let questionPrompt, let promptText {
            Button {
              questionPrompt.answer(current, promptText)
            } label: {
              Label(questionPrompt.connected ? AtlasL10n.Canvas.generateAnswer : AtlasL10n.Canvas.connectToAnswer,
                systemImage: questionPrompt.connected ? "sparkles" : "link")
            }
            .buttonStyle(PaperButton(primary: true, compact: true))
            .disabled(addSelection != nil)
            .accessibilityIdentifier("canvas.question.answer")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            WritingPreview(
              imageStore: store, imageVersion: imageVersion,
              readingVersion: version ?? (placementID == nil ? nil : "draft"),
              placementID: placementID,
              headerTitle: placementID == nil ? current.displayTitle : nil,
              onFailure: { problem = $0 }, imageLinks: imageLinks, zoom: placementID == nil ? 1 : canvasZoom,
              clozeStudy: clozeStudy,
              onClozeProgress: { revealed, total in
                clozeRevealed = revealed
                clozeTotal = total
              },
              page: page, marks: visibleMarks,
              focus: target, onReady: { previewWeb = $0 }, onGesture: { selecting = $0 },
              onRestoreSelection: { selectionWasRestored = true; selection = $0 },
              onSelect: { next in
                selectionWasRestored = false
                selection = next
                if !next.isEmpty { onSelectText?() }
              }
            )
            .id((placementID ?? "") + (version ?? current.id + ".draft"))
            if version != nil && current.kind == .markdown {
              if placementID != nil {
                if !selection.isEmpty {
                  HStack(spacing: 6) {
                    Button(addSelection != nil ? AtlasL10n.Library.把Markdown选句加入本题 : AtlasL10n.Library.追问) { askSelected() }
                      .buttonStyle(PaperButton(primary: true, compact: true))
                    Menu {
                      Button(AtlasL10n.Library.高亮) { add(.highlight) }
                      Button(AtlasL10n.Library.划线) { add(.underline) }
                      Button(AtlasL10n.Library.文字批注3) {
                        if let version {
                          comment = ""
                          annotationTarget = SelectedComment(version: version, selection: selection)
                        }
                      }
                    } label: {
                      AtlasMenuPillLabel(title: AtlasL10n.Library.添加批注, compact: true)
                    }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
                    .accessibilityLabel(AtlasL10n.Library.添加批注)
                    Spacer()
                  }
                }
              } else {
                VStack(spacing: 8) {
                  PaperRule()
                  HStack(spacing: 8) {
                    Button { add(.highlight) } label: { Label(AtlasL10n.Library.高亮, systemImage: "highlighter") }
                      .buttonStyle(AtlasChipButtonStyle(emphasized: !selection.isEmpty))
                      .disabled(selection.isEmpty)
                    Button { add(.underline) } label: { Label(AtlasL10n.Library.划线, systemImage: "underline") }
                      .buttonStyle(AtlasChipButtonStyle(emphasized: !selection.isEmpty))
                      .disabled(selection.isEmpty)
                    TextField(selection.isEmpty ? AtlasL10n.Library.选中正文中一句文字后 : AtlasL10n.Library.为所选片段写下批注, text: $comment)
                      .textFieldStyle(.plain)
                      .font(AtlasTypeface.reading.font(13))
                      .padding(.horizontal, 10)
                      .padding(.vertical, 6)
                      .background(AtlasPalette.paperInset.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                      .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                          .strokeBorder(AtlasPalette.line.opacity(selection.isEmpty ? 0.35 : 0.65), lineWidth: 0.8)
                      }
                      .disabled(selection.isEmpty)
                    Button(AtlasL10n.Library.添加批注) { add(.text) }
                      .buttonStyle(PaperButton(compact: true))
                      .disabled(
                        selection.isEmpty
                          || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if onQuestion != nil {
                      Button(addSelection != nil ? AtlasL10n.Library.把Markdown选句加入本题 : AtlasL10n.Library.追问) { askSelected() }
                        .buttonStyle(PaperButton(primary: true, compact: true))
                        .disabled(selection.isEmpty)
                    }
                  }
                }
                .padding(.top, 4)
              }
            }
          }
          if listingMarks { markList }
          if placementID == nil {
            writingColophonBar
          }
        } else {
          VStack(spacing: 14) {
            AtlasCompassEmblem(size: 46, icon: "pencil.and.outline")
            Text(AtlasL10n.Library.笔记)
              .font(.system(size: 18, weight: .semibold, design: .serif))
              .foregroundStyle(AtlasPalette.ink)
            Button(AtlasL10n.Library.新卡片) { create(.markdown) }.buttonStyle(PaperButton(primary: true))
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        if let problem { Text(problem).foregroundStyle(AtlasPalette.terracotta).textSelection(.enabled) }
      }.padding(placementID == nil ? (hideSidebar ? 12 : 18) : 0).frame(
        maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
      )
      .modifier(WritingPaper(standalone: placementID == nil))
      .padding(noteStyle ? 7 : 0)
      .background {
        if noteStyle {
          RoundedRectangle(cornerRadius: 6)
            .fill(AtlasPalette.gold.opacity(0.13))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(AtlasPalette.gold.opacity(0.4)) }
        }
      }
    }.padding(placementID == nil ? (hideSidebar ? 10 : 16) : 0)
    .overlay(alignment: .bottom) {
      if let confirmation {
        Label(AtlasL10n.Studio.inserted, systemImage: "checkmark.circle")
          .font(.callout).foregroundStyle(AtlasPalette.blueInk)
          .padding(9).paperSheet(cornerRadius: 12, elevated: true).padding(20)
          .allowsHitTesting(false)
          .task(id: confirmation) {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self.confirmation = nil }
          }
      }
    }
    .onChange(of: pendingExcerpt?.id) { _, _ in
      guard let pendingExcerpt, canvasItemID == nil else { return }
      run { try insert(pendingExcerpt) }
    }
    .onAppear {
      run {
        if let canvasItemID, let placementID {
          noteStyle = try store.readViewState(Bool.self, key: "map.writing.style." + placementID) ?? false
          try restoreEntrance(canvasItemID, placement: placementID)
          return
        }
        items = try deskItems()
        if let itemID = initialItemID, let targetItem = items.first(where: { $0.id == itemID }) {
          try open(targetItem)
        } else if let ref = initialReferenceID {
          try reveal(ref)
        } else if let last = try store.readViewState(String.self, key: "writing.item"),
          let remembered = items.first(where: { $0.id == last })
        {
          try open(remembered)
        } else if let first = items.first {
          try open(first)
        }
      }
    }
    .onChange(of: promptText != nil, initial: true) { _, compact in questionPrompt?.compactChanged(compact) }
    .onChange(of: [current?.id, version], initial: true) { _, _ in onVisibleVersion?(current?.id, version) }
    .onReceive(
      NotificationCenter.default.publisher(for: .atlasWritingChanged).receive(on: RunLoop.main)
    ) { note in
      guard let idOfStore = note.object as? String, idOfStore == store.workspaceID,
        let id = note.userInfo?["itemID"] as? String, id == current?.id
      else { return }
      // The editing entrance already holds this committed draft. Other entrances
      // still receive updates, including publication or rollback without an edit serial.
      if let serial = note.userInfo?["editSerial"] as? Int, serial == current?.editSerial,
        note.userInfo?["versionID"] as? String == current?.currentVersionID { return }
      run {
        let next = try store.writing(id: id)
        guard next != current, !unsaved, !composing else { return }
        current = next
        versions = try store.writingVersions(next)
        if history == nil {
          source = next.draft ?? versions.first?.body ?? ""
          if !editing { page = try parseDisplayedSource() }
          selection = []
          target = nil
        }
        try reloadMarks()
      }
    }
    .onChange(
      of: editorActive || selecting || composing || (!selection.isEmpty && !selectionWasRestored) || inkSheet != nil
        || editingMark != nil || annotationTarget != nil
    ) {
      _, active in onInteraction?(active)
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .atlasCanvasAnnotationChanged).receive(
        on: RunLoop.main)
    ) { note in
      if let changed = note.object as? AtlasStore, changed === store,
        let item = note.userInfo?["id"] as? String, item == current?.id
      {
        run { try reloadMarks() }
      }
    }
    .onDisappear { onInteraction?(false) }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { note in
      guard note.object as? AtlasStore === store else { return }
      run {
        items = try deskItems()
        if !unsaved, !editing, history == nil, let id = current?.id,
          let newer = items.first(where: { $0.id == id }),
          newer.currentVersionID != current?.currentVersionID
        {
          try open(newer)
        } else {
          reloadBacklinks()
        }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLifecycleChanged)) { note in
      guard let changed = note.object as? AtlasStore, changed === store else { return }
      run {
        if let canvasItemID, let placementID {
          try restoreEntrance(canvasItemID, placement: placementID)
          return
        }
        items = try deskItems()
        if let next = items.first(where: { $0.id == current?.id }) ?? items.first {
          try open(next)
        } else {
          current = nil
          history = nil
          versions = []
          allMarks = []
        }
      }
    }
    .onChange(of: initialReferenceID) { _, ref in if let ref { run { try reveal(ref) } } }
    .onChange(of: initialItemID) { _, itemID in
      guard let itemID, canvasItemID == nil else { return }
      run {
        try flush()
        items = try deskItems()
        if let targetItem = items.first(where: { $0.id == itemID }) {
          try open(targetItem)
        }
      }
    }
    .sheet(item: $annotationTarget) { target in
      AtlasCommentSheet(title: AtlasL10n.Library.文字批注, quote: target.selection.map(\.quote).joined(separator: " "),
        text: $comment, cancel: { annotationTarget = nil }) {
        try store.markWriting(versionID: target.version, selection: target.selection, kind: .text, text: comment)
        annotationTarget = nil
        comment = ""
        run { try annotationsChanged() }
      }
    }
    .sheet(item: $inkSheet) { InkDesk(store: store, surface: $0) }
    .sheet(item: $editingMark) { mark in
      EditWrittenComment(mark: mark) { text in
        try store.editComment(mark, text: text)
        try annotationsChanged()
        editingMark = nil
      }
    }
  }

  private func versionMenu(_ current: WritingItem) -> some View {
    let label =
      history.map { AtlasL10n.Library.历史("\($0.ordinal)") }
      ?? (current.draft != nil
        ? (unsaved ? AtlasL10n.Library.草稿待保存 : AtlasL10n.Library.已存草稿) : AtlasL10n.Library.版本4("\(versions.first?.ordinal ?? 0)"))
    return Menu {
      Button(AtlasL10n.Library.自动同步最新版) {
        run {
          try open(current)
          try remember()
        }
      }
      Divider()
      ForEach(versions) { v in
        Button(AtlasL10n.Library.查看版本("\(v.ordinal)")) {
          run {
            try show(v)
          }
        }
      }
    } label: {
      AtlasMenuPillLabel(title: label, compact: true)
    }
    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true)).fixedSize()
    .accessibilityLabel(label)
  }
  @ViewBuilder private var inkChoices: some View {
    Button(AtlasL10n.Library.标注当前可见版面) { freezeViewport() }.disabled(editing || version == nil || previewWeb == nil)
    ForEach(Array(surfaces.enumerated()), id: \.element.id) { i, s in
      Button(AtlasL10n.Library.版本5("\(s.version)", "\(surfaces.count-i)")) { inkSheet = s }
    }
  }

  private var markList: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        if allMarks.isEmpty { Text(AtlasL10n.Library.还没有批注).foregroundStyle(.secondary) }
        ForEach(allMarks) { mark in
          HStack {
            VStack(alignment: .leading) {
              Text(mark.kind.label + AtlasL10n.Library.版本3("\(mark.ordinal)")).font(.caption)
              Text(mark.quote).lineLimit(2)
              if !mark.text.isEmpty { Text(mark.text).foregroundStyle(AtlasPalette.umber) }
            }
            Spacer()
            if mark.kind == .text {
              Button(AtlasL10n.Library.修改) { editingMark = mark }.buttonStyle(AtlasChipButtonStyle())
            }
            Button(AtlasL10n.Library.当时原文) {
              run {
                guard let historical = versions.first(where: { $0.id == mark.versionID }) else {
                  throw AtlasStoreError.invalid(AtlasL10n.Library.此历史版本无法打开)
                }
                try show(historical)
                target = try store.resolveWritingSource(mark.referenceID, in: historical.id)
              }
            }.buttonStyle(PaperButton(compact: true))
            if let latest = current?.currentVersionID, latest != mark.versionID {
              if version == latest && !editing && !selection.isEmpty {
                Button(AtlasL10n.Library.关联到所选文字) {
                  run {
                    try store.reanchorWritingSource(
                      mark.referenceID, to: latest, selection: selection)
                    try reloadMarks()
                  }
                }.buttonStyle(AtlasChipButtonStyle())
              }
              Button(AtlasL10n.Library.当前定位) {
                run {
                  guard let parts = try store.resolveWritingSource(mark.referenceID, in: latest),
                    let v = versions.first(where: { $0.id == latest })
                  else {
                    throw AtlasStoreError.invalid(AtlasL10n.Library.当前版本待定位)
                  }
                  try show(v)
                  target = parts
                }
              }.buttonStyle(AtlasChipButtonStyle())
            }
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxHeight: 150)
  }

  private func run(_ action: () throws -> Void) {
    do {
      problem = nil
      try action()
    } catch { problem = error.localizedDescription }
  }
  private func importDocument() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    run {
      try flush()
      let bytes = try Data(contentsOf: url)
      guard let raw = String(data: bytes, encoding: .utf8) else {
        throw AtlasStoreError.invalid(AtlasL10n.Library.请选择UTF8Markdown文档)
      }
      let source = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
        of: "\r", with: "\n")
      let parsed = try WrittenMarkdown.parse(source)
      try open(
        store.importMarkdown(from: url, original: bytes, blocks: parsed.blocks.map(\.content)))
    }
  }
  private func insert(_ excerpt: PendingPDFNoteExcerpt) throws {
    try flush()
    if let current {
      // A preview may show an old version. Always append to the live draft or current head.
      let item = try store.writing(id: current.id)
      let body = try item.draft ?? store.writingVersions(item).first?.body ?? ""
      let separator = body.isEmpty || body.hasSuffix("\n\n") ? "" : (body.hasSuffix("\n") ? "\n" : "\n\n")
      try open(store.saveWritingDraft(item, body: body + separator + excerpt.markdown + "\n"))
    } else {
      try open(store.createWriting(.markdown, initialText: "# " + excerpt.title + "\n\n" + excerpt.markdown + "\n",
        title: excerpt.title))
    }
    confirmation = excerpt.id
  }

  private func create(_ kind: WritingKind) {
    run {
      try flush()
      try open(store.createWriting(kind))
    }
  }
  private func flush() throws {
    if unsaved, let current {
      self.current = try store.saveWritingDraft(current, body: source)
      unsaved = false
    }
  }
  private func reveal(_ ref: String) throws {
    guard let source = try store.writingSourceTarget(ref),
      let item = try store.writings().first(where: { $0.id == source.documentID })
    else { throw AtlasStoreError.invalid(AtlasL10n.Library.找不到提问时的Markdown来源) }
    try open(item)
    guard let v = versions.first(where: { $0.id == source.versionID }) else {
      throw AtlasStoreError.invalid(AtlasL10n.Library.找不到这份材料的历史版本)
    }
    try show(v)
    guard let exact = try store.resolveWritingSource(ref, in: v.id) else {
      throw AtlasStoreError.invalid(AtlasL10n.Library.已打开历史版本)
    }
    target = exact
  }
  private func restoreEntrance(_ itemID: String, placement: String) throws {
    let fresh = try store.writing(id: itemID)
    let stored = try store.readViewState(CanvasWritingState.self, key: CanvasWritingState.key(placement))
    if current == fresh, history?.id == stored?.pinnedVersion { return }
    if let pinned = stored?.pinnedVersion {
      guard let version = try store.writingVersions(fresh).first(where: { $0.id == pinned }) else {
        throw AtlasStoreError.invalid(AtlasL10n.Library.此卡片绑定的历史版本无法打开)
      }
      try open(fresh)
      try show(version, saveChoice: false)
    } else {
      try open(fresh)
      if let stored {
        // Restoring another entrance must not publish a draft being edited elsewhere.
        if stored.editing { editing = true } else { try preview(publishDraft: false) }
      }
    }
  }

  private func open(_ item: WritingItem) throws {
    try flush()
    let fresh = try store.writing(id: item.id)
    if canvasItemID == nil {
      items = try deskItems()
      try store.saveViewState(item.id, key: "writing.item")
    }
    current = fresh
    versions = try store.writingVersions(fresh)
    history = nil
    editorActive = false
    clozeStudy = false
    clozeRevealed = 0
    clozeTotal = 0
    composing = false
    selecting = false
    editing = fresh.draft != nil
    listingMarks = false
    selection = []
    target = nil
    previewWeb = nil
    comment = ""
    linkJumpIndex = 0
    clozeJumpIndex = 0
    timestampJumpIndex = 0
    source = fresh.draft ?? versions.first?.body ?? ""
    if !editing { page = try parseDisplayedSource() }
    try reloadMarks()
    reloadBacklinks()
  }

  private func reloadBacklinks() {
    guard canvasItemID == nil, let current else { backlinks = []; return }
    backlinks = (try? store.writingBacklinks(documentID: current.id, title: current.displayTitle)) ?? []
  }
  private func remember() throws {
    guard let placementID else { return }
    try store.saveViewState(
      CanvasWritingState(pinnedVersion: history?.id, editing: editing),
      key: CanvasWritingState.key(placementID))
    if let item = current {
      NotificationCenter.default.post(name: .atlasWritingChanged, object: store.workspaceID,
        userInfo: ["itemID": item.id, "entranceVersionChanged": true])
    }
  }
  private func saveDraft(_ text: String) {
    guard let current, history == nil else { return }
    source = text
    unsaved = true
    run {
      let item = try store.saveWritingDraft(current, body: text)
      self.current = item
      unsaved = false
      if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item }
    }
  }
  private func parseDisplayedSource() throws -> WrittenPage {
    let published = history ?? (current?.draft == nil ? versions.first : nil)
    return try WrittenMarkdown.parse(source, callouts: published?.supportsCallouts ?? true)
  }
  private func preview(publishDraft: Bool = true) throws {
    try flush()
    let parsed = try parseDisplayedSource()
    if publishDraft, history == nil, let current, current.kind == .markdown,
      current.draft != nil, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let published = try store.publishWriting(current, blocks: parsed.blocks.map(\.content))
      self.current = published
      versions = try store.writingVersions(published)
      items = try deskItems()
      source = versions.first?.body ?? source
    }
    page = parsed
    target = nil
    editorActive = false
    editing = false
    selection = []
    try reloadMarks()
  }
  private func publish() {
    run {
      try flush()
      guard let current else { return }
      let parsed = try WrittenMarkdown.parse(source)
      try open(store.publishWriting(current, blocks: parsed.blocks.map(\.content)))
      try remember()
    }
  }
  private func show(_ v: WritingVersion, saveChoice: Bool = true) throws {
    try flush()
    let parsed = try WrittenMarkdown.parse(v.body, callouts: v.supportsCallouts)
    source = v.body
    history = v
    page = parsed
    editorActive = false
    editing = false
    selection = []
    target = nil
    try reloadMarks()
    if saveChoice { try remember() }
  }
  private func insertImage(_ data: Data, _ type: String) -> String? {
    guard let current, history == nil else { return nil }
    do { return try store.stageWritingImage(data, ownerID: current.id) }
    catch { problem = error.localizedDescription; return nil }
  }

  private func reloadMarks() throws {
    guard let current else { return }
    let usesDraftImages = history == nil && (current.draft != nil || current.kind != .markdown)
      && source.contains("atlas-asset://")
    imageVersion = usesDraftImages ? "draft:" + current.id
      : current.kind == .markdown ? history?.id ?? current.currentVersionID : nil
    imageLinks = try imageVersion.map { try store.writingImageLinks(version: $0) } ?? [:]
    guard current.kind == .markdown else {
      allMarks = []
      visibleMarks = []
      surfaces = []
      return
    }
    surfaces = try store.inkSurfaces(document: current.id)
    allMarks = try store.textMarks(documentID: current.id)
    if let version {
      visibleMarks = try allMarks.compactMap { mark in
        guard let parts = try store.resolveWritingSource(mark.referenceID, in: version) else {
          return nil
        }
        return WritingPreview.Mark(kind: mark.kind.rawValue, parts: parts)
      }
    } else {
      visibleMarks = []
    }
  }

  private func freezeViewport() {
    guard let web = previewWeb, let version, !editing else { return }
    Task { @MainActor in
      do {
        let data = try await Self.snapshot(web)
        guard self.version == version, self.previewWeb === web, !self.editing else {
          throw AtlasStoreError.invalid(AtlasL10n.Library.版面已切换)
        }
        inkSheet = try store.markdownInkSurface(
          version: version, png: data.0, width: data.1.width, height: data.1.height,
          viewport: data.2)
        try reloadMarks()
      } catch { problem = error.localizedDescription }
    }
  }
  static func snapshot(_ web: WKWebView) async throws -> (Data, CGSize, InkViewport) {
    let probe = """
      const visible=[...document.querySelectorAll('article > section')].filter(e=>{
        const r=e.getBoundingClientRect();return r.bottom>0 && r.top<innerHeight;});
      return JSON.stringify({scrollX,scrollY,firstBlock:visible.length?Number(visible[0].dataset.block):null,
        lastBlock:visible.length?Number(visible[visible.length-1].dataset.block):null,
        textFont:getComputedStyle(document.body).font});
      """
    let bounds = web.bounds
    guard bounds.width > 0, bounds.height > 0,
      let before = try await web.callAsyncJavaScript(
        probe, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
    else {
      throw AtlasStoreError.invalid(AtlasL10n.Library.请先打开要标注的正文)
    }
    let config = WKSnapshotConfiguration()
    config.rect = bounds
    let image = try await web.takeSnapshot(configuration: config)
    let after =
      try await web.callAsyncJavaScript(
        probe, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
    guard after == before, web.bounds == bounds, let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
    else {
      throw AtlasStoreError.invalid(AtlasL10n.Library.截取期间版面发生变化)
    }
    return (png, bounds.size, try JSONDecoder().decode(InkViewport.self, from: Data(before.utf8)))
  }
  private func askSelected() {
    run {
      if let version, let addSelection { addSelection(version, selection) }
      else if let version, let onQuestion {
        onQuestion(try store.captureWritingSource(versionID: version, selection: selection))
      }
    }
  }
  private func annotationsChanged() throws {
    try reloadMarks()
    if let current {
      NotificationCenter.default.post(
        name: .atlasCanvasAnnotationChanged, object: store, userInfo: ["id": current.id])
    }
  }
  private func add(_ kind: TextMarkKind) {
    run {
      guard let version else { return }
      try store.markWriting(versionID: version, selection: selection, kind: kind, text: comment)
      comment = ""
      try annotationsChanged()
    }
  }
}

struct EditWrittenComment: View {
  let mark: AtlasTextMark
  let save: (String) throws -> Void
  @ViewState private var bodyText = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    AtlasCommentSheet(title: AtlasL10n.Library.修改文字批注, quote: mark.quote, text: $bodyText,
      cancel: { dismiss() }, allowsEmpty: true) {
      try save(bodyText)
      dismiss()
    }.onAppear { bodyText = mark.text }
  }
}

struct AtlasCommentSheet: View {
  let title: String
  let quote: String
  @Binding var text: String
  let cancel: () -> Void
  var allowsEmpty = false
  let save: () throws -> Void
  @ViewState private var issue: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      AtlasSheetHeader(title, icon: "text.bubble")
      AtlasQuoteCallout(text: quote, lineLimit: 3).textSelection(.enabled)
      AtlasTextArea(text: $text, placeholder: AtlasL10n.Library.写下批注, label: AtlasL10n.Library.批注).frame(height: 112)
      if let issue { Text(issue).font(.callout).foregroundStyle(AtlasPalette.terracotta) }
      PaperRule()
      HStack(spacing: 8) {
        Spacer()
        Button(AtlasL10n.Library.取消, action: cancel).buttonStyle(AtlasChipButtonStyle())
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.Library.保存批注) {
          do { try save() } catch { issue = error.localizedDescription }
        }
        .buttonStyle(PaperButton(primary: true, compact: true))
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!allowsEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(20).frame(width: 440).background(AtlasPalette.paper)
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
  }
}

private extension WritingDesk {
  @ViewBuilder var writingColophonBar: some View {
    let metrics = WritingDocumentMetrics(source)
    let summary = metrics.reading.summary()
    if !summary.isEmpty || metrics.wikiLinkCount > 0 || metrics.clozeCount > 0 || metrics.timestampCount > 0 || !metrics.headings.isEmpty || !backlinks.isEmpty {
      VStack(spacing: 0) {
        PaperRule(opacity: 0.45, thickness: 0.7)
        HStack(spacing: 8) {
          if !summary.isEmpty {
            Text(summary)
              .font(.system(size: 11.5, weight: .medium).monospacedDigit())
              .foregroundStyle(AtlasPalette.umber)
          }
          if metrics.wikiLinkCount > 0 {
            colophonChip("link", "[[\(metrics.wikiLinkCount)]]", tint: AtlasPalette.blueInk, help: AtlasL10n.Library.colophonJumpLinks, identifier: "writing.colophon.links") {
              cycleJump(spans: metrics.wikiLinkSpans, cursor: &linkJumpIndex)
            }
          }
          if metrics.clozeCount > 0 {
            colophonChip("lock.shield", "{{\(metrics.clozeCount)}}", tint: AtlasPalette.ochre, help: AtlasL10n.Library.colophonJumpClozes, identifier: "writing.colophon.clozes") {
              cycleJump(spans: metrics.clozeSpans, cursor: &clozeJumpIndex)
            }
          }
          if metrics.timestampCount > 0 {
            colophonChip("clock", "[\(metrics.timestampCount)]", tint: AtlasPalette.sage, help: AtlasL10n.Library.colophonJumpTimestamps, identifier: "writing.colophon.timestamps") {
              cycleJump(spans: metrics.timestampSpans, cursor: &timestampJumpIndex)
            }
          }
          Spacer(minLength: 8)
          if !backlinks.isEmpty {
            Button { showingBacklinks.toggle() } label: {
              HStack(spacing: 4) {
                Image(systemName: "arrow.turn.down.left").font(.system(size: 10, weight: .semibold))
                Text("\(backlinks.count)").monospacedDigit()
              }
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(AtlasPalette.linkGold)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
              .overlay {
                Capsule(style: .circular)
                  .strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.75)
              }
            }
            .buttonStyle(.plain)
            .help(AtlasL10n.Library.colophonBacklinks)
            .accessibilityLabel(AtlasL10n.Library.colophonBacklinks)
            .accessibilityIdentifier("writing.colophon.backlinks")
            .popover(isPresented: $showingBacklinks, arrowEdge: .top) {
              writingBacklinksPopover
            }
          }
          if metrics.headings.count >= 2 {
            Button { showingOutline.toggle() } label: {
              HStack(spacing: 4) {
                Image(systemName: "list.bullet.indent").font(.system(size: 10.5, weight: .medium))
                Text("\(metrics.headings.count)").monospacedDigit()
              }
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 7.5)
              .padding(.vertical, 3)
              .background(AtlasPalette.paperInset.opacity(0.8), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.7)
              }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("writing.colophon.outline")
            .popover(isPresented: $showingOutline, arrowEdge: .top) {
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                  AtlasCompassEmblem(size: 22, icon: "list.bullet.indent")
                  Text(current?.displayTitle ?? AtlasL10n.Library.笔记)
                    .font(.system(size: 13.5, weight: .semibold, design: .serif))
                    .lineLimit(1)
                }
                PaperRule(opacity: 0.5)
                ScrollView {
                  VStack(alignment: .leading, spacing: 4) {
                    ForEach(metrics.headings) { heading in
                      Button {
                        showingOutline = false
                        if history == nil { editing = true }
                        editorJump = AtlasEditorJump(utf16Offset: heading.utf16Offset)
                      } label: {
                        HStack(spacing: 6) {
                          Circle()
                            .fill(heading.level == 1 ? AtlasPalette.gold : AtlasPalette.umber.opacity(0.45))
                            .frame(width: heading.level == 1 ? 5.5 : 4, height: heading.level == 1 ? 5.5 : 4)
                          Text(heading.title)
                            .font(.system(size: heading.level == 1 ? 13 : 12, weight: heading.level == 1 ? .semibold : .regular))
                            .foregroundStyle(heading.level == 1 ? AtlasPalette.ink : AtlasPalette.umber)
                            .lineLimit(1)
                          Spacer(minLength: 4)
                        }
                        .padding(.leading, CGFloat(max(0, heading.level - 1)) * 12)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                      }
                      .buttonStyle(AtlasChipButtonStyle(horizontalPadding: 2))
                      .accessibilityIdentifier("writing.colophon.heading.\(heading.id)")
                    }
                  }
                }
                .frame(maxHeight: 240)
              }
              .padding(12)
              .frame(width: 260)
              .background(AtlasPalette.paper)
              .foregroundStyle(AtlasPalette.ink)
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
            }
          }
        }
        .padding(.top, 7)
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("writing.colophon.bar")
    }
  }

  var writingBacklinksPopover: some View {
    WritingBacklinksPopoverView(
      title: current?.displayTitle ?? AtlasL10n.Library.笔记,
      backlinks: backlinks
    ) { item in
      showingBacklinks = false
      onOpenCard?(item.sourceCanvasID, item.sourceCardID)
    }
  }

  private func cycleJump(spans: [WritingDocumentMetrics.Span], cursor: inout Int) {
    guard !spans.isEmpty else { return }
    let idx = cursor % spans.count
    let span = spans[idx]
    cursor = (idx + 1) % spans.count
    if history == nil { editing = true }
    editorJump = AtlasEditorJump(utf16Offset: span.location, utf16Length: span.length)
  }

  private func colophonChip(
    _ icon: String,
    _ label: String,
    tint: Color,
    help: String,
    identifier: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 3.5) {
        Image(systemName: icon).font(.system(size: 9.5, weight: .semibold))
        Text(label).font(.system(size: 10.5, weight: .medium, design: .monospaced))
      }
      .foregroundStyle(tint)
      .padding(.horizontal, 6.5)
      .padding(.vertical, 2)
      .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(tint.opacity(0.30), lineWidth: 0.65)
      }
      .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
    .accessibilityIdentifier(identifier)
  }
}

extension Notification.Name {
  fileprivate static let atlasCanvasAnnotationChanged = Notification.Name(
    "LivingAtlas.canvasAnnotationChanged")
}

private struct WritingPaper: ViewModifier {
  let standalone: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if standalone {
      content
        .overlay(alignment: .top) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.52), AtlasPalette.gold.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .paperSheet()
    } else {
      content
    }
  }
}

struct WritingBacklinksPopoverView: View {
  let title: String
  let backlinks: [BoardBacklink]
  let open: (BoardBacklink) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        AtlasCompassEmblem(size: 26, icon: "arrow.turn.down.left")
        VStack(alignment: .leading, spacing: 1) {
          Text(AtlasL10n.Library.colophonBacklinksTitle)
            .font(.system(size: 14, weight: .semibold, design: .serif))
            .foregroundStyle(AtlasPalette.ink)
          Text(title)
            .font(.system(size: 11.5))
            .foregroundStyle(AtlasPalette.umber)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        Text("\(backlinks.count)")
          .font(.system(size: 11, weight: .semibold).monospacedDigit())
          .foregroundStyle(AtlasPalette.linkGold)
          .padding(.horizontal, 7.5).padding(.vertical, 2.5)
          .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
          .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.42), lineWidth: 0.7) }
      }
      PaperRule(opacity: 0.45)
      ViewThatFits(in: .vertical) {
        backlinkRows
        ScrollView { backlinkRows }.frame(height: 260)
      }
      .frame(maxHeight: 260, alignment: .top)
    }
    .padding(14)
    .frame(width: 336)
    .fixedSize(horizontal: false, vertical: true)
    .background(AtlasPalette.paper)
    .foregroundStyle(AtlasPalette.ink)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("writing.colophon.backlinksPopover")
  }

  private var backlinkRows: some View {
    VStack(alignment: .leading, spacing: 7) {
      ForEach(backlinks) { item in
        Button { open(item) } label: {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(item.sourceCardTitle)
                .font(AtlasTypeface.reading.font(13).weight(.semibold))
                .foregroundStyle(AtlasPalette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              Text(item.sourceCanvasTitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AtlasPalette.blueInk)
                .padding(.horizontal, 6.5).padding(.vertical, 2)
                .background(AtlasPalette.blueInk.opacity(0.10), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.6) }
              Image(systemName: "arrow.up.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(AtlasPalette.umber)
            }
            if !item.snippet.isEmpty {
              Text(item.snippet)
                .font(.system(size: 11.5))
                .foregroundStyle(AtlasPalette.umber)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            }
          }
          .padding(.horizontal, 10).padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AtlasPalette.paperInset.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.7)
          }
          .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(AtlasL10n.Library.colophonOpenBacklink)
        .accessibilityIdentifier("writing.colophon.backlink.\(item.sourceCardID)")
      }
    }
  }
}
