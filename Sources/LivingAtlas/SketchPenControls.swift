import AtlasCore
import SwiftUI

extension CanvasSketchStyle {
  static let widthRange = 0.5...32.0

  static func savedPen(_ index: Int, defaults: UserDefaults) -> Self {
    guard (1...5).contains(index) else { return .pen(1) }
    // In v1 the third preset was the marker. Leave the original data intact.
    let current = defaults.data(forKey: "lecture.pen.v2.\(index)")
    let legacySlot = index == 5 ? 3 : index
    let legacy = [1, 2, 5].contains(index) ? defaults.data(forKey: "lecture.pen.v1.\(legacySlot)") : nil
    guard let data = current ?? legacy,
      var style = try? JSONDecoder().decode(Self.self, from: data),
      style.slot == (current == nil ? legacySlot : index),
      widthRange.contains(style.width), (0...1).contains(style.strokeOpacity ?? 1),
      (0...1).contains(style.thinning ?? 0), style.strokeHex.map(CanvasSketchElement.validColor) != false
    else { return .pen(index) }
    style.slot = index
    return style
  }

  func savePen(defaults: UserDefaults) {
    guard let slot, (1...5).contains(slot), let data = try? JSONEncoder().encode(self) else { return }
    defaults.set(data, forKey: "lecture.pen.v2.\(slot)")
  }

  func sample(points: [CanvasSketchPoint] = []) -> CanvasSketchElement {
    var mark = CanvasSketchElement(id: "pen-preview", kind: .freehand, points: points, ink: ink,
      strokeWidth: width, seed: 1, roughness: roughness, isHighlighter: highlighter, thinning: thinning)
    mark.pressureInkVersion = highlighter ? nil : 1
    mark.strokeHex = strokeHex
    mark.strokeOpacity = strokeOpacity
    return mark
  }

  fileprivate var adjustableWidth: Double? {
    get { width }
    set { if let newValue { width = newValue } }
  }
  var colorHex: String { sample().lectureInk ?? ink.hex }
  var displayColor: Color { BlackboardPaper.ink(colorHex) }

  mutating func adjustWidth(_ increase: Bool) {
    let step = width < 3 || (!increase && width == 3) ? 0.2 : (width < 10 || (!increase && width == 10) ? 0.5 : 1)
    width = min(32, max(0.5, ((width + (increase ? step : -step)) * 10).rounded() / 10))
  }
}

extension MapOverview {
  var penBinding: Binding<CanvasSketchStyle> {
    Binding(get: { sketchStyle }, set: { value in
      sketchStyle = value
      if sketchTool == .pen { value.savePen(defaults: s.defaults) }
    })
  }

  var penControls: SketchPenControls {
    SketchPenControls(style: penBinding, presets: penPresets,
      selectSlot: { selectPen($0, source: .bar) }, onClose: focusLayout) {
        if !sketchBarOpen || sketchTool != .pen {
          selectPen(sketchStyle.slot ?? 1, source: .bar)
        }
      }
  }
}

struct SketchPenControls: View {
  @Binding var style: CanvasSketchStyle
  var presets: [CanvasSketchStyle] = []
  var selectSlot: (Int) -> Void = { _ in }
  var onClose: () -> Void = {}
  var activate: () -> Void = {}
  @ViewState private var showing = false
  private typealias L = AtlasL10n.Blackboard

  var body: some View {
    Button {
      activate()
      showing.toggle()
    } label: {
      HStack(spacing: 5) {
        Circle().fill(style.displayColor).frame(width: 14, height: 14)
          .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 0.75))
        Text(String(format: "%.1f", style.width)).monospacedDigit()
        Image(systemName: "chevron.down").font(.caption2)
      }.frame(height: 24)
    }
    .buttonStyle(AtlasChipButtonStyle(emphasized: showing, horizontalPadding: 6))
    .accessibilityLabel(L.penSettings)
    .accessibilityIdentifier("canvas.sketch.pen-settings")
    .help(L.penSettings + "  [ / ]")
    .background(PenPopover(showing: $showing, style: $style, presets: presets,
      selectSlot: selectSlot, onClose: onClose))
  }
}

@MainActor final class PenPopoverModel: ObservableObject {
  @Published var style = CanvasSketchStyle()
  @Published var presets: [CanvasSketchStyle] = []
  @Published var editingHex = false
  var onStyleChange: (CanvasSketchStyle) -> Void = { _ in }
  var onSelectSlot: (Int) -> Void = { _ in }
  var onReset: () -> Void = {}
  var onClose: () -> Void = {}

  func sync(style: CanvasSketchStyle, presets: [CanvasSketchStyle]) {
    if self.style != style { self.style = style }
    if self.presets != presets { self.presets = presets }
  }

  func change(_ next: CanvasSketchStyle) {
    guard next.slot == style.slot, next != style else { return }
    style = next
    if let slot = next.slot, let index = presets.firstIndex(where: { $0.slot == slot }), presets[index] != next {
      presets[index] = next
    }
    onStyleChange(next)
  }
}

// The inspector lives in a separate hosting tree. Keep the same host throughout
// a drag and publish changes from the toolbar even while the popover is visible.
struct PenPopover: NSViewRepresentable {
  @Binding var showing: Bool
  @Binding var style: CanvasSketchStyle
  let presets: [CanvasSketchStyle]
  let selectSlot: (Int) -> Void
  let onClose: () -> Void
  var slotRect: CGRect? = nil

  @MainActor final class Coordinator: NSObject, NSPopoverDelegate {
    let popover = NSPopover()
    let model = PenPopoverModel()
    weak var anchor: NSView?
    var binding: Binding<Bool>?
    override init() {
      super.init()
      popover.animates = false
      popover.behavior = .transient
      popover.delegate = self
    }

    func prepare() {
      guard popover.contentViewController == nil else { return }
      let inspector = NSHostingController(rootView: SketchPenInspector(model: model))
      popover.contentViewController = inspector
      _ = inspector.view.fittingSize
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
      // Let the toolbar handle toggling, switching slots and changing width.
      guard let anchor, let event = NSApp.currentEvent, event.type == .leftMouseDown,
            event.window === anchor.window else { return true }
      return !anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
    }

    func popoverDidClose(_ notification: Notification) {
      model.editingHex = false
      if binding?.wrappedValue == true { binding?.wrappedValue = false }
      anchor?.window?.reclaimCanvasKey()
      model.onClose()
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> NSView {
    let anchor = NSView(frame: .zero)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak coordinator = context.coordinator, weak anchor] in
      if anchor?.window != nil { coordinator?.prepare() }
    }
    return anchor
  }
  func updateNSView(_ anchor: NSView, context: Context) {
    update(anchor, coordinator: context.coordinator)
  }
  func update(_ anchor: NSView, coordinator: Coordinator) {
    coordinator.anchor = anchor
    coordinator.binding = $showing
    let model = coordinator.model
    model.sync(style: style, presets: presets)
    model.onStyleChange = { if $0.slot == style.slot { style = $0 } }
    model.onSelectSlot = { [weak model] slot in
      selectSlot(slot)
      model?.style = style
    }
    model.onReset = { [weak model] in
      guard let model else { return }
      model.change(model.style.slot.map(CanvasSketchStyle.pen) ?? CanvasSketchStyle())
    }
    model.onClose = onClose
    guard showing else {
      if coordinator.popover.isShown { coordinator.popover.close() }
      return
    }
    let rect = slotRect ?? anchor.bounds
    if coordinator.popover.isShown {
      if coordinator.popover.positioningRect != rect { coordinator.popover.positioningRect = rect }
      return
    }
    guard anchor.window != nil else { return }
    coordinator.prepare()
    coordinator.popover.show(relativeTo: rect, of: anchor, preferredEdge: anchor.isFlipped ? .maxY : .minY)
  }
  static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
    coordinator.binding = nil
    coordinator.anchor = nil
    coordinator.popover.delegate = nil
    coordinator.popover.close()
  }
}

struct SketchPenInspector: View {
  @ObservedObject var model: PenPopoverModel
  private typealias L = AtlasL10n.Blackboard
  @ViewState private var typedHex = ""
  private var style: CanvasSketchStyle {
    get { model.style }
    nonmutating set { model.change(newValue) }
  }
  private let palette = [BlackboardSettings.inks[0], "#495057", BlackboardSettings.inks[1], "#C2255C", "#9C36B5", "#6741D9",
                         BlackboardSettings.inks[2], "#0C8599", "#099268", BlackboardSettings.inks[3], BlackboardSettings.inks[4], "#FFC47C"]
  private var customColor: Binding<Color> {
    Binding(get: { style.displayColor }, set: { color in
      guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
      let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
        Int((min(1, max(0, $0)) * 255).rounded())
      }
      style.strokeHex = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    })
  }

  private var preview: some View {
    let style = model.style
    return Canvas { context, size in
      let scale = style.highlighter ? 1 : min(1, 32 / (style.width * 4.25))
      context.scaleBy(x: scale, y: scale)
      let points = (0...60).map { index -> CanvasSketchPoint in
        let t = Double(index) / 60
        let y = size.height / (2 * scale) + 8 / scale * sin(t * 3 * .pi)
        return .init(x: (18 + (size.width - 36) * t) / scale, y: y, p: sin(t * .pi))
      }
      CanvasSketchPathCache.draw(style.sample(points: points), in: &context, cached: false)
    }
    .frame(height: 56).background(BlackboardPaper.paper, in: RoundedRectangle(cornerRadius: 8))
    .clipped()
  }

  private var colors: some View {
    VStack(spacing: 6) {
      HStack {
        Text(L.strokeColor)
        Spacer()
        Button("HEX") { model.editingHex.toggle() }.buttonStyle(AtlasChipButtonStyle())
        if model.editingHex {
          TextField("#RRGGBB", text: $typedHex)
            .font(.system(size: 12, design: .monospaced)).textFieldStyle(.plain)
            .padding(.horizontal, 7).padding(.vertical, 4).modifier(AtlasInputWell()).frame(width: 84)
            .onChange(of: style.colorHex, initial: true) { _, hex in typedHex = hex }
            .onChange(of: typedHex) { _, text in
              let hex = text.hasPrefix("#") ? text : "#" + text
              if CanvasSketchElement.validColor(hex), hex.uppercased() != style.colorHex {
                style.strokeHex = hex.uppercased()
              }
            }
            .onSubmit { typedHex = style.colorHex }
            .accessibilityLabel("HEX")
        }
        ColorPicker(L.strokeColor, selection: customColor, supportsOpacity: false).labelsHidden()
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 5) {
        ForEach(palette, id: \.self) { hex in
          Button { style.strokeHex = hex } label: {
            RoundedRectangle(cornerRadius: 6).fill(BlackboardPaper.ink(hex)).frame(height: 24)
              .overlay {
                if hex == style.colorHex {
                  Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                    .padding(3).background(.black.opacity(0.48), in: Circle())
                }
              }
          }
          .buttonStyle(.plain).accessibilityLabel(hex).help(hex)
        }
      }
    }
  }

  private func slider(_ label: String, _ key: WritableKeyPath<CanvasSketchStyle, Double?>, _ range: ClosedRange<Double>,
                      step: Double, fallback: Double, percent: Bool = true) -> some View {
    let value = Binding<Double>(
      get: { style[keyPath: key] ?? fallback },
      set: { number in
        var next = style
        next[keyPath: key] = min(range.upperBound, max(range.lowerBound, (number / step).rounded() * step))
        style = next
      })
    let text = percent ? String(format: "%.0f%%", value.wrappedValue * 100) : String(format: "%.1f", value.wrappedValue)
    return HStack(spacing: 8) {
      Text(label).frame(minWidth: 52, alignment: .leading)
      Slider(value: value, in: range) { Text(label) }.labelsHidden().tint(AtlasPalette.blueInk)
      Text(text).monospacedDigit().frame(width: 45, alignment: .trailing)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        ForEach(model.presets, id: \.slot) { preset in
          if let slot = preset.slot {
            let label = AtlasL10n.Classroom.penSlot(slot)
            Button { model.onSelectSlot(slot) } label: {
              HStack(spacing: 4) {
                Circle().fill(preset.displayColor).frame(width: 9, height: 9)
                Text(String(slot)).monospacedDigit()
              }
            }.buttonStyle(AtlasChipButtonStyle(emphasized: style.slot == slot, horizontalPadding: 5))
              .accessibilityLabel(label).help(label + " (⌥\(slot))")
          }
        }
        Spacer(minLength: 0)
        Button(L.resetPen) { model.onReset() }.buttonStyle(AtlasChipButtonStyle())
      }
      preview
      colors
      Divider()
      HStack(spacing: 4) {
        ForEach([0.5, 1.0, 2.0, 4.0, 8.0, 14.0], id: \.self) { width in
          Button { style.width = width } label: {
            VStack(spacing: 2) {
              Capsule(style: .circular).fill(style.displayColor).frame(width: 24, height: width).frame(height: 16)
              Text(String(format: "%.1f", width)).monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(style.width == width ? AtlasPalette.blueInk.opacity(0.16) : Color.clear,
              in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityLabel(String(format: "%.1f pt", width))
        }
      }
      slider(L.strokeWidth, \.adjustableWidth, CanvasSketchStyle.widthRange, step: 0.1, fallback: style.width, percent: false)
      slider(L.strokeOpacity, \.strokeOpacity, 0.05...1, step: 0.01, fallback: style.sample().inkOpacity)
      Toggle(L.marker, isOn: Binding(get: { style.highlighter }, set: { enabled in
        var next = style
        next.strokeHex = style.colorHex
        next.highlighter = enabled
        next.thinning = enabled ? 0 : 0.6
        style = next
      })).toggleStyle(AtlasSwitchStyle())
      if !style.highlighter {
        slider(L.pressure, \.thinning, 0...1, step: 0.05, fallback: 0.6)
      }
    }
    .font(.system(size: 12))
    .padding(14).frame(width: 312).background(AtlasPalette.paper).foregroundStyle(AtlasPalette.ink)
  }
}
