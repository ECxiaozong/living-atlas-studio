import AppKit
import GRDB
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct BoardImageLightboxTests {
  @Test func fitUsesBreathingRoomAndDoesNotEnlargeSmallImages() {
    let viewport = CGSize(width: 1000, height: 600)
    #expect(BoardLightboxTransform.fitScale(imageSize: CGSize(width: 2200, height: 1200),
      viewportSize: viewport) == 908.0 / 2200)
    #expect(BoardLightboxTransform.fitScale(imageSize: CGSize(width: 800, height: 1600),
      viewportSize: viewport) == 556.0 / 1600)
    #expect(BoardLightboxTransform.fitScale(imageSize: CGSize(width: 100, height: 80),
      viewportSize: viewport) == 1)
    // Retina HD bitmaps (>= 480px) comfortably fill a wide viewport up to 1:1 CSS points.
    #expect(abs(BoardLightboxTransform.fitScale(imageSize: CGSize(width: 960, height: 540),
      viewportSize: CGSize(width: 1512, height: 900), maxScale: 2) - (1420.0 / 960.0)) < 0.0001)
  }

  @Test func doubleClickTogglesFitActualAndDoubleSize() {
    let viewport = CGSize(width: 1000, height: 600)
    let large = CGSize(width: 2200, height: 1200)
    let fit = BoardLightboxTransform.fitScale(imageSize: large, viewportSize: viewport)
    var transform = BoardLightboxTransform(scale: fit)
    transform.toggleFit(anchor: .zero, imageSize: large, viewportSize: viewport)
    #expect(transform.scale == 1)
    transform.toggleFit(anchor: .zero, imageSize: large, viewportSize: viewport)
    #expect(transform.scale == fit)

    let small = CGSize(width: 100, height: 80)
    transform = BoardLightboxTransform()
    transform.toggleFit(anchor: .zero, imageSize: small, viewportSize: viewport)
    #expect(transform.scale == 2)
    transform.toggleFit(anchor: .zero, imageSize: small, viewportSize: viewport)
    #expect(transform.scale == 1)
  }

  @Test func zoomKeepsAnchorAndPanClampsToEdges() {
    let viewport = CGSize(width: 1000, height: 600)
    let image = CGSize(width: 2200, height: 1200)
    var transform = BoardLightboxTransform()
    transform.zoom(to: 2, anchor: CGPoint(x: 90, y: -65), imageSize: image, viewportSize: viewport)
    #expect(transform.offset == CGSize(width: -90, height: 65))
    transform.pan(by: CGSize(width: 50_000, height: -50_000), imageSize: image, viewportSize: viewport)
    #expect(transform.offset == CGSize(width: 1700, height: -900))

    transform.zoom(to: 100, imageSize: image, viewportSize: viewport)
    #expect(transform.scale == 8)
    transform.zoom(to: 0.01, imageSize: image, viewportSize: viewport)
    #expect(transform.scale == 0.25)
    #expect(transform.offset == .zero)

    let veryLarge = CGSize(width: 5000, height: 3100)
    let fit = BoardLightboxTransform.fitScale(imageSize: veryLarge, viewportSize: viewport)
    transform.zoom(to: -1, imageSize: veryLarge, viewportSize: viewport)
    #expect(transform.scale == fit)
    transform.pan(by: CGSize(width: 20, height: 20), imageSize: veryLarge, viewportSize: viewport)
    #expect(transform.offset == .zero)
  }

  @Test func openingPagingAndClosingLoadsOriginalWithoutTouchingSQLite() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let firstData = try png(width: 2200, height: 1200)
    let first = try store.addBoardImage(BoardImage.decode(firstData), caption: "First",
      at: CGPoint(x: 950, y: -50), exact: true)
    _ = try store.addBoardNote(at: CGPoint(x: 1300, y: 30))
    let second = try store.addBoardImage(BoardImage.decode(png(width: 300, height: 160)), caption: "Second",
      at: CGPoint(x: 20, y: 140), exact: true)
    let otherBoard = try store.createCanvasView(title: "Other board")
    _ = try store.canvas(otherBoard.id).addBoardImage(BoardImage.decode(firstData), at: .zero)
    let entries = try store.atlasMap().entries
    let cards = try store.boardCards()
    let database = root.appendingPathComponent("workspace.sqlite")
    let before = try Data(contentsOf: database)
    let placements = try geometry(in: store)

    let hash = try #require(first.board?.imageAsset)
    let cache = BoardImageCache()
    let thumbnail = try #require(await cache.image(hash: hash, store: store))
    #expect(thumbnail.size.width == 1600)
    let item = BoardLightboxItem(entry: first, title: "First")
    let items = BoardLightboxItem.gallery(startingAt: item, entries: entries) { cards[$0.target]?.title ?? "" }
    let viewer = BoardImageLightbox(items: items, startID: first.id, readPreview: cache.cachedImage(hash:))
    let viewport = CGSize(width: 1100, height: 700)
    viewer.layout(viewport: viewport, backingScale: 2)

    #expect(items.map(\.id) == [first.id, second.id])
    #expect(viewer.image === thumbnail)
    #expect(viewer.original == nil)
    #expect(!viewer.canStep(-1))
    viewer.step(-1)
    #expect(viewer.current?.id == first.id)
    viewer.actualSize()
    await viewer.loadOriginal(for: first.id, store: store)
    let original = try #require(viewer.original)
    #expect(original.pixelSize == CGSize(width: 2200, height: 1200))
    #expect(original.bytes == firstData)

    #expect(viewer.transform.scale == 1)
    #expect(viewer.imageRect.size == CGSize(width: 1100, height: 600))
    #expect(original.pasteboardItem().data(forType: .png) == firstData)
    viewer.zoom(to: 4)
    viewer.pan(by: CGSize(width: 90, height: 125))
    #expect(viewer.transform.offset != .zero)
    viewer.step(1)
    #expect(viewer.transform == BoardLightboxTransform())
    #expect(viewer.current?.id == second.id)
    #expect(viewer.original == nil)
    await viewer.loadOriginal(for: first.id, store: store)
    #expect(viewer.original == nil)
    await viewer.loadOriginal(for: second.id, store: store)
    #expect(viewer.original?.pixelSize == CGSize(width: 300, height: 160))
    #expect(viewer.transform.scale == 1)
    #expect(!viewer.canStep(1))
    viewer.step(1)
    #expect(viewer.current?.id == second.id)
    viewer.step(-1)
    #expect(viewer.image === thumbnail)
    await viewer.loadOriginal(for: first.id, store: store)
    #expect(viewer.original?.pixelSize == CGSize(width: 2200, height: 1200))

    viewer.close()
    #expect(viewer.current == nil && viewer.original == nil && viewer.image == nil)
    #expect(try geometry(in: store) == placements)
    #expect(try Data(contentsOf: database) == before)
    let schema = try await store.database.read { try Int.fetchOne($0, sql: "SELECT schema_version FROM schema_meta") }
    #expect(schema == 1)
  }

  @Test func galleryKeepsPlacementOrderAndScopesToTheSameBoard() {
    func item(_ id: String, boardID: String?, presentation: BoardPresentation = .imageCard,
              hash: String? = "asset") -> MapEntry {
      var board = BoardPlacement(presentation: presentation)
      board.boardID = boardID
      board.imageAsset = hash
      return MapEntry(id: id, kind: "content", target: id, x: 0, y: 0, expanded: false, board: board)
    }

    let first = item("first", boardID: "one")
    let other = item("other", boardID: "two")
    let widget = item("widget", boardID: "one", presentation: .standard)
    let missing = item("missing", boardID: "one", hash: nil)
    let last = item("last", boardID: "one")
    let entries = [first, other, widget, missing, last]
    let start = BoardLightboxItem(entry: last, title: "Current")
    let gallery = BoardLightboxItem.gallery(startingAt: start, entries: entries, title: \.id)
    #expect(gallery.map(\.title) == ["first", "Current"])
    let viewer = BoardImageLightbox(items: gallery, startID: last.id)
    #expect(viewer.index == 1 && viewer.current?.id == last.id)
    let preview = BoardLightboxItem(entry: widget, title: "Widget")
    #expect(BoardLightboxItem.gallery(startingAt: preview, entries: entries, title: \.id).map(\.id) == [widget.id])
  }

  @Test func panelRoutesKeysAndRestoresTheBoardResponder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let data = try png(width: 220, height: 120)
    let original = try BoardImage.decode(data)
    let first = try store.addBoardImage(original, at: .zero, exact: true)
    let second = try store.addBoardImage(original, at: CGPoint(x: 550, y: 0), exact: true)
    let preview = try #require(NSImage(data: data))
    let items = [BoardLightboxItem(entry: first, title: "First", preview: preview),
      BoardLightboxItem(entry: second, title: "Second", preview: preview)]
    let viewer = BoardImageLightbox(items: items, startID: first.id)
    let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 720, height: 480),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let presenter = BoardImageLightboxPresenter()
    defer { presenter.dismiss(); window.close() }
    let container = NSView(frame: CGRect(x: 0, y: 0, width: 720, height: 480))
    let surface = MapSurface(frame: CGRect(x: 72, y: 0, width: 648, height: 396))
    container.addSubview(surface)
    window.contentView = container
    window.makeKeyAndOrderFront(nil)
    #expect(window.makeFirstResponder(surface))
    presenter.show(viewer, store: store, over: surface) { _ in Issue.record("The keyboard flow must only view images.") }
    let panel = try #require(window.childWindows?.first)
    #expect(panel.frame == window.frame)

    func key(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
      try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }
    viewer.layout(viewport: CGSize(width: 720, height: 440), backingScale: 1)
    panel.sendEvent(try key(24, "+", flags: [.command, .shift]))
    #expect(viewer.transform.scale == 1.2)
    panel.sendEvent(try key(124, String(UnicodeScalar(NSRightArrowFunctionKey)!)))
    #expect(viewer.current?.id == second.id && viewer.transform.scale == 1)
    panel.sendEvent(try key(53, "\u{1b}"))
    #expect(viewer.current == nil && window.childWindows?.isEmpty != false)
    #expect(window.firstResponder === surface)
  }

  @Test func svgOriginalKeepsVectorData() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let svg = Data("""
      <svg xmlns="http://www.w3.org/2000/svg" width="2200" height="1200" viewBox="0 0 22 12">
        <path d="M1 1L21 11" stroke="black"/>
      </svg>
      """.utf8)
    let photo = try store.addBoardImage(BoardImage.decode(svg, extensionHint: "svg"), at: .zero, exact: true)
    let hash = try #require(photo.board?.imageAsset)
    let original = try #require(await BoardLightboxOriginal.load(hash: hash, store: store))
    #expect(original.pixelSize == nil)
    #expect(original.image.size == CGSize(width: 2200, height: 1200))
    #expect(original.bytes == (try store.readBoardImage(hash: hash)).bytes)
    #expect(original.type.rawValue == "public.svg-image")
    #expect(original.image.cacheMode == .never)
  }

  @Test func animatedGIFShowsBadgeInCacheAndDecodesAllFramesInLightbox() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let gifData = try animatedGIF(width: 64, height: 48, frameCount: 2, delay: 0.12)
    let photo = try store.addBoardImage(BoardImage.decode(gifData, extensionHint: "gif"), at: .zero, exact: true)
    let hash = try #require(photo.board?.imageAsset)

    let cache = BoardImageCache()
    let staticCover = await cache.image(hash: hash, store: store)
    #expect(staticCover != nil)
    #expect(cache.isAnimated(hash: hash))

    let original = try #require(await BoardLightboxOriginal.load(hash: hash, store: store))
    #expect(original.isAnimated)
    #expect(original.frames.count == 2)
    #expect(abs(original.frames[0].duration - 0.12) < 0.03)
    #expect(original.bytes == gifData)
  }

  @Test func trackpadTwoFingerScrollPansZoomedImageWhileCommandScrollZooms() {
    #expect(CanvasWheelRouting.Motion(dx: -42, dy: 28, precise: true, flags: []) == .pan(-42, 28))
    if case .zoom(let factor) = CanvasWheelRouting.Motion(dx: 0, dy: 40, precise: true, flags: [.command]) {
      #expect(factor > 1)
    } else {
      Issue.record("Expected Command+scroll to zoom.")
    }
  }

  @Test func localizedCommandsAndBadgesAreCompleteInBothLanguages() throws {
    let bundleURL = Bundle.module.bundleURL.deletingLastPathComponent().appendingPathComponent("LivingAtlasMac_LivingAtlas.bundle")
    let bundle = try #require(Bundle(url: bundleURL))
    let resources = try #require(bundle.resourceURL)
    func strings(_ language: String) throws -> [String: String] {
      let url = resources.appendingPathComponent("\(language).lproj/Localizable.strings")
      let table = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
      return try #require((table as? [String: String])?.filter { $0.key.hasPrefix("lightbox.") })
    }
    let en = try strings("en")
    let zh = try strings("zh-Hans")
    #expect(en.keys == zh.keys && en.count == 17)
    #expect(en["lightbox.open"] == "Enlarge Image")
    #expect(zh["lightbox.open"] == "放大查看图片")
    #expect(en["lightbox.editDetail"] == "Edit Card Details")
    #expect(zh["lightbox.editDetail"] == "编辑卡片详情")
    #expect(String(format: try #require(en["lightbox.page"]), 2, 5) == "2 of 5")
    #expect(String(format: try #require(zh["lightbox.page"]), 2, 5) == "第 2 / 5 张")
    #expect(AtlasL10n.Lightbox.dimensions("2200", "1200") == "2200 × 1200")
    #expect(AtlasL10n.Lightbox.percent(100) == "100%")
  }

  private func geometry(in store: AtlasStore) throws -> [String: CGRect] {
    try store.database.read { db in
      try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: "SELECT id, x, y, width, height FROM placement").map {
        ($0["id"], CGRect(x: $0["x"] as Double, y: $0["y"] as Double, width: $0["width"] as Double, height: $0["height"] as Double))
      })
    }
  }

  private func png(width: Int, height: Int) throws -> Data {
    let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let bytes = try #require(image.bitmapData)
    memset(bytes, 220, image.bytesPerRow * height)
    return try #require(image.representation(using: .png, properties: [:]))
  }

  private func animatedGIF(width: Int, height: Int, frameCount: Int, delay: Double) throws -> Data {
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frameCount, nil))
    CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
    for idx in 0..<frameCount {
      let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let bytes = try #require(rep.bitmapData)
      memset(bytes, idx == 0 ? 90 : 210, rep.bytesPerRow * height)
      let cg = try #require(rep.cgImage)
      CGImageDestinationAddImage(dest, cg, frameProps)
    }
    try #require(CGImageDestinationFinalize(dest))
    return data as Data
  }
}
