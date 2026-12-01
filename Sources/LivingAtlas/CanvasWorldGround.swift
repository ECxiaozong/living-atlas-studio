import SwiftUI

/// Canvas entries and landmarks share this world-to-viewport transform.
struct WorldGroundProjection: Equatable {
  let origin: CGPoint
  let zoom: CGFloat

  func screenRect(_ world: CGRect) -> CGRect {
    CGRect(x: origin.x + world.minX * zoom, y: origin.y + world.minY * zoom,
           width: world.width * zoom, height: world.height * zoom)
  }

  /// Use the next coarser world grid as lines converge in the overview.
  var gridSpacing: CGFloat {
    var step = 40 * zoom
    while step < 12 && step > 0 { step *= 4 }
    return step
  }

  func phase(_ position: CGFloat, step: CGFloat) -> CGFloat {
    let remainder = position.truncatingRemainder(dividingBy: step)
    return remainder < 0 ? remainder + step : remainder
  }
}

struct CanvasWorldGround: View, Equatable {
  let projection: WorldGroundProjection
  let prominent: Bool

  var body: some View {
    Canvas { context, size in
      let viewport = CGRect(origin: .zero, size: size)
      context.fill(Path(viewport), with: .color(AtlasPalette.cream))
      let zoom = projection.zoom
      guard zoom.isFinite, zoom > 0 else { return }

      if zoom >= 0.15 {
        var paper = context
        paper.opacity = context.environment.colorScheme == .dark ? 0.035 : 0.14
        paper.fill(Path(viewport), with: .tiledImage(AtlasArt.atlas, origin: projection.origin, scale: zoom))
      }

      let step = projection.gridSpacing
      let majorStep = 4 * step

      func ruling(_ spacing: CGFloat, opacity: Double, width: CGFloat) {
        var lines = Path()
        let x0 = projection.phase(projection.origin.x, step: spacing)
        let y0 = projection.phase(projection.origin.y, step: spacing)
        for x in stride(from: x0, through: size.width, by: spacing) {
          lines.move(to: CGPoint(x: x, y: 0))
          lines.addLine(to: CGPoint(x: x, y: size.height))
        }
        for y in stride(from: y0, through: size.height, by: spacing) {
          lines.move(to: CGPoint(x: 0, y: y))
          lines.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(lines, with: .color(AtlasPalette.umber.opacity(opacity)), lineWidth: width)
      }
      ruling(step, opacity: 0.042, width: 0.5)
      ruling(majorStep, opacity: 0.088, width: 0.68)

      // World-locked cartographic registration crosshairs + faint latitude/longitude sector labels.
      if majorStep >= 48 {
        var ticks = Path()
        let x0 = projection.phase(projection.origin.x, step: majorStep)
        let y0 = projection.phase(projection.origin.y, step: majorStep)
        let arm: CGFloat = min(3.4, max(2.0, majorStep * 0.026))
        let showCoords = majorStep >= 104
        for gx in stride(from: x0, through: size.width, by: majorStep) {
          let worldCol = Int(round((gx - projection.origin.x) / majorStep))
          for gy in stride(from: y0, through: size.height, by: majorStep) {
            ticks.move(to: CGPoint(x: gx - arm, y: gy))
            ticks.addLine(to: CGPoint(x: gx + arm, y: gy))
            ticks.move(to: CGPoint(x: gx, y: gy - arm))
            ticks.addLine(to: CGPoint(x: gx, y: gy + arm))

            // Every other major intersection gets a whisper-faint cartographic grid coordinate (world-locked)
            if showCoords {
              let worldRow = Int(round((gy - projection.origin.y) / majorStep))
              if (worldCol & 1) == 0 && (worldRow & 1) == 0 {
                let letterIdx = ((worldCol / 2) % 26 + 26) % 26
                let letter = String(UnicodeScalar(65 + letterIdx)!)
                let rowNum = abs(worldRow / 2) + 1
                let label = Text("\(letter)\(rowNum)")
                  .font(.system(size: 8.5, weight: .regular, design: .serif))
                  .foregroundStyle(AtlasPalette.umber.opacity(prominent ? 0.24 : 0.15))
                context.draw(label, at: CGPoint(x: gx + 12, y: gy + 9), anchor: .center)
              }
            }
          }
        }
        context.stroke(ticks, with: .color(AtlasPalette.umber.opacity(0.18)), lineWidth: 0.75)
      }

      // World-locked portolan rhumb lines & engraved astrolabe arcs radiating from the armillary landmark.
      let armillaryCenterWorld = CGPoint(x: 155, y: 698)
      let armillaryBounds = projection.screenRect(CGRect(x: armillaryCenterWorld.x - 420, y: armillaryCenterWorld.y - 420, width: 840, height: 840))
      if armillaryBounds.intersects(viewport) && zoom >= 0.25 {
        let center = CGPoint(x: projection.origin.x + armillaryCenterWorld.x * zoom, y: projection.origin.y + armillaryCenterWorld.y * zoom)
        var rhumb = Path()
        for i in 0 ..< 8 {
          let angle = Double(i) * (.pi / 4) + 0.18
          let rIn = 78 * zoom
          let rOut = 380 * zoom
          rhumb.move(to: CGPoint(x: center.x + cos(angle) * rIn, y: center.y + sin(angle) * rIn))
          rhumb.addLine(to: CGPoint(x: center.x + cos(angle) * rOut, y: center.y + sin(angle) * rOut))
        }
        context.stroke(
          rhumb,
          with: .color(AtlasPalette.umber.opacity(prominent ? 0.068 : 0.036)),
          style: StrokeStyle(lineWidth: 0.65, dash: [4, 5])
        )
        for radiusWorld: CGFloat in [115, 225] {
          let r = radiusWorld * zoom
          let arc = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
          context.stroke(
            arc,
            with: .color(AtlasPalette.umber.opacity(prominent ? 0.08 : 0.04)),
            style: StrokeStyle(lineWidth: 0.6, dash: radiusWorld > 150 ? [2.5, 4.5] : [])
          )
        }
      }

      // World-locked organic topographic contour rings grounding terrain landmarks into the parchment map.
      func contours(around world: CGRect, seed: Double) {
        let outer = world.insetBy(dx: -84, dy: -56)
        guard projection.screenRect(outer).intersects(viewport) && zoom >= 0.25 else { return }
        let c = CGPoint(x: projection.origin.x + world.midX * zoom, y: projection.origin.y + world.midY * zoom)
        for ring in 1 ... 3 {
          let grow = CGFloat(ring)
          let rx = (world.width * 0.48 + grow * 28) * zoom
          let ry = (world.height * 0.44 + grow * 21) * zoom
          var contour = Path()
          let steps = 40
          for stepIdx in 0 ... steps {
            let t = Double(stepIdx) / Double(steps) * .pi * 2
            let wobble = 1.0
              + 0.08 * sin(t * 3 + seed + Double(ring) * 0.7)
              + 0.05 * cos(t * 5 - seed * 1.4)
            let pt = CGPoint(x: c.x + cos(t) * rx * wobble, y: c.y + sin(t) * ry * wobble)
            if stepIdx == 0 { contour.move(to: pt) } else { contour.addLine(to: pt) }
          }
          contour.closeSubpath()
          let baseOpacity = (prominent ? 0.095 : 0.048) * (1.15 - Double(ring) * 0.25)
          context.stroke(
            contour,
            with: .color(AtlasPalette.umber.opacity(baseOpacity)),
            lineWidth: 0.65
          )
        }
      }
      let capeRect = CGRect(x: -348, y: 308, width: 350, height: 260)
      let pinesRect = CGRect(x: 1236, y: 92, width: 224, height: 164)
      let peaksRect = CGRect(x: 842, y: 678, width: 288, height: 138)
      let armillaryRect = CGRect(x: 96, y: 626, width: 118, height: 144)
      contours(around: capeRect, seed: 0.4)
      contours(around: pinesRect, seed: 1.9)
      contours(around: peaksRect, seed: 3.1)

      func landmark(_ image: Image, _ world: CGRect, opacity: Double) {
        let rect = projection.screenRect(world)
        guard rect.intersects(viewport) else { return }
        var ink = context
        ink.opacity = opacity
        ink.blendMode = .multiply
        ink.draw(image, in: rect)
      }
      landmark(AtlasArt.worldCape, capeRect, opacity: prominent ? 0.56 : 0.21)
      landmark(AtlasArt.motifPines, pinesRect, opacity: prominent ? 0.38 : 0.14)
      landmark(AtlasArt.motifPeaks, peaksRect, opacity: prominent ? 0.48 : 0.16)
      landmark(AtlasArt.motifArmillary, armillaryRect, opacity: prominent ? 0.30 : 0.11)
      // Delicate world-locked compass rose watermark in the upper-right chart expanse
      landmark(AtlasArt.compass, CGRect(x: 1356, y: 318, width: 88, height: 88), opacity: prominent ? 0.20 : 0.08)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
