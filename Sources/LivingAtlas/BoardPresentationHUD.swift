import AtlasCore
import SwiftUI

extension BoardTourStop {
  func questionLabel(_ index: Int) -> String {
    AtlasL10n.Classroom.question(Int(railNumber(index)) ?? index + 1)
  }

  var catalogTitle: String {
    let safe = BlackboardHandout.studentFacingTitle(BoardInlineMarkdown.plainText(title))
    let concise = safe.replacing(#/^(?:第\s*[0-9]{1,3}\s*题|[Qq](?:uestion)?\s*[0-9]{1,3})(?=[\s·:：、—]|$)[\s·:：、—]*/#, with: "")
    return String(concise.prefix(48))
  }
}

private struct QuestionCatalog: View {
  let tour: BoardTourPlayback
  let taught: Set<String>
  let goBack: (() -> Void)?
  let select: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(AtlasL10n.Classroom.catalog).font(.headline).padding(.horizontal, 8)
      if let goBack {
        Button(action: goBack) {
          HStack {
            Label(AtlasL10n.Classroom.backToQuestion, systemImage: "arrow.uturn.backward")
            Spacer()
            Text("⌘[").foregroundStyle(.secondary)
          }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("blackboard.teachingBack")
        PaperRule()
      }
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(Array(tour.route.stops.enumerated()), id: \.element.id) { index, stop in
              let current = index == tour.index
              let covered = taught.contains(stop.id)
              let number = stop.questionLabel(index)
              let title = stop.catalogTitle
              Button { select(stop.id) } label: {
                HStack(spacing: 9) {
                  Circle().fill(covered ? AtlasPalette.sage : AtlasPalette.ink.opacity(0.13))
                    .frame(width: 6, height: 6).accessibilityHidden(true)
                  Text(number).monospacedDigit().fontWeight(.medium).fixedSize()
                  if !title.isEmpty { Text(title).foregroundStyle(.secondary).lineLimit(1) }
                  Spacer(minLength: 0)
                  if current { Image(systemName: "checkmark").font(.caption).accessibilityHidden(true) }
                }
                .padding(.horizontal, 9).frame(height: 32)
                .background(current ? AtlasPalette.gold.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain).id(stop.id)
              .accessibilityIdentifier("blackboard.problem." + stop.id)
              .accessibilityValue(covered ? AtlasL10n.Classroom.taught : "")
              .accessibilityAddTraits(current ? .isSelected : [])
            }
          }
        }
        .frame(width: 320, height: min(340, CGFloat(tour.route.stops.count) * 34))
        .onAppear { if let id = tour.current?.id { reader.scrollTo(id, anchor: .center) } }
      }
    }.padding(12).foregroundStyle(AtlasPalette.ink)
  }
}

struct BoardPresentationHUD: View {
  static let bottomPadding: CGFloat = 14
  private static let noteHeight: CGFloat = 94
  private static let spacing: CGFloat = 8
  private static let controlHeight: CGFloat = 28

  static func bottomClearance(hasNote: Bool) -> CGFloat {
    bottomPadding + controlHeight + 8 + (hasNote ? noteHeight + spacing : 0)
  }

  static func framingInset(in size: CGSize, clearance: CGFloat) -> CGFloat {
    min(68, size.width / 6, max(0, size.height - clearance) / 6)
  }

  let tour: BoardTourPlayback
  let blackboardMode: Bool
  let taughtStops: () -> Set<String>
  let targetAvailable: Bool
  let selectionAvailable: Bool
  let appendFrame: () -> Void
  let error: String?
  let step: (BoardTourPlayback.Direction) -> Void
  let select: (String) -> Void
  var goBack: (() -> Void)? = nil
  let showNotes: (Bool) -> Void
  var presenterOpen = false
  let appendViewport: () -> Void
  let appendSelection: () -> Void
  let change: ((inout BoardTourRoute) -> Void) -> Bool
  let reset: () -> Void
  let toggleFullScreen: () -> Void
  let close: () -> Void
  var toggleGrid: () -> Void = {}
  var popoverChanged: (Bool) -> Void = { _ in }

  @ViewState private var showsRoute = false
  @ViewState private var showsNoteOptions = false

  var body: some View {
    VStack(spacing: Self.spacing) {
      if !blackboardMode, !presenterOpen, let note = tour.visibleNote {
        ViewThatFits(in: .vertical) {
          noteText(note).fixedSize(horizontal: false, vertical: true)
          ScrollView { noteText(note) }
        }
        .frame(maxWidth: 470, maxHeight: Self.noteHeight)
        .fixedSize(horizontal: false, vertical: true)
        .paperSheet(cornerRadius: 12, elevated: true)
        .overlay {
          VStack(spacing: 0) {
            Rectangle()
              .fill(
                LinearGradient(
                  colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
                  startPoint: .leading, endPoint: .trailing
                )
              )
              .frame(height: 1.5)
            Spacer(minLength: 0)
          }
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .allowsHitTesting(false)
        }
        .accessibilityIdentifier("canvas.tour.speaker-note")
      }
      HStack(spacing: 3) {
        tourButton(AtlasL10n.Tour.previous, icon: "arrow.left") { step(.previous) }
          .disabled(!tour.canStep(.previous))
        Button { showsRoute.toggle() } label: {
          HStack(spacing: 7) {
            if let stop = tour.current {
              if blackboardMode {
                Text(stop.questionLabel(tour.index) + " (\(tour.index + 1)/\(tour.route.stops.count))")
                  .font(.callout.weight(.medium)).monospacedDigit()
              } else {
                Text(AtlasL10n.Tour.position(tour.index + 1, tour.route.stops.count, stop.title))
                  .monospacedDigit()
              }
              if !targetAvailable {
                Image(systemName: "exclamationmark.circle").foregroundStyle(AtlasPalette.terracotta)
                  .accessibilityLabel(AtlasL10n.Tour.targetUnavailable)
                  .help(AtlasL10n.Tour.targetUnavailable)
              }
            } else {
              Text(AtlasL10n.Tour.empty)
            }
            Image(systemName: showsRoute ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
          }
          .lineLimit(1)
          .truncationMode(.tail)
          .minimumScaleFactor(0.82)
          .frame(width: blackboardMode ? nil : 220, height: Self.controlHeight)
          .frame(maxWidth: blackboardMode ? .infinity : nil)
          .contentShape(Rectangle())
        }
        .buttonStyle(AtlasChipButtonStyle(horizontalPadding: blackboardMode ? 2 : 8))
        .help(blackboardMode ? AtlasL10n.Classroom.catalog : (tour.isTemporary ? AtlasL10n.Tour.temporaryRoute : AtlasL10n.Tour.route))
        .accessibilityIdentifier("canvas.tour.route")
        .popover(isPresented: $showsRoute, arrowEdge: .bottom) {
          if blackboardMode {
            QuestionCatalog(tour: tour, taught: taughtStops(), goBack: goBack.map { back in
              { showsRoute = false; back() }
            }) { id in
              showsRoute = false
              select(id)
            }
          } else {
            BoardTourRouteEditor(route: tour.route, isTemporary: tour.isTemporary, selectedID: tour.current?.id, selectionAvailable: selectionAvailable,
              presenterOpen: presenterOpen, error: error, select: { id in showsRoute = false; select(id) },
              appendFrame: appendFrame, appendViewport: appendViewport, appendSelection: appendSelection, change: change,
              reset: tour.isTemporary ? nil : reset)
          }
        }
        tourButton(AtlasL10n.Tour.next, icon: "arrow.right") { step(.next) }
          .disabled(!tour.canStep(.next))
        if !blackboardMode {
          tourButton(AtlasL10n.Exploration.grid, icon: "square.grid.2x2", help: AtlasL10n.Exploration.gridHelp,
                     action: toggleGrid)
            .accessibilityIdentifier("canvas.tour.gridToggle")
          tourButton(AtlasL10n.Tour.speakerNote, icon: "text.bubble", emphasized: tour.visibleNote != nil) {
            showsNoteOptions.toggle()
          }
          .disabled(tour.current == nil || presenterOpen)
          .onChange(of: presenterOpen) { _, open in if open { showsNoteOptions = false } }
          .popover(isPresented: $showsNoteOptions, arrowEdge: .bottom) {
            if !presenterOpen, let stop = tour.current {
              VStack(alignment: .leading, spacing: 12) {
                Toggle(AtlasL10n.Tour.showNotes, isOn: Binding(get: { tour.notesShown }, set: showNotes))
                  .toggleStyle(AtlasSwitchStyle())
                PaperRule()
                BoardTourStopEditor(stop: stop, error: error, cancel: { showsNoteOptions = false }) { edited in
                  if change({ $0.edit(edited) }) { showsNoteOptions = false }
                }
                .id(stop.id)
              }
              .padding(14)
              .frame(width: 350)
              .background(AtlasPalette.paper)
              .foregroundStyle(AtlasPalette.ink)
            }
          }
          tourButton(AtlasL10n.Review.投屏演示, icon: "arrow.up.left.and.arrow.down.right", action: toggleFullScreen)
          tourButton(AtlasL10n.Tour.exit, icon: "xmark", help: AtlasL10n.Tour.exitShortcut, action: close)
        }
      }
      .atlasFloatingBar()
      .overlay {
        VStack(spacing: 0) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.5)
          Spacer(minLength: 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .allowsHitTesting(false)
      }
      .overlay(alignment: .bottom) {
        if !tour.route.stops.isEmpty {
          let progress = CGFloat(tour.index + 1) / CGFloat(max(1, tour.route.stops.count))
          GeometryReader { geo in
            ZStack(alignment: .leading) {
              Capsule(style: .circular).fill(AtlasPalette.line.opacity(0.22))
              Capsule(style: .circular).fill(AtlasPalette.gold.opacity(0.85))
                .frame(width: max(8, geo.size.width * min(1, max(0, progress))))
            }
          }
          .frame(height: 2)
          .padding(.horizontal, 14)
          .padding(.bottom, 1.5)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
      .frame(width: blackboardMode ? 220 : nil)
      .frame(maxWidth: 560)
    }
    .padding(.horizontal, 12)
    .padding(.bottom, Self.bottomPadding)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("canvas.tour.hud")
    .onChange(of: showsRoute || showsNoteOptions) { _, open in popoverChanged(open) }
    .onDisappear { popoverChanged(false) }
  }

  private func noteText(_ note: String) -> some View {
    Text(note)
      .font(AtlasTypeface.reading.font(14))
      .foregroundStyle(AtlasPalette.ink)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 15)
      .padding(.vertical, 9)
  }
}

struct BoardTourRouteEditor: View {
  let route: BoardTourRoute
  let isTemporary: Bool
  let selectedID: String?
  let selectionAvailable: Bool
  let presenterOpen: Bool
  let error: String?
  let select: (String) -> Void
  let appendFrame: () -> Void
  let appendViewport: () -> Void
  let appendSelection: () -> Void
  let change: ((inout BoardTourRoute) -> Void) -> Bool
  let reset: (() -> Void)?

  @ViewState private var editing: BoardTourStop?
  @ViewState private var confirmsReset = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let editing {
        BoardTourStopEditor(stop: editing, hideSpeakerNote: presenterOpen, error: error, cancel: { self.editing = nil }) { stop in
          if change({ $0.edit(stop) }) { self.editing = nil }
        }
        .id(editing.id)
      } else {
        Text(isTemporary ? AtlasL10n.Tour.temporaryRoute : AtlasL10n.Tour.route)
          .font(AtlasTypeface.reading.font(16).weight(.medium))
        if !route.stops.isEmpty {
          ScrollView {
            LazyVStack(spacing: 3) {
              ForEach(Array(route.stops.enumerated()), id: \.element.id) { index, stop in
                stopRow(stop, index: index)
              }
            }
          }
          .frame(height: CGFloat(min(route.stops.count, 6)) * 32)
          PaperRule()
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 4) { addViewportButton; addSelectionButton }
          VStack(alignment: .leading, spacing: 4) { addViewportButton; addSelectionButton }
        }
        HStack {
          Button(action: appendFrame) { Label(AtlasL10n.Lecture.frame, systemImage: "rectangle.dashed") }
            .buttonStyle(AtlasChipButtonStyle())
          Toggle(AtlasL10n.Lecture.spotlight, isOn: Binding(get: { route.spotlight }, set: { enabled in
            _ = change { $0.spotlight = enabled }
          })).toggleStyle(AtlasSwitchStyle())
        }
        if let reset {
          Button(AtlasL10n.Tour.reset) { confirmsReset = true }
            .buttonStyle(AtlasChipButtonStyle())
            .confirmationDialog(AtlasL10n.Tour.confirmReset, isPresented: $confirmsReset, titleVisibility: .visible) {
              Button(AtlasL10n.Tour.reset, role: .destructive, action: reset)
              Button(AtlasL10n.Common.cancel, role: .cancel) {}
            } message: {
              Text(AtlasL10n.Tour.resetMessage)
            }
        }
        if let error { tourErrorText(error) }
      }
    }
    .padding(14)
    .frame(width: 370)
    .foregroundStyle(AtlasPalette.ink)
    .background(AtlasPalette.paper)
  }

  private var addViewportButton: some View {
    Button(action: appendViewport) { Label(AtlasL10n.Tour.addViewport, systemImage: "viewfinder") }
      .buttonStyle(AtlasChipButtonStyle())
      .fixedSize()
  }

  private var addSelectionButton: some View {
    Button(action: appendSelection) { Label(AtlasL10n.Tour.addSelection, systemImage: "plus") }
      .buttonStyle(AtlasChipButtonStyle())
      .fixedSize()
      .disabled(!selectionAvailable)
  }

  private func stopRow(_ stop: BoardTourStop, index: Int) -> some View {
    let selected = selectedID == stop.id
    return HStack(spacing: 2) {
      Button { select(stop.id) } label: {
        Text(stop.title).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: selected))
      .accessibilityAddTraits(selected ? .isSelected : [])
      tourButton(AtlasL10n.Tour.moveUp, icon: "arrow.up") { _ = change { $0.move(stop.id, .previous) } }
        .disabled(index == 0)
      tourButton(AtlasL10n.Tour.moveDown, icon: "arrow.down") { _ = change { $0.move(stop.id, .next) } }
        .disabled(index == route.stops.count - 1)
      tourButton(AtlasL10n.Tour.editStop, icon: "pencil") { editing = stop }
      tourButton(AtlasL10n.Tour.deleteStop, icon: "trash") { _ = change { $0.remove(stop.id) } }
    }
  }
}

struct BoardTourStopEditor: View {
  static func edited(_ stop: BoardTourStop, title: String, note: String, curtain: Bool, summary: String,
                     hideSpeakerNote: Bool = false) -> BoardTourStop {
    var edited = stop
    edited.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !hideSpeakerNote { edited.speakerNote = note }
    edited.curtain = curtain
    let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
    edited.curtainSummary = trimmed.isEmpty ? nil : trimmed
    return edited
  }

  let stop: BoardTourStop
  var hideSpeakerNote = false
  let error: String?
  let cancel: () -> Void
  let save: (BoardTourStop) -> Void

  @ViewState private var title = ""
  @ViewState private var note = ""
  @ViewState private var curtain = false
  @ViewState private var summary = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(AtlasL10n.Tour.stopTitle).font(.caption).foregroundStyle(AtlasPalette.umber)
      TextField(AtlasL10n.Tour.stopTitle, text: $title)
        .textFieldStyle(.plain)
        .foregroundStyle(AtlasPalette.ink)
        .padding(7)
        .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
      Toggle(AtlasL10n.Lecture.curtain, isOn: $curtain).toggleStyle(AtlasCheckRow())
      Text(AtlasL10n.Classroom.answer).font(.caption).foregroundStyle(AtlasPalette.umber)
      TextField(AtlasL10n.Classroom.answerHint, text: $summary)
        .textFieldStyle(.plain).padding(7)
        .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(AtlasL10n.Classroom.answer).accessibilityIdentifier("canvas.tour.curtain-summary")
      if !curtain && !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        Text(AtlasL10n.Classroom.answerWarning).font(.caption).foregroundStyle(AtlasPalette.terracotta)
      }
      if !hideSpeakerNote {
        Text(AtlasL10n.Tour.speakerNote).font(.caption).foregroundStyle(AtlasPalette.umber)
        TextEditor(text: $note)
          .font(.system(size: 13))
          .foregroundStyle(AtlasPalette.ink)
          .scrollContentBackground(.hidden)
          .padding(4)
          .frame(height: 88)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
          .accessibilityLabel(AtlasL10n.Tour.speakerNote)
      }
      if let error { tourErrorText(error) }
      HStack {
        Spacer()
        Button(AtlasL10n.Common.cancel, action: cancel).buttonStyle(AtlasChipButtonStyle())
        Button(AtlasL10n.Common.save) {
          save(Self.edited(stop, title: title, note: note, curtain: curtain, summary: summary,
                           hideSpeakerNote: hideSpeakerNote))
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: true))
        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.top, 4)
    }
    .onAppear {
      title = stop.title
      note = stop.speakerNote
      curtain = stop.curtain
      summary = stop.curtainSummary ?? ""
    }
  }
}

func tourButton(_ title: String, icon: String, emphasized: Bool = false, help: String? = nil,
                        action: @escaping () -> Void) -> some View {
  Button(action: action) {
    Image(systemName: icon).frame(width: 20, height: 28)
  }
  .buttonStyle(AtlasChipButtonStyle(emphasized: emphasized, horizontalPadding: 4))
  .help(help ?? title)
  .accessibilityLabel(title)
}

private func tourErrorText(_ error: String) -> some View {
  Text(error).font(.caption).foregroundStyle(AtlasPalette.terracotta)
}

struct LectureRemote {
  let step: (BoardTourPlayback.Direction) -> Void
  let select: (String) -> Void
  let reveal, spotlight: () -> Void
  let tool: (CanvasSketchTool) -> Void
  let clear, save: () -> Void
  var clearCurrent: (() -> Void)?
  var canClearCurrent = false
  var pen: (Int) -> Void = { _ in }
  var journal: StudentJournal? = nil
}

struct LectureClearButton: View {
  let remote: LectureRemote

  var body: some View {
    if let clearCurrent = remote.clearCurrent {
      Menu {
        Button(AtlasL10n.Classroom.clearOne, action: clearCurrent).disabled(!remote.canClearCurrent)
        Button(AtlasL10n.Classroom.clearAll, action: remote.clear)
      } label: {
        Image(systemName: "trash").frame(width: 28, height: 28)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(AtlasL10n.Lecture.clear).accessibilityLabel(AtlasL10n.Lecture.clear)
    } else {
      tourButton(AtlasL10n.Lecture.clear, icon: "trash", action: remote.clear)
    }
  }
}

struct LectureToolbar: View {
  let playback: BoardTourPlayback
  let tool: CanvasSketchTool
  let remote: LectureRemote
  let penControls: SketchPenControls
  let hasInk, detached: Bool
  let selection: CanvasSketchSelection
  let duplicate: () -> Void
  let togglePanel: () -> Void

  var body: some View {
    HStack(spacing: 2) {
      ForEach(CanvasSketchTool.allCases) { item in
        tourButton(item.label, icon: item.symbol, emphasized: item == tool,
          help: "\(item.label) (\(item.shortcutLabel))") { remote.tool(item) }
      }
      Divider().frame(height: 16)
      if tool == .select { SketchDuplicateButton(selection: selection, action: duplicate) }
      penControls
      Divider().frame(height: 16)
      LectureClearButton(remote: remote).disabled(!hasInk)
      tourButton(AtlasL10n.Lecture.save, icon: "square.and.arrow.down", action: remote.save).disabled(!hasInk)
      Divider().frame(height: 16)
      if playback.covered {
        tourButton(AtlasL10n.Lecture.reveal, icon: "eye", help: AtlasL10n.Lecture.reveal + " (U)", action: remote.reveal)
      }
      tourButton(AtlasL10n.Lecture.spotlight, icon: "circle.lefthalf.filled", emphasized: playback.spotlight, action: remote.spotlight)
      tourButton(AtlasL10n.Lecture.prompter, icon: "macwindow", emphasized: detached,
        help: AtlasL10n.Lecture.prompter + " (⌥⌘T)", action: togglePanel)
    }.atlasFloatingBar().accessibilityIdentifier("canvas.lecture.tools")
  }
}

struct BoardPresentationGridOverlay: View {
  let tour: BoardTourPlayback
  let focus, columns: Int
  let preview: (BoardTourStop) -> String
  let close: () -> Void
  let select: (String) -> Void

  private func icon(_ stop: BoardTourStop) -> String {
    switch stop.targetKind {
    case .region: "rectangle.3.group"
    case .card: "rectangle.portrait"
    case .viewport: "viewfinder"
    }
  }

  var body: some View {
    VStack(spacing: 20) {
      HStack(spacing: 12) {
        AtlasCompassEmblem(size: 32, icon: "square.grid.2x2")
        Text(AtlasL10n.Exploration.slides)
          .font(.system(size: 20, weight: .semibold, design: .serif))
          .foregroundStyle(Color.white.opacity(0.95))
        Text(tour.route.stops.count.formatted())
          .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
          .foregroundStyle(AtlasPalette.gold)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .background(AtlasPalette.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 99, style: .continuous)
              .strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.8)
          }
        Spacer()
        Text("Esc")
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(Color.white.opacity(0.70))
          .padding(.horizontal, 7)
          .padding(.vertical, 3)
          .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
          }
        Button(action: close) {
          Image(systemName: "xmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.85))
            .frame(width: 30, height: 30)
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay { Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AtlasL10n.Canvas.关闭)
      }
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.05), AtlasPalette.gold.opacity(0.45), AtlasPalette.gold.opacity(0.05)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1)
      ScrollViewReader { reader in
        ScrollView {
          LazyVGrid(columns: Array(repeating: .init(.flexible(), spacing: 16), count: columns), spacing: 16) {
            ForEach(Array(tour.route.stops.enumerated()), id: \.element.id) { index, stop in
              slideCard(index: index, stop: stop)
            }
          }
          .padding(4)
        }.onChange(of: focus, initial: true) { _, index in
          if tour.route.stops.indices.contains(index) { reader.scrollTo(tour.route.stops[index].id, anchor: .center) }
        }
      }
    }
    .padding(30).foregroundStyle(.white)
    .background(Color(red: 0.06, green: 0.08, blue: 0.10).opacity(0.82))
    .background(.ultraThinMaterial)
    .contentShape(Rectangle())
    .accessibilityElement(children: .contain).accessibilityIdentifier("canvas.tour.grid")
  }

  private func slideCard(index: Int, stop: BoardTourStop) -> some View {
    let current = index == focus
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
    let fillColor = current
      ? Color(red: 0.16, green: 0.18, blue: 0.22).opacity(0.96)
      : Color(red: 0.11, green: 0.13, blue: 0.16).opacity(0.86)
    let borderColor = current ? AtlasPalette.gold.opacity(0.85) : Color.white.opacity(0.14)
    let shadowColor = current ? AtlasPalette.gold.opacity(0.18) : Color.black.opacity(0.25)
    return Button { select(stop.id) } label: {
      VStack(alignment: .leading, spacing: 9) {
        HStack(alignment: .firstTextBaseline) {
          Text(String(format: "%02d", index + 1))
            .font(.system(size: 16, weight: .semibold, design: .serif)).monospacedDigit()
          Spacer()
          Image(systemName: icon(stop))
            .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(current ? AtlasPalette.gold : Color.white.opacity(0.62))
        Text(stop.title)
          .font(.system(size: 15, weight: .semibold, design: .serif))
          .foregroundStyle(Color.white.opacity(0.95))
          .lineLimit(2)
        Text(preview(stop))
          .font(.callout)
          .foregroundStyle(Color.white.opacity(0.68))
          .lineLimit(2)
        Spacer(minLength: 0)
      }
      .padding(16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 158)
      .background(fillColor, in: shape)
      .overlay(alignment: .top) {
        if current {
          Rectangle().fill(AtlasPalette.gold).frame(height: 2.5)
        }
      }
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(borderColor, lineWidth: current ? 1.5 : 0.85)
      }
      .shadow(color: shadowColor, radius: current ? 14 : 6, y: 4)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .id(stop.id)
    .accessibilityAddTraits(current ? .isSelected : [])
    .accessibilityIdentifier("canvas.tour.grid.stop." + stop.id)
  }
}
