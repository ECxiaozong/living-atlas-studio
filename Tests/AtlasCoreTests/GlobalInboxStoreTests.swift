import AppKit
import Foundation
import Testing
@testable import AtlasCore

struct GlobalInboxStoreTests {
  @Test func extractsTagsWithoutURLFragmentsOrCode() {
    let marker = String(UnicodeScalar(96))
    let fence = String(repeating: marker, count: 3)
    let text = """
      #标签 #Idea (#topic/sub-2_a) 【#纸本】 https://example.com#section #idea
      \(marker)#inline\(marker) \(marker)\(marker)code \(marker) #nested \(marker)\(marker) #After
      \(fence)swift
      #fenced
      \(fence)
      ~~~text
      #alsoHidden
      ~~~
      #last
      \(fence)
      #unfinished
      """
    #expect(GlobalInboxTags.extract(from: text) == ["标签", "Idea", "topic/sub-2_a", "纸本", "After", "last"])
    #expect(GlobalInboxTags.merge(extracted: ["Idea", "标签"], explicit: [" #idea ", "#NEW", "标签", ""]) == ["Idea", "标签", "NEW"])
  }

  @Test func defaultDirectoryUsesOverridesInOrder() {
    #expect(GlobalInboxStore.defaultDirectory(environment: [
      "LIVING_ATLAS_INBOX_DIR": "/tmp/independent-inbox", "LIVING_ATLAS_TRIAL_HOME": "/tmp/test-atlas"
    ]).path == "/tmp/independent-inbox")
    #expect(GlobalInboxStore.defaultDirectory(environment: [
      "LIVING_ATLAS_INBOX_DIR": "", "LIVING_ATLAS_TRIAL_HOME": "/tmp/test-atlas"
    ]).path == "/tmp/test-atlas/Inbox")
    #expect(GlobalInboxStore.defaultDirectory(environment: [:]).path.hasSuffix("/Application Support/LivingAtlas/Inbox"))
  }

  @Test func crudSearchPinAndRestore() throws {
    try withInbox { inbox, _ in
      #expect(try inbox.list().isEmpty)
      #expect(throws: AtlasStoreError.self) { try inbox.add(title: " \n", body: " ") }
      let first = try inbox.add(title: "  Tide Tables  ", body: "A field note #Coast", manualTags: ["Manual"])
      let second = try inbox.add(body: "Dune #coast", manualTags: ["Sand"])
      #expect(first.title == "Tide Tables")
      #expect(second.title == nil)
      #expect(try inbox.list().map(\.id) == [second.id, first.id])
      #expect(try inbox.list(query: "MANUAL TIDE", tag: "#Coast").map(\.id) == [first.id])
      #expect(try inbox.list(query: "Tide Dune").isEmpty)
      #expect(try inbox.allTags().first?.count == 2)

      let edited = try inbox.update(id: first.id, title: .some(nil), body: "Changed #Estuary", pinned: true)
      #expect(edited.title == nil)
      #expect(edited.tags == ["Estuary", "Manual"])
      #expect(try inbox.list().first?.id == first.id)
      #expect(try inbox.list(pinnedOnly: true) == [edited])
      #expect(try inbox.delete(id: first.id) == edited)
      #expect(try inbox.delete(id: first.id) == nil)
      try inbox.restore(edited)
      try inbox.restore(edited)
      #expect(try GlobalInboxStore(directory: inbox.directory).list() == [edited, second])
    }
  }

  @Test func imageOnlyDedupPortableFieldsAndOCRSearch() throws {
    try withInbox { inbox, _ in
      let bytes = try picture(.png)
      let image = GlobalInboxImageAttachment(data: bytes)
      let first = try inbox.add(images: [image, image])
      let second = try inbox.add(body: "Harbor #map", images: [image])
      let metadata = try #require(first.images.first)
      #expect(first.title == nil && first.body.isEmpty && first.images.count == 1)
      #expect(metadata.width == 16 && metadata.height == 8 && metadata.ext == "png")
      #expect(metadata.hash == atlasHash(bytes))
      #expect(second.images == first.images)
      let asset = try #require(inbox.assetURL(for: metadata))
      #expect(try Data(contentsOf: asset) == bytes)
      #expect(try FileManager.default.contentsOfDirectory(atPath: asset.deletingLastPathComponent().path) == [metadata.hash + ".png"])

      let file = inbox.directory.appendingPathComponent("inbox.json")
      let document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
      #expect(document["version"] as? Int == 1)
      let rows = try #require(document["notes"] as? [[String: Any]])
      let raw = try #require(rows.first { $0["id"] as? String == first.id })
      #expect(Set(raw.keys) == ["id", "title", "body", "tags", "images", "created_at", "updated_at", "pinned", "archived_to"])
      #expect(raw["title"] is NSNull && raw["archived_to"] is NSNull)
      let stamp = try #require(raw["created_at"] as? String)
      #expect(stamp.hasSuffix("Z"))
      #expect(GlobalInboxStore.date(stamp) != nil)
      #expect(GlobalInboxStore.date("2026-12-09T04:08:00Z") != nil)
      let images = try #require(raw["images"] as? [[String: Any]])
      #expect(Set(try #require(images.first).keys) == ["hash", "ext", "width", "height", "ocr"])
      #expect(images.first?["ocr"] is NSNull)

      #expect(try inbox.updateImageOCR(noteID: second.id, hash: "unknown", ocr: "None") == nil)
      let updated = try inbox.updateImageOCR(noteID: second.id, hash: metadata.hash, ocr: "Beacon 灯塔")
      #expect(try inbox.list(query: "BEACON harbor 灯塔", tag: "MAP", imagesOnly: true).first == updated)
      #expect(try inbox.list(query: "beacon pier").isEmpty)
      let deleted = try #require(try inbox.delete(id: first.id))
      try inbox.restore(deleted)
      #expect(try Data(contentsOf: asset) == bytes)
    }
  }

  @Test func detectsMagicBytesAndRejectsUnsafeAssetPaths() throws {
    try withInbox { inbox, root in
      let jpeg = try picture(.jpeg)
      let jpg = try #require(inbox.add(images: [.init(data: jpeg)]).images.first)
      #expect(jpg.ext == "jpg")
      #expect(try Data(contentsOf: #require(inbox.assetURL(for: jpg))) == jpeg)
      #expect(GlobalInboxStore.imageExtension(Data("GIF89a".utf8)) == "gif")
      #expect(GlobalInboxStore.imageExtension(Data("RIFF0000WEBP".utf8)) == "webp")
      #expect(GlobalInboxStore.imageExtension(Data([0, 1])) == "png")

      let hash = String(repeating: "a", count: 64)
      #expect(inbox.assetURL(for: .init(hash: "../outside", ext: "png", width: 1, height: 1)) == nil)
      #expect(inbox.assetURL(for: .init(hash: hash, ext: "../png", width: 1, height: 1)) == nil)
      #expect(inbox.assetURL(for: .init(hash: hash.uppercased(), ext: "png", width: 1, height: 1)) == nil)
      let linked = inbox.directory.appendingPathComponent("assets/\(hash).png")
      try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: root.appendingPathComponent("outside.png"))
      #expect(inbox.assetURL(for: .init(hash: hash, ext: "png", width: 1, height: 1)) == nil)
    }
  }

  @Test func concurrentStoreInstancesRetainEveryCapture() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await withThrowingTaskGroup(of: GlobalInboxNote.self) { group in
      for index in 0..<20 {
        group.addTask { try GlobalInboxStore(directory: root).add(body: "Note \(index)") }
      }
      try await group.waitForAll()
    }
    #expect(try GlobalInboxStore(directory: root).list().count == 20)
  }

  @Test func sendingInstallsImageCaptionOcrTagsAndPortableTarget() throws {
    try withInbox { inbox, root in
      let board = try AtlasStore(directory: root.appendingPathComponent("Atlas"), title: "Field Atlas")
      let tab = try board.createCanvasView(title: "References")
      let target = board.canvas(tab.id)
      let bytes = try picture(.png)
      let original = try inbox.add(body: "Look from the ridge #coast #Sketch", images: [
        .init(data: bytes, ocr: "Trail marker 27"), .init(data: try picture(.jpeg))
      ])
      #expect(throws: AtlasStoreError.self) {
        try inbox.sendToBoard(noteID: original.id, into: target, regionID: "removed-region", at: .zero)
      }
      #expect(try inbox.list().first?.archivedTo == nil)
      #expect(try target.atlasMap().entries.isEmpty)
      let (entry, archived) = try inbox.sendToBoard(noteID: original.id, into: target, at: CGPoint(x: 420, y: 360))
      #expect(entry.board?.presentation == .imageCard)
      #expect(entry.board?.tags.map(\.name) == ["coast", "Sketch"])
      #expect(try target.readBoardImage(placement: entry.id).bytes == bytes)
      let card = try #require(try target.boardCard(target: entry.target))
      #expect(card.body == original.body)
      #expect(card.ocr == "Trail marker 27")
      #expect(archived.archivedTo?.entryID == entry.id)
      #expect(archived.archivedTo?.workspaceID == board.workspaceID)
      #expect(archived.archivedTo?.canvasID == tab.id)
      #expect(archived.archivedTo?.boardTitle == "References")
      #expect(archived.images.count == 2)

      let reopened = GlobalInboxStore(directory: inbox.directory)
      #expect(try reopened.list() == [archived])
      let repeated = try reopened.sendToBoard(noteID: original.id, into: target, at: .zero)
      #expect(repeated.entry.id == entry.id && repeated.note == archived)
      #expect(try target.atlasMap().entries.count == 1)
      #expect(try board.atlasMap().entries.isEmpty)
      let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(archived)) as? [String: Any])
      let archive = try #require(encoded["archived_to"] as? [String: Any])
      #expect(Set(archive.keys) == ["workspace_id", "canvas_id", "entry_id", "board_title", "archived_at"])
    }
  }

  @Test func sendingTextCreatesStickyNoteWithDerivedTitle() throws {
    try withInbox { inbox, root in
      let board = try AtlasStore(directory: root.appendingPathComponent("Atlas"), title: "Field Atlas")
      let firstLine = "A quiet observation about the shape of the coastline"
      let original = try inbox.add(body: " \n\(firstLine)\nA second line #Coast", manualTags: ["Notebook"])
      let (entry, note) = try inbox.sendToBoard(noteID: original.id, into: board, at: .zero)
      let card = try #require(try board.boardCard(target: entry.target))
      #expect(entry.board?.presentation == .stickyNote)
      #expect(entry.board?.tags.map(\.name) == ["Coast", "Notebook"])
      #expect(card.title == String(firstLine.prefix(42)))
      #expect(card.body == original.body)
      #expect(note.archivedTo?.entryID == entry.id)
      #expect(note.title == nil && note.id == original.id)
    }
  }

  private func withInbox(_ work: (GlobalInboxStore, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try work(GlobalInboxStore(directory: root.appendingPathComponent("Inbox")), root)
  }

  private func picture(_ format: NSBitmapImageRep.FileType) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8,
      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0))
    for y in 0..<8 {
      for x in 0..<16 { bitmap.setColor(NSColor(deviceRed: 0.2, green: 0.5, blue: 0.45, alpha: 1), atX: x, y: y) }
    }
    return try #require(bitmap.representation(using: format, properties: [:]))
  }
}
