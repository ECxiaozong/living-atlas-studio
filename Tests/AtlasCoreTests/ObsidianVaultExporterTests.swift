import Foundation
import Testing
@testable import AtlasCore

struct ObsidianVaultExporterTests {
  private final class Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: AtlasStore
    var vault: URL { root.appendingPathComponent("Vault") }
    init() throws {
      store = try AtlasStore(directory: root.appendingPathComponent("Atlas"), title: "Field Notes")
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func export(_ options: ObsidianVaultExportOptions = .init()) throws -> ObsidianVaultExportReport {
      try ObsidianVaultExporter.export(store: store, to: vault, options: options)
    }
    func files(_ path: String) throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent(path).path).sorted()
    }
    func read(_ path: String) throws -> String {
      try String(contentsOf: vault.appendingPathComponent(path), encoding: .utf8)
    }
    func asset(_ content: String, mime: String) throws -> StagedAsset {
      let file = try store.stageAsset(Data(content.utf8), mime: mime)
      try store.database.write { try file.register($0) }
      return file
    }
  }

  @Test func workspaceNotesLinkToBoardsCardsAndVerifiedAssets() throws {
    let f = try Fixture()
    let store = f.store
    try store.renameCanvasView(id: store.canvasID, title: "Draft / Map")
    let region = try store.createMapRegion(title: "Observations", frame: CGRect(x: 0, y: 0, width: 600, height: 600))
    let image = try f.asset("image fixture", mime: "image/png")
    let pdf = try f.asset("pdf fixture", mime: "application/pdf")
    _ = try f.asset("unreferenced", mime: "image/webp")
    let body = """
      [[Field Journal]]

      | Item | State |
      | --- | --- |
      | A | B |

      ![Figure](atlas-image:\(image.hash))
      [Appendix](../\(pdf.path))
      """
    let source = try store.quickCaptureCard(title: "Source", body: body, status: BoardTag.statuses[0],
                                            regionID: region, at: .zero)
    let target = try store.quickCaptureCard(title: "Result", body: "![Figure](\(image.path))", at: .zero)
    _ = try store.connectCards(fromCardID: source.id, toCardID: target.id, relation: .supports)
    try store.addBoardReviewMark(targetID: source.id, kind: .question, note: "Check date\nAsk editor")
    try store.addBoardReviewMark(targetID: target.id, kind: .risk, note: "Missing context")
    let closed = try store.addBoardReviewMark(targetID: source.id, note: "Closed review")
    _ = try store.resolveBoardReviewMark(closed)
    try FileManager.default.createDirectory(at: f.vault, withIntermediateDirectories: false)

    let report = try f.export()
    #expect(report.boardCount == 1 && report.cardNoteCount == 2 && report.assetCount == 2)
    let readme = try String(contentsOf: report.indexFile, encoding: .utf8)
    #expect(readme.hasPrefix("---\ntitle: \"Field Notes\"\nexported_at:"))
    #expect(readme.contains("\nsource: living-atlas\n---"))
    #expect(readme.contains("[[Boards/01-draft-map|Draft / Map]]"))
    #expect(try f.files("Boards") == ["01-draft-map.md"])
    let board = try f.read("Boards/01-draft-map.md")
    #expect(board.contains("## Observations") && board.contains("| A | B |") && board.contains("[[Field Journal]]"))
    let names = try f.files("Cards")
    let first = try #require(names.first { $0.hasPrefix("source-") })
    let second = try #require(names.first { $0.hasPrefix("result-") })
    let card = try f.read("Cards/" + first)
    let copied = try ObsidianVaultExporter.exportCardNote(store: store, cardID: source.id)
    #expect(copied == card)
    #expect(copied.contains("\nstatus: [\"\(BoardTag.statuses[0].displayName)\"]\n"))
    #expect(copied.contains("\ntags: [\"\(BoardTag.statuses[0].displayName)\"]\n"))
    #expect(card.hasPrefix("---\nid: \"\(source.id)\"\ntitle: \"Source\""))
    for key in ["board", "region", "status", "tags", "updated_at"] {
      #expect(card.contains("\n" + key + ": "))
    }
    #expect(card.contains("region: \"Observations\"") && card.contains(BoardTag.statuses[0].displayName))
    #expect(card.contains("[[Boards/01-draft-map|Draft / Map]]"))
    #expect(card.contains("## " + CoreL10n.Vault.links + "\n\n- [[Cards/" + second.dropLast(3) + "|Result]]"))
    #expect(card.contains("> [!question]") && card.contains("> Check date\n> Ask editor") && !card.contains("Closed review"))
    #expect(try f.read("Cards/" + second).contains("> [!warning]"))
    #expect(try f.files("assets") == [image.hash + ".png", pdf.hash + ".pdf"].sorted())
    #expect(try Data(contentsOf: f.vault.appendingPathComponent("assets/" + image.hash + ".png")) == Data("image fixture".utf8))
    for markdown in [board, card] {
      #expect(markdown.contains("![Figure](../assets/\(image.hash).png)"))
      #expect(markdown.contains("[Appendix](../assets/\(pdf.hash).pdf)"))
    }
  }

  @Test func singleCardCanOmitReviewsAndKeepsWorkspaceBoardNumber() throws {
    let f = try Fixture()
    _ = try f.store.addBoardNote(at: .zero, body: "First canvas")
    let canvas = try f.store.createCanvasView(title: "Second board")
    let other = f.store.canvas(canvas.id)
    let card = try other.quickCaptureCard(title: "Reading", body: "[[Reading list]]", at: .zero)
    try other.addBoardReviewMark(targetID: card.id, kind: .risk, note: "Check sources\nVerify dates")

    let withReview = try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: card.id)
    let withoutReview = try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: card.id, includeReviews: false)
    #expect(withReview.contains("> [!warning]") && withReview.contains("> Check sources\n> Verify dates"))
    #expect(!withoutReview.contains("[!warning]") && !withoutReview.contains("Check sources"))
    #expect(withoutReview.contains("[[Boards/02-second-board|Second board]]") && withoutReview.contains("[[Reading list]]"))
    #expect(withoutReview.contains("\nregion: null\n") && withoutReview.contains("\ntags: []\n"))
    _ = try f.export(.init(includeReviewCallouts: false))
    let name = try #require(f.files("Cards").first { $0.hasPrefix("reading-") })
    #expect(try f.read("Cards/" + name) == withoutReview)
  }

  @Test func singleCardReportsMissingPlacementAndIgnoresUnrelatedAttachments() throws {
    let f = try Fixture()
    let card = try f.store.addBoardNote(at: .zero, body: "Kept note")
    let hash = String(repeating: "a", count: 64)
    _ = try f.store.addBoardNote(at: .zero, body: "![](atlas-image:\(hash))")
    #expect(try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: card.id).contains("Kept note"))
    #expect {
      try ObsidianVaultExporter.exportCardNote(store: f.store, cardID: "missing")
    } throws: { error in
      (error as? AtlasStoreError)?.errorDescription == CoreL10n.Errors.画布卡片不存在
    }
  }

  @Test func documentImageAliasesResolveWithoutRewritingCodeOrFetchingExternalMedia() throws {
    let f = try Fixture()
    let bytes = Data("registered image".utf8)
    let hash = atlasHash(bytes)
    let body = """
      ![Local](<photo one.jpg>)
      `![Literal](<photo one.jpg>)`
      ~~~md
      ![Example](atlas-image:\(String(repeating: "a", count: 64)))
      ~~~
      ![Remote](https://example.org/assets/\(hash.prefix(2))/\(hash))
      """
    let doc = BoardImportedDocument(markdown: body, mime: "text/markdown",
      images: ["photo one.jpg": .init(bytes: bytes, mime: "image/jpeg", aspect: 1)])
    _ = try f.store.importBoardDocument(from: f.root.appendingPathComponent("Journal.md"), original: Data(body.utf8),
      document: doc, blocks: [.init(kind: "paragraph", start: 0, end: body.unicodeScalars.count, text: body,
                                    images: ["photo one.jpg"])], canvasOrigin: .zero)
    let report = try f.export()
    #expect(report.assetCount == 1 && report.cardNoteCount == 1)
    #expect(try f.files("assets") == [hash + ".jpg"])
    let name = try #require(f.files("Cards").first)
    let note = try f.read("Cards/" + name)
    #expect(note.contains("![Local](<../assets/\(hash).jpg>)"))
    #expect(note.contains("`![Literal](<photo one.jpg>)`"))
    #expect(note.contains("![Example](atlas-image:") && note.contains("![Remote](https://example.org/assets/"))
  }

  @Test func boardOnlyModeKeepsBodiesAndCanOmitReviews() throws {
    let f = try Fixture()
    let card = try f.store.addBoardNote(at: .zero, body: "A complete note")
    try f.store.addBoardReviewMark(targetID: card.id, note: "Open review")
    let report = try f.export(.init(splitCardNotes: false, includeReviewCallouts: false))
    #expect(report.cardNoteCount == 0 && !FileManager.default.fileExists(atPath: f.vault.appendingPathComponent("Cards").path))
    let file = try #require(f.files("Boards").first)
    let text = try f.read("Boards/" + file)
    #expect(text.contains("A complete note") && !text.contains("Open review") && !text.contains("[[Cards/"))
  }

  @Test func currentScopeUsesOnlyTheActiveCanvasBoards() throws {
    let f = try Fixture()
    let template = try #require(BoardTemplateCatalog.templates.first)
    _ = try f.store.createBoard(from: template, title: "First", inCurrentCanvas: true)
    let other = try f.store.createBoard(from: template, title: "Second", inCurrentCanvas: false)
    try f.store.activateCanvas(other.canvasID)
    let report = try f.export(.init(scope: .currentBoard))
    #expect(report.boardCount == 1 && report.cardNoteCount > 1)
    #expect(try f.files("Boards") == ["01-second.md"])
    let all = try ObsidianVaultExporter.export(store: f.store, to: f.root.appendingPathComponent("All"))
    #expect(all.boardCount == 2 && all.cardNoteCount == report.cardNoteCount * 2)
  }

  @Test func rejectsUnsafeDestinationsAndKeepsExistingContents() throws {
    let f = try Fixture()
    let fm = FileManager.default
    let alias = f.root.appendingPathComponent("Alias")
    try fm.createSymbolicLink(at: alias, withDestinationURL: f.store.directory)
    for dest in [f.store.directory, f.store.directory.appendingPathComponent("Vault"), alias, alias.appendingPathComponent("Vault")] {
      #expect(throws: (any Error).self) { try ObsidianVaultExporter.export(store: f.store, to: dest) }
    }
    try fm.createDirectory(at: f.vault, withIntermediateDirectories: false)
    let marker = f.vault.appendingPathComponent(".keep")
    try Data([1]).write(to: marker)
    #expect(throws: (any Error).self) { try f.export() }
    #expect(try Data(contentsOf: marker) == Data([1]))
    #expect(try f.files("") == [".keep"])
  }

  @Test func refusesAnEmptyLinkedDestinationAndCleansUpAfterRevocation() throws {
    let f = try Fixture()
    let fm = FileManager.default
    let empty = f.root.appendingPathComponent("Empty")
    try fm.createDirectory(at: empty, withIntermediateDirectories: false)
    try fm.createSymbolicLink(at: f.vault, withDestinationURL: empty)
    #expect(throws: (any Error).self) { try f.export() }
    #expect(try fm.contentsOfDirectory(atPath: empty.path).isEmpty)
    try fm.removeItem(at: f.vault)

    enum Revoked: Error { case grant }
    #expect(throws: Revoked.grant) {
      try ObsidianVaultExporter.export(store: f.store, to: f.vault, options: .init()) { _ in throw Revoked.grant }
    }
    #expect(try fm.contentsOfDirectory(atPath: f.root.path).sorted() == ["Atlas", "Empty"])
  }

  @Test func failedAssetVerificationNeverPublishes() throws {
    let f = try Fixture()
    let fm = FileManager.default
    let image = try f.asset("original", mime: "image/jpeg")
    _ = try f.store.addBoardNote(at: .zero, body: "![](atlas-image://\(image.hash))")
    let bucket = f.store.directory.appendingPathComponent(image.path).deletingLastPathComponent()
    let moved = f.root.appendingPathComponent("outside")
    try fm.moveItem(at: bucket, to: moved)
    try fm.createSymbolicLink(at: bucket, withDestinationURL: moved)
    #expect(throws: (any Error).self) { try f.export() }
    try fm.removeItem(at: bucket)
    try fm.moveItem(at: moved, to: bucket)
    try Data("damaged".utf8).write(to: bucket.appendingPathComponent(image.hash))
    #expect(throws: (any Error).self) { try f.export() }
    #expect(!fm.fileExists(atPath: f.vault.path))
    #expect(try fm.contentsOfDirectory(atPath: f.root.path) == ["Atlas"])
  }
}
