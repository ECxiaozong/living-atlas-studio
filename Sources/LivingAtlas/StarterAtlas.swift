import AtlasCore
import Foundation

@MainActor enum StarterAtlas {
  private typealias Copy = AtlasL10n.Starter
  private static let folderName = "示例图谱 · Living Atlas"

  static func prepare(in parent: URL) throws -> URL {
    let fm = FileManager.default
    let destination = parent.appendingPathComponent(folderName, isDirectory: true)
    guard !fm.fileExists(atPath: destination.path) else { return destination }

    // Publish only a complete example. Never reseed an existing, possibly edited atlas.
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let staging = parent.appendingPathComponent(".starter-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staging) }
    try populate(AtlasStore(directory: staging, title: folderName))
    try fm.moveItem(at: staging, to: destination)
    return destination
  }

  private static func populate(_ store: AtlasStore) throws {
    let source = ["# " + Copy.heading, Copy.intro, Copy.firstQuote, Copy.secondQuote].joined(separator: "\n\n")
    let blocks = try WrittenMarkdown.parse(source).blocks.map(\.content)
    let note = try store.publishWriting(store.createWriting(.markdown, initialText: source), blocks: blocks)
    func record(_ quote: String, _ question: String, _ answer: String) throws -> AtlasRun {
      guard let version = note.currentVersionID, let index = blocks.firstIndex(where: { $0.text == quote })
      else { throw CocoaError(.fileReadCorruptFile) }
      let reference = try store.captureWritingSource(versionID: version, selection: [
        WritingSelection(block: index, start: 0, end: quote.unicodeScalars.count, quote: quote)
      ])
      return try store.start(question: question, referenceID: reference, provider: "starter",
        model: "supplied", suppliedAnswer: answer)
    }

    let morning = try record(Copy.firstQuote, Copy.firstQuestion, Copy.firstAnswer)
    let afternoon = try record(Copy.secondQuote, Copy.secondQuestion, Copy.secondAnswer)
    try store.relate(afternoon, morning, as: .supports, reason: Copy.reason)

    // Opening a reader can move its neighbors. Finish expansion before placing any card.
    func entry(_ target: String) throws -> MapEntry {
      guard let entry = try store.atlasMap().entries.first(where: { $0.target == target })
      else { throw CocoaError(.fileReadCorruptFile) }
      return entry
    }
    for target in [note.id, morning.turnID, afternoon.turnID] {
      let card = try entry(target)
      if !card.expanded { try store.toggleMapEntry(card) }
    }
    let layout = [
      note.id: CGRect(x: 65, y: 214, width: 420, height: 380),
      morning.turnID: CGRect(x: 644, y: 92, width: 460, height: 282),
      afternoon.turnID: CGRect(x: 644, y: 452, width: 460, height: 282)
    ]
    var inquiries = Set<String>()
    for card in try store.atlasMap().entries {
      guard let frame = layout[card.target] else { throw CocoaError(.fileReadCorruptFile) }
      try store.resizeMapEntry(card, width: frame.width, height: frame.height)
      let resized = try entry(card.target)
      try store.moveMapEntries([resized], dx: frame.minX - resized.x, dy: frame.minY - resized.y)
      if card.target != note.id { inquiries.insert(card.id) }
    }
    try store.createMapRegion(title: Copy.group, frame: CGRect(x: 606, y: 26, width: 536, height: 742),
      placementIDs: inquiries)
    var camera = MapCamera(x: 18, y: 12, zoom: 0.78)
    camera.overview = false
    try store.saveViewState(camera, key: "map.camera")
  }
}
