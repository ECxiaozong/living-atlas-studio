import AppKit
import AtlasCore
import SwiftUI

@MainActor final class PresenterControls: ObservableObject {
  @Published var compact = false
  @Published var autoDim = false {
    didSet { if !autoDim && hovering { hovering = false } }
  }
  @Published var tools = false
  @Published fileprivate(set) var typing = false
  @Published var opacity = 0.68
  @Published var hovering = false
  var backdropOpacity: Double { autoDim && !hovering ? max(0.35, opacity * 0.68) : opacity }
  @Published var wideSolution = false
  @Published private var lessons = Set<String>()

  func showsSolution(stop: String, pages: LectureMath.Pages) -> Bool {
    pages.solution != nil && !lessons.contains(stop)
  }

  @Published private(set) var scrollTarget: (stop: String, id: String, nonce: UUID)?
  private var linkedProgress: [String: [String: Bool]] = [:]
  @Published private(set) var currentSection: [String: String] = [:]

  func didScroll(to id: String, stop: String) {
    linkedProgress[stop] = progress[stop] ?? [:]
    if currentSection[stop] != id { currentSection[stop] = id }
  }

  func jump(to id: String, stop: String) {
    didScroll(to: id, stop: stop)
    scrollTarget = (stop, id, UUID())
  }

  func showSolution(_ enabled: Bool, stop: String, pages: LectureMath.Pages) {
    guard let page = pages.solution, enabled != showsSolution(stop: stop, pages: pages) else { return }
    scrollTarget = nil
    guard enabled else { lessons.insert(stop); return }
    lessons.remove(stop)
    guard pages.sections.count >= 2 else { return }
    let checked = progress[stop] ?? [:]
    // Only new lesson progress can supersede a manual scroll or a previous jump.
    guard linkedProgress[stop] != checked,
      let id = LectureNavigationEngine.bestSolutionSection(forLessonMarkdown: pages.lesson.text,
      checked: checked, activeStepID: nil, visibleLessonText: nil, in: pages.sections,
      solutionMarkdown: page.text, stepIDs: pages.lesson.ids) else { return }
    jump(to: id, stop: stop)
  }

  let offsets = LectureMath.Offsets()
  @Published var progress: [String:[String:Bool]] = [:]
  @Published var drafts: [String:String] = [:]
  static let defaultFontSize: CGFloat = 16.5
  @Published var fontSize = defaultFontSize
  @Published var started: Date?
  @Published var elapsed: TimeInterval = 0

  func start() { if started == nil { started = .now } }
  func pause() {
    if let started { elapsed += max(0, Date.now.timeIntervalSince(started)) }
    started = nil
  }
  func reset() { started = nil; elapsed = 0 }
  func resize(_ increment: CGFloat) { fontSize = min(54, max(14, fontSize + increment)) }
}

@MainActor final class PresenterTeleprompterPanel: NSPanel, NSWindowDelegate {
  let controls = PresenterControls()
  var placeDiagram: ((LectureInlineDiagram, Int, BoardTourStop) -> Bool)?
  private let sizes: LectureNavigationEngine.WindowSizeMemory
  private var sizeMode: LectureNavigationEngine.Page { controls.wideSolution ? .solution : .lesson }

  var layoutChanged: (() -> Void)?
  func windowDidMove(_ notification: Notification) { layoutChanged?() }
  func windowDidResize(_ notification: Notification) { layoutChanged?() }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard !controls.compact else { return }
    sizes.save(frame.size, for: sizeMode)
  }

  func toggleWideSolution() {
    guard !controls.compact else { return }
    controls.wideSolution.toggle()
    setAnchoredSize(sizes.size(for: sizeMode))
  }

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    // Without a display AppKit collapses even a restored frame to its minimum height.
    guard screen != nil || NSScreen.main != nil else { return frameRect }
    return super.constrainFrameRect(frameRect, to: screen)
  }

  private func setAnchoredSize(_ size: CGSize) {
    let area = (screen ?? NSScreen.main)?.visibleFrame ?? .infinite
    let target = CGSize(width: size.width, height: max(contentMinSize.height, size.height))
    setFrame(LectureNavigationEngine.anchoredFrame(current: frame, targetSize: target, in: area), display: true)
  }

  var dismissed: (() -> Void)?
  private var expandedFrame: NSRect?
  private weak var drawingWindow: NSWindow?
  override var canBecomeKey: Bool { controls.typing }
  override var canBecomeMain: Bool { false }
  override var sharingType: NSWindow.SharingType {
    get { .none }
    set { super.sharingType = .none }
  }

  func handleFontShortcut(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard flags == .command || flags == [.command, .shift] else { return false }
    switch event.canvasShortcut {
    case "+", "=": controls.resize(2)
    case "-" where flags == .command: controls.resize(-2)
    case "0" where flags == .command: controls.fontSize = PresenterControls.defaultFontSize
    default: return false
    }
    return true
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, handleFontShortcut(event) { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    handleFontShortcut(event) || super.performKeyEquivalent(with: event)
  }

  func beginTyping() {
    guard !controls.typing else { return }
    drawingWindow = NSApp.keyWindow
    controls.typing = true
    makeKey()
  }

  func resumeDrawing() {
    guard controls.typing else { return }
    controls.typing = false
    drawingWindow?.makeKey()
    drawingWindow = nil
  }

  func windowDidResignKey(_ notification: Notification) {
    // A click in another window can leave AppKit's field editor installed.
    guard controls.typing else { return }
    controls.typing = false
    drawingWindow = nil
  }

  func setCompact(_ compact: Bool) {
    guard compact != controls.compact else { return }
    assistant?.telemetry?.record(.compact, .teleprompter, compact ? .on : .off)
    controls.compact = compact
    if compact {
      resumeDrawing()
      expandedFrame = frame
      contentMinSize = NSSize(width: 320, height: 54)
      var strip = frameRect(forContentRect: CGRect(x: 0, y: 0, width: frame.width, height: contentMinSize.height))
      strip.origin = CGPoint(x: frame.minX, y: frame.maxY - strip.height)
      setFrame(strip, display: true)
    } else if let original = expandedFrame {
      contentMinSize = NSSize(width: 380, height: 400)
      setAnchoredSize(original.size)
    }
  }

  func dim(hover: Bool) {
    guard controls.autoDim, controls.hovering != hover else { return }
    controls.hovering = hover
  }

  private var host: NSHostingView<PresenterView>?

  let assistant: LectureAI?

  init(assistant: LectureAI? = nil, defaults: UserDefaults = .standard) {
    self.assistant = assistant
    let memory = LectureNavigationEngine.windowSizeMemory(defaults: defaults)
    sizes = memory
    super.init(contentRect: CGRect(origin: .zero, size: memory.size(for: .lesson)),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
    delegate = self
    title = AtlasL10n.Lecture.prompter
    appearance = NSAppearance(named: .darkAqua)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = false
    animationBehavior = .none
    isReleasedWhenClosed = false
    isFloatingPanel = true
    becomesKeyOnlyIfNeeded = true
    level = .floating
    collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    contentMinSize = NSSize(width: 380, height: 400)
    super.sharingType = .none
    standardWindowButton(.closeButton)?.isHidden = true
    standardWindowButton(.miniaturizeButton)?.isHidden = true
    standardWindowButton(.zoomButton)?.isHidden = true
  }

  func dockTopRight(near reference: NSWindow?) {
    guard let screen = reference?.screen ?? NSScreen.main else { center(); return }
    let area = screen.visibleFrame
    let origin = CGPoint(
      x: max(area.minX + 16, area.maxX - frame.width - 20),
      y: max(area.minY + 16, area.maxY - frame.height - 16)
    )
    setFrame(LectureNavigationEngine.anchoredFrame(current: CGRect(origin: origin, size: frame.size),
      targetSize: frame.size, in: area), display: true)
  }

  // Legacy sharing hint only. ScreenCaptureKit may still include this window.
  func display(_ playback: BoardTourPlayback, remote: LectureRemote) {
    super.sharingType = .none
    assistant?.move(to: playback.current)
    let pages = LectureMath.Pages(playback.current?.speakerNote ?? "")
    let view = PresenterView(pages: pages, assistant: assistant, playback: playback, remote: remote, controls: controls,
      closePanel: { [weak self] in self?.close() }, wide: { [weak self] in self?.toggleWideSolution() },
      placeDiagram: placeDiagram,
      compact: { [weak self] in self?.setCompact($0) }, dim: { [weak self] in self?.dim(hover: $0) },
      beginTyping: { [weak self] in self?.beginTyping() },
      resume: { [weak self] in self?.resumeDrawing() })
    if let host { host.rootView = view }
    else {
      let host = NSHostingView(rootView: view)
      host.sizingOptions = []
      self.host = host
      contentView = host
    }
  }

  var closeSource = ClassroomTelemetry.Source.teleprompter

  override func close() {
    orderOut(nil)
    let onDismiss = dismissed
    dismissed = nil
    placeDiagram = nil
    if onDismiss != nil { assistant?.telemetry?.record(.close, closeSource) }
    assistant?.close()
    resumeDrawing()
    onDismiss?()
    super.close()
    contentView = nil
    host = nil
  }
}

private struct PresenterGlassBackdrop: NSViewRepresentable {
  final class Glass: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Glass {
    let view = Glass()
    view.material = .hudWindow
    view.blendingMode = .behindWindow
    view.state = .active
    view.isEmphasized = false
    return view
  }

  func updateNSView(_ view: Glass, context: Context) {}
}

private struct PresenterDragHandle: NSViewRepresentable {
  final class Handle: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
  }
  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ view: Handle, context: Context) {}
}

private struct PresenterButton: NSViewRepresentable {
  let label, icon: String
  let identifier: String?
  let emphasized: Bool
  let action: () -> Void

  final class Control: NSButton {
    var invoke: (() -> Void)?
    var emphasized = false { didSet { needsDisplay = true } }
    private var hovering = false { didSet { needsDisplay = true } }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc func activate() { invoke?() }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    // Track the original press through mouse-up without a modal tracking loop.
    // Allow a small pen drift even for presses near the edge of the button.
    private func containsPress(_ event: NSEvent) -> Bool {
      bounds.insetBy(dx: -3, dy: -3).contains(convert(event.locationInWindow, from: nil))
    }
    private var trackingPress = false
    override func mouseDown(with event: NSEvent) {
      trackingPress = isEnabled
      isHighlighted = trackingPress
    }
    override func mouseDragged(with event: NSEvent) {
      isHighlighted = trackingPress && isEnabled && containsPress(event)
    }
    override func mouseUp(with event: NSEvent) {
      guard trackingPress else { return }
      trackingPress = false
      isHighlighted = false
      if isEnabled && containsPress(event) { sendAction(action, to: target) }
    }

    override func draw(_ dirtyRect: NSRect) {
      let color: NSColor = .white
      let alpha: CGFloat = isHighlighted ? 0.42 : hovering ? 0.22 : emphasized ? 0.16 : 0
      if isEnabled && alpha > 0 {
        color.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
      }
      super.draw(dirtyRect)
    }
  }

  func makeNSView(context: Context) -> Control {
    let button = Control()
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.target = button
    button.action = #selector(Control.activate)
    button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways],
      owner: button, userInfo: nil))
    return button
  }

  func updateNSView(_ button: Control, context: Context) {
    button.image = NSImage(systemSymbolName: icon, accessibilityDescription: label)
    button.toolTip = label
    button.setAccessibilityLabel(label)
    button.setAccessibilityIdentifier(identifier)
    button.contentTintColor = .white
    button.emphasized = emphasized
    button.isEnabled = context.environment.isEnabled
    button.invoke = action
  }
}

struct PresenterPillButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.callout.weight(.medium)).lineLimit(1)
      .padding(.horizontal, 9).frame(minHeight: 25)
      .foregroundStyle(.white.opacity(enabled ? 0.94 : 0.45))
      .background(.white.opacity(configuration.isPressed ? 0.22 : 0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.15), lineWidth: 0.75))
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  }
}

private struct PresenterView: View {
  let pages: LectureMath.Pages
  let assistant: LectureAI?
  let playback: BoardTourPlayback
  let remote: LectureRemote
  @ObservedObject var controls: PresenterControls
  @ViewState private var showFontSize = false
  let closePanel, wide: () -> Void
  let placeDiagram: ((LectureInlineDiagram, Int, BoardTourStop) -> Bool)?
  let compact, dim: (Bool) -> Void
  let beginTyping, resume: () -> Void

  @ViewBuilder private func notes(_ stop: BoardTourStop) -> some View {
    let solution = Binding(get: { controls.showsSolution(stop: stop.id, pages: pages) }, set: { value in
      assistant?.telemetry?.record(.tab, .teleprompter, value ? .solution : .lesson)
      controls.showSolution(value, stop: stop.id, pages: pages)
      resume()
    })
    if let assistant {
      LectureAssistantView(ai: assistant, size: controls.fontSize, resume: resume,
        split: pages.solution != nil, solution: solution) {
          reader(stop, solution: solution.wrappedValue)
        }
    } else {
      if pages.solution != nil {
        Picker(AtlasL10n.LectureAI.script, selection: solution) {
          Text(AtlasL10n.LectureAI.lesson).tag(false)
          Text(AtlasL10n.LectureAI.solution).tag(true)
        }.labelsHidden().pickerStyle(.segmented)
      }
      reader(stop, solution: solution.wrappedValue)
    }
  }

  @ViewBuilder private func reader(_ stop: BoardTourStop, solution: Bool) -> some View {
    let page = solution ? (pages.solution ?? pages.lesson) : pages.lesson
    let key = stop.id + (solution ? ".solution" : ".lesson")
    let target = solution && controls.scrollTarget?.stop == stop.id ? controls.scrollTarget : nil
    if solution { navigation(stop.id) }
    if !solution, page.text.isEmpty, let assistant {
      VStack(spacing: 12) {
        Text(AtlasL10n.Lecture.noNote).foregroundStyle(.white.opacity(0.72))
        Button(AtlasL10n.Lecture.generateBrief) {
          resume()
          assistant.choose(.brief)
        }.buttonStyle(PresenterPillButtonStyle())
          .disabled(assistant.busy || assistant.circling)
          .help(AtlasL10n.LectureAI.prepScope)
          .accessibilityIdentifier("presenter.empty.generateBrief")
      }.frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
    } else {
      LectureMath(markdown: page.text.isEmpty ? AtlasL10n.Lecture.noNote : page.text,
        size: controls.fontSize, darkCurtain: true, checked: controls.progress[stop.id] ?? [:], toggle: { id, checked in
          assistant?.telemetry?.record(.check, .teleprompter, checked ? .on : .off)
          controls.progress[stop.id, default: [:]][id] = checked
          resume()
        }, stepIDs: page.ids, page: key, offsets: controls.offsets, isSolution: solution,
        sections: solution ? pages.sections : [], scrollTarget: target.map { ($0.id, $0.nonce) },
        onSectionScroll: { controls.didScroll(to: $0, stop: stop.id) },
        placeDiagram: placeDiagram.map { place in { diagram, step in place(diagram, step, stop) } })
        .id(stop.id).frame(minHeight: 60, maxHeight: .infinity)
    }
  }

  @ViewBuilder private func navigation(_ stop: String) -> some View {
    let primary = LectureNavigationEngine.primarySections(in: pages.sections)
    let current = pages.sections.first { $0.id == controls.currentSection[stop] }
    let active = current?.parentID ?? current?.id ?? primary.first?.id ?? ""
    let steps = LectureNavigationEngine.childSteps(of: active, in: pages.sections)
    if primary.count >= 2 || (primary.count == 1 && steps.count >= 2) {
      HStack(spacing: 5) {
        ScrollViewReader { scroll in
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
              ForEach(primary) { section in
                Button {
                  resume()
                  controls.jump(to: section.id, stop: stop)
                } label: {
                  Text(section.shortLabel).font(.caption.weight(.medium)).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(active == section.id ? Color.white.opacity(0.18) : .white.opacity(0.09), in: Capsule(style: .circular))
                }
                .buttonStyle(.plain).help(section.heading).accessibilityLabel(section.heading).id(section.id)
              }
            }
          }
          .onChange(of: active, initial: true) { _, id in scroll.scrollTo(id, anchor: .center) }
        }
        if !steps.isEmpty {
          Menu(AtlasL10n.Lecture.steps) {
            ForEach(steps) { step in
              Button(step.heading) {
                resume()
                controls.jump(to: step.id, stop: stop)
              }
            }
          }
          .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
        }
      }.fixedSize(horizontal: false, vertical: true)
    }
  }

  private func headerButton(_ title: String, icon: String, identifier: String? = nil, emphasized: Bool = false,
                            action: @escaping () -> Void) -> some View {
    PresenterButton(label: title, icon: icon, identifier: identifier, emphasized: emphasized, action: action)
      .frame(width: 32, height: 30)
  }

  @ViewBuilder private var stopCounter: some View {
    if !playback.route.stops.isEmpty {
      Text(AtlasL10n.Lecture.stopCounter(playback.index + 1, playback.route.stops.count))
        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
        .foregroundStyle(AtlasPalette.gold.opacity(0.95))
        .padding(.horizontal, 7.5).padding(.vertical, 3)
        .background(AtlasPalette.gold.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(AtlasPalette.gold.opacity(0.36), lineWidth: 0.75)
        }
        .fixedSize()
        .accessibilityIdentifier("presenter.position")
    }
  }

  private var strip: some View {
    HStack {
      HStack {
        stopCounter
        Text(playback.current?.title ?? AtlasL10n.Lecture.prompter).bold().lineLimit(1)
        Spacer()
        Text(playback.current?.curtainSummary ?? LectureMath.keyValue(playback.current?.speakerNote ?? "") ?? "")
          .foregroundStyle(Color.mint).lineLimit(1)
      }.frame(height: 30).overlay { PresenterDragHandle() }
      headerButton(AtlasL10n.Blackboard.expand, icon: "rectangle.expand.vertical") { compact(false) }
      headerButton(AtlasL10n.Canvas.关闭, icon: "xmark", identifier: "presenter.close", action: closePanel)
    }.padding(.horizontal, 12)
  }

  private var timer: some View {
    HStack {
      TimelineView(.periodic(from: .now, by: 1)) { time in
        let seconds = Int(controls.elapsed + max(0, controls.started.map { time.date.timeIntervalSince($0) } ?? 0))
        Text(String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
          .font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.78))
      }
      Button(controls.started == nil ? AtlasL10n.Lecture.start : AtlasL10n.Lecture.pause,
        systemImage: controls.started == nil ? "play.fill" : "pause.fill") {
        if controls.started == nil { controls.start() } else { controls.pause() }
      }.labelStyle(.iconOnly).help(controls.started == nil ? AtlasL10n.Lecture.start : AtlasL10n.Lecture.pause)
      Button(AtlasL10n.Lecture.reset, systemImage: "arrow.counterclockwise") { controls.reset() }
        .labelStyle(.iconOnly).help(AtlasL10n.Lecture.reset)
      Spacer()
      Button("A−") { controls.resize(-2) }.accessibilityLabel(AtlasL10n.Lecture.smaller)
      Button("A+") { controls.resize(2) }.accessibilityLabel(AtlasL10n.Lecture.larger)
    }.buttonStyle(PresenterPillButtonStyle())
  }

  var body: some View {
    Group { if controls.compact { strip } else { fullPanel } }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        ZStack {
          PresenterGlassBackdrop().allowsHitTesting(false)
          Color(red: 0.065, green: 0.09, blue: 0.125).opacity(controls.backdropOpacity)
            .animation(.easeOut(duration: 0.14), value: controls.backdropOpacity)
            .allowsHitTesting(false)
        }.allowsHitTesting(false)
      }
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay {
        VStack(spacing: 0) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.06), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.06)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.5)
          Spacer(minLength: 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(false)
      }
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(.white.opacity(0.22), lineWidth: 0.9).allowsHitTesting(false))
      .foregroundStyle(Color.white.opacity(0.94))
      .tint(.mint)
      .environment(\.colorScheme, .dark)
      .ignoresSafeArea()
      .overlay(alignment: .bottomTrailing) {
        if showFontSize {
          Text(AtlasL10n.Lecture.fontPoints(controls.fontSize.formatted()))
            .font(.callout.monospacedDigit()).padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(.white).background(.black.opacity(0.78), in: Capsule(style: .circular))
            .padding(12).allowsHitTesting(false).accessibilityIdentifier("presenter.fontSize")
            .task(id: controls.fontSize) {
              do { try await Task.sleep(for: .seconds(1)) } catch { return }
              showFontSize = false
            }
        }
      }
      .onChange(of: controls.fontSize) { _, _ in showFontSize = true }
      .onHover(perform: dim)
      .onChange(of: controls.tools) { _, _ in resume() }
      .onChange(of: playback.current?.id) { _, _ in resume() }
  }

  private var fullPanel: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 5) {
        headerButton(AtlasL10n.Tour.previous, icon: "arrow.left") { remote.step(.previous) }
          .disabled(!playback.canStep(.previous))
        headerButton(AtlasL10n.Tour.next, icon: "arrow.right") { remote.step(.next) }
          .disabled(!playback.canStep(.next))
        stopCounter
        Text(playback.current?.title ?? AtlasL10n.Tour.empty)
          .font(.headline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
          .overlay { PresenterDragHandle() }
        Divider().frame(height: 16)
        headerButton(controls.wideSolution ? AtlasL10n.Lecture.narrow : AtlasL10n.Lecture.wide,
          icon: controls.wideSolution ? "arrow.right.and.left" : "arrow.left.and.right",
          identifier: "presenter.wide", emphasized: controls.wideSolution, action: wide)
        headerButton(AtlasL10n.Blackboard.presenterTools, icon: "gearshape",
          identifier: "presenter.tools", emphasized: controls.tools) {
          resume()
          controls.tools.toggle()
        }
        headerButton(AtlasL10n.Blackboard.peek, icon: "rectangle.compress.vertical") { compact(true) }
        headerButton(AtlasL10n.Canvas.关闭, icon: "xmark", identifier: "presenter.close", action: closePanel)
      }
      Rectangle()
        .fill(
          LinearGradient(
            colors: [.white.opacity(0.03), .white.opacity(0.14), .white.opacity(0.03)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 0.75)
      if playback.covered {
        Button(AtlasL10n.Classroom.reveal, systemImage: "eye") {
          remote.reveal()
          resume()
        }
        .buttonStyle(PresenterPillButtonStyle())
        .background(.mint.opacity(0.16), in: Capsule(style: .circular))
        .help(AtlasL10n.Classroom.reveal + " (U)")
        .accessibilityIdentifier("presenter.revealAnswer")
      }
      if controls.tools { readingControls }
      if let stop = playback.current { notes(stop) }
    }
    .padding(12)
  }

  private var readingControls: some View {
    VStack(spacing: 4) {
      HStack(spacing: 8) {
        Image(systemName: "circle.lefthalf.filled").help(AtlasL10n.Blackboard.opacity)
        Slider(value: $controls.opacity, in: 0.35...0.95) { Text(AtlasL10n.Blackboard.opacity) }
          .labelsHidden().help(AtlasL10n.Blackboard.opacity)
        Text(controls.opacity, format: .percent.precision(.fractionLength(0)))
          .monospacedDigit().frame(width: 34)
        Toggle(AtlasL10n.Blackboard.dim, isOn: Binding(get: { controls.autoDim }, set: { enabled in
          controls.autoDim = enabled
          if enabled { dim(true) }
        })).font(.caption)
          .toggleStyle(.switch).controlSize(.small).fixedSize()
      }.font(.caption)
      timer
      if let journal = remote.journal, let stop = playback.current {
        ObservationBar(controls: controls, journal: journal, stop: stop, beginTyping: beginTyping, resume: resume)
          .id(stop.id)
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 6)
    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(AtlasPalette.gold.opacity(0.22), lineWidth: 0.75)
        .allowsHitTesting(false)
    }
  }
}
