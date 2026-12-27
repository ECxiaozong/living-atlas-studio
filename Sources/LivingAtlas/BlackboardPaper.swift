import AtlasCore
import SwiftUI

struct PaperMeltImage: View {
  let image: NSImage
  @Environment(\.colorScheme) private var colorScheme
  var body: some View {
    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
      .blendMode(colorScheme == .dark ? .normal : .multiply)
  }
}

struct BlackboardTextMaterial: View {
  let text: String
  let size: CGFloat
  let hex: String

  var body: some View {
    Group {
      if text.contains("$") {
        LectureMath(markdown: text, size: size, ink: hex).allowsHitTesting(false)
      } else {
        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
          ?? AttributedString(text)).font(.system(size: size)).foregroundStyle(BlackboardPaper.ink(hex))
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct BlackboardPaper: View {
  let flight: CanvasGestureCamera?
  let camera: MapCamera

  static let paper = AtlasPalette.adaptive(0xFAF8F2, 0x181A1D)

  static func isCharcoal(_ hex: String) -> Bool {
    let value = hex.uppercased()
    return value == BlackboardSettings.inks[0] || value == "#1E1E1E"
  }

  static func ink(_ hex: String) -> Color {
    let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0x1C2127
    if isCharcoal(hex) { return AtlasPalette.adaptive(rgb, 0xFAF8F2) }
    switch rgb {
    case 0xC93B32: return AtlasPalette.adaptive(rgb, 0xF06A60)
    case 0x1F5FA8: return AtlasPalette.adaptive(rgb, 0x6AB0F3)
    case 0x247A4B: return AtlasPalette.adaptive(rgb, 0x5CC489)
    default: return AtlasPalette.color(rgb)
    }
  }

  var body: some View {
    let pose = flight?.target ?? camera
    let step = BlackboardSettings.grid * pose.zoom
    let grid = AtlasPalette.adaptive(0x8C8576, 0xC6D0D8)
    Canvas { context, size in
      guard step > 5 else { return }
      let t = min(1, (step - 5) / 5)
      let fade = t * t * (3 - 2 * t)
      var minor = Path(), major = Path()
      let x0 = (pose.x.truncatingRemainder(dividingBy: step) + step).truncatingRemainder(dividingBy: step)
      let y0 = (pose.y.truncatingRemainder(dividingBy: step) + step).truncatingRemainder(dividingBy: step)
      for x in stride(from: x0, through: size.width, by: step) {
        let worldIdx = Int(round((x - pose.x) / step))
        if worldIdx.isMultiple(of: 5) {
          major.move(to: .init(x: x, y: 0)); major.addLine(to: .init(x: x, y: size.height))
        } else {
          minor.move(to: .init(x: x, y: 0)); minor.addLine(to: .init(x: x, y: size.height))
        }
      }
      for y in stride(from: y0, through: size.height, by: step) {
        let worldIdx = Int(round((y - pose.y) / step))
        if worldIdx.isMultiple(of: 5) {
          major.move(to: .init(x: 0, y: y)); major.addLine(to: .init(x: size.width, y: y))
        } else {
          minor.move(to: .init(x: 0, y: y)); minor.addLine(to: .init(x: size.width, y: y))
        }
      }
      context.stroke(minor, with: .color(grid.opacity(0.07 * fade)), lineWidth: 0.5)
      context.stroke(major, with: .color(grid.opacity(0.14 * fade)), lineWidth: 0.65)
    }.background(Self.paper).allowsHitTesting(false)
  }
}

extension MapCamera {
  static func problem(_ bounds: CGRect) -> Self {
    var pose = Self()
    pose.overview = false
    pose.zoom = 1
    pose.x = 56 - bounds.minX
    pose.y = 72 - bounds.minY
    return pose
  }
}

struct PenBag: View {
  let board: MapOverview
  @ViewState private var showing = false
  private typealias C = AtlasL10n.Classroom

  var body: some View {
    let presets = board.penPresets
    HStack(spacing: 3) {
      ForEach(presets.prefix(board.activePenPreset == 5 ? 5 : 4), id: \.slot) { preset in
        if let slot = preset.slot { pen(preset, slot: slot) }
      }
      HStack(spacing: 0) {
        thickness(0.8, diameter: 4, label: C.fine)
        thickness(1.4, diameter: 7, label: C.medium)
        thickness(2.4, diameter: 11, label: C.bold)
      }
    }
    .background {
      // Keep one inspector host alive across keyboard switches and slider drags.
      PenPopover(showing: $showing, style: board.penBinding, presets: presets,
        selectSlot: { board.selectPen($0, source: .bar) }, onClose: board.focusLayout,
        slotRect: CGRect(x: CGFloat((board.activePenPreset ?? 1) - 1) * 39, y: 0, width: 36, height: 30))
    }
    .onChange(of: board.activePenPreset) { _, slot in if slot == nil { showing = false } }
  }

  private func pen(_ preset: CanvasSketchStyle, slot: Int) -> some View {
    let active = board.activePenPreset == slot
    let style = active ? board.sketchStyle : preset
    let color = style.displayColor
    let name = C.penSlot(slot)
    return Button {
      if active { showing.toggle() }
      else {
        showing = false
        board.selectPen(slot, source: .bar)
      }
    } label: {
      HStack(spacing: 3) {
        VStack(spacing: 2) {
          Image(systemName: style.highlighter ? "highlighter" : "pencil.tip")
            .font(.system(size: 14, weight: .semibold))
          Capsule(style: .circular).frame(width: 15, height: min(5, max(1, style.width * 1.6)))
        }.foregroundStyle(color)
        Text(String(slot)).font(.system(size: 10, weight: .semibold, design: .rounded))
          .foregroundStyle(AtlasPalette.ink)
      }
      .frame(width: 36, height: 30)
      .background(active ? color.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
      .overlay { if active { RoundedRectangle(cornerRadius: 8).strokeBorder(AtlasPalette.ink, lineWidth: 1.3) } }
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(active ? name + " · " + AtlasL10n.Blackboard.penSettings : name)
      .accessibilityValue(style.colorHex + String(format: " · %.1f pt", style.width))
      .accessibilityAddTraits(active ? .isSelected : [])
      .accessibilityIdentifier(active ? "canvas.sketch.pen-settings" : "blackboard.pen.\(slot)")
      .help(name + " (⌥\(slot)) · " + AtlasL10n.Blackboard.penSettings)
  }

  private func thickness(_ width: Double, diameter: CGFloat, label: String) -> some View {
    let selected = board.activePenPreset != nil && abs(board.sketchStyle.width - width) < 0.001
    let title = label + String(format: " %.1f", width)
    return Button { board.setPenWidth(width) } label: {
      Circle().fill(AtlasPalette.ink).frame(width: diameter, height: diameter)
        .frame(width: 22, height: 22)
        .overlay { if selected { Circle().strokeBorder(AtlasPalette.umber, lineWidth: 1) } }
        .frame(width: 25, height: 30).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(title).help(title)
      .accessibilityIdentifier("blackboard.width.\(width)")
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

extension MapOverview {
  func adoptBlackboard(_ value: BlackboardSettings) {
    if blackboard.enabled != value.enabled {
      previousPenSlot = 2
      sketchStyle = value.enabled ? .savedPen(1, defaults: s.defaults) : CanvasSketchStyle()
      if value.enabled { camera.zoom = 1; camera.overview = false }
    }
    blackboard = value
    if s.store === store, s.blackboardActive != value.enabled { s.blackboardActive = value.enabled }
    coordinates.surface?.zoomLocked = value.zoomLocked
  }

  func changeBlackboard(_ value: BlackboardSettings) throws {
    try store.setBlackboardSettings(value)
    if value.enabled && !blackboard.enabled && lessonSession == nil { visitLessonStop(nil) }
    if !value.enabled { finishLessonSession() }
    adoptBlackboard(value)
    problems = value.enabled ? try store.boardTourRoute()?.stops.filter { $0.fixedZoom == 1 } ?? [] : []
    s.canvasViews = try store.canvasViews()
  }

  func toggleBlackboard(source: ClassroomTelemetry.Source = .menu) {
    if blackboard.enabled { endOneClickClass(source: source) }
    else {
      s.perform {
        try changeBlackboard(.init(true))
        track(.enter, source)
      }
    }
  }

  func actualWritingSize() {
    var pose = gestureCamera.target ?? camera
    pose.overview = false
    pose.scale(1 / pose.zoom, at: CGPoint(x: canvasSize.width/2, y: canvasSize.height/2))
    glideCamera(to: pose, persistTarget: !lecturing)
  }

  func choosePen(_ index: Int) {
    sketchController.cancelActive()
    sketchController.selection.reset()
    if sketchStyle.slot != index { previousPenSlot = sketchStyle.slot ?? (index == 1 ? 2 : 1) }
    sketchStyle = .savedPen(index, defaults: s.defaults)
    activateSketchTool(.pen)
    focusLayout()
  }

  func quickInk(_ hex: String) {
    if activePenPreset == nil { selectPen(sketchStyle.slot ?? 1, source: .bar) }
    penBinding.wrappedValue.strokeHex = hex
    focusLayout()
  }

  var penPresets: [CanvasSketchStyle] {
    (1...5).map { CanvasSketchStyle.savedPen($0, defaults: s.defaults) }
  }

  func cyclePen() {
    choosePen(previousPenSlot == sketchStyle.slot ? (previousPenSlot == 1 ? 2 : 1) : previousPenSlot)
  }

  func setPenWidth(_ width: Double) {
    if activePenPreset == nil { selectPen(sketchStyle.slot ?? 1, source: .bar) }
    penBinding.wrappedValue.width = width
    focusLayout()
  }

  var activePenPreset: Int? {
    guard sketchBarOpen, sketchTool == .pen else { return nil }
    return sketchStyle.slot
  }

  @ViewBuilder func bareMaterial(_ meta: BoardPlacement, content: BoardCard) -> some View {
    if let hash = meta.imageAsset {
      BoardImageCard(hash: hash, store: store, cache: boardImages, native: true) { image in
        Group {
          if let image { PaperMeltImage(image: image) } else { Color.clear }
        }
      }
    } else {
      BlackboardTextMaterial(text: content.body.isEmpty ? content.title : content.body,
        size: meta.lectureSize ?? 24, hex: meta.inkHex ?? BlackboardSettings.inks[0])
    }
  }

  func setQuestionPin(_ pinned: Bool) {
    pinQuestion = pinned
    track(.pin, .rail, pinned ? .on : .off)
  }

  @ViewBuilder var blackboardZoomReset: some View {
    if abs(camera.zoom - 1) > 0.015 {
      Button {
        classroomZoom("1", source: .hud)
        focusLayout()
      } label: {
        Text(camera.zoom.formatted(.percent.precision(.fractionLength(0))) + " · " + AtlasL10n.Classroom.resetZoom)
          .font(.callout.monospacedDigit().weight(.medium))
          .padding(.horizontal, 6).frame(height: 28).contentShape(Capsule(style: .circular))
      }
      .buttonStyle(.plain)
      .help(AtlasL10n.Classroom.actual + " (⌘1)")
      .accessibilityIdentifier("blackboard.actualSize")
      .atlasFloatingBar()
      .padding(.leading, 12).padding(.bottom, BoardPresentationHUD.bottomPadding)
    }
  }
}

extension BoardTourStop {
  // Match the question marker first. In "B8 第 20 题", 8 is a paper code.
  func railNumber(_ index: Int) -> String {
    let name = title.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? title
    let value = name.firstMatch(of: #/第\s*([0-9]{1,3})\s*题/#)?.1
      ?? name.firstMatch(of: #/(?:^|\s)(?:[Qq]\s*)?([0-9]{1,3})(?:\s*题|[.、:：．\s]|$)/#)?.1
    if let value, let number = Int(value), number > 0 { return String(number) }
    return String(format: "%02d", index + 1)
  }
}

enum PinnedMaterial: Equatable {
  case image(String)
  case text(String, size: CGFloat, ink: String)

  @MainActor @ViewBuilder
  func view(width: CGFloat, height: CGFloat, originalWidth: CGFloat, store: AtlasStore, cache: BoardImageCache) -> some View {
    switch self {
    case .image(let hash):
      BoardImageCard(hash: hash, store: store, cache: cache, native: true) { image in
        Group {
          if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
              .anchorPreference(key: LecturePinAnchor.self, value: .bounds) { $0 }
          } else { ProgressView().controlSize(.small) }
        }.frame(width: width, height: height, alignment: .topLeading)
      }
    case .text(let prompt, let size, let ink):
      BlackboardTextMaterial(text: prompt, size: max(14, size * min(1, width / max(1, originalWidth))), hex: ink)
        .frame(width: width, height: height, alignment: .topLeading)
    }
  }
}

struct PinnedProblem {
  let stop: BoardTourStop
  let material: PinnedMaterial
  let frame: CGRect

  static func items(_ stops: [BoardTourStop], entries: [MapEntry], cards: [String: BoardCard]) -> [Self] {
    let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    return stops.compactMap { stop in
      guard case .card(let id) = stop.targetKind, let entry = map[id],
        let meta = entry.board else { return nil }
      let material: PinnedMaterial
      if meta.presentation == .blackboardImage, let hash = meta.imageAsset {
        material = .image(hash)
      } else if meta.presentation == .blackboardText, let card = cards[entry.target] {
        let prompt = BoardWidgetDescriptor.extract(from: card.body).displayMarkdown
        material = .text(prompt.isEmpty ? card.title : prompt,
          size: meta.lectureSize ?? 24, ink: meta.inkHex ?? BlackboardSettings.inks[0])
      } else { return nil }
      return Self(stop: stop, material: material, frame: CanvasFootprint.displayed(entry))
    }
  }

  static func visible(_ items: [Self], camera: MapCamera, tour: BoardTourPlayback?, top: CGFloat) -> Self? {
    let item: Self?
    if let tour {
      guard !tour.covered || tour.current?.curtainSummary?.isEmpty == false else { return nil }
      item = items.first { $0.stop.id == tour.current?.id }
    } else {
      item = items.filter { camera.y + $0.frame.minY * camera.zoom < top }
        .max { $0.frame.minY < $1.frame.minY }
    }
    guard let item, camera.y + item.frame.minY * camera.zoom < top else { return nil }
    return item
  }
}

extension MapOverview {
  var pinInset: CGFloat { 58 }
  var pinnedItems: [PinnedProblem] { PinnedProblem.items(problems, entries: entries, cards: boardCards) }
  @ViewBuilder var pinnedQuestion: some View {
    if !problems.isEmpty {
      PinnedQuestionView(items: pinnedItems, tour: boardTour, flight: gestureCamera, camera: camera,
        store: store, cache: boardImages, size: canvasSize, top: pinInset, large: $largeQuestion,
        close: { setQuestionPin(false) }, jump: { problem in
          track(.jump, .rail)
          if boardTour != nil { frameBoardTourStop() }
          else { visitLessonStop(problem.stop); glideCamera(to: .problem(problem.frame)) }
        })
    }
  }
}

/// Only the small overlay observes the presentation camera. The source is
/// the original question, never the teacher's notes or the answer curtain.
private struct PinnedQuestionView: View {
  let items: [PinnedProblem]
  let tour: BoardTourPlayback?
  let flight: CanvasGestureCamera
  let camera: MapCamera
  let store: AtlasStore
  let cache: BoardImageCache
  let size: CGSize
  let top: CGFloat
  @Binding var large: Bool
  let close: () -> Void
  let jump: (PinnedProblem) -> Void

  var body: some View {
    if let problem = PinnedProblem.visible(items, camera: flight.target ?? camera, tour: tour, top: top),
      size.width > 280, size.height > 240 {
      let width = min(size.width - 104, large ? min(1040, size.width * 0.8) : min(660, size.width * 0.48))
      let height = min(size.height * (large ? 0.62 : 0.32), width * problem.frame.height / max(1, problem.frame.width))
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          Button { jump(problem) } label: {
            Label(problem.stop.title, systemImage: "arrow.up.to.line").lineLimit(1)
          }.help(AtlasL10n.Blackboard.returnToQuestion)
          Spacer(minLength: 0)
          Button { large.toggle() } label: {
            Image(systemName: large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
              .frame(width: 24, height: 24)
          }.help(AtlasL10n.Blackboard.resizeQuestion)
          Button(action: close) { Image(systemName: "xmark").frame(width: 24, height: 24) }
            .help(AtlasL10n.Blackboard.unpinQuestion)
        }.font(.callout.weight(.medium)).buttonStyle(.plain).foregroundStyle(AtlasPalette.ink)
        problem.material.view(width: width, height: height, originalWidth: problem.frame.width, store: store, cache: cache)
          .allowsHitTesting(false)
      }
      .frame(width: width).padding(10).paperSheet(cornerRadius: 12, elevated: true)
      .accessibilityElement(children: .contain).accessibilityIdentifier("blackboard.pinned-question")
      .padding(.leading, 12).padding(.top, top)
    }
  }
}
