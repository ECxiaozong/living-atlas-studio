import AtlasCore
import SwiftUI

struct BoardPresentationHUD: View {
  static let bottomPadding: CGFloat = 14
  private static let noteHeight: CGFloat = 94
  private static let spacing: CGFloat = 8
  private static let controlHeight: CGFloat = 28

  static func bottomClearance(hasNote: Bool) -> CGFloat {
    bottomPadding + controlHeight + 8 + (hasNote ? noteHeight + spacing : 0)
  }

  static func framingInset(in size: CGSize, clearance: CGFloat) -> CGFloat {
    min(56, size.width / 6, max(0, size.height - clearance) / 6)
  }

  let tour: BoardTourPlayback
  let targetAvailable: Bool
  let selectionAvailable: Bool
  let laserActive: Bool
  let error: String?
  let step: (BoardTourPlayback.Direction) -> Void
  let select: (String) -> Void
  let showNotes: (Bool) -> Void
  let appendViewport: () -> Void
  let appendSelection: () -> Void
  let change: ((inout BoardTourRoute) -> Void) -> Bool
  let reset: () -> Void
  let toggleLaser: () -> Void
  let toggleFullScreen: () -> Void
  let close: () -> Void

  @ViewState private var showsRoute = false
  @ViewState private var showsNoteOptions = false

  var body: some View {
    VStack(spacing: Self.spacing) {
      if let note = tour.visibleNote {
        ViewThatFits(in: .vertical) {
          noteText(note).fixedSize(horizontal: false, vertical: true)
          ScrollView { noteText(note) }
        }
        .frame(maxWidth: 470, maxHeight: Self.noteHeight)
        .fixedSize(horizontal: false, vertical: true)
        .paperSheet(cornerRadius: 12, elevated: true)
        .accessibilityIdentifier("canvas.tour.speaker-note")
      }
      HStack(spacing: 3) {
        tourButton(AtlasL10n.Tour.previous, icon: "arrow.left") { step(.previous) }
          .disabled(!tour.canStep(.previous))
        Button { showsRoute.toggle() } label: {
          HStack(spacing: 7) {
            if let stop = tour.current {
              Text(AtlasL10n.Tour.position(tour.index + 1, tour.route.stops.count, stop.title))
                .monospacedDigit()
              if !targetAvailable {
                Image(systemName: "exclamationmark.circle").foregroundStyle(AtlasPalette.terracotta)
                  .accessibilityLabel(AtlasL10n.Tour.targetUnavailable)
                  .help(AtlasL10n.Tour.targetUnavailable)
              }
            } else {
              Text(AtlasL10n.Tour.empty)
            }
            Image(systemName: "chevron.up").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
          }
          .lineLimit(1)
          .frame(minHeight: Self.controlHeight)
        }
        .buttonStyle(AtlasChipButtonStyle())
        .help(tour.isTemporary ? AtlasL10n.Tour.temporaryRoute : AtlasL10n.Tour.route)
        .accessibilityIdentifier("canvas.tour.route")
        .popover(isPresented: $showsRoute, arrowEdge: .bottom) {
          BoardTourRouteEditor(route: tour.route, isTemporary: tour.isTemporary, selectedID: tour.current?.id, selectionAvailable: selectionAvailable,
            error: error, select: { id in showsRoute = false; select(id) },
            appendViewport: appendViewport, appendSelection: appendSelection, change: change,
            reset: tour.isTemporary ? nil : reset)
        }
        tourButton(AtlasL10n.Tour.next, icon: "arrow.right") { step(.next) }
          .disabled(!tour.canStep(.next))
        tourButton(AtlasL10n.Tour.speakerNote, icon: "text.bubble", emphasized: tour.visibleNote != nil) {
          showsNoteOptions.toggle()
        }
        .disabled(tour.current == nil)
        .popover(isPresented: $showsNoteOptions, arrowEdge: .bottom) {
          if let stop = tour.current {
            VStack(alignment: .leading, spacing: 12) {
              Toggle(AtlasL10n.Tour.showNotes, isOn: Binding(get: { tour.notesShown }, set: showNotes))
                .toggleStyle(.switch)
                .tint(AtlasPalette.blueInk)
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
        tourButton(AtlasL10n.Craft.laserCommand, icon: "laser.burst", emphasized: laserActive, action: toggleLaser)
        tourButton(AtlasL10n.Review.投屏演示, icon: "arrow.up.left.and.arrow.down.right", action: toggleFullScreen)
        tourButton(AtlasL10n.Tour.exit, icon: "xmark", help: AtlasL10n.Tour.exitShortcut, action: close)
      }
      .atlasFloatingBar()
      .frame(maxWidth: 560)
    }
    .padding(.horizontal, 12)
    .padding(.bottom, Self.bottomPadding)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("canvas.tour.hud")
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

private struct BoardTourRouteEditor: View {
  let route: BoardTourRoute
  let isTemporary: Bool
  let selectedID: String?
  let selectionAvailable: Bool
  let error: String?
  let select: (String) -> Void
  let appendViewport: () -> Void
  let appendSelection: () -> Void
  let change: ((inout BoardTourRoute) -> Void) -> Bool
  let reset: (() -> Void)?

  @ViewState private var editing: BoardTourStop?
  @ViewState private var confirmsReset = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let editing {
        BoardTourStopEditor(stop: editing, error: error, cancel: { self.editing = nil }) { stop in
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
        if let reset {
          Button(AtlasL10n.Tour.reset) { confirmsReset = true }
            .buttonStyle(AtlasChipButtonStyle())
            .confirmationDialog(AtlasL10n.Tour.confirmReset, isPresented: $confirmsReset, titleVisibility: .visible) {
              Button(AtlasL10n.Tour.reset, role: .destructive, action: reset)
              Button(AtlasL10n.Center.cancel, role: .cancel) {}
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

private struct BoardTourStopEditor: View {
  let stop: BoardTourStop
  let error: String?
  let cancel: () -> Void
  let save: (BoardTourStop) -> Void

  @ViewState private var title = ""
  @ViewState private var note = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(AtlasL10n.Tour.stopTitle).font(.caption).foregroundStyle(AtlasPalette.umber)
      TextField(AtlasL10n.Tour.stopTitle, text: $title)
        .textFieldStyle(.plain)
        .foregroundStyle(AtlasPalette.ink)
        .padding(7)
        .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
      Text(AtlasL10n.Tour.speakerNote).font(.caption).foregroundStyle(AtlasPalette.umber)
      TextEditor(text: $note)
        .font(.system(size: 13))
        .foregroundStyle(AtlasPalette.ink)
        .scrollContentBackground(.hidden)
        .padding(4)
        .frame(height: 88)
        .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(AtlasL10n.Tour.speakerNote)
      if let error { tourErrorText(error) }
      HStack {
        Spacer()
        Button(AtlasL10n.Center.cancel, action: cancel).buttonStyle(AtlasChipButtonStyle())
        Button(AtlasL10n.Center.save) {
          var edited = stop
          edited.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
          edited.speakerNote = note
          save(edited)
        }
        .buttonStyle(AtlasChipButtonStyle(emphasized: true))
        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.top, 4)
    }
    .onAppear { title = stop.title; note = stop.speakerNote }
  }
}

private func tourButton(_ title: String, icon: String, emphasized: Bool = false, help: String? = nil,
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
