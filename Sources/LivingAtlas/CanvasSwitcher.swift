import AtlasCore
import SwiftUI

enum CanvasEditorRequest: Identifiable {
  case create, rename(AtlasCanvasView), delete(AtlasCanvasView)
  var id: String {
    switch self {
    case .create: "create"
    case .rename(let view): "rename." + view.id
    case .delete(let view): "delete." + view.id
    }
  }
  var label: String {
    switch self {
    case .create: AtlasL10n.Boards.create
    case .rename: AtlasL10n.Boards.rename
    case .delete: AtlasL10n.Boards.delete
    }
  }
}

struct CanvasSwitcher: View {
  @ObservedObject var session: Session
  let active: String

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 2) {
        ForEach(session.canvasViews) { board in tab(board) }
        add
      }.fixedSize()
      HStack(spacing: 3) {
        ScrollView(.horizontal) {
          HStack(spacing: 2) { ForEach(session.canvasViews) { board in tab(board) } }
        }.scrollIndicators(.hidden)
        add
      }
    }
    .padding(3).frame(height: 32)
    .background(AtlasPalette.paperHeader.opacity(0.93), in: Capsule(style: .circular))
    .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.46), lineWidth: 0.7) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("canvas-switcher")
  }

  private var add: some View {
    Button { session.canvasEditor = .create } label: {
      Image(systemName: "plus").frame(width: 26, height: 24)
    }.buttonStyle(.plain).accessibilityLabel(AtlasL10n.Boards.create)
  }

  private func tab(_ board: AtlasCanvasView) -> some View {
    Button {
      if board.id != active { session.perform { try session.switchCanvas(board.id) } }
    } label: {
      Text(board.title).font(AtlasTypeface.reading.font(13)).lineLimit(1)
        .padding(.horizontal, 10).frame(height: 25).frame(maxWidth: 160, alignment: .center).fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(board.id == active ? AtlasPalette.blueInk : AtlasPalette.umber)
        .background(board.id == active ? AtlasPalette.blueInk.opacity(0.08) : .clear, in: Capsule(style: .circular))
        .overlay { if board.id == active { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.56), lineWidth: 0.8) } }
        .contentShape(Capsule(style: .circular))
    }.buttonStyle(.plain).accessibilityAddTraits(board.id == active ? .isSelected : [])
      .contextMenu {
        Button(AtlasL10n.Boards.rename) { session.canvasEditor = .rename(board) }
        Button(AtlasL10n.Boards.delete, role: .destructive) { session.canvasEditor = .delete(board) }
          .disabled(board.isDefault)
      }
  }
}

struct CanvasEditorSheet: View {
  @ObservedObject var session: Session
  let request: CanvasEditorRequest
  @ViewState private var title = ""
  @ViewState private var problem = ""
  @ViewState private var blackboard = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(request.label).font(AtlasTypeface.reading.font(20))
      if case .delete(let board) = request {
        Text(board.title).font(.headline)
        Text(AtlasL10n.Boards.keep)
      } else {
        if case .create = request, session.lectureStudioPlugin != nil {
          Toggle(AtlasL10n.Blackboard.mode, isOn: $blackboard)
        }
        TextField(AtlasL10n.Boards.title, text: $title)
          .textFieldStyle(.plain)
          .padding(.horizontal, 10).padding(.vertical, 8)
          .modifier(AtlasInputWell())
          .onSubmit(save)
      }
      if !problem.isEmpty { Text(problem).foregroundStyle(AtlasPalette.terracotta) }
      HStack {
        Spacer()
        Button(AtlasL10n.Navigation.取消) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(request.label, action: save).keyboardShortcut(.defaultAction)
      }.buttonStyle(AtlasChipButtonStyle())
    }.padding(22).frame(width: 330).background(AtlasPalette.paper)
      .onAppear { if case .rename(let board) = request { title = board.title } }
  }

  private func save() {
    guard let store = session.store else { return }
    do {
      switch request {
      case .create:
        let new = try store.createCanvasView(title: title.isEmpty ? AtlasL10n.Boards.untitled : title, blackboardMode: blackboard)
        try session.switchCanvas(new.id)
      case .rename(let board):
        try store.renameCanvasView(id: board.id, title: title)
      case .delete(let board):
        if board.id == store.canvasID { try session.canvasQuestionBuffer.flush() }
        try store.deleteCanvasView(id: board.id)
        if board.id == store.canvasID { try session.switchCanvas(try store.activeCanvasID()) }
      }
      session.canvasViews = try store.canvasViews()
      dismiss()
    } catch { problem = error.localizedDescription }
  }
}
