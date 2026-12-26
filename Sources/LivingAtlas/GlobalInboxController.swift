import AppKit
import AtlasCore
import Combine
import ImageIO

@MainActor final class GlobalInboxController: ObservableObject {
  @Published private(set) var notes: [GlobalInboxNote] = []
  @Published private(set) var tagCounts: [(tag: String, count: Int)] = []
  @Published private(set) var lastError: String?
  @Published private(set) var lastDeleted: GlobalInboxNote?

  let store: GlobalInboxStore
  typealias ImageRecognizer = @Sendable (URL) async throws -> String
  nonisolated static let visionRecognizer: ImageRecognizer = { url in
    try await Task.detached(priority: .utility) {
      let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
      let image = try BoardImage.decode(bytes)
      return try await BoardOCRQueue.shared.recognize(image)
    }.value
  }

  private let recognizeImage: ImageRecognizer?
  private var subscriptions = Set<AnyCancellable>()
  private var recognizing = Set<String>()
  private var failedOCR = Set<String>()
  private let thumbnails: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 150
    return cache
  }()

  convenience init(environment: [String: String] = ProcessInfo.processInfo.environment,
                   recognizeImage: ImageRecognizer? = visionRecognizer) {
    let directory = GlobalInboxStore.defaultDirectory(environment: environment)
    self.init(store: GlobalInboxStore(directory: directory), recognizeImage: recognizeImage)
  }

  init(store: GlobalInboxStore, recognizeImage: ImageRecognizer? = visionRecognizer) {
    self.store = store
    self.recognizeImage = recognizeImage
    NotificationCenter.default.publisher(for: GlobalInboxStore.didChange)
      .filter { $0.object as? URL == store.directory }
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.reload() }
      .store(in: &subscriptions)
    NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in self?.reload() }
      .store(in: &subscriptions)
    reload()
  }

  func reload() {
    do {
      let fresh = try store.list()
      if notes != fresh {
        notes = fresh
        tagCounts = GlobalInboxStore.countTags(fresh)
      }
      if lastError == AtlasL10n.Inbox.loadFailed { lastError = nil }
      if let recognizeImage { scheduleOCR(using: recognizeImage) }
    } catch {
      lastError = AtlasL10n.Inbox.loadFailed
    }
  }

  func filtered(query: String = "", tag: String? = nil, imagesOnly: Bool = false,
                pinnedOnly: Bool = false) -> [GlobalInboxNote] {
    GlobalInboxStore.filtered(notes, query: query, tag: tag, imagesOnly: imagesOnly, pinnedOnly: pinnedOnly)
  }

  @discardableResult
  func save(title: String? = nil, body: String, images: [GlobalInboxImageAttachment] = []) throws -> GlobalInboxNote {
    try apply(failure: AtlasL10n.Inbox.saveFailed) { try store.add(title: title, body: body, images: images) }
  }

  func edit(_ note: GlobalInboxNote, title: String?, body: String) -> Bool {
    (try? apply { try store.update(id: note.id, title: .some(title), body: body) }) != nil
  }

  func togglePin(_ note: GlobalInboxNote) {
    _ = try? apply { try store.update(id: note.id, pinned: !note.pinned) }
  }

  func delete(_ note: GlobalInboxNote) {
    if let removed = try? apply({ try store.delete(id: note.id) }) { lastDeleted = removed }
  }

  func undoDelete() {
    guard let note = lastDeleted else { return }
    do {
      try apply { try store.restore(note) }
      lastDeleted = nil
    } catch {}
  }

  func dismissUndo() { lastDeleted = nil }

  func send(_ note: GlobalInboxNote, into board: AtlasStore, at point: CGPoint) -> Bool {
    (try? apply(failure: AtlasL10n.Inbox.sendFailed) { try store.sendToBoard(noteID: note.id, into: board, at: point) }) != nil
  }

  @discardableResult
  private func apply<T>(failure: String = AtlasL10n.Inbox.changeFailed, _ action: () throws -> T) throws -> T {
    do {
      let result = try action()
      lastError = nil
      reload()
      return result
    } catch {
      lastError = failure
      throw error
    }
  }

  private func scheduleOCR(using recognizeImage: @escaping ImageRecognizer) {
    let images = notes.flatMap(\.images)
    var recognized: [String: String] = [:]
    for image in images {
      if let ocr = image.ocr { recognized[image.hash] = ocr }
    }
    for image in images where image.ocr == nil && !failedOCR.contains(image.hash) {
      guard let url = store.assetURL(for: image), recognizing.insert(image.hash).inserted else { continue }
      let cached = recognized[image.hash]
      Task { [weak self] in
        let result: String?
        if let cached {
          result = cached
        } else {
          result = try? await recognizeImage(url)
        }
        self?.finishOCR(result, hash: image.hash)
      }
    }
  }

  private func finishOCR(_ result: String?, hash: String) {
    recognizing.remove(hash)
    guard let result else {
      failedOCR.insert(hash)
      return
    }
    do {
      let pending = try store.list().filter { $0.images.contains { $0.hash == hash && $0.ocr == nil } }
      for note in pending { _ = try store.updateImageOCR(noteID: note.id, hash: hash, ocr: result) }
      reload()
    } catch {
      failedOCR.insert(hash)
    }
  }

  func thumbnail(for image: GlobalInboxImage) -> NSImage? {
    guard let url = store.assetURL(for: image) else { return nil }
    let key = url.path as NSString
    if let cached = thumbnails.object(forKey: key) { return cached }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 256,
      ] as CFDictionary) else { return nil }
    let thumbnail = NSImage(cgImage: bitmap, size: .zero)
    thumbnails.setObject(thumbnail, forKey: key)
    return thumbnail
  }

  static func clipboardHasImage(_ pasteboard: NSPasteboard = .general) -> Bool {
    pasteboard.availableType(from: [.png, .tiff]) != nil
      || pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
  }

  static func clipboardImageData(_ pasteboard: NSPasteboard = .general) -> (Data, NSImage)? {
    if let bitmap = clipboardBitmap(reading: pasteboard.data(forType:)) { return bitmap }
    guard let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation else { return nil }
    return pngImage(tiff)
  }

  static func clipboardBitmap(reading data: (NSPasteboard.PasteboardType) -> Data?) -> (Data, NSImage)? {
    if let png = data(.png), png.starts(with: [0x89, 0x50, 0x4e, 0x47]), let image = NSImage(data: png) {
      return (png, image)
    }
    return data(.tiff).flatMap(pngImage)
  }

  static func pngImage(_ data: Data) -> (Data, NSImage)? {
    guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]),
      let image = NSImage(data: png) else { return nil }
    return (png, image)
  }

  static func copy(_ note: GlobalInboxNote, from store: GlobalInboxStore) -> Bool {
    let pasteboard = NSPasteboard.general
    let text = [note.title, note.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    let item = NSPasteboardItem()
    if !text.isEmpty { item.setString(text, forType: .string) }
    if let image = note.images.first, let url = store.assetURL(for: image),
      let data = try? Data(contentsOf: url), let png = image.ext == "png" ? data : pngImage(data)?.0 {
      item.setData(png, forType: .png)
    }
    guard !item.types.isEmpty else { return false }
    pasteboard.clearContents()
    return pasteboard.writeObjects([item])
  }
}
