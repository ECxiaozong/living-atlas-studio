import AtlasCore
import SwiftUI

struct BlackboardFunctionPlotSheet: View {
  private typealias L = AtlasL10n.Plot
  private static let presets = ["x^2 - 2x - 3", "sin(x)", "2/x", "x^3 - 3x", "2^x"]
  private static let ranges = ["5", "10", "2π"]

  @Environment(\.dismiss) private var dismiss
  @ViewState private var curves = [FunctionCurveSpec(formula: presets[0])]
  @ViewState private var xMin = "-5"
  @ViewState private var xMax = "5"
  @ViewState private var yMin = "-5"
  @ViewState private var yMax = "5"
  @ViewState private var features = true
  let insert: ([CanvasSketchElement]) -> Void

  private var plot: (marks: [CanvasSketchElement], error: String?) {
    func number(_ s: String) -> Double {
      let value = s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .widthInsensitive, locale: nil)
      if let n = Double(value) { return n }
      guard !value.lowercased().contains("x"), !value.contains("=") else { return .nan }
      return (try? MathExpression.parse(value).evaluate(at: 0)) ?? .nan
    }
    let spec = FunctionPlotSpec(curves: curves, xMin: number(xMin), xMax: number(xMax),
      yMin: number(yMin), yMax: number(yMax), showFeatures: features)
    do {
      let marks = try BlackboardGuides.functionPlot(spec, origin: .zero).marks
      return (marks, marks.contains { $0.kind == .freehand } ? nil : L.outside)
    } catch { return ([], error.localizedDescription) }
  }

  // Field editors can retain an earlier submit handler. Read the live bindings
  // here so Return and the primary button always insert the current preview.
  private func submit() {
    let result = plot
    guard result.error == nil else { return }
    insert(result.marks)
    dismiss()
  }

  var body: some View {
    let result = plot
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 10) {
        AtlasCompassEmblem(size: 30, icon: "function")
        Text(L.title)
          .font(.system(size: 20, weight: .semibold, design: .serif))
        Spacer()
      }
      PaperRule()
      HStack(alignment: .center, spacing: 24) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text(L.formula).font(.headline)
            Spacer()
            Button {
              let next = [CanvasEdgeStyle.Ink.red, .green, .ocean].first { ink in
                !curves.contains { $0.ink == ink }
              } ?? .brass
              curves.append(.init(formula: curves.count == 1 ? "x - 1" : "sin(x)", ink: next))
            } label: { Label(L.addCurve, systemImage: "plus") }
              .buttonStyle(PaperButton(compact: true)).disabled(curves.count >= 3)
              .accessibilityIdentifier("blackboard.plot.addCurve")
          }
          ForEach($curves) { $curve in
            curveEditor($curve, index: curves.firstIndex { $0.id == curve.id } ?? 0)
          }
          VStack(alignment: .leading, spacing: 5) {
            presetsRow(Self.presets.prefix(3))
            presetsRow(Self.presets.suffix(2))
          }
          Divider()
          HStack(spacing: 6) {
            ForEach(Self.ranges, id: \.self) { limit in
              Button("[-\(limit), \(limit)]") { xMin = "-" + limit; xMax = limit }
                .buttonStyle(PaperButton(primary: xMin == "-" + limit && xMax == limit, compact: true))
                .accessibilityIdentifier("blackboard.plot.range." + limit)
            }
          }
          range("x", $xMin, $xMax)
          range("y", $yMin, $yMax)
          Toggle(L.features, isOn: $features).toggleStyle(AtlasSwitchStyle())
        }.frame(width: 316).onSubmit(submit)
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
        .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.55), lineWidth: 0.9)
        }
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .inset(by: 4)
            .strokeBorder(AtlasPalette.gold.opacity(0.28), lineWidth: 0.6)
            .allowsHitTesting(false)
        }
        .shadow(color: AtlasPalette.ink.opacity(0.06), radius: 6, y: 2)
        .accessibilityElement(children: .ignore).accessibilityLabel(L.preview)
        .accessibilityValue(result.marks.isEmpty ? "" : curves.map(\.formula).joined(separator: ", "))
        .accessibilityIdentifier("blackboard.plot.preview")
      }
      HStack {
        if let error = result.error { Text(error).foregroundStyle(AtlasPalette.terracotta).lineLimit(2) }
        Spacer()
        Button(AtlasL10n.Common.cancel) { dismiss() }.buttonStyle(PaperButton()).keyboardShortcut(.cancelAction)
        Button(L.insert, action: submit)
          .buttonStyle(PaperButton(primary: true)).disabled(result.error != nil)
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("blackboard.plot.insert")
      }
    }.foregroundStyle(AtlasPalette.ink).padding(24).background(AtlasPalette.cream)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
      }
  }

  private func curveEditor(_ curve: Binding<FunctionCurveSpec>, index: Int) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text(verbatim: curves.count == 1 ? "y =" : ["y₁ =", "y₂ =", "y₃ ="][index])
          .foregroundStyle(curve.wrappedValue.ink.color)
        TextField(L.formula, text: curve.formula).textFieldStyle(.plain)
          .font(.system(size: 16, design: .monospaced)).padding(7).modifier(AtlasInputWell())
          .accessibilityIdentifier(index == 0 ? "blackboard.plot.formula" : "blackboard.plot.formula.\(index + 1)")
        if index > 0 {
          Button { curves.remove(at: index) } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.plain).accessibilityLabel(L.removeCurve).help(L.removeCurve)
            .accessibilityIdentifier("blackboard.plot.removeCurve.\(index + 1)")
        }
      }
      HStack(spacing: 6) {
        ForEach(CanvasEdgeStyle.Ink.allCases, id: \.self) { color in
          let selected = curve.wrappedValue.ink == color
          Button { curve.ink.wrappedValue = color } label: {
            Circle().fill(color.color).frame(width: 14, height: 14).padding(4)
              .overlay(Circle().strokeBorder(selected ? AtlasPalette.brass : .clear, lineWidth: 2))
          }.buttonStyle(.plain).help(color.label).accessibilityLabel(color.label)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }

  private func presetsRow(_ values: ArraySlice<String>) -> some View {
    HStack(spacing: 6) {
      ForEach(values, id: \.self) { value in
        Button(value) { curves[0].formula = value }.buttonStyle(PaperButton(primary: curves[0].formula == value, compact: true))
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
