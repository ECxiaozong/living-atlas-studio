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
  @ViewState private var dueByCanvas: [String: Int] = [:]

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
    .task(id: "\(session.store?.workspaceID ?? "")|\(active)|\(session.canvasViews.count)") {
      refreshDueCounts()
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLifecycleChanged)) { _ in
      refreshDueCounts()
    }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { _ in
      refreshDueCounts()
    }
  }

  static func dueCounts(for store: AtlasStore?) -> [String: Int] {
    guard let store, let due = try? store.dueRecallCards() else { return [:] }
    var counts: [String: Int] = [:]
    for card in due { counts[card.canvasID, default: 0] += 1 }
    return counts
  }

  private func refreshDueCounts() {
    dueByCanvas = Self.dueCounts(for: session.store)
  }

  private var add: some View {
    Button { session.canvasEditor = .create } label: {
      Image(systemName: "plus")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(AtlasPalette.umber)
        .frame(width: 26, height: 24)
        .contentShape(Circle())
    }.buttonStyle(.plain).accessibilityLabel(AtlasL10n.Boards.create)
  }

  private func tab(_ board: AtlasCanvasView) -> some View {
    let selected = board.id == active
    let due = dueByCanvas[board.id] ?? 0
    return Button {
      if !selected { session.perform { try session.switchCanvas(board.id) } }
    } label: {
      HStack(spacing: 5) {
        Text(board.title)
          .font(AtlasTypeface.reading.font(13).weight(selected ? .medium : .regular))
          .lineLimit(1)
        if due > 0 {
          Text(verbatim: "\(due)")
            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
            .foregroundStyle(AtlasPalette.linkGold)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(AtlasPalette.gold.opacity(0.18), in: Capsule(style: .circular))
            .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.65) }
        }
      }
      .padding(.horizontal, 10).frame(height: 25).frame(maxWidth: 190, alignment: .center).fixedSize(horizontal: true, vertical: false)
      .foregroundStyle(selected ? AtlasPalette.blueInk : AtlasPalette.umber)
      .background(selected ? AtlasPalette.blueInk.opacity(0.08) : .clear, in: Capsule(style: .circular))
      .overlay { if selected { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.56), lineWidth: 0.8) } }
      .contentShape(Capsule(style: .circular))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("canvas-switcher.tab." + board.id)
    .accessibilityValue(due > 0 ? "\(due)" : "")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .help(due > 0 ? "\(board.title) · \(AtlasL10n.Lens.due) (\(due))" : board.title)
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
  @FocusState private var titleFocused: Bool
  @Environment(\.dismiss) private var dismiss

  private var iconName: String {
    switch request {
    case .create: "plus.rectangle.on.rectangle"
    case .rename: "pencil.line"
    case .delete: "trash"
    }
  }

  private var isDestructive: Bool {
    if case .delete = request { return true }
    return false
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 32, icon: iconName)
        Text(request.label)
          .font(.system(size: 19, weight: .semibold, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
          .accessibilityAddTraits(.isHeader)
        Spacer()
      }
      PaperRule(opacity: 0.5)
      if case .delete(let board) = request {
        VStack(alignment: .leading, spacing: 6) {
          Text(board.title)
            .font(AtlasTypeface.reading.font(15).weight(.semibold))
            .foregroundStyle(AtlasPalette.ink)
          Text(AtlasL10n.Boards.keep)
            .font(.system(size: 12.5))
            .foregroundStyle(AtlasPalette.umber)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AtlasPalette.terracotta.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(AtlasPalette.terracotta.opacity(0.28), lineWidth: 0.8)
        }
      } else {
        TextField(AtlasL10n.Boards.title, text: $title)
          .textFieldStyle(.plain)
          .font(AtlasTypeface.reading.font(14))
          .padding(.horizontal, 11).padding(.vertical, 9)
          .modifier(AtlasInputWell(focused: titleFocused, border: (AtlasPalette.line.opacity(0.55), 0.8)))
          .focused($titleFocused)
          .accessibilityIdentifier("canvas.editor.title")
          .onSubmit(save)
        if case .create = request, session.lectureStudioPlugin != nil {
          Toggle(AtlasL10n.Blackboard.mode, isOn: $blackboard)
            .toggleStyle(AtlasSwitchStyle())
            .font(.system(size: 13))
            .foregroundStyle(AtlasPalette.ink)
        }
      }
      if !problem.isEmpty {
        Text(problem)
          .font(.system(size: 12))
          .foregroundStyle(AtlasPalette.terracotta)
          .fixedSize(horizontal: false, vertical: true)
      }
      PaperRule(opacity: 0.45)
      HStack(spacing: 8) {
        Spacer()
        Button(AtlasL10n.Navigation.取消) { dismiss() }
          .buttonStyle(PaperButton(compact: true))
          .keyboardShortcut(.cancelAction)
        if isDestructive {
          Button(request.label, action: save)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AtlasPalette.cream)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(AtlasPalette.terracotta, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("canvas.editor.confirm")
        } else {
          Button(request.label, action: save)
            .buttonStyle(PaperButton(primary: true, compact: true))
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("canvas.editor.confirm")
        }
      }
    }
    .padding(22)
    .frame(width: 392)
    .background(AtlasPalette.paper)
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
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("canvas.editor.sheet")
    .onAppear {
      if case .rename(let board) = request { title = board.title }
      if !isDestructive { titleFocused = true }
    }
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
