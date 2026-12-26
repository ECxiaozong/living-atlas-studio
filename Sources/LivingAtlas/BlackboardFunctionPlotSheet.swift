import AtlasCore
import SwiftUI

struct BlackboardFunctionPlotSheet: View {
  private typealias L = AtlasL10n.Plot
  private static let presets = ["x^2 - 2x - 3", "sin(x)", "2/x", "x^3 - 3x", "2^x"]
  private static let inks: [CanvasEdgeStyle.Ink] = [.ocean, .ink, .red, .green, .brass]

  @Environment(\.dismiss) private var dismiss
  @ViewState private var formula = presets[0]
  @ViewState private var xMin = "-5"
  @ViewState private var xMax = "5"
  @ViewState private var yMin = "-5"
  @ViewState private var yMax = "5"
  @ViewState private var features = true
  @ViewState private var ink = CanvasEdgeStyle.Ink.ocean
  let insert: ([CanvasSketchElement]) -> Void

  private var plot: (marks: [CanvasSketchElement], error: String?) {
    func number(_ s: String) -> Double {
      Double(s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .widthInsensitive, locale: nil)) ?? .nan
    }
    let spec = FunctionPlotSpec(formula: formula, xMin: number(xMin), xMax: number(xMax),
      yMin: number(yMin), yMax: number(yMax), showFeatures: features, ink: ink)
    do {
      let marks = try BlackboardGuides.functionPlot(spec, origin: .zero).marks
      return (marks, marks.contains { $0.kind == .freehand } ? nil : L.outside)
    } catch { return ([], error.localizedDescription) }
  }

  var body: some View {
    let result = plot
    VStack(alignment: .leading, spacing: 18) {
      Label(L.title, systemImage: "function").font(.title2.weight(.semibold))
      HStack(alignment: .center, spacing: 24) {
        VStack(alignment: .leading, spacing: 16) {
          Text(L.formula).font(.headline)
          TextField(L.formula, text: $formula).textFieldStyle(.plain)
            .font(.system(size: 17, design: .monospaced)).padding(10).modifier(AtlasInputWell())
            .accessibilityIdentifier("blackboard.plot.formula")
          VStack(alignment: .leading, spacing: 7) {
            presetsRow(Self.presets.prefix(3))
            presetsRow(Self.presets.suffix(2))
          }
          Divider()
          range("x", $xMin, $xMax)
          range("y", $yMin, $yMax)
          HStack(spacing: 12) {
            ForEach(Self.inks, id: \.self) { color in
              let swatch = CanvasSketchElement(kind: .line, points: [], ink: color, roughness: 0)
              Button { ink = color } label: {
                Circle().fill(swatch.lectureInk.map(BlackboardPaper.ink) ?? color.color)
                  .frame(width: 20, height: 20).padding(4)
                  .overlay(Circle().strokeBorder(ink == color ? AtlasPalette.brass : .clear, lineWidth: 2))
              }.buttonStyle(.plain).help(color.label).accessibilityLabel(color.label)
                .accessibilityAddTraits(ink == color ? .isSelected : [])
            }
          }
          Toggle(L.features, isOn: $features).toggleStyle(AtlasSwitchStyle())
        }.frame(width: 296)
        Canvas { context, size in
          let bounds = result.marks.reduce(CGRect.null) { $0.union($1.geometryBounds) }
          guard !bounds.isEmpty else { return }
          let scale = min((size.width - 32) / bounds.width, (size.height - 32) / bounds.height)
          context.translateBy(x: size.width / 2, y: size.height / 2)
          context.scaleBy(x: scale, y: scale)
          context.translateBy(x: -bounds.midX, y: -bounds.midY)
          for mark in result.marks { CanvasSketchPathCache.draw(mark, in: &context, cached: false) }
        }
        .frame(width: 356, height: 376)
        .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AtlasPalette.line.opacity(0.55)))
        .accessibilityElement(children: .ignore).accessibilityLabel(L.preview)
        .accessibilityValue(result.marks.isEmpty ? "" : formula)
        .accessibilityIdentifier("blackboard.plot.preview")
      }
      HStack {
        if let error = result.error { Text(error).foregroundStyle(AtlasPalette.terracotta).lineLimit(2) }
        Spacer()
        Button(AtlasL10n.Common.cancel) { dismiss() }.buttonStyle(PaperButton()).keyboardShortcut(.cancelAction)
        Button(L.insert) {
          guard result.error == nil else { return }
          insert(result.marks)
          dismiss()
        }.buttonStyle(PaperButton(primary: true)).disabled(result.error != nil)
          .accessibilityIdentifier("blackboard.plot.insert")
      }
    }.foregroundStyle(AtlasPalette.ink).padding(24).background(AtlasPalette.cream)
  }

  private func presetsRow(_ values: ArraySlice<String>) -> some View {
    HStack(spacing: 6) {
      ForEach(values, id: \.self) { value in
        Button(value) { formula = value }.buttonStyle(PaperButton(primary: formula == value, compact: true))
      }
    }
  }

  private func range(_ axis: String, _ low: Binding<String>, _ high: Binding<String>) -> some View {
    HStack(spacing: 6) {
      Text(verbatim: axis + " ∈ [")
      bound(axis + " " + L.lower, low)
      Text(verbatim: ",")
      bound(axis + " " + L.upper, high)
      Text(verbatim: "]")
    }.monospacedDigit()
  }

  private func bound(_ name: String, _ value: Binding<String>) -> some View {
    TextField(name, text: value).textFieldStyle(.plain).multilineTextAlignment(.center)
      .padding(7).modifier(AtlasInputWell())
  }
}
