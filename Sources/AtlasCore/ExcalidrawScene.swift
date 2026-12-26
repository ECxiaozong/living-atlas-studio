import AtlasIPC
import Foundation

/// Import editable primitives only. All coordinates in SketchInput are absolute.
struct ExcalidrawScene: Decodable {
  struct Element: Decodable {
    var type: String
    var id, containerId, text, strokeColor, backgroundColor, fillStyle: String?
    var strokeStyle: CanvasSketchElement.StrokeStyleKind?
    var x, y, width, height, fontSize, strokeWidth, angle, opacity: Double?
    var points: [[Double]]?
    var pressures: [Double]?
    var isDeleted: Bool?
  }
  let elements: [Element]

  static func decode(_ value: AgentValue, dx: Double, dy: Double) throws -> (items: [SketchInput], skipped: Int) {
    let scene: ExcalidrawScene
    do { scene = try value.decoded(ExcalidrawScene.self) }
    catch { throw AgentFault.invalid }
    let active = scene.elements.filter { $0.isDeleted != true }
    let containers = Set(active.filter { ["rectangle", "diamond", "ellipse", "line", "arrow"].contains($0.type) }.compactMap(\.id))
    // Bound text is often serialized before its container.
    var labels = [String: Element]()
    for e in active where e.type == "text" {
      if let id = e.containerId, containers.contains(id) { labels[id] = e }
    }
    var items = [SketchInput]()
    var skipped = 0
    for e in active {
      if e.type == "text", let id = e.containerId, labels[id] != nil { continue }
      guard let kind = CanvasSketchElement.Kind(rawValue: e.type == "freedraw" ? "freehand" : e.type) else {
        skipped += 1
        continue
      }
      guard let x = e.x, let y = e.y else { throw AgentFault.invalid }
      var item = SketchInput(kind: kind)
      item.id = e.id
      item.ink = palette(e.strokeColor).rawValue
      item.strokeWidth = e.strokeWidth
      if kind == .freehand {
        if let hex = e.strokeColor, CanvasSketchElement.validColor(hex) { item.strokeHex = hex.uppercased() }
        item.strokeOpacity = e.opacity.map { $0 / 100 }
      }
      item.strokeStyle = e.strokeStyle
      if let label = e.id.flatMap({ labels[$0] }) {
        item.text = label.text
        item.fontSize = label.fontSize
      }
      switch kind {
      case .text:
        guard let text = e.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { skipped += 1; continue }
        item.text = text
        item.fontSize = e.fontSize
        item.x = x + dx
        item.y = y + dy
      case .rectangle, .ellipse, .diamond:
        guard let w = e.width, let h = e.height else { throw AgentFault.invalid }
        item.x = x + dx + min(0, w)
        item.y = y + dy + min(0, h)
        item.width = abs(w)
        item.height = abs(h)
        if let bg = e.backgroundColor, bg != "transparent", bg != "none", bg != "#00000000" {
          item.fillInk = palette(bg).rawValue
          item.fillStyle = e.fillStyle == "solid" ? .solid : .hachure
        }
      case .freehand, .arrow, .line:
        guard let points = e.points else { throw AgentFault.invalid }
        let rotation = e.angle ?? 0
        let cx = (e.width ?? 0) / 2, cy = (e.height ?? 0) / 2
        item.points = try points.enumerated().map { i, pair in
          guard pair.count >= 2 else { throw AgentFault.invalid }
          let u = pair[0] - cx, v = pair[1] - cy
          let px = x + dx + cx + u * cos(rotation) - v * sin(rotation)
          let py = y + dy + cy + v * cos(rotation) + u * sin(rotation)
          let p = e.pressures.flatMap { $0.indices.contains(i) ? $0[i] : nil }
          return CanvasSketchPoint(x: px, y: py, p: p)
        }
      }
      items.append(item)
    }
    return (items, skipped)
  }

  private static func palette(_ color: String?) -> CanvasEdgeStyle.Ink {
    guard let value = color else { return .ink }
    if let named = try? CanvasEdgeStyle.Ink.sketchInk(value) { return named }
    var hex = String(value.drop(while: { $0 == "#" }))
    if hex.count == 3 { hex = hex.map { String(repeating: $0, count: 2) }.joined() }
    guard hex.count >= 6, let rgb = Int(hex.prefix(6), radix: 16) else { return .ink }
    let r = rgb >> 16, g = (rgb >> 8) & 255, b = rgb & 255
    if max(r,g,b) - min(r,g,b) < 20 { return r < 65 ? .ink : .gray }
    if b > r && b >= g { return .ocean }
    if g > r { return .green }
    return g - b > (r - b) / 3 ? .brass : .red
  }
}
