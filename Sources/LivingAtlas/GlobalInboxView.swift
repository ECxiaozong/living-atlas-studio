import AppKit
import AtlasCore
import SwiftUI

struct GlobalInboxView: View {
  @ObservedObject var controller: GlobalInboxController
  var board: AtlasStore?
  var boardChanged: (AtlasStore) -> Void = { _ in }
  var draft: String = ""
  var draftImages: [GlobalInboxDraftImage] = []

  enum Filter: String, CaseIterable {
    case all, images, pinned

    var title: String {
      switch self {
      case .all: AtlasL10n.Inbox.all
      case .images: AtlasL10n.Inbox.images
      case .pinned: AtlasL10n.Inbox.pinned
      }
    }

    var icon: String {
      switch self {
      case .all: "tray.full"
      case .images: "photo"
      case .pinned: "pin"
      }
    }
  }

  @ViewState private var activity: [InboxDayBucket] = []
  @ViewState private var selectedDayKey: String?
  @ViewState private var journalNotice: String?
  @ViewState private var journalFailed = false
  @ViewState private var query = ""
  @ViewState private var filter = Filter.all
  @ViewState private var tag: String?
  @ViewState private var editingID: String?
  @ViewState private var preview: GlobalInboxImage?
  @ViewState private var sentNotice: UUID?

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(alignment: .leading, spacing: 17) {
          HStack(spacing: 12) {
            AtlasCompassEmblem(size: 36, icon: "tray.full.fill")
            HStack(spacing: 9) {
              Text(AtlasL10n.Inbox.title)
                .font(.system(size: 28, weight: .medium, design: .serif))
                .accessibilityAddTraits(.isHeader)
              if !controller.notes.isEmpty {
                Text(verbatim: "\(controller.notes.count)")
                  .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                  .foregroundStyle(AtlasPalette.umber)
                  .padding(.horizontal, 8).padding(.vertical, 3)
                  .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
                  .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.7) }
              }
            }
            Spacer()
            if let board {
              Button { pullJournal(board, viewport: geometry.size) } label: {
                Label(AtlasL10n.Exploration.pull, systemImage: "calendar.badge.plus")
              }
              .buttonStyle(PaperButton(compact: true)).accessibilityIdentifier("inbox.pullToJournal")
            }
          }
          timeline
          GlobalInboxComposer(controller: controller, autofocus: true, draft: draft, images: draftImages)
          filters
          let filtered = controller.filtered(query: query, tag: tag, imagesOnly: filter == .images, pinnedOnly: filter == .pinned)
          let notes = selectedDayKey.map { GlobalInboxTimeline.notes(in: filtered, onDayKey: $0) } ?? filtered
          if notes.isEmpty, !controller.notes.isEmpty || !query.isEmpty || tag != nil || filter != .all {
            Text(AtlasL10n.Inbox.noResults).font(.callout).foregroundStyle(AtlasPalette.umber)
              .frame(maxWidth: .infinity, alignment: .center).padding(.top, 24)
          }
          LazyVStack(spacing: 11) {
            ForEach(notes) { note in
              GlobalInboxFeedCard(note: note, controller: controller, editing: editingID == note.id,
                send: board.map { target in { send(note, into: target, viewport: geometry.size) } },
                toggleEdit: { editingID = editingID == note.id ? nil : note.id },
                selectTag: selectTag, preview: { preview = $0 })
                .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.capture." + note.id)
            }
          }
        }
        .frame(maxWidth: 740)
        .padding(.horizontal, 26).padding(.vertical, 26)
        .frame(maxWidth: .infinity, alignment: .top)
      }
      .scrollIndicators(.automatic)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(alignment: .leading, spacing: 7) { feedback }
          .frame(maxWidth: 740)
          .padding(.horizontal, 26)
          .padding(.bottom, hasFeedback ? 12 : 0)
          .frame(maxWidth: .infinity)
      }
    }
    .background(AtlasPalette.cream)
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .accessibilityIdentifier("inbox.page")
    .onAppear { controller.reload() }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      activity = GlobalInboxTimeline.buckets(for: controller.notes)
    }
    .onChange(of: controller.notes, initial: true) { _, notes in
      activity = GlobalInboxTimeline.buckets(for: notes)
      if let tag, !notes.contains(where: { note in note.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }) {
        self.tag = nil
      }
    }
    .sheet(item: $preview) { image in
      GlobalInboxImagePreview(url: controller.store.assetURL(for: image)) { preview = nil }
    }
    .task(id: sentNotice) {
      guard sentNotice != nil else { return }
      do { try await Task.sleep(for: .seconds(3)); sentNotice = nil } catch {}
    }
  }

  private var timeline: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "calendar")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AtlasPalette.linkGold)
        Text(AtlasL10n.Exploration.timeline)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.umber)
        if let selectedDayKey {
          Button { self.selectedDayKey = nil } label: {
            Label(selectedDayKey, systemImage: "xmark.circle.fill")
              .font(.system(size: 11, weight: .medium, design: .monospaced))
          }.buttonStyle(AtlasChipButtonStyle(emphasized: true)).accessibilityIdentifier("inbox.timeline.clear")
        }
        Spacer()
        if let first = activity.first?.id, let last = activity.last?.id {
          Text(verbatim: "\(first.dropFirst(5)) — \(last.dropFirst(5))")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(AtlasPalette.umber.opacity(0.72))
        }
      }
      HStack(alignment: .bottom, spacing: 3.5) {
        ForEach(activity) { day in
          let selected = selectedDayKey == day.id
          let label = day.id + " · " + String(day.count)
          Button { selectedDayKey = selected ? nil : day.id } label: {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
              .fill(day.intensity == 3 ? AtlasPalette.gold : AtlasPalette.sage.opacity([0.16, 0.52, 0.88, 1][day.intensity]))
              .frame(height: 6 + CGFloat(day.intensity) * 6.5)
              .overlay {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                  .strokeBorder(selected ? AtlasPalette.ink : .clear, lineWidth: 1.75)
              }
              .frame(maxWidth: .infinity, minHeight: 28, alignment: .bottom).contentShape(Rectangle())
          }.buttonStyle(.plain).help(label).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("inbox.timeline." + day.id)
        }
      }.accessibilityElement(children: .contain).accessibilityIdentifier("inbox.timeline.strip")
    }
    .padding(.horizontal, 14).padding(.vertical, 11)
    .paperSheet(cornerRadius: 12, elevated: false)
    .overlay {
      VStack(spacing: 0) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.06), AtlasPalette.gold.opacity(0.52), AtlasPalette.gold.opacity(0.06)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .allowsHitTesting(false)
    }
  }

  private func pullJournal(_ board: AtlasStore, viewport: CGSize) {
    do {
      let now = Date.now
      let captures = try GlobalInboxTimeline.notes(in: controller.store.list(), onDayKey: DailyJournalBuilder.title(for: now))
      let result = try board.openOrCreateDailyJournal(date: now, captures: captures,
        isChinese: !AtlasL10n.language.hasPrefix("en"), at: center(of: viewport, in: board))
      journalFailed = false
      if result.appendedCount > 0 {
        journalNotice = AtlasL10n.Exploration.added(result.appendedCount)
      } else {
        journalNotice = result.created ? AtlasL10n.Exploration.created : AtlasL10n.Exploration.current
      }
      boardChanged(board)
    } catch {
      journalFailed = true
      journalNotice = error.localizedDescription
    }
    sentNotice = UUID()
  }

  private var filters: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass").foregroundStyle(AtlasPalette.umber).accessibilityHidden(true)
          TextField(AtlasL10n.Inbox.search, text: $query).textFieldStyle(.plain)
            .accessibilityIdentifier("inbox.search.field")
          if !query.isEmpty {
            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
              .buttonStyle(.plain).foregroundStyle(AtlasPalette.umber)
              .accessibilityLabel(AtlasL10n.Inbox.clearSearch)
          }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.65), 0.75)))

        AtlasSegmentedControl(
          selection: $filter,
          options: Filter.allCases.map { item in
            .init(value: item, title: item.title, icon: item.icon, accessibilityID: "inbox.filter." + item.rawValue)
          },
          compact: true
        )
        .frame(width: 248)
      }
      if !controller.tagCounts.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: 5) {
            ForEach(controller.tagCounts, id: \.tag) { item in
              let active = tag?.caseInsensitiveCompare(item.tag) == .orderedSame
              Button { selectTag(item.tag) } label: {
                InboxPill(title: "#\(item.tag)  \(item.count.formatted())", selected: active)
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(active ? .isSelected : [])
            }
          }
        }.scrollIndicators(.hidden)
      }
    }
  }

  private var feedError: String? {
    controller.lastError == AtlasL10n.Inbox.saveFailed ? nil : controller.lastError
  }

  private var hasFeedback: Bool { feedError != nil || controller.lastDeleted != nil || sentNotice != nil }

  @ViewBuilder private var feedback: some View {
    if let feedError {
      Label(feedError, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(AtlasPalette.terracotta)
        .padding(8).paperSheet(cornerRadius: 7)
    }
    if controller.lastDeleted != nil {
      HStack {
        Text(AtlasL10n.Inbox.deleted).font(.callout)
        Spacer()
        Button(AtlasL10n.Inbox.undoDelete, action: controller.undoDelete).buttonStyle(PaperButton(compact: true))
        Button(action: controller.dismissUndo) { Image(systemName: "xmark") }
          .buttonStyle(.plain).help(AtlasL10n.Board.关闭).accessibilityLabel(AtlasL10n.Board.关闭)
      }
      .padding(9)
      .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 7))
      .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 0.75) }
    }
    if sentNotice != nil {
      Label(journalNotice ?? AtlasL10n.Inbox.sent, systemImage: journalFailed ? "exclamationmark.circle" : "checkmark")
        .font(.callout).foregroundStyle(journalFailed ? AtlasPalette.terracotta : AtlasPalette.sage)
        .padding(8).paperSheet(cornerRadius: 7)
    }
  }

  private func selectTag(_ value: String) {
    tag = tag?.caseInsensitiveCompare(value) == .orderedSame ? nil : value
  }

  private func center(of viewport: CGSize, in board: AtlasStore) -> CGPoint {
    let camera = (try? board.readViewState(MapCamera.self, key: "map.camera")) ?? MapCamera()
    return CGPoint(x: (viewport.width / 2 - camera.x) / camera.zoom,
                         y: (viewport.height / 2 - camera.y) / camera.zoom)
  }

  private func send(_ note: GlobalInboxNote, into board: AtlasStore, viewport: CGSize) {
    if controller.send(note, into: board, at: center(of: viewport, in: board)) {
      journalNotice = nil
      journalFailed = false
      sentNotice = UUID()
      boardChanged(board)
    }
  }
}

private struct GlobalInboxFeedCard: View {
  let note: GlobalInboxNote
  let controller: GlobalInboxController
  let editing: Bool
  let send: (() -> Void)?
  let toggleEdit: () -> Void
  let selectTag: (String) -> Void
  let preview: (GlobalInboxImage) -> Void

  private var ocr: String {
    note.images.compactMap(\.ocr).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 7) {
        if note.pinned {
          Image(systemName: "pin.fill").foregroundStyle(AtlasPalette.ochre).accessibilityLabel(AtlasL10n.Inbox.pinned)
        }
        if let date = GlobalInboxStore.date(note.createdAt) {
          Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
        }
        let clozeCount = RecallClozeParse.utf16Spans(in: note.body).count
        if clozeCount > 0 {
          HStack(spacing: 3) {
            Image(systemName: "lock.shield.fill")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(AtlasPalette.ochre)
            Text(verbatim: "{{\(clozeCount)}}")
              .font(.system(size: 10, weight: .semibold, design: .monospaced))
              .foregroundStyle(AtlasPalette.linkGold)
          }
          .padding(.horizontal, 6.5).padding(.vertical, 2)
          .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
          .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.40), lineWidth: 0.65) }
          .accessibilityIdentifier("inbox.card.cloze.\(note.id)")
        }
        Spacer()
        if let target = note.archivedTo {
          Label(AtlasL10n.Inbox.sent, systemImage: "checkmark.seal")
            .font(.caption.weight(.medium)).foregroundStyle(AtlasPalette.sage)
            .help(target.boardTitle)
        }
      }
      .font(.caption)
      .foregroundStyle(AtlasPalette.umber)

      if editing {
        GlobalInboxInlineEdit(note: note, controller: controller, close: toggleEdit)
          .id(note.id)
      } else {
        if let title = note.title {
          Text(title).font(AtlasTypeface.reading.font(18).weight(.semibold))
            .textSelection(.enabled)
        }
        if !note.body.isEmpty {
          BoardInlineText(markdown: note.body, size: 15, baseColor: AtlasPalette.ink)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
      }
      if !note.images.isEmpty { imageStrip }
      if !ocr.isEmpty { ocrDisclosure }
      if !note.tags.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: 5) {
            ForEach(Array(note.tags.enumerated()), id: \.offset) { _, tag in
              Button { selectTag(tag) } label: { InboxPill(title: "#" + tag) }.buttonStyle(.plain)
            }
          }
        }.scrollIndicators(.hidden)
      }
      if !editing {
        PaperRule()
        actions
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 10))
    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 0.75).allowsHitTesting(false) }
  }

  private var imageStrip: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 7) {
        ForEach(note.images) { image in
          Button { preview(image) } label: {
            InboxThumbnail(image: controller.thumbnail(for: image), width: 114, height: 76)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(AtlasL10n.Inbox.previewImage)
        }
      }
    }.scrollIndicators(.hidden)
  }

  private var ocrDisclosure: some View {
    DisclosureGroup {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Spacer()
          BoardHoverCopyButton(text: ocr, actionLabel: AtlasL10n.Inbox.copyOCR, revealed: true)
        }
        Text(ocr).font(.system(size: 12)).textSelection(.enabled)
      }
      .padding(8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
    } label: {
      Label(AtlasL10n.Inbox.ocr, systemImage: "text.viewfinder")
        .font(.caption).foregroundStyle(AtlasPalette.umber)
    }
  }

  private var actions: some View {
    HStack(spacing: 10) {
      action(note.pinned ? AtlasL10n.Inbox.unpin : AtlasL10n.Inbox.pin, icon: note.pinned ? "pin.slash" : "pin") {
        controller.togglePin(note)
      }
      GlobalInboxNoteCopyButton(note: note, controller: controller)
      action(AtlasL10n.Lightbox.edit, icon: "pencil", perform: toggleEdit)
      action(AtlasL10n.Canvas.删除2, icon: "trash") { controller.delete(note) }
      Spacer()
      if let send {
        Button(action: send) {
          Label(AtlasL10n.Inbox.sendToBoard, systemImage: "arrow.up.right").font(.caption)
        }.buttonStyle(PaperButton(compact: true))
      }
    }
  }

  private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
    Button(action: perform) {
      Image(systemName: icon).font(.system(size: 12)).frame(width: 24, height: 24).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(AtlasPalette.umber)
    .help(title)
    .accessibilityLabel(title)
  }
}

private struct GlobalInboxInlineEdit: View {
  let note: GlobalInboxNote
  let controller: GlobalInboxController
  let close: () -> Void
  @ViewState private var title: String
  @ViewState private var text: String

  init(note: GlobalInboxNote, controller: GlobalInboxController, close: @escaping () -> Void) {
    self.note = note
    self.controller = controller
    self.close = close
    _title = ViewState(initialValue: note.title ?? "")
    _text = ViewState(initialValue: note.body)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      TextField(AtlasL10n.Inbox.optionalTitle, text: $title)
        .textFieldStyle(.plain).padding(8)
        .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.65), 0.75)))
      GlobalInboxEditor(text: $text, placeholder: AtlasL10n.Inbox.body, focus: true, height: 90, save: submit)
      HStack {
        Spacer()
        Button(AtlasL10n.Board.取消, action: close).buttonStyle(PaperButton(compact: true))
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.Inbox.save, action: submit).buttonStyle(PaperButton(primary: true, compact: true))
          .keyboardShortcut(.return, modifiers: .command)
          .disabled(!canSave)
      }
    }
  }

  private var canSave: Bool {
    !note.images.isEmpty || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func submit() {
    if canSave, controller.edit(note, title: title, body: text) { close() }
  }
}

private struct GlobalInboxImagePreview: View {
  let url: URL?
  let close: () -> Void
  @ViewState private var zoom = 1.0
  @ViewState private var image: NSImage?

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text(AtlasL10n.Inbox.previewImage).font(.headline)
        Spacer()
        Button(AtlasL10n.Board.关闭, action: close).buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
      }
      if let image {
        GeometryReader { geometry in
          let scale = min(geometry.size.width / max(1, image.size.width),
                          geometry.size.height / max(1, image.size.height), 1) * zoom
          ScrollView([.horizontal, .vertical]) {
            Image(nsImage: image).resizable().interpolation(.high)
              .frame(width: image.size.width * scale, height: image.size.height * scale)
              .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
              .accessibilityLabel(AtlasL10n.Inbox.previewImage)
          }
        }
        HStack(spacing: 8) {
          Button { zoom = max(1, zoom / 1.5) } label: { Image(systemName: "minus") }
            .help(AtlasL10n.Lightbox.zoomOut).accessibilityLabel(AtlasL10n.Lightbox.zoomOut).disabled(zoom == 1)
          Button { zoom = 1 } label: { Text(AtlasL10n.Lightbox.fit) }
          Button { zoom = min(8, zoom * 1.5) } label: { Image(systemName: "plus") }
            .help(AtlasL10n.Lightbox.zoomIn).accessibilityLabel(AtlasL10n.Lightbox.zoomIn).disabled(zoom == 8)
        }.buttonStyle(PaperButton(compact: true))
      } else {
        Label(AtlasL10n.Inbox.imageMissing, systemImage: "photo")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(16).frame(minWidth: 540, idealWidth: 760, minHeight: 380, idealHeight: 570)
    .background(AtlasPalette.paper)
    .foregroundStyle(AtlasPalette.ink)
    .onAppear { image = url.flatMap { NSImage(contentsOf: $0) } }
  }
}
