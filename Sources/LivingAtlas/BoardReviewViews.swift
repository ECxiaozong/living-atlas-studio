import AppKit
import AtlasCore
import SwiftUI

extension BoardReviewMark.Kind {
  var reviewInk: Color {
    switch self {
    case .question: BoardTag.Color.ochre.ink
    case .risk: AtlasPalette.terracotta
    case .todo: AtlasPalette.blueInk
    case .approved: AtlasPalette.sage
    }
  }
}

enum ReviewFilter: String, CaseIterable {
  case pending = "待处理", all = "全部", resolved = "已解决"
  var label: String {
    switch self {
    case .pending: AtlasL10n.Review.待处理
    case .all: AtlasL10n.Review.全部
    case .resolved: AtlasL10n.Review.已解决
    }
  }

  func matches(_ mark: BoardReviewMark) -> Bool {
    self == .all || (self == .resolved) == mark.resolved
  }
}

struct BoardReviewBadge: View {
  let marks: [BoardReviewMark]
  let open: () -> Void

  var body: some View {
    let kind = marks.contains { $0.kind == .risk } ? .risk : marks.last?.kind ?? .question
    Button(action: open) {
      HStack(spacing: 3) {
        Image(systemName: "pin.fill").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(21))
        Text("? \(marks.count)").font(.system(size: 10, weight: .semibold, design: .monospaced))
      }
      .foregroundStyle(kind.reviewInk)
      .padding(.horizontal, 6).frame(height: 18)
      .background(AtlasPalette.paper, in: Capsule(style: .circular))
      .overlay { Capsule(style: .circular).strokeBorder(kind.reviewInk.opacity(0.38), lineWidth: 0.7) }
      .shadow(color: kind.reviewInk.opacity(0.12), radius: 3, y: 1)
    }
    .buttonStyle(.plain)
    .fixedSize()
    .accessibilityLabel(AtlasL10n.Review.条待处理疑问("\(marks.count)"))
    .help(AtlasL10n.Review.查看这张卡片的疑问)
  }
}

struct ReviewEditor: NSViewRepresentable {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let placeholder, identifier: String
  let initial: String
  let submit: (String) -> Void
  let cancel: () -> Void
  var blur: ((String) -> Void)? = nil

  final class Field: AtlasTypingTextView, NSTextViewDelegate {
    var placeholder = ""
    var submit: ((String) -> Void)?
    var cancel: (() -> Void)?
    var blur: ((String) -> Void)?
    var finished = false

    override func draw(_ dirtyRect: NSRect) {
      super.draw(dirtyRect)
      guard string.isEmpty, !hasMarkedText() else { return }
      (placeholder as NSString).draw(
        in: bounds.insetBy(dx: 11, dy: 7),
        withAttributes: [.font: AtlasTypeface.reading.native(13),
          .foregroundColor: NSColor(AtlasPalette.umber).withAlphaComponent(0.72)])
    }

    override func keyDown(with event: NSEvent) {
      guard !hasMarkedText() else { super.keyDown(with: event); return }
      if (event.keyCode == 36 || event.keyCode == 76),
        event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
        submit?(string)
      } else if event.keyCode == 53 {
        finished = true
        cancel?()
      } else {
        super.keyDown(with: event)
      }
    }

    func textDidChange(_ notification: Notification) { needsDisplay = true }

    override func resignFirstResponder() -> Bool {
      let accepted = super.resignFirstResponder()
      if accepted, !finished, let blur {
        let value = string
        DispatchQueue.main.async { [weak self] in
          if let self, self.finished || self.window?.firstResponder === self { return }
          blur(value)
        }
      }
      return accepted
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.finished else { return }
        self.window?.makeFirstResponder(self)
      }
    }
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    let field = Field()
    field.isRichText = false
    field.drawsBackground = false
    field.allowsUndo = true
    field.isAutomaticQuoteSubstitutionEnabled = false
    field.isAutomaticDashSubstitutionEnabled = false
    field.isVerticallyResizable = true
    field.autoresizingMask = [.width]
    field.textContainer?.widthTracksTextView = true
    field.font = AtlasTypeface.reading.native(14)
    field.textColor = NSColor(AtlasPalette.ink)
    field.insertionPointColor = field.textColor
    field.textContainerInset = CGSize(width: 6, height: 7)
    field.delegate = field
    field.placeholder = placeholder
    field.string = initial
    field.setSelectedRange(NSRange(location: initial.utf16.count, length: 0))
    field.setAccessibilityLabel(placeholder)
    field.setAccessibilityIdentifier(identifier)
    scroll.documentView = field
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let field = scroll.documentView as? Field else { return }
    field.smoothTyping = !reduceMotion
    field.submit = submit
    field.cancel = cancel
    field.blur = blur
  }
}

struct ReviewBubble: View {
  enum Mode: Equatable {
    case list, add, edit(BoardReviewMark), resolve(BoardReviewMark)
  }

  let title: String
  let marks: [BoardReviewMark]
  let mode: Mode
  let selected: String?
  let change: (Mode) -> Void
  let save: (BoardReviewMark.Kind, String) -> Void
  let resolve: (BoardReviewMark, String?) -> Void
  let reopen: (BoardReviewMark) -> Void
  let remove: (BoardReviewMark) -> Void
  let ask: (BoardReviewMark) -> Void
  let close: () -> Void
  let error: String?
  let cancelInput: () -> Void
  let widgetLocation: (BoardReviewMark) -> (() -> Void)?

  @ViewState private var kind = BoardReviewMark.Kind.question

  init(title: String, marks: [BoardReviewMark], mode: Mode, selected: String?, change: @escaping (Mode) -> Void,
       save: @escaping (BoardReviewMark.Kind, String) -> Void, resolve: @escaping (BoardReviewMark, String?) -> Void,
       reopen: @escaping (BoardReviewMark) -> Void, remove: @escaping (BoardReviewMark) -> Void,
       ask: @escaping (BoardReviewMark) -> Void, close: @escaping () -> Void, error: String?,
       cancelInput: @escaping () -> Void, widgetLocation: @escaping (BoardReviewMark) -> (() -> Void)? = { _ in nil }) {
    self.title = title; self.marks = marks; self.mode = mode; self.selected = selected; self.change = change
    self.save = save; self.resolve = resolve; self.reopen = reopen; self.remove = remove; self.ask = ask
    self.close = close; self.error = error; self.cancelInput = cancelInput; self.widgetLocation = widgetLocation
    if case .edit(let mark) = mode { _kind = ViewState(initialValue: mark.kind) }
  }

  private var editingNote: Bool {
    switch mode { case .add, .edit: true; default: false }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 7) {
        Image(systemName: "pin.fill").font(.system(size: 11, weight: .semibold))
          .foregroundStyle(AtlasPalette.terracotta)
        Text(title).font(AtlasTypeface.reading.font(15).weight(.semibold)).lineLimit(1)
        Spacer(minLength: 4)
        Button(action: close) { Image(systemName: "xmark") }
          .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Review.关闭疑问)
      }
      if editingNote {
        HStack(spacing: 5) {
          ForEach(BoardReviewMark.Kind.allCases, id: \.self) { option in
            Button { kind = option } label: {
              Text(option.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(option.reviewInk)
                .padding(.horizontal, 8).frame(height: 22)
                .background(option.reviewInk.opacity(kind == option ? 0.16 : 0.05), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(option.reviewInk.opacity(kind == option ? 0.62 : 0.18), lineWidth: 0.8) }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(kind == option ? .isSelected : [])
          }
        }
        let existing = { if case .edit(let mark) = mode { return mark.note }; return "" }()
        ReviewEditor(placeholder: AtlasL10n.Review.记下这个点的疑问或待确认事项, identifier: "board.review.input",
          initial: existing, submit: { save(kind, $0) }, cancel: cancelInput)
          .frame(height: 64).modifier(AtlasInputWell())
        Text(AtlasL10n.Review.保存).font(.system(size: 10, design: .monospaced)).foregroundStyle(AtlasPalette.umber)
      } else if case .resolve(let mark) = mode {
        Text(mark.note).font(AtlasTypeface.reading.font(13)).lineLimit(3)
        ReviewEditor(placeholder: AtlasL10n.Review.写一句结论, identifier: "board.review.resolution",
          initial: mark.resolution ?? "", submit: { resolve(mark, $0) }, cancel: { change(.list) })
          .frame(height: 58).modifier(AtlasInputWell())
        HStack {
          Text(AtlasL10n.Review.标为已解决).font(.system(size: 10)).foregroundStyle(AtlasPalette.umber)
          Spacer()
          Button(AtlasL10n.Review.直接解决) { resolve(mark, nil) }.buttonStyle(AtlasChipButtonStyle())
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(orderedMarks) { mark in reviewRow(mark) }
          }
        }.frame(maxHeight: 240).fixedSize(horizontal: false, vertical: true)
        Button { change(.add) } label: { Label(AtlasL10n.Review.记疑问, systemImage: "plus") }
          .buttonStyle(AtlasChipButtonStyle())
      }
      if let error {
        Text(error).font(.system(size: 11)).foregroundStyle(AtlasPalette.terracotta)
      }
    }
    .padding(12)
    .frame(width: 324, alignment: .leading)
    .foregroundStyle(AtlasPalette.ink)
    .paperSheet(cornerRadius: 12, elevated: true)
    .accessibilityIdentifier("board.review.bubble")
  }

  private var orderedMarks: [BoardReviewMark] {
    marks.sorted { ($0.id == selected ? 0 : 1, $0.resolved ? 1 : 0, $0.createdAt, $0.id) <
      ($1.id == selected ? 0 : 1, $1.resolved ? 1 : 0, $1.createdAt, $1.id) }
  }

  private func reviewRow(_ mark: BoardReviewMark) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        ReviewStatus(mark: mark)
        Spacer()
        Menu {
          Button(AtlasL10n.Review.编辑疑问) { change(.edit(mark)) }
          if mark.resolved { Button(AtlasL10n.Review.修改结论) { change(.resolve(mark)) } }
          Button(AtlasL10n.Review.删除疑问, role: .destructive) { remove(mark) }
        } label: { Image(systemName: "ellipsis") }
          .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasChipButtonStyle())
          .accessibilityLabel(AtlasL10n.Review.疑问操作)
      }
      Text(mark.note).font(AtlasTypeface.reading.font(14)).fixedSize(horizontal: false, vertical: true)
      if let resolution = mark.resolution {
        Text(AtlasL10n.Review.结论("\(resolution)")).font(AtlasTypeface.reading.font(12)).foregroundStyle(AtlasPalette.umber)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let locate = widgetLocation(mark) { ReviewWidgetLocationButton(mark: mark, locate: locate) }
      HStack(spacing: 6) {
        if mark.resolved {
          Button(AtlasL10n.Review.重新打开) { reopen(mark) }.buttonStyle(AtlasChipButtonStyle())
        } else {
          Button { resolve(mark, nil) } label: { Image(systemName: "checkmark.circle") }
            .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Review.标为已解决2).help(AtlasL10n.Review.标为已解决2)
          Button(AtlasL10n.Review.写结论) { change(.resolve(mark)) }.buttonStyle(AtlasChipButtonStyle())
        }
        Button(AtlasL10n.Review.带疑问追问AI) { ask(mark) }.buttonStyle(AtlasChipButtonStyle())
      }
    }
    .padding(8)
    .background(mark.id == selected ? AtlasPalette.linkGold.opacity(0.10) : AtlasPalette.paperHeader.opacity(0.38),
      in: RoundedRectangle(cornerRadius: 8))
  }
}

private struct ReviewStatus: View {
  let mark: BoardReviewMark
  var body: some View {
    let ink = mark.resolved ? AtlasPalette.sage : mark.kind.reviewInk
    AtlasStamp(title: mark.resolved ? AtlasL10n.Review.已解决 : mark.kind.label, ink: ink)
  }
}

private struct ReviewWidgetLocationButton: View {
  let mark: BoardReviewMark
  let locate: () -> Void

  var body: some View {
    Button(action: locate) {
      Label(AtlasL10n.Review.locateWidgetPosition, systemImage: "scope")
    }
    .buttonStyle(AtlasChipButtonStyle())
    .accessibilityIdentifier("board.review.widget." + mark.id)
  }
}

struct MeetingReviewPanel: View {
  let marks: [BoardReviewMark]
  let count: Int
  @Binding var filter: ReviewFilter
  var wholeLibrary: Binding<Bool>? = nil
  let active: String?
  let height: CGFloat
  let choose: (BoardReviewMark) -> Void
  let step: (Int) -> Void
  let copy, export, close: () -> Void
  var widgetLocation: (BoardReviewMark) -> (() -> Void)? = { _ in nil }
  @ViewState private var listHeight: CGFloat = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        Image(systemName: "pin.fill").foregroundStyle(AtlasPalette.terracotta)
        Text(AtlasL10n.Review.评审待办).font(AtlasTypeface.reading.font(20).weight(.semibold))
        Text(AtlasL10n.Review.条待处理("\(count)")).font(.system(size: 11, weight: .medium)).foregroundStyle(AtlasPalette.umber)
        Spacer(minLength: 8)
        Button(action: close) { Image(systemName: "xmark") }
          .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Review.关闭评审待办)
      }
      if let wholeLibrary {
        AtlasSegmentedControl(
          selection: wholeLibrary,
          options: [
            .init(value: false, title: AtlasL10n.Boards.currentOnly),
            .init(value: true, title: AtlasL10n.Boards.library)
          ],
          compact: true
        )
      }
      HStack(spacing: 5) {
        ForEach(ReviewFilter.allCases, id: \.self) { item in
          AtlasPillOption(title: item.label, selected: item == filter) { filter = item }
        }
        Spacer(minLength: 6)
        Button { step(-1) } label: { Image(systemName: "chevron.left") }
          .buttonStyle(AtlasChipButtonStyle()).help(AtlasL10n.Review.上一条).accessibilityLabel(AtlasL10n.Review.上一条)
        Button { step(1) } label: { Image(systemName: "chevron.right") }
          .buttonStyle(AtlasChipButtonStyle()).help(AtlasL10n.Review.下一条).accessibilityLabel(AtlasL10n.Review.下一条)
      }
      PaperRule()
      if marks.isEmpty {
        Text(filter == .resolved ? AtlasL10n.Review.暂无已解决疑问 : AtlasL10n.Review.暂无待处理疑问)
          .font(AtlasTypeface.reading.font(13)).foregroundStyle(AtlasPalette.umber).padding(.vertical, 9)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(spacing: 4) {
              ForEach(marks) { mark in
                VStack(alignment: .leading, spacing: 4) {
                  Button { choose(mark) } label: { row(mark) }.buttonStyle(.plain)
                  if let locate = widgetLocation(mark) { ReviewWidgetLocationButton(mark: mark, locate: locate) }
                }.id(mark.id)
              }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
          }.frame(height: min(height, listHeight > 0 ? listHeight : CGFloat(marks.count) * 80))
            .onChange(of: active) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
        }
      }
      PaperRule()
      HStack {
        Spacer()
        Button(AtlasL10n.Review.复制纪要, action: copy).buttonStyle(AtlasChipButtonStyle())
        Button(AtlasL10n.Review.导出纪要, action: export).buttonStyle(PaperButton(primary: true, compact: true))
      }
    }
    .padding(14)
    .frame(width: 352)
    .foregroundStyle(AtlasPalette.ink)
    .paperSheet(cornerRadius: 14, elevated: true)
    .accessibilityIdentifier("board.review.panel")
  }

  private func row(_ mark: BoardReviewMark) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text([mark.regionTitle, mark.targetTitle].compactMap { $0 }.uniqued().joined(separator: " · "))
          .font(AtlasTypeface.reading.font(12).weight(.medium)).lineLimit(1).foregroundStyle(AtlasPalette.umber)
        Spacer(minLength: 6)
        ReviewStatus(mark: mark)
      }
      Text(mark.note).font(AtlasTypeface.reading.font(14)).lineLimit(3)
      if let stamp = try? Date(mark.createdAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
        Text(stamp.formatted(date: .numeric, time: .shortened))
          .font(.system(size: 10).monospacedDigit()).foregroundStyle(AtlasPalette.umber)
      }
    }
    .padding(8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(mark.id == active ? AtlasPalette.linkGold.opacity(0.13) : AtlasPalette.paperHeader.opacity(0.27),
      in: RoundedRectangle(cornerRadius: 8))
    .contentShape(Rectangle())
  }
}

private extension Array where Element == String {
  func uniqued() -> [String] {
    var seen = Set<String>()
    return filter { seen.insert($0).inserted }
  }
}

struct BoardPresentationBar: View {
  let title: String
  let index, count: Int
  let step: (Int) -> Void
  let mark, close: () -> Void
  let canMark: Bool
  var labelsGroups = true

  var body: some View {
    HStack(spacing: 8) {
      Button { step(-1) } label: { Label(labelsGroups ? AtlasL10n.Review.上一分组 : AtlasL10n.Review.上一张, systemImage: "arrow.left") }
        .disabled(index <= 0)
      Text(count > 0 ? "\(title)  \(index + 1)/\(count)" : AtlasL10n.Review.画布为空)
        .font(AtlasTypeface.reading.font(14).weight(.medium)).lineLimit(1)
        .frame(minWidth: 106)
        .padding(.horizontal, 6)
      Button { step(1) } label: {
        HStack(spacing: 5) { Text(labelsGroups ? AtlasL10n.Review.下一分组 : AtlasL10n.Review.下一张); Image(systemName: "arrow.right") }
      }.disabled(index + 1 >= count)
      Rectangle().fill(AtlasPalette.railLine).frame(width: 1, height: 16)
      Button(action: mark) { Label(AtlasL10n.Review.记疑问M, systemImage: "pin") }.disabled(!canMark)
      Button(AtlasL10n.Review.退出Esc, action: close)
    }
    .buttonStyle(AtlasChipButtonStyle())
    .padding(.horizontal, 10).padding(.vertical, 4)
    .background { AtlasGlassCapsule(opacity: 0.96) }
    .accessibilityIdentifier("board.presentation.bar")
  }
}
