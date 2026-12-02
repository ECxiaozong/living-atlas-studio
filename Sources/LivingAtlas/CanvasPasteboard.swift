import AppKit
import AtlasCore

struct CanvasPasteboard: Codable {
  static let type = NSPasteboard.PasteboardType("local.livingatlas.canvas-references.v1")
  @MainActor static var board: NSPasteboard {
    if let name = ProcessInfo.processInfo.environment["LIVING_ATLAS_REVIEW_PASTEBOARD"],
      name.hasPrefix("local.livingatlas.review.") {
      return NSPasteboard(name: NSPasteboard.Name(name))
    }
    return .general
  }

  let workspace: String
  let references: [CanvasReference]
  var regions: [CanvasRegion]? = nil

  enum Input {
    case objects(CanvasPasteboard), image(Data), file(URL), mediaFiles([URL]), bookmark(URL), text(String), foreignText(String)
  }

  static func isMediaFile(_ url: URL) -> Bool {
    guard url.isFileURL else { return false }
    let ext = url.pathExtension.lowercased()
    if let kind = BoardMediaDescriptor.kind(forExtension: ext), kind != .file { return true }
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
    return isDirectory.boolValue ||
      (ext != "webloc" && !BoardImage.extensions.contains(ext) && !BoardImportedDocument.extensions.contains(ext))
  }

  static func droppedURL(_ url: URL) -> Bool {
    if !url.isFileURL { return BoardBookmark.address(url.absoluteString) != nil }
    let ext = url.pathExtension.lowercased()
    return isMediaFile(url) || ext == "webloc" || BoardImage.extensions.contains(ext) || BoardImportedDocument.extensions.contains(ext)
  }

  static func input(from board: NSPasteboard, workspace: String) -> Input? {
    let payload = board.data(forType: type).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    if let payload, payload.workspace == workspace, !payload.references.isEmpty || payload.regions?.isEmpty == false {
      return .objects(payload)
    }
    let urls = (board.readObjects(forClasses: [NSURL.self]) ?? []).compactMap { $0 as? URL }
    if !urls.isEmpty, urls.allSatisfy(isMediaFile) { return .mediaFiles(urls) }
    if let file = urls.first(where: { $0.isFileURL && BoardImage.extensions.contains($0.pathExtension.lowercased()) }) {
      return .file(file)
    }
    if let data = board.data(forType: .png) ?? board.data(forType: .tiff) { return .image(data) }
    if urls.count == 1, let url = urls.first {
      if url.isFileURL, url.pathExtension.lowercased() == "webloc" { return .file(url) }
      if let web = BoardBookmark.address(url.absoluteString) { return .bookmark(web) }
    }
    guard let text = board.string(forType: .string), !text.isEmpty else { return nil }
    if let url = BoardBookmark.address(text) { return .bookmark(url) }
    return payload == nil ? .text(text) : .foreignText(text)
  }

  func write(text: String, to board: NSPasteboard) throws {
    let item = NSPasteboardItem()
    guard try item.setData(JSONEncoder().encode(self), forType: Self.type),
          item.setString(text, forType: .string) else { throw AtlasStoreError.invalid(AtlasL10n.Canvas.未能准备剪贴板内容) }
    board.clearContents()
    guard board.writeObjects([item]) else { throw AtlasStoreError.invalid(AtlasL10n.Canvas.无法写入剪贴板) }
  }

  func references(in store: AtlasStore) -> [CanvasReference]? {
    workspace == store.workspaceID ? references : nil
  }
}
