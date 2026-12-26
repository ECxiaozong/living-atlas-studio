import AtlasCore
import SwiftUI

extension CanvasAlignment {
  var control: (String, String) {
    switch self {
    case .arrangeGrid: ("square.grid.2x2", AtlasL10n.Synthesis.grid)
    case .arrangeFlowTree: ("point.3.connected.trianglepath.dotted", AtlasL10n.Synthesis.tree)
    case .alignLeft: ("align.horizontal.left", AtlasL10n.Craft.alignLeft)
    case .alignCenterX: ("align.horizontal.center", AtlasL10n.Craft.alignCenterX)
    case .alignRight: ("align.horizontal.right", AtlasL10n.Craft.alignRight)
    case .alignTop: ("align.vertical.top", AtlasL10n.Craft.alignTop)
    case .alignCenterY: ("align.vertical.center", AtlasL10n.Craft.alignCenterY)
    case .alignBottom: ("align.vertical.bottom", AtlasL10n.Craft.alignBottom)
    case .distributeHorizontally: ("distribute.horizontal.center", AtlasL10n.Craft.distributeHorizontally)
    case .distributeVertically: ("distribute.vertical.center", AtlasL10n.Craft.distributeVertically)
    }
  }
}

struct CanvasAlignmentBar: View {
  let count: Int
  let apply: (CanvasAlignment) -> Void

  var body: some View {
    HStack(spacing: 3) {
      ForEach(CanvasAlignment.allCases, id: \.self) { action in
        if action == .distributeHorizontally || action == .arrangeGrid { Divider().frame(height: 16) }
        let (symbol, label) = action.control
        Button { apply(action) } label: {
          Image(systemName: symbol).frame(width: 13, height: 22)
        }.buttonStyle(AtlasChipButtonStyle(horizontalPadding: 5)).disabled(action.distribution && count < 3)
          .accessibilityLabel(label).help(label)
      }
    }.font(.system(size: 12, weight: .medium)).foregroundStyle(AtlasPalette.umber)
      .padding(5).paperSheet(cornerRadius: 9, elevated: true).fixedSize()
  }
}

extension CanvasEdgeStyle.Ink {
  var color: Color {
    switch self {
    case .ink: AtlasPalette.adaptive(0x2D2621, 0xF2EFE9)
    case .ocean: AtlasPalette.adaptive(0x234E70, 0x6AB0F3)
    case .brass: AtlasPalette.adaptive(0x7A561E, 0xE2B55A)
    case .red: AtlasPalette.adaptive(0xA6382E, 0xF06A60)
    case .gray: AtlasPalette.adaptive(0x5B5650, 0xB8C0C8)
    case .green: AtlasPalette.adaptive(0x266644, 0x5CC489)
    }
  }
  var label: String {
    switch self {
    case .ink: AtlasL10n.Craft.ink
    case .ocean: AtlasL10n.Craft.ocean
    case .brass: AtlasL10n.Craft.brass
    case .red: AtlasL10n.Craft.red
    case .gray: AtlasL10n.Craft.gray
    case .green: AtlasL10n.Craft.green
    }
  }
}

struct CanvasEdgeControls: View {
  let style: CanvasEdgeStyle
  let save: (CanvasEdgeStyle) -> Void
  private func button(_ symbol: String, _ title: String, active: Bool, change: @escaping (inout CanvasEdgeStyle) -> Void) -> some View {
    Button {
      var next = style
      change(&next)
      save(next)
    } label: {
      if symbol == "dash" || symbol == "solid" {
        Path { path in
          path.move(to: CGPoint(x: 1, y: 12)); path.addLine(to: CGPoint(x: 17, y: 6))
        }.stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: symbol == "dash" ? [3, 3] : []))
          .frame(width: 18, height: 18)
      } else { Image(systemName: symbol).frame(width: 18, height: 18) }
    }.buttonStyle(AtlasChipButtonStyle(emphasized: active)).help(title).accessibilityLabel(title)
  }

  var body: some View {
    HStack(spacing: 4) {
      button("solid", AtlasL10n.Craft.solid, active: !style.dashed) { $0.dashed = false }
      button("dash", AtlasL10n.Craft.dashed, active: style.dashed) { $0.dashed = true }
      Divider().frame(height: 16)
      ForEach(CanvasEdgeStyle.Ink.allCases, id: \.self) { ink in
        Button {
          var next = style
          next.ink = ink
          save(next)
        } label: {
          Circle().fill(ink.color).frame(width: 14, height: 14)
            .padding(2).overlay { if style.ink == ink { Circle().strokeBorder(ink.color) } }
        }.buttonStyle(.plain).help(ink.label).accessibilityLabel(ink.label)
      }
      Divider().frame(height: 16)
      button("arrow.right", AtlasL10n.Craft.forward, active: style.direction == .forward) { $0.direction = .forward }
      button("arrow.left.and.right", AtlasL10n.Craft.both, active: style.direction == .both) { $0.direction = .both }
      button("minus", AtlasL10n.Craft.none, active: style.direction == .none) { $0.direction = .none }
    }.font(.system(size: 11))
  }
}

extension Path {
  mutating func addEdgeArrow(at tip: CGPoint, towardRight: Bool) {
    let base = tip.x + (towardRight ? -8 : 8)
    move(to: CGPoint(x: base, y: tip.y - 4))
    addLine(to: tip)
    addLine(to: CGPoint(x: base, y: tip.y + 4))
  }
}
