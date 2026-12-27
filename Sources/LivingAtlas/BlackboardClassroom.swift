import AppKit
import AtlasCore
import AtlasIPC
import SwiftUI
import UniformTypeIdentifiers

private typealias C = AtlasL10n.Classroom

enum BlackboardClassroom {
  static func showsWelcome(enabled: Bool, dismissed: Bool, entries: [MapEntry],
                           sketches: [CanvasSketchElement], scratch: [CanvasSketchElement]) -> Bool {
    enabled && !dismissed && entries.isEmpty && sketches.isEmpty && scratch.isEmpty
  }

  static func isProblemFile(_ url: URL) -> Bool {
    guard url.isFileURL, !url.hasDirectoryPath,
          ["pdf", "png", "jpeg", "jpg", "heic", "tiff", "webp"].contains(url.pathExtension.lowercased())
    else { return false }
    return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }

  struct Origin {
    let originWorkspace, originCanvas: String

    init(_ store: AtlasStore) {
      originWorkspace = store.workspaceID
      originCanvas = store.canvasID
    }

    func isActive(in store: AtlasStore?) -> Bool {
      store?.workspaceID == originWorkspace && store?.canvasID == originCanvas
    }
  }

  struct PlotRequest: Identifiable {
    let id = UUID()
    let origin: Origin
    let source: ClassroomTelemetry.Source
  }

  enum Action {
    case openStage, closeStage, toggleFreeze
    case load, sample, axes, numberLine, plotFunction, table, space, prompter, guide, write, timer(Int), pdf, completePDF, inkPDF, html

    var detail: ClassroomTelemetry.Detail? {
      switch self {
      case .openStage: return .openStage
      case .closeStage, .toggleFreeze, .sample: return nil
      case .load: return .load
      case .plotFunction: return .plotFunction
      case .axes: return .axes
      case .numberLine: return .numberLine
      case .table: return .table
      case .space: return .space
      case .prompter: return .prompter
      case .guide: return .guide
      case .write: return .write
      case .timer(let minutes): return .minutes(minutes)
      case .pdf, .completePDF, .inkPDF: return .pdf
      case .html: return .html
      }
    }
  }
}

enum LecturePracticeExtractor {
  static func studentPrompt(from markdown: String) -> String {
    // Stop at the first answer heading, including inline and Markdown-wrapped labels.
    let answer = #"(?:标准得数|标准答案|参考答案|答案解析|详细解析|答案是|答案|简解|解析|正确选项|解|答|\banswer\b|\bsolution\b)"#
    let wrapper = #"(?:(?:\*\*|__|【)\h*)*"#
    let heading = #"^[\h>+*-]*#{1,6}\h*\#(wrapper)\#(answer)(?=[\h】:*：_]|$)"#
    // A bare label must stand on its own. A final character in a question is not a delimiter.
    let line = #"^[\h>+*-]*\#(wrapper)\#(answer)\h*$"#
    let prefix = #"(?:^[\h>+*-]*(?:#{1,6}\h*)?)?\#(wrapper)"#
    let inline = #"\#(prefix)(?:答案是|正确选项\h*为|\#(answer)(?=\h*(?:】|[:：]|\*\*|__)))"#
    let marker = #"(?im)(?:\#(heading)|\#(line)|\#(inline))"#
    guard let range = markdown.range(of: marker, options: .regularExpression) else { return "" }
    return markdown[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

@MainActor final class BlackboardCountdown: ObservableObject {
  @Published private(set) var total = 0
  @Published private(set) var remaining = 0
  @Published private(set) var running = false
  var active: Bool { total > 0 }
  private var preset = 0
  private var deadline: Date?
  private var ticker: Task<Void, Never>?

  func start(minutes: Int, now: Date = .now) {
    guard (1...99).contains(minutes) else { return }
    preset = minutes * 60
    reset()
    resume(now: now)
  }

  func resume(now: Date = .now) {
    guard !running, active else { return }
    if remaining == 0 { reset() }
    deadline = now.addingTimeInterval(TimeInterval(remaining))
    running = true
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self else { return }
        self.tick()
      }
    }
  }

  func tick(now: Date = .now) {
    guard let deadline else { return }
    remaining = min(total, max(0, Int(ceil(deadline.timeIntervalSince(now)))))
    if remaining == 0 { pause() }
  }

  func pause() {
    ticker?.cancel()
    ticker = nil
    deadline = nil
    running = false
  }

  func addMinute() {
    guard active else { return }
    total += 60
    remaining += 60
    deadline = deadline?.addingTimeInterval(60)
  }

  func reset() {
    pause()
    total = preset
    remaining = preset
  }

  func close() {
    preset = 0
    reset()
  }
}

struct BlackboardClockFace: View {
  let total, remaining: Int

  var body: some View {
    let color = remaining <= 30 ? AtlasPalette.terracotta : AtlasPalette.blueInk
    ZStack {
      Circle().stroke(AtlasPalette.line, lineWidth: 3)
      Circle().trim(from: 0, to: CGFloat(remaining) / CGFloat(total))
        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
    }.frame(width: 19, height: 19).accessibilityHidden(true)
    Text(C.clock(remaining / 60, remaining % 60))
      .font(.system(size: 24, weight: .semibold, design: .monospaced)).foregroundStyle(color)
  }
}

struct BlackboardCountdownPill: View {
  @ObservedObject var countdown: BlackboardCountdown
  let control: (ClassroomTelemetry.Kind) -> Void

  var body: some View {
    if countdown.active {
      HStack(spacing: 5) {
        BlackboardClockFace(total: countdown.total, remaining: countdown.remaining)
        tourButton(countdown.running ? C.pause : C.resume, icon: countdown.running ? "pause.fill" : "play.fill") {
          control(.toggle)
        }
        Button(C.plus) { control(.plus) }.buttonStyle(AtlasChipButtonStyle(horizontalPadding: 4))
        tourButton(C.reset, icon: "arrow.counterclockwise") { control(.reset) }
        tourButton(C.closeTimer, icon: "xmark") { control(.closeTimer) }
      }.fixedSize().atlasFloatingBar()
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
      .accessibilityIdentifier("blackboard.countdown")
    }
  }
}

struct BlackboardWelcomeCard: View {
  @ViewState private var dropTarget = false
  let importProblems: ([URL]) -> Bool
  let perform: (BlackboardClassroom.Action) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        AtlasCompassEmblem(size: 36, icon: "graduationcap")
        VStack(alignment: .leading, spacing: 3) {
          Text(C.title)
            .font(.system(size: 22, weight: .semibold, design: .serif))
          Text(C.subtitle)
            .font(.subheadline)
            .foregroundStyle(AtlasPalette.umber)
        }
      }
      PaperRule()
      VStack(alignment: .leading, spacing: 11) {
        step(1, C.prepare, C.stepOne)
        step(2, C.teach, C.stepTwo)
        step(3, C.after, C.stepThree)
      }
      PaperRule()
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) { actions }.fixedSize(horizontal: true, vertical: false)
        VStack(alignment: .leading, spacing: 8) { actions }
      }
      HStack(spacing: 7) {
        Image(systemName: "arrow.down.doc")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(AtlasPalette.ochre)
        Text(C.dropHint)
          .font(.callout)
          .foregroundStyle(AtlasPalette.umber)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12).padding(.vertical, 8)
      .background(AtlasPalette.paperInset.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(AtlasPalette.line.opacity(0.52), style: StrokeStyle(lineWidth: 0.85, dash: [4, 3]))
      }
    }.foregroundStyle(AtlasPalette.ink).padding(24).frame(maxWidth: 580)
      .paperSheet(cornerRadius: 16, elevated: true)
      .overlay {
        VStack(spacing: 0) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.62), AtlasPalette.gold.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.5)
          Spacer(minLength: 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
      }
      .overlay {
        if dropTarget {
          let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
          outline.fill(AtlasPalette.gold.opacity(0.09))
            .overlay(outline.strokeBorder(AtlasPalette.gold, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .allowsHitTesting(false)
        }
      }
      .dropDestination(for: URL.self) { urls, _ in
        importProblems(urls)
      } isTargeted: { dropTarget = $0 }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("blackboard.welcome")
  }

  private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      Text(number, format: .number)
        .font(.system(size: 12.5, weight: .semibold, design: .serif).monospacedDigit())
        .foregroundStyle(AtlasPalette.blueInk)
        .frame(width: 26, height: 26)
        .background(AtlasPalette.blueInk.opacity(0.09), in: Circle())
        .overlay {
          Circle().strokeBorder(AtlasPalette.blueInk.opacity(0.28), lineWidth: 0.75)
        }
      Text(title).font(.headline).frame(width: 72, alignment: .leading)
      Text(detail).font(.callout).foregroundStyle(AtlasPalette.umber).fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var actions: some View {
    Button(C.load) { perform(.load) }.buttonStyle(PaperButton(primary: true))
    Button(C.sample) { perform(.sample) }.buttonStyle(AtlasChipButtonStyle())
      .accessibilityIdentifier("blackboard.welcome.sample")
    Button(C.seeGuide) { perform(.guide) }.buttonStyle(PaperButton())
    Button(C.startWriting) { perform(.write) }.buttonStyle(AtlasChipButtonStyle())
  }
}

struct BlackboardSimpleBar: View {
  let board: MapOverview
  @ObservedObject var stage: StudentStageHost
  @ObservedObject var countdown: BlackboardCountdown
  @ObservedObject var selection: CanvasSketchSelection

  var body: some View {
    ViewThatFits(in: .horizontal) {
      row
      ScrollView(.horizontal, showsIndicators: false) { row }.fixedSize(horizontal: false, vertical: true)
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
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("blackboard.simpleBar")
  }

  private var row: some View {
    HStack(spacing: 3) {
      PenBag(board: board)
      Divider().frame(height: 18)
      tool(.eraser)
      tool(.laser)
      tool(.select)
      if !selection.ids.isEmpty && board.sketchTool == .select {
        SketchDuplicateButton(selection: selection) { board.duplicateClassroomSelection(source: .bar) }
      }
      Divider().frame(height: 18)
      tourButton(AtlasL10n.Feedback.撤销, icon: "arrow.uturn.backward", help: AtlasL10n.Feedback.撤销 + " (⌘Z)") {
        board.replayClassroomEdit(redo: false, source: .bar)
      }.disabled(board.lecturing && board.scratchUndo.isEmpty).accessibilityIdentifier("blackboard.undo")
      if board.classroomBusy { ProgressView().controlSize(.small) }
      Button(AtlasL10n.Lecture.prompter) { board.classroomAction(.prompter, source: .bar) }
        .buttonStyle(AtlasChipButtonStyle(emphasized: board.presenter != nil))
        .help(AtlasL10n.Lecture.caution + " (⌥⌘T)")
        .accessibilityIdentifier("blackboard.prompter")
      compactMenu(C.more) { more }.accessibilityIdentifier("blackboard.classroom")
      if stage.isOpen {
        stageBadge
      } else {
        tourButton(C.openStage, icon: "rectangle.on.rectangle", help: C.openStage) {
          board.classroomAction(.openStage, source: .bar)
        }.accessibilityIdentifier("blackboard.studentStage")
      }
      Button(C.endClass) { board.endOneClickClass(source: .bar, showSummary: true) }
        .buttonStyle(AtlasChipButtonStyle())
        .accessibilityIdentifier("blackboard.endClass")
    }.fixedSize()
  }

  private func tool(_ tool: CanvasSketchTool) -> some View {
    let active = board.sketchBarOpen && board.sketchTool == tool
    return tourButton(tool.label, icon: tool.symbol, emphasized: active,
      help: tool.label + " (" + (tool == .select ? "V" : tool.shortcutLabel) + (tool == .eraser ? "   [ / ]" : "") + ")") {
      board.selectClassroomTool(tool, source: .bar)
    }.accessibilityValue(active ? "1" : "0").accessibilityIdentifier("blackboard." + tool.rawValue)
  }

  private func compactMenu<Items: View>(_ title: String, @ViewBuilder items: () -> Items) -> some View {
    Menu(content: items) {
      HStack(spacing: 4) {
        Image(systemName: "ellipsis").accessibilityLabel(title)
      }.font(.system(size: 12, weight: .medium))
        .foregroundStyle(AtlasPalette.ink).padding(.horizontal, 5).frame(height: 26)
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
  }

  @ViewBuilder private var shapes: some View {
    Section(C.basicShapes) {
      ForEach([CanvasSketchTool.line, .arrow, .rectangle, .ellipse, .diamond, .text]) { item in
        let title = item == .line ? C.straight : item.label
        Button(title + " (" + (item.shortcuts.first ?? "").uppercased() + ")") {
          board.selectClassroomTool(item, source: .menu)
        }
      }
      Toggle(C.cleanLines, isOn: Binding(get: { board.sketchStyle.roughness == 0 },
        set: { board.sketchStyle.roughness = $0 ? 0 : 1 }))
      Menu(C.drawingStyle) { drawingStyle }
    }
    Section(C.mathTools) {
      Button(C.axes) { board.classroomAction(.axes) }
      Button(AtlasL10n.Plot.menu, systemImage: "function") { board.classroomAction(.plotFunction) }
        .keyboardShortcut("g", modifiers: [.option, .command])
      Button(C.line) { board.classroomAction(.numberLine) }
      Button(C.table) { board.classroomAction(.table) }
    }
  }

  // Keep the non-lecture sketch toolbar's style editing available without mounting a second bar.
  @ViewBuilder private var drawingStyle: some View {
    let mark = board.sketchTool == .select ? board.editableSketches.first { $0.id == selection.id } : nil
    let style = mark.map(CanvasSketchStyle.init) ?? board.sketchStyle
    Menu(AtlasL10n.Blackboard.strokeColor) {
      ForEach(CanvasEdgeStyle.Ink.allCases, id: \.self) { ink in
        Button(ink.label) { apply(style, to: mark) { $0.ink = ink; $0.strokeHex = $0.highlighter ? ink.hex : nil } }
      }
    }
    Menu(AtlasL10n.Blackboard.strokeWidth) {
      ForEach(CanvasSketchWidth.allCases, id: \.self) { width in
        Button(width.label) { apply(style, to: mark) { $0.width = width.rawValue } }
      }
    }
    Button(style.strokeLabel) { apply(style, to: mark) { $0.stroke = style.nextStroke } }
    Button(style.fillLabel) { apply(style, to: mark) { $0.fill = style.nextFill } }
    if let mark, mark.isConnector {
      Button(AtlasL10n.Craft.addBend) {
        var edited = mark
        let points = mark.points
        func distance(_ i: Int) -> CGFloat { hypot(points[i].x - points[i-1].x, points[i].y - points[i-1].y) }
        if let i = points.indices.dropFirst().max(by: { distance($0) < distance($1) }) {
          let a = points[i - 1], b = points[i]
          edited.points.insert(.init(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: i)
          board.replaceSketch(mark, edited)
        }
      }
    }
  }

  private func apply(_ style: CanvasSketchStyle, to mark: CanvasSketchElement?, change: (inout CanvasSketchStyle) -> Void) {
    var next = style
    change(&next)
    if let mark { board.replaceSketch(mark, next.applying(to: mark)) }
    else { board.penBinding.wrappedValue = next }
  }

  @ViewBuilder private var more: some View {
    Button(C.highlighter + " (⌥5)") { board.selectPen(5, source: .menu) }
    Button(CanvasSketchTool.laser.label + " (K)") { board.selectClassroomTool(.laser, source: .menu) }
    Button(AtlasL10n.Feedback.撤销 + " (⌘Z)") { board.replayClassroomEdit(redo: false, source: .menu) }
      .disabled(board.lecturing && board.scratchUndo.isEmpty)
    Button(AtlasL10n.Canvas.重做 + " (⇧⌘Z)") { board.replayClassroomEdit(redo: true, source: .menu) }
      .disabled(board.lecturing && board.scratchRedo.isEmpty).accessibilityIdentifier("blackboard.redo")
    Menu(C.shapes) { shapes }
    Divider()
    Button(C.load) { board.classroomAction(.load) }.disabled(board.classroomBusy)
    Menu(C.exportShort) {
      Button(C.pdf) { board.classroomAction(.pdf) }
      Button(C.completePDF) { board.classroomAction(.completePDF) }
      Button(C.inkPDF) { board.classroomAction(.inkPDF) }
      Button(C.html) { board.classroomAction(.html) }
    }.disabled(board.classroomBusy)
    Section(C.duringClass) {
      Button(C.space) { board.classroomAction(.space) }
      Menu(C.timer) {
        ForEach([1, 3, 5, 10], id: \.self) { minutes in
          Button(minutes == 1 ? C.minute : C.minutes(minutes)) { board.classroomAction(.timer(minutes)) }
        }
        if countdown.active {
          Divider()
          Button(countdown.running ? C.pause : C.resume) { board.controlTimer(.toggle, source: .menu) }
          Button(C.reset) { board.controlTimer(.reset, source: .menu) }
          Button(C.closeTimer) { board.controlTimer(.closeTimer, source: .menu) }
        }
      }
      if board.lecturing {
        Toggle(C.spotlight, isOn: Binding(get: { board.playback.spotlight }, set: { _ in board.toggleLectureSpotlight(.menu) }))
        Button(C.saveInk) { board.commitScratch() }.disabled(board.scratch.isEmpty)
        Button(C.clearOne) { board.clearCurrentStopScratch() }.disabled(!board.canClearCurrentStop)
        Button(C.clearAll) { board.requestClearScratch(.menu) }.disabled(board.scratch.isEmpty)
      } else if !board.sketches.isEmpty {
        Button(AtlasL10n.Craft.sketchClear, role: .destructive) {
          board.update { try board.store.clearCanvasSketches() }
        }
      }
    }
    Section(C.zoom) {
      Button(C.actual + " (⌘1)") { board.classroomZoom("1", source: .menu) }
      Button(AtlasL10n.Canvas.放大 + " (⌘+)") { board.classroomZoom("+", source: .menu) }
      Button(AtlasL10n.Canvas.缩小 + " (⌘−)") { board.classroomZoom("-", source: .menu) }
      Toggle(C.lockZoom, isOn: Binding(get: { board.blackboard.zoomLocked }, set: board.lockClassroomZoom))
      Menu(C.viewOptions) { viewOptions }
    }
    Section(C.dual) {
      Button(stage.isOpen ? C.closeStage : C.openStage) { board.classroomAction(stage.isOpen ? .closeStage : .openStage) }
      if stage.isOpen {
        Button(stage.isFrozen ? C.resumeStage : C.freezeStage) { board.classroomAction(.toggleFreeze) }
      }
    }
    Section(C.help) {
      Button(C.guideCommand) { board.classroomAction(.guide) }.accessibilityIdentifier("blackboard.guide")
    }
  }

  @ViewBuilder private var viewOptions: some View {
    Button(AtlasL10n.Canvas.全图 + " (⌘0)") { board.fit(board.canvasSize, overview: board.focusedThread == nil) }
    Button(board.camera.overview ? AtlasL10n.Canvas.返回阅读视图 : AtlasL10n.Canvas.概览视图) {
      board.changePresentation(hiding: { _ in !board.camera.overview }, apply: board.toggleOverview)
    }
    if let entry = board.chosen.first ?? board.entries.first(where: { $0.id == board.focusedReader }) {
      Button(AtlasL10n.Canvas.阅读所选内容) {
        board.changePresentation(hiding: { $0 != entry.id }) { board.positionAtEntrance(entry) }
      }
      Button(AtlasL10n.Canvas.局部脉络) {
        board.changePresentation(hiding: { _ in true }) { board.frameClassroomContext(entry) }
      }
    }
    if board.canOpenOutline { Button(AtlasL10n.Outline.title, action: board.openBoardOutline) }
    if !board.lecturing {
      Button(board.framePreview == nil ? AtlasL10n.Lecture.preview : AtlasL10n.Center.done, action: board.toggleFramePreview)
      Button(AtlasL10n.Lecture.frame, action: board.appendLectureFrame)
    }
    if board.sketchBarOpen {
      Button(AtlasL10n.Craft.sketchClose, action: board.closeClassroomSketch)
    }
  }

  private var stageBadge: some View {
    HStack(spacing: 0) {
      HStack(spacing: 4) {
        Circle().fill(stage.isFrozen ? AtlasPalette.color(0xD99326) : .green).frame(width: 7, height: 7)
        Text(stage.isFrozen ? C.frozen : C.live).font(.caption.weight(.medium))
          .accessibilityIdentifier("blackboard.studentStage.status")
      }.padding(.horizontal, 7).frame(height: 22)
        .background((stage.isFrozen ? AtlasPalette.gold : AtlasPalette.sage).opacity(0.14), in: Capsule(style: .circular))
      Button { board.classroomAction(.toggleFreeze, source: .bar) } label: {
        Image(systemName: stage.isFrozen ? "play.fill" : "pause.fill")
      }.help(stage.isFrozen ? C.resumeStage : C.freezeStage)
        .accessibilityLabel(stage.isFrozen ? C.resumeStage : C.freezeStage)
        .accessibilityIdentifier("blackboard.studentStage.freeze")
      Button { board.classroomAction(.closeStage, source: .bar) } label: {
        Image(systemName: "xmark")
      }.help(C.closeStage).accessibilityLabel(C.closeStage).accessibilityIdentifier("blackboard.studentStage")
    }.font(.caption).buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5))
  }
}

struct BlackboardGuideSheet: View {
  private enum Page { case prepare, teach, prompt, after }
  @ViewState private var page = Page.prepare
  @Environment(\.dismiss) private var dismiss
  let perform: (BlackboardClassroom.Action) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        AtlasCompassEmblem(size: 30, icon: "graduationcap")
        Text(C.guideTitle).font(.system(size: 20, weight: .semibold, design: .serif))
        Spacer()
        Button(AtlasL10n.Center.done) { dismiss() }.keyboardShortcut(.cancelAction)
          .buttonStyle(PaperButton(compact: true))
      }
      AtlasSegmentedControl(
        selection: $page,
        options: [
          .init(value: Page.prepare, title: C.prepare),
          .init(value: Page.teach, title: C.teach),
          .init(value: Page.prompt, title: C.prompt),
          .init(value: Page.after, title: C.after)
        ],
        compact: true
      )
      ScrollView {
        VStack(spacing: 9) {
          switch page {
          case .prepare:
            card(C.loadTitle, C.loadDetail, action: .load)
            card(C.toolsTitle, C.toolsDetail, action: .axes, button: C.axes)
            card(C.notesTitle, C.notesDetail)
          case .teach:
            card(C.pensTitle, C.pensDetail, keys: C.pensKeys, action: .write)
            card(C.eraseTitle, C.eraseDetail, keys: C.eraserKeys)
            card(C.copyTitle, C.copyDetail, keys: C.copyKeys)
            card(C.pointTitle, C.pointDetail, keys: C.pointKeys)
            card(C.spaceTitle, C.spaceDetail, action: .space)
            card(C.timer, C.timerDetail, action: .timer(3), button: C.startTimer)
            card(C.clearTitle, C.clearDetail, keys: C.undoKey)
          case .prompt:
            card(C.stageGuide, C.stageDetail, action: .openStage, button: C.openStage)
            card(C.privateTitle, C.privateDetail, keys: C.prompterKey, action: .prompter, button: C.open)
            card(C.quickTitle, C.quickDetail, keys: C.quickKeys)
            card(C.hintTitle, C.hintDetail, keys: C.hintKeys)
            card(C.circleTitle, C.circleDetail, keys: C.circleKeys)
            card(C.practiceTitle, C.practiceDetail)
          case .after:
            card(C.pdfTitle, C.pdfDetail, action: .pdf, button: C.pdfShort)
            card(C.htmlTitle, C.htmlDetail, action: .html, button: C.htmlShort)
          }
        }.padding(2)
      }.id(page)
    }.padding(22).frame(width: 620, height: 520)
      .foregroundStyle(AtlasPalette.ink).background(AtlasPalette.cream)
      .accessibilityIdentifier("blackboard.guide.sheet")
  }

  private func card(_ title: String, _ detail: String, keys: String? = nil,
                    action: BlackboardClassroom.Action? = nil, button: String = C.tryNow) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(title).font(.headline)
          if let keys {
            Text(keys).font(.system(size: 11, weight: .medium, design: .monospaced))
              .padding(.horizontal, 6).padding(.vertical, 3)
              .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 5))
          }
        }
        Text(detail).font(.callout).foregroundStyle(AtlasPalette.umber)
          .fixedSize(horizontal: false, vertical: true)
      }.frame(maxWidth: .infinity, alignment: .leading)
      if let action {
        Button(button) { perform(action); dismiss() }.buttonStyle(PaperButton(compact: true)).fixedSize()
      }
    }.padding(13).paperSheet(cornerRadius: 10)
  }
}

@MainActor enum ClassroomPanels {
  static func problems() -> BlackboardProblemImport? {
    let panel = NSOpenPanel()
    panel.title = C.load
    panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .webP, .pdf]
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    let picker = NSPopUpButton()
    let heights: [CGFloat] = [1800, 2400, 3200]
    picker.addItems(withTitles: heights.map { String(Int($0)) })
    picker.selectItem(at: 1)
    let axes = NSButton(checkboxWithTitle: C.withAxes, target: nil, action: nil)
    let table = NSButton(checkboxWithTitle: C.withTable, target: nil, action: nil)
    let options = NSStackView(views: [NSTextField(labelWithString: C.spacePicker), picker, axes, table])
    options.orientation = .horizontal
    options.spacing = 12
    options.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    options.setFrameSize(options.fittingSize)
    panel.accessoryView = options
    panel.isAccessoryViewDisclosed = true
    guard panel.runModal() == .OK else { return nil }
    return BlackboardProblemImport(urls: panel.urls, workspaceHeight: heights[picker.indexOfSelectedItem],
      includeAxes: axes.state == .on, includeTable: table.state == .on)
  }

  enum Format: String { case pdf, html }

  @MainActor private final class Options: NSObject, NSOpenSavePanelDelegate {
    let store: AtlasStore
    let lesson: ClassroomLessonSession?
    var value: HandoutExportOptions
    let references = NSButton(checkboxWithTitle: C.references, target: nil, action: nil)
    let diagrams = NSButton(checkboxWithTitle: C.diagrams, target: nil, action: nil)
    let ink = NSButton(checkboxWithTitle: C.includeInk, target: nil, action: nil)
    let estimate = NSTextField(labelWithString: "")
    let view = NSStackView()
    var valid = false
    func panel(_ sender: Any, validate url: URL) throws {
      guard valid else { throw AtlasStoreError.invalid(C.noHandout) }
    }

    init(_ store: AtlasStore, mode: HandoutExportOptions.Mode, panel: NSSavePanel, lesson: ClassroomLessonSession?) {
      self.store = store
      self.lesson = lesson
      value = .init(mode: mode, order: mode == .completeHandout ? .route : .taught, sessionID: lesson?.id)
      super.init()
      panel.delegate = self
      diagrams.state = value.includeDiagrams ? .on : .off
      ink.state = .on
      references.isEnabled = mode != .pureInk
      for button in [references, diagrams, ink] {
        button.target = self
        button.action = #selector(refresh)
      }
      estimate.font = .systemFont(ofSize: 12, weight: .medium)
      estimate.textColor = .secondaryLabelColor
      view.orientation = .vertical
      view.alignment = .leading
      view.spacing = 10
      view.edgeInsets = .init(top: 8, left: 12, bottom: 10, right: 12)
      view.addArrangedSubview(NSStackView(views: [references, diagrams, ink]))
      view.addArrangedSubview(estimate)
      refresh()
      view.setFrameSize(view.fittingSize)
    }

    @objc func refresh() {
      value.includeReferences = references.state == .on
      value.includeDiagrams = diagrams.state == .on
      value.includeInk = ink.state == .on
      do {
        let result = try store.previewHandout(options: value, currentLesson: lesson)
        estimate.stringValue = C.estimate(result.problems.filter { $0.problemID != "freehand" }.count, result.pageCount)
        valid = true
      } catch {
        estimate.stringValue = C.noHandout
        valid = false
      }
    }
  }

  static func destination(_ format: Format, store: AtlasStore, mode: HandoutExportOptions.Mode,
                          lesson: ClassroomLessonSession? = nil) -> (URL, HandoutExportOptions)? {
    let panel = NSSavePanel()
    panel.title = C.handout
    panel.message = C.handoutDetail
    panel.allowedContentTypes = [format == .pdf ? .pdf : .html]
    panel.nameFieldStringValue = C.handout + "." + format.rawValue
    panel.canCreateDirectories = true
    let options = Options(store, mode: mode, panel: panel, lesson: lesson)
    panel.accessoryView = options.view
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    return (url, options.value)
  }

  static func export(_ store: AtlasStore, to url: URL, options: HandoutExportOptions) async throws {
    try await Task.detached(priority: .userInitiated) {
      do {
        _ = try store.exportHandout(to: url, options: options, overwrite: true)
      } catch let fault as AgentFault where fault == .invalid {
        let entries = try store.atlasMap().entries
        let hasMaterial = entries.contains {
          $0.board?.presentation == .blackboardText || $0.board?.imageAsset != nil
        }
        if try !hasMaterial && store.canvasSketches().isEmpty && LectureScratchpad(store: store).load().isEmpty {
          throw AtlasStoreError.invalid(C.noHandout)
        }
        throw AgentFault.invalid
      }
    }.value
  }
}

extension MapOverview {
  @ViewBuilder var classroomWelcome: some View {
    if map != nil, BlackboardClassroom.showsWelcome(enabled: blackboard.enabled, dismissed: dismissedBlackboardWelcome,
      entries: entries, sketches: sketches, scratch: scratch) {
      BlackboardWelcomeCard(importProblems: { importClassroomProblems(urls: $0, source: .welcome) }) {
        classroomAction($0, source: .welcome)
      }.padding(.horizontal, 80).disabled(classroomBusy)
    }
  }

  @ViewBuilder var classroomHeader: some View {
    if blackboard.enabled {
      BlackboardSimpleBar(board: self, stage: s.studentStage, countdown: countdown, selection: sketchController.selection)
        .padding(.horizontal, 8).padding(.top, 8)
        .onChange(of: canClearCurrentStop) { _, _ in refreshPrompter() }
        .onChange(of: boardTour) { old, new in
          if old?.current?.id != new?.current?.id { sketchController.cancelActive() }
          refreshPrompter()
        }
        .onChange(of: presentation?.index) { _, _ in refreshPrompter() }
    } else { lectureHUD }
  }

  func frameClassroomContext(_ entry: MapEntry) {
    let family = connectedEntrances[entry.id] ?? []
    let bounds = family.filter { regionTree.collapsedOwner(of: $0.regionID) == nil }
      .reduce(CanvasFootprint.displayed(entry)) { $0.union(CanvasFootprint.displayed($1)) }
    if let next = framedCamera(bounds, inset: 40, maxZoom: 0.9, overview: true) {
      glideCamera(to: next, persistTarget: !lecturing)
    }
  }

  func finishClassroomGuide() {
    focusLayout()
    guard let action = pendingClassroomAction else { return }
    pendingClassroomAction = nil
    classroomStats.record(.guideAction, .guide, action.detail)
    if case .prompter = action, let presenter {
      presenter.setCompact(false)
      presenter.orderFront(nil)
      return
    }
    classroomAction(action, source: .guide)
  }

  func controlTimer(_ kind: ClassroomTelemetry.Kind, source: ClassroomTelemetry.Source) {
    guard countdown.active else { return }
    switch kind {
    case .toggle: if countdown.running { countdown.pause() } else { countdown.resume() }
    case .plus: countdown.addMinute()
    case .reset: countdown.reset()
    case .closeTimer: countdown.close()
    default: return
    }
    track(kind, source)
  }

  func classroomAction(_ action: BlackboardClassroom.Action, source: ClassroomTelemetry.Source = .menu) {
    if source == .welcome { track(.welcome, source, action.detail) }
    switch action {
    case .plotFunction:
      guard blackboard.enabled, !classroomBusy else { return }
      plotRequest = .init(origin: .init(store), source: source)
    case .openStage:
      if !s.studentStage.isOpen { classroomStats.record(.openStage, source) }
      s.studentStage.open(near: coordinates.surface?.window)
      actionNotice = s.studentStage.isFrozen ? C.stageFrozen : C.stageOpened
    case .closeStage:
      guard s.studentStage.isOpen else { return }
      stageCloseSource = source
      s.studentStage.close()
      stageCloseSource = .canvas
    case .toggleFreeze:
      guard s.studentStage.isOpen else { return }
      s.studentStage.setFrozen(!s.studentStage.isFrozen)
      classroomStats.record(.freeze, source, s.studentStage.isFrozen ? .on : .off)
      actionNotice = s.studentStage.isFrozen ? C.stageFrozen : C.stageResumed
    case .guide:
      classroomStats.record(.guide, source)
      showClassroomGuide = true
    case .load:
      guard !classroomBusy, let request = ClassroomPanels.problems() else { return }
      importClassroomProblems(request, source: source)
    case .pdf: exportClassroomHandout(.pdf, source: source)
    case .completePDF: exportClassroomHandout(.pdf, mode: .completeHandout, source: source)
    case .inkPDF: exportClassroomHandout(.pdf, mode: .pureInk, source: source)
    case .html: exportClassroomHandout(.html, mode: .completeHandout, source: source)
    default:
      s.perform {
        if !blackboard.enabled { try changeBlackboard(.init(true)) }
        focusLayout()
        switch action {
        case .sample:
          guard !classroomBusy, canStartBoardTour, entries.isEmpty else { return }
          try StarterWorksheet.load(into: store)
          update()
          startBoardTour(byRegion: false)
          selectPen(1, source: source)
          actionNotice = C.sampleLoaded
        case .write:
          dismissedBlackboardWelcome = true
          selectPen(1, source: source)
        case .prompter: openBlackboardTeleprompter(source: source)
        case .timer(let minutes):
          countdown.start(minutes: minutes)
          track(.start, source, .minutes(minutes))
        case .space:
          try insertClassroomSpace()
          track(.space, source)
        case .axes, .numberLine, .table: insertClassroomGuide(action, source: source)
        default: break
        }
      }
    }
  }

  func importClassroomProblems(urls: [URL], source: ClassroomTelemetry.Source) -> Bool {
    guard blackboard.enabled, !classroomBusy else { return false }
    let files = urls.filter(BlackboardClassroom.isProblemFile)
    guard !files.isEmpty else { return false }
    if source == .welcome { track(.welcome, source, .load) }
    importClassroomProblems(BlackboardProblemImport(urls: files), source: source)
    return true
  }

  private func importClassroomProblems(_ request: BlackboardProblemImport, source: ClassroomTelemetry.Source) {
    classroomBusy = true
    let origin = BlackboardClassroom.Origin(store)
    actionNotice = C.importing
    Task { @MainActor in
      defer { classroomBusy = false }
      do {
        let result = try await Task.detached(priority: .userInitiated) { [store] in
          try store.importBlackboardProblems(request)
        }.value
        guard origin.isActive(in: s.store) else { return }
        update()
        if let route = try store.boardTourRoute() {
          rememberTeachingPosition(before: result.firstStopID)
          if boardTour?.isTemporary == true { boardTour = .init(route: route) }
          else { boardTour?.replaceRoute(route) }
          boardTour?.select(result.firstStopID)
          if blackboard.enabled { visitLessonStop(route.stops.first { $0.id == result.firstStopID }) }
          if framePreview != nil { framePreview = route }
        }
        if sketchController.activeStroke == nil {
          glideCamera(to: problemCamera(result.firstFrame), persistTarget: !lecturing)
        }
        classroomStats.record(.imported, source, .count(result.count))
        actionNotice = C.imported(result.count)
        focusLayout()
      } catch {
        guard origin.isActive(in: s.store) else { return }
        actionNotice = nil
        s.error = error.localizedDescription
      }
    }
  }

  private func exportClassroomHandout(_ format: ClassroomPanels.Format, mode: HandoutExportOptions.Mode = .classroomNotes,
                                      source: ClassroomTelemetry.Source) {
    guard !classroomBusy, let (url, options) = ClassroomPanels.destination(format, store: store, mode: mode) else { return }
    classroomBusy = true
    let origin = BlackboardClassroom.Origin(store)
    Task { @MainActor in
      defer { classroomBusy = false }
      do {
        try await ClassroomPanels.export(store, to: url, options: options)
        guard origin.isActive(in: s.store) else { return }
        classroomStats.record(.export, source, format == .pdf ? .pdf : .html)
        actionNotice = C.exported
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } catch {
        guard origin.isActive(in: s.store) else { return }
        s.error = error.localizedDescription
      }
    }
  }

  private var classroomViewport: CGRect {
    cameraPose(pendingGlideTarget ?? gestureCamera.target ?? camera).worldRect(in: canvasSize)
  }

  private func classroomProblem(_ stop: BoardTourStop?, viewport: CGRect) -> CGRect? {
    if let stop, case .card = stop.targetKind, let frame = tourBounds(for: stop.targetKind) {
      if !viewport.intersects(frame),
         let primary = problemOwnership.owner(at: CGPoint(x: viewport.midX, y: viewport.midY), active: stop.id)?.primary {
        return CanvasFootprint.displayed(primary)
      }
      return frame
    }
    return pinnedItems.map(\.frame).filter { $0.minY <= viewport.midY }
      .max { $0.minY < $1.minY } ?? pinnedItems.first { $0.frame.intersects(viewport) }?.frame
  }

  private func insertClassroomSpace() throws {
    guard canvasSize.width > 0, canvasSize.height > 0 else { return }
    let viewport = classroomViewport
    let problem = classroomProblem(boardTour?.current, viewport: viewport)
    let next = problem.flatMap { current in
      pinnedItems.map(\.frame.minY).filter { $0 > current.minY }.min()
    }
    let cut = max(problem?.maxY ?? viewport.minY, viewport.minY + viewport.height * 0.65)
    let threshold = min(cut, next ?? cut)
    sketchController.cancelActive()
    let batch = UUID().uuidString
    let count = try store.insertBlackboardSpace(belowY: threshold, delta: 600, batchID: batch)
    // A viewport-only shift is also an undoable batch, even when no marks moved.
    let applied = try count > 0 || store.latestCanvasEditID() == batch
    try refreshClassroomLayout()
    if lecturing && applied { recordLectureEdit(.space(batchID: batch)) }
    actionNotice = applied ? C.spaced : C.alreadyEmpty
  }

  func refreshClassroomLayout() throws {
    if lecturing {
      let latest = try scratchpad.snapshot()
      // Space changes positions only. An external add/remove invalidates indexed ink undo.
      if !scratch.elementsEqual(latest.strokes, by: { $0.id == $1.id }) { resetScratch(latest) }
      else { scratchState = latest }
    }
    update()
    if boardTour?.isTemporary == false || framePreview != nil, let route = try store.boardTourRoute() {
      if boardTour?.isTemporary == false { boardTour?.replaceRoute(route) }
      if framePreview != nil { framePreview = route }
    }
  }

  // Prefer a visible gap. For tall scans, pan to the first free row below the question.
  func classroomPlacement(stop: BoardTourStop?, size: CGSize) -> CGRect? {
    let viewport = classroomViewport
    let zoom = (pendingGlideTarget ?? gestureCamera.target ?? camera).zoom
    guard canvasSize.width > 152, canvasSize.height > 160 else { return nil }
    let area = viewport.insetBy(dx: 76 / zoom, dy: 80 / zoom)
    let problem = classroomProblem(stop, viewport: viewport)
    let next = problem.flatMap { current in pinnedItems.map(\.frame.minY).filter { $0 > current.minY }.min() }
    let left = area.midX - size.width / 2
    let top = problem.map { max(area.minY, $0.maxY + 24) } ?? max(area.minY, area.midY - size.height / 2)
    var box = CGRect(origin: CGPoint(x: left, y: top), size: size)
    let obstacles = entries.map { CanvasFootprint.displayed($0) } + sketches.map(\.bounds) + scratch.map(\.bounds)
    for rect in obstacles.filter({ $0.maxY >= top && $0.minX <= box.maxX && $0.maxX >= box.minX })
      .sorted(by: { $0.minY < $1.minY }) {
      if rect.minY > box.maxY + 12 { break }
      box.origin.y = max(box.minY, rect.maxY + 18)
    }
    if let next, box.maxY + 16 > next { return nil }
    return box
  }

  func showClassroomPlacement(_ box: CGRect) {
    let view = classroomViewport
    var pose = pendingGlideTarget ?? gestureCamera.target ?? camera
    if box.maxY > view.maxY - 80 / pose.zoom || box.minY < view.minY + 60 / pose.zoom {
      pose.y = max(80, (canvasSize.height - box.height * pose.zoom) / 2) - box.minY * pose.zoom
      glideCamera(to: pose, persistTarget: !lecturing)
    }
  }

  func insertFunctionPlot(_ marks: [CanvasSketchElement], request: BlackboardClassroom.PlotRequest) {
    guard blackboard.enabled, request.origin.isActive(in: store), !marks.isEmpty else { return }
    let bounds = marks.reduce(CGRect.null) { $0.union($1.geometryBounds) }
    let viewport = classroomViewport
    let offset = CGSize(width: viewport.midX - bounds.midX, height: viewport.midY - bounds.midY)
    let placed = marks.map { $0.translated(by: offset) }
    appendClassroomMarks(placed, diagram: true)
    guard editableSketches.last?.id == placed.last?.id else { return }
    activateSketchTool(.select)
    sketchController.selection.ids = Set(placed.map(\.id))
    track(.insert, request.source, .plotFunction)
  }

  private func insertClassroomGuide(_ action: BlackboardClassroom.Action, source: ClassroomTelemetry.Source) {
    let marks: [CanvasSketchElement]
    switch action {
    case .axes: marks = BlackboardGuides.axes(origin: .zero)
    case .numberLine: marks = BlackboardGuides.numberLine(origin: .zero)
    case .table: marks = BlackboardGuides.table(origin: .zero)
    default: return
    }
    let bounds = marks.reduce(CGRect.null) { $0.union($1.bounds) }
    guard let box = classroomPlacement(stop: boardTour?.current, size: bounds.size) else {
      actionNotice = AtlasL10n.LectureAI.noSpace
      return
    }
    let offset = CGSize(width: box.minX - bounds.minX, height: box.minY - bounds.minY)
    let placed = marks.map { $0.translated(by: offset) }
    appendClassroomMarks(placed, diagram: true)
    if editableSketches.last?.id == placed.last?.id { track(.insert, source, action.detail) }
    showClassroomPlacement(box)
  }
}
