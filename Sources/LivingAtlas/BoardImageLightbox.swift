import AppKit
import AtlasCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct BoardLightboxTransform: Equatable {
  private(set) var scale: CGFloat
  private(set) var offset: CGSize = .zero

  init(scale: CGFloat = 1) { self.scale = scale }

  static func fitScale(imageSize: CGSize, viewportSize: CGSize, maxScale: CGFloat = 1) -> CGFloat {
    guard imageSize.width > 0, imageSize.height > 0, viewportSize.width > 0, viewportSize.height > 0 else { return 1 }
    // Leave room for the page arrows and breathing space below the HUD.
    let width = viewportSize.width - min(92, viewportSize.width / 4)
    let height = viewportSize.height - min(44, viewportSize.height / 4)
    return min(max(1, maxScale), width / imageSize.width, height / imageSize.height)
  }

  mutating func zoom(to requested: CGFloat, anchor: CGPoint = .zero, imageSize: CGSize, viewportSize: CGSize,
                     maxFitScale: CGFloat = 1) {
    guard requested.isFinite else { return }
    let fit = Self.fitScale(imageSize: imageSize, viewportSize: viewportSize, maxScale: maxFitScale)
    let next = min(max(8, fit * 6), max(min(0.25, fit), requested))
    let ratio = next / scale
    offset = CGSize(width: anchor.x + (offset.width - anchor.x) * ratio,
      height: anchor.y + (offset.height - anchor.y) * ratio)
    scale = next
    constrain(imageSize: imageSize, viewportSize: viewportSize, maxFitScale: maxFitScale)
  }

  mutating func toggleFit(anchor: CGPoint, imageSize: CGSize, viewportSize: CGSize, maxFitScale: CGFloat = 1) {
    let fit = Self.fitScale(imageSize: imageSize, viewportSize: viewportSize, maxScale: maxFitScale)
    let target: CGFloat = abs(scale - fit) < 0.0001 ? max(fit * 1.8, fit == 1 ? 2 : 1) : fit
    zoom(to: target, anchor: anchor, imageSize: imageSize, viewportSize: viewportSize, maxFitScale: maxFitScale)
  }

  mutating func pan(by delta: CGSize, imageSize: CGSize, viewportSize: CGSize, maxFitScale: CGFloat = 1) {
    offset.width += delta.width
    offset.height += delta.height
    constrain(imageSize: imageSize, viewportSize: viewportSize, maxFitScale: maxFitScale)
  }

  mutating func constrain(imageSize: CGSize, viewportSize: CGSize, maxFitScale: CGFloat = 1) {
    guard scale > Self.fitScale(imageSize: imageSize, viewportSize: viewportSize, maxScale: maxFitScale) + 0.0001 else {
      offset = .zero
      return
    }
    let limitX = max(0, (imageSize.width * scale - viewportSize.width) / 2)
    let limitY = max(0, (imageSize.height * scale - viewportSize.height) / 2)
    offset.width = min(limitX, max(-limitX, offset.width))
    offset.height = min(limitY, max(-limitY, offset.height))
  }
}

struct BoardLightboxItem: Identifiable {
  let entry: MapEntry
  let title: String
  var preview: NSImage?
  var id: String { entry.id }
  var hash: String? { entry.board?.imageAsset }

  static func gallery(startingAt item: Self, entries: [MapEntry], title: (MapEntry) -> String) -> [Self] {
    guard item.entry.board?.presentation == .imageCard, item.hash != nil else { return [item] }
    // Keep the board's stable placement order, including images outside the viewport.
    let images = entries.compactMap { entry -> Self? in
      guard entry.board?.presentation == .imageCard, entry.board?.imageAsset != nil,
        entry.board?.boardID == item.entry.board?.boardID else { return nil }
      return entry.id == item.id ? item : Self(entry: entry, title: title(entry))
    }
    return images.contains(where: { $0.id == item.id }) ? images : [item]
  }
}

struct BoardLightboxOriginal {
  struct Frame {
    let image: NSImage
    let duration: TimeInterval
  }

  let image: NSImage
  let frames: [Frame]
  let pixelSize: CGSize?
  let bytes: Data
  let type: NSPasteboard.PasteboardType

  var isAnimated: Bool { frames.count > 1 }

  private enum Decoded: Sendable {
    case bitmap(CGImage, [(CGImage, TimeInterval)], Data, String)
    case vector(Data)
  }

  private static func frameDelay(source: CGImageSource, index: Int) -> TimeInterval {
    guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 0.1 }
    let dicts: [CFString] = [kCGImagePropertyGIFDictionary, kCGImagePropertyPNGDictionary, kCGImagePropertyWebPDictionary]
    let unclampedKeys: [CFString] = [kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyWebPUnclampedDelayTime]
    let delayKeys: [CFString] = [kCGImagePropertyGIFDelayTime, kCGImagePropertyAPNGDelayTime, kCGImagePropertyWebPDelayTime]
    for (i, dictKey) in dicts.enumerated() {
      guard let dict = props[dictKey] as? [CFString: Any] else { continue }
      if let value = dict[unclampedKeys[i]] as? Double, value > 0 { return max(0.02, value) }
      if let value = dict[delayKeys[i]] as? Double, value > 0 { return max(0.02, value) }
    }
    return 0.1
  }

  @MainActor static func load(hash: String, store: AtlasStore) async -> Self? {
    let work = Task.detached(priority: .userInitiated) { () -> Decoded? in
      guard !Task.isCancelled, let asset = try? store.readBoardImage(hash: hash) else { return nil }
      if asset.mime == "image/svg+xml" { return .vector(asset.bytes) }
      guard !Task.isCancelled,
        let source = CGImageSourceCreateWithData(asset.bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
        let type = CGImageSourceGetType(source),
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int,
        let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
      let maxSide = max(width, height)
      let options: CFDictionary = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxSide,
      ] as CFDictionary
      guard let first = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
      let count = CGImageSourceGetCount(source)
      var decodedFrames: [(CGImage, TimeInterval)] = []
      if count > 1 {
        let limit = min(count, 240)
        decodedFrames.reserveCapacity(limit)
        for idx in 0..<limit {
          if Task.isCancelled { return nil }
          let cg = idx == 0 ? first : CGImageSourceCreateThumbnailAtIndex(source, idx, options)
          if let cg { decodedFrames.append((cg, Self.frameDelay(source: source, index: idx))) }
        }
      }
      return .bitmap(first, decodedFrames, asset.bytes, type as String)
    }
    let decoded = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    guard !Task.isCancelled, let decoded else { return nil }
    switch decoded {
    case .bitmap(let bitmap, let rawFrames, let bytes, let type):
      let size = CGSize(width: bitmap.width, height: bitmap.height)
      let image = NSImage(cgImage: bitmap, size: size)
      image.cacheMode = .never
      let frames = rawFrames.map { cg, delay -> Frame in
        let frameImg = NSImage(cgImage: cg, size: size)
        frameImg.cacheMode = .never
        return Frame(image: frameImg, duration: delay)
      }
      return Self(image: image, frames: frames, pixelSize: size,
        bytes: bytes, type: NSPasteboard.PasteboardType(type))
    case .vector(let bytes):
      guard let image = NSImage(data: bytes) else { return nil }
      image.cacheMode = .never
      return Self(image: image, frames: [], pixelSize: nil, bytes: bytes, type: NSPasteboard.PasteboardType(UTType.svg.identifier))
    }
  }

  @MainActor static func diagram(_ preview: NSImage) -> Self? {
    guard let rep = preview.representations.first(where: { $0 is NSPDFImageRep }) as? NSPDFImageRep,
      let image = NSImage(data: rep.pdfRepresentation) else { return nil }
    image.cacheMode = .never
    return Self(image: image, frames: [], pixelSize: nil, bytes: rep.pdfRepresentation, type: .pdf)
  }

  @MainActor func pasteboardItem() -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setData(bytes, forType: type)
    // Keep the original encoding and offer a compatible representation to other apps.
    if ![NSPasteboard.PasteboardType.png, .tiff, .pdf, NSPasteboard.PasteboardType(UTType.jpeg.identifier)].contains(type),
      let tiff = image.tiffRepresentation {
      item.setData(tiff, forType: .tiff)
    }
    return item
  }
}

@MainActor @Observable final class BoardImageLightbox {
  let items: [BoardLightboxItem]
  private let readPreview: (String) -> NSImage?
  private(set) var index: Int?
  private(set) var original: BoardLightboxOriginal?
  private(set) var preview: NSImage?
  private(set) var loadFailed = false
  private(set) var transform = BoardLightboxTransform()
  private var usesActualSize = false
  private var viewport: CGSize = .zero
  private var backingScale: CGFloat = 1

  init(items: [BoardLightboxItem], startID: String, readPreview: @escaping (String) -> NSImage? = { _ in nil }) {
    self.items = items
    self.readPreview = readPreview
    if let start = items.firstIndex(where: { $0.id == startID }) { show(start) }
  }

  var current: BoardLightboxItem? { index.map { items[$0] } }
  var image: NSImage? { original?.image ?? preview }
  var displaySize: CGSize { original?.pixelSize ?? original?.image.size ?? preview?.size ?? .zero }
  private var imageSize: CGSize {
    let bitmap = original?.pixelSize != nil || (original == nil && preview?.representations.first is NSBitmapImageRep)
    let divisor = bitmap ? backingScale : 1
    return CGSize(width: displaySize.width / divisor, height: displaySize.height / divisor)
  }
  private var maxFitScale: CGFloat {
    // Allow Retina HD bitmaps (>= 480px) to comfortably fill the lightbox up to 1:1 CSS points,
    // without stretching tiny icons blurry.
    let isBitmap = original?.pixelSize != nil || (original == nil && preview?.representations.first is NSBitmapImageRep)
    return isBitmap && max(displaySize.width, displaySize.height) >= 480 ? backingScale : 1
  }
  private var fit: CGFloat { BoardLightboxTransform.fitScale(imageSize: imageSize, viewportSize: viewport, maxScale: maxFitScale) }

  var imageRect: CGRect {
    let size = CGSize(width: imageSize.width * transform.scale, height: imageSize.height * transform.scale)
    return CGRect(x: (viewport.width - size.width) / 2 + transform.offset.width,
      y: (viewport.height - size.height) / 2 + transform.offset.height, width: size.width, height: size.height)
  }

  var canPan: Bool {
    guard viewport.width > 0, viewport.height > 0 else { return false }
    return imageSize.width * transform.scale > viewport.width + 0.5
      || imageSize.height * transform.scale > viewport.height + 0.5
  }

  func canStep(_ direction: Int) -> Bool {
    guard let index else { return false }
    return items.indices.contains(index + direction)
  }

  func step(_ direction: Int) {
    guard let index, canStep(direction) else { return }
    show(index + direction)
  }

  private func show(_ page: Int) {
    let item = items[page]
    index = page
    preview = item.preview ?? item.hash.flatMap(readPreview)
    loadFailed = false
    original = item.hash == nil ? preview.flatMap(BoardLightboxOriginal.diagram) : nil
    resetFit()
  }

  func close() {
    index = nil
    original = nil
    preview = nil
  }

  func loadOriginal(for id: String, store: AtlasStore) async {
    guard current?.id == id, let hash = current?.hash, original == nil else { return }
    let loaded = await BoardLightboxOriginal.load(hash: hash, store: store)
    guard !Task.isCancelled, current?.id == id else { return }
    guard let loaded else { loadFailed = true; return }
    let previousFit = fit
    let previousWidth = imageSize.width
    original = loaded
    if usesActualSize {
      actualSize()
    } else if previousWidth == 0 || abs(transform.scale - previousFit) < 0.0001 {
      resetFit()
    } else {
      // A preview may have fewer pixels. Keep the same displayed width and pan
      // when switching to the original while the user is already inspecting it.
      let offset = transform.offset
      let scale = transform.scale * previousWidth / imageSize.width
      transform = BoardLightboxTransform()
      zoom(to: scale)
      pan(by: offset)
    }
  }

  func layout(viewport size: CGSize, backingScale scale: CGFloat) {
    let wasFit = abs(transform.scale - fit) < 0.0001
    viewport = size
    backingScale = max(1, scale)
    if wasFit && !usesActualSize { resetFit() }
    else { transform.constrain(imageSize: imageSize, viewportSize: viewport, maxFitScale: maxFitScale) }
  }

  func resetFit() {
    usesActualSize = false
    transform = BoardLightboxTransform(scale: fit)
  }

  func actualSize() {
    zoom(to: 1)
    usesActualSize = true
  }

  func zoom(by factor: CGFloat, at point: CGPoint? = nil) {
    zoom(to: transform.scale * factor, at: point)
  }

  func zoom(to scale: CGFloat, at point: CGPoint? = nil) {
    guard image != nil else { return }
    usesActualSize = false
    transform.zoom(to: scale, anchor: anchor(point), imageSize: imageSize, viewportSize: viewport, maxFitScale: maxFitScale)
  }

  func toggleFit(at point: CGPoint) {
    usesActualSize = false
    transform.toggleFit(anchor: anchor(point), imageSize: imageSize, viewportSize: viewport, maxFitScale: maxFitScale)
  }

  func pan(by delta: CGSize) {
    transform.pan(by: delta, imageSize: imageSize, viewportSize: viewport, maxFitScale: maxFitScale)
  }

  private func anchor(_ point: CGPoint?) -> CGPoint {
    guard let point else { return .zero }
    return CGPoint(x: point.x - viewport.width / 2, y: point.y - viewport.height / 2)
  }

  func copy() {
    guard let item = original?.pasteboardItem() else { return }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.writeObjects([item])
  }
}

struct BoardImageLightboxOverlay: View {
  let lightbox: BoardImageLightbox
  let store: AtlasStore
  let close: () -> Void
  let edit: () -> Void
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    if let item = lightbox.current, let index = lightbox.index {
      VStack(spacing: 0) {
        toolbar(item, index: index)
        GeometryReader { proxy in
          ZStack {
            BoardLightboxStage(image: lightbox.image, frames: lightbox.original?.frames ?? [],
              itemID: item.id, frame: lightbox.imageRect, canPan: lightbox.canPan,
              paper: lightbox.original?.type == .pdf, lightbox: lightbox, close: close)
              .accessibilityLabel(title(item))
            if lightbox.image == nil {
              if lightbox.loadFailed {
                Text(AtlasL10n.Lightbox.loadFailed).font(.callout)
              } else {
                ProgressView().controlSize(.small).accessibilityLabel(AtlasL10n.Lightbox.loading)
              }
            }
            if lightbox.items.count > 1 {
              HStack {
                pageButton(-1, icon: "chevron.left", label: AtlasL10n.Lightbox.previous)
                Spacer()
                pageButton(1, icon: "chevron.right", label: AtlasL10n.Lightbox.next)
              }.padding(.horizontal, 14)
            }
          }
          .frame(width: proxy.size.width, height: proxy.size.height)
          .clipped()
          .onChange(of: proxy.size, initial: true) { _, size in
            lightbox.layout(viewport: size, backingScale: displayScale)
          }
          .onChange(of: displayScale) { _, next in
            lightbox.layout(viewport: proxy.size, backingScale: next)
          }
        }
      }
      .foregroundStyle(Color.white)
      .background(Color(red: 14 / 255, green: 16 / 255, blue: 20 / 255).opacity(0.92))
      .preferredColorScheme(.dark)
      .task(id: item.id) { await lightbox.loadOriginal(for: item.id, store: store) }
    }
  }

  private func toolbar(_ item: BoardLightboxItem, index: Int) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        caption(item, index: index)
        Spacer(minLength: 4)
        controls(compact: false)
      }
      HStack(spacing: 8) {
        caption(item, index: index)
        Spacer(minLength: 4)
        controls(compact: true)
      }
      VStack(alignment: .leading, spacing: 6) {
        caption(item, index: index)
        controls(compact: true).frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
    .padding(.horizontal, 18).padding(.vertical, 10)
    .background(Color(red: 18 / 255, green: 21 / 255, blue: 26 / 255).opacity(0.92))
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.48), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1)
    }
    .buttonStyle(.borderless)
  }

  private func title(_ item: BoardLightboxItem) -> String {
    let clean = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
    return clean.isEmpty ? AtlasL10n.Lightbox.untitled : clean
  }

  private func caption(_ item: BoardLightboxItem, index: Int) -> some View {
    HStack(spacing: 9) {
      AtlasCompassEmblem(size: 24, icon: "photo")
      Text(title(item))
        .font(.system(size: 14.5, weight: .semibold, design: .serif))
        .lineLimit(1)
        .truncationMode(.middle).layoutPriority(-1)
      if lightbox.original?.isAnimated == true {
        badge("GIF", accent: true)
      }
      if let size = lightbox.original?.pixelSize {
        badge(AtlasL10n.Lightbox.dimensions(String(Int(size.width)), String(Int(size.height))))
      }
      if lightbox.items.count > 1 {
        badge(AtlasL10n.Lightbox.page(index + 1, lightbox.items.count), accent: true)
      }
    }
  }

  private func badge(_ label: String, accent: Bool = false) -> some View {
    Text(label).monospacedDigit().font(.system(size: 11, weight: accent ? .semibold : .regular))
      .foregroundStyle(accent ? AtlasPalette.gold : .white.opacity(0.82))
      .padding(.horizontal, 8).padding(.vertical, 3.5)
      .background(accent ? AtlasPalette.gold.opacity(0.14) : .white.opacity(0.09), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 99, style: .continuous)
          .strokeBorder(accent ? AtlasPalette.gold.opacity(0.42) : .white.opacity(0.16), lineWidth: 0.7)
      }
      .fixedSize()
  }

  private func controls(compact: Bool) -> some View {
    HStack(spacing: 5) {
      iconButton("minus", AtlasL10n.Lightbox.zoomOut) { lightbox.zoom(by: 1 / 1.2) }
      Button(action: lightbox.resetFit) {
        Text(AtlasL10n.Lightbox.percent(Int((lightbox.transform.scale * 100).rounded())))
          .monospacedDigit().frame(minWidth: 40, minHeight: 28)
      }
      .help(AtlasL10n.Lightbox.fit).accessibilityHint(AtlasL10n.Lightbox.fit)
      iconButton("plus", AtlasL10n.Lightbox.zoomIn) { lightbox.zoom(by: 1.2) }
      Button(action: lightbox.actualSize) {
        Text(AtlasL10n.Lightbox.actualRatio).monospacedDigit().frame(minWidth: 29, minHeight: 28)
      }
      .help(AtlasL10n.Lightbox.actual).accessibilityLabel(AtlasL10n.Lightbox.actual)
      Divider().frame(height: 16).padding(.horizontal, 2)
      actionButton("document.on.document", AtlasL10n.Lightbox.copy, compact: compact) { lightbox.copy() }
        .disabled(lightbox.original == nil)
      actionButton("square.and.pencil", AtlasL10n.Lightbox.edit, compact: compact, action: edit)
      iconButton("xmark", AtlasL10n.Board.关闭, action: close)
    }.font(.system(size: 12, weight: .medium)).fixedSize()
  }

  private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
    }.accessibilityLabel(label).help(label)
  }

  private func actionButton(_ icon: String, _ label: String, compact: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(label, systemImage: icon).labelStyle(LightboxLabelStyle(compact: compact))
        .padding(.horizontal, 5).frame(minHeight: 28).contentShape(Rectangle())
    }.accessibilityLabel(label).help(label)
  }

  private func pageButton(_ direction: Int, icon: String, label: String) -> some View {
    let available = lightbox.canStep(direction)
    return Button { lightbox.step(direction) } label: {
      Image(systemName: icon).font(.system(size: 15, weight: .medium))
        .frame(width: 36, height: 48)
        .background(Color(red: 18 / 255, green: 21 / 255, blue: 26 / 255).opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(available ? AtlasPalette.gold.opacity(0.35) : .white.opacity(0.12), lineWidth: 0.8)
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel(label).help(label)
    .opacity(available ? 1 : 0.32).disabled(!available)
  }
}

private struct LightboxLabelStyle: LabelStyle {
  let compact: Bool

  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 5) {
      configuration.icon
      if !compact { configuration.title }
    }
  }
}

private struct BoardLightboxStage: NSViewRepresentable {
  let image: NSImage?
  let frames: [BoardLightboxOriginal.Frame]
  let itemID: String
  let frame: CGRect
  let canPan: Bool
  let paper: Bool
  let lightbox: BoardImageLightbox
  let close: () -> Void

  func makeNSView(context: Context) -> Stage { Stage() }

  func updateNSView(_ view: Stage, context: Context) {
    let panChanged = view.canPan != canPan || view.imageRect != frame
    view.image = image
    view.imageRect = frame
    view.canPan = canPan
    view.paper = paper
    view.lightbox = lightbox
    view.dismiss = close
    view.setAnimation(frames: frames, itemID: itemID)
    if panChanged { view.window?.invalidateCursorRects(for: view) }
    view.needsDisplay = true
  }

  static func dismantleNSView(_ view: Stage, coordinator: ()) {
    view.stopAnimation()
  }

  final class Stage: NSView {
    override var isFlipped: Bool { true }
    var image: NSImage?
    var imageRect = CGRect.zero
    var canPan = false
    var paper = false
    weak var lightbox: BoardImageLightbox?
    var dismiss: (() -> Void)?
    private var mouseOrigin: CGPoint?
    private var previousDrag: CGPoint?
    private var startedOnImage = false
    private var dragging = false
    private var animatedItemID: String?
    private var animatedFrames: [BoardLightboxOriginal.Frame] = []
    private var frameIndex = 0
    private var animationTimer: Timer?

    deinit { animationTimer?.invalidate() }

    func setAnimation(frames: [BoardLightboxOriginal.Frame], itemID: String) {
      if frames.count <= 1 {
        stopAnimation()
        animatedItemID = itemID
        return
      }
      if animatedItemID == itemID, animatedFrames.count == frames.count, animationTimer != nil { return }
      stopAnimation()
      animatedItemID = itemID
      animatedFrames = frames
      frameIndex = 0
      scheduleNextFrame()
    }

    func stopAnimation() {
      animationTimer?.invalidate()
      animationTimer = nil
      animatedFrames = []
      frameIndex = 0
    }

    private func scheduleNextFrame() {
      guard animatedFrames.count > 1 else { return }
      let delay = animatedFrames[frameIndex].duration
      animationTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, self.animatedFrames.count > 1 else { return }
          self.frameIndex = (self.frameIndex + 1) % self.animatedFrames.count
          self.needsDisplay = true
          self.scheduleNextFrame()
        }
      }
    }

    override func resetCursorRects() {
      super.resetCursorRects()
      guard canPan, !imageRect.isEmpty else { return }
      addCursorRect(imageRect.intersection(bounds), cursor: dragging ? .closedHand : .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
      if paper {
        NSColor(srgbRed: 0.98, green: 0.965, blue: 0.93, alpha: 1).setFill()
        NSBezierPath(rect: imageRect).fill()
      }
      NSGraphicsContext.current?.imageInterpolation = .high
      let active = animatedFrames.indices.contains(frameIndex) ? animatedFrames[frameIndex].image : image
      active?.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1,
        respectFlipped: true, hints: nil)
    }

    override func mouseDown(with event: NSEvent) {
      let point = convert(event.locationInWindow, from: nil)
      mouseOrigin = point
      previousDrag = nil
      startedOnImage = image != nil && imageRect.contains(point)
      if startedOnImage && canPan {
        dragging = true
        NSCursor.closedHand.set()
      }
    }

    override func mouseDragged(with event: NSEvent) {
      guard startedOnImage, let mouseOrigin else { return }
      let point = convert(event.locationInWindow, from: nil)
      let last = previousDrag ?? mouseOrigin
      let delta = CGSize(width: point.x - last.x, height: point.y - last.y)
      guard previousDrag != nil || hypot(delta.width, delta.height) >= 3 else { return }
      previousDrag = point
      lightbox?.pan(by: delta)
    }

    override func mouseUp(with event: NSEvent) {
      defer {
        mouseOrigin = nil
        previousDrag = nil
        if dragging {
          dragging = false
          window?.invalidateCursorRects(for: self)
        }
      }
      guard let mouseOrigin, previousDrag == nil else { return }
      let point = convert(event.locationInWindow, from: nil)
      guard hypot(point.x - mouseOrigin.x, point.y - mouseOrigin.y) < 3 else { return }
      if !startedOnImage { dismiss?() }
      else if event.clickCount == 2 { lightbox?.toggleFit(at: point) }
    }

    override func scrollWheel(with event: NSEvent) {
      guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
      let flags = event.modifierFlags
      if event.hasPreciseScrollingDeltas {
        switch CanvasWheelRouting.Motion(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
          precise: true, flags: flags) {
        case let .pan(dx, dy):
          lightbox?.pan(by: CGSize(width: dx, height: dy))
        case let .zoom(factor):
          guard event.momentumPhase.isEmpty else { return }
          lightbox?.zoom(by: factor, at: convert(event.locationInWindow, from: nil))
        }
        return
      }
      guard event.momentumPhase.isEmpty else { return }
      if case .zoom(let factor) = CanvasWheelRouting.Motion(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
        precise: false, flags: flags.union(.command)) {
        lightbox?.zoom(by: factor, at: convert(event.locationInWindow, from: nil))
      }
    }

    override func magnify(with event: NSEvent) {
      lightbox?.zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }
  }
}

@MainActor final class BoardImageLightboxPresenter {
  private var panel: LightboxPanel?

  func show(_ lightbox: BoardImageLightbox, store: AtlasStore, over surface: NSView, fromDetail: Bool = false,
            edit: @escaping (MapEntry) -> Void) {
    guard panel == nil, lightbox.current != nil, let window = surface.window else { return }
    let source = fromDetail ? window.attachedSheet ?? window : window
    let panel = LightboxPanel(surface: surface, source: source, lightbox: lightbox)
    self.panel = panel

    let close: () -> Void = { [weak self] in self?.dismiss() }
    let editCurrent = { [weak self] in
      guard let entry = lightbox.current?.entry else { return }
      self?.dismiss()
      edit(entry)
    }
    panel.dismiss = close
    panel.sourceClosed = { [weak self] in self?.dismiss(restoreFocus: false) }
    let hosting = NSHostingView(rootView: BoardImageLightboxOverlay(lightbox: lightbox, store: store,
      close: close, edit: editCurrent))
    hosting.sizingOptions = []
    hosting.wantsLayer = true
    hosting.layer?.masksToBounds = true
    hosting.layer?.cornerCurve = .continuous
    panel.contentView = hosting
    panel.fitWindow()
    source.addChildWindow(panel, ordered: .above)
    panel.makeKeyAndOrderFront(nil)
  }

  func dismiss(restoreFocus: Bool = true) {
    guard let panel else { return }
    self.panel = nil
    panel.restoreFocusOnClose = restoreFocus
    panel.close()
  }
}

@MainActor private final class LightboxPanel: NSPanel {
  private weak var hostWindow: NSWindow?
  private weak var source: NSWindow?
  private weak var previousResponder: NSResponder?
  private let lightbox: BoardImageLightbox
  var restoreFocusOnClose = true
  var dismiss: (() -> Void)?
  var sourceClosed: (() -> Void)?

  init(surface: NSView, source: NSWindow, lightbox: BoardImageLightbox) {
    self.hostWindow = surface.window ?? source
    self.source = source
    previousResponder = source.firstResponder
    self.lightbox = lightbox
    super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isMovable = false
    worksWhenModal = true
    hidesOnDeactivate = false
    collectionBehavior.insert(.fullScreenAuxiliary)
    let center = NotificationCenter.default
    if let hostWindow {
      center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didResizeNotification, object: hostWindow)
      center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didMoveNotification, object: hostWindow)
      center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didEndLiveResizeNotification, object: hostWindow)
      center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didEnterFullScreenNotification, object: hostWindow)
      center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didExitFullScreenNotification, object: hostWindow)
    }
    center.addObserver(self, selector: #selector(parentClosed), name: NSWindow.willCloseNotification, object: source)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  @objc func fitWindow() {
    guard let hostWindow else { return }
    let rect = hostWindow.frame
    if !rect.isEmpty { setFrame(rect, display: true) }
    let radius: CGFloat
    if hostWindow.styleMask.contains(.fullScreen) {
      radius = 0
    } else if let themeRadius = hostWindow.contentView?.superview?.layer?.cornerRadius, themeRadius > 0 {
      radius = themeRadius
    } else {
      radius = 12
    }
    contentView?.layer?.cornerRadius = radius
  }

  @objc private func parentClosed() { sourceClosed?() }

  override func close() {
    NotificationCenter.default.removeObserver(self)
    lightbox.close()
    parent?.removeChildWindow(self)
    super.close()
    guard restoreFocusOnClose, let source, source.isVisible else { return }
    source.makeKey()
    if let previousResponder { source.makeFirstResponder(previousResponder) }
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, handleKey(event) { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command), handleKey(event) { return true }
    return super.performKeyEquivalent(with: event)
  }

  private func handleKey(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .option, .control])
    let key = event.charactersIgnoringModifiers
    if flags == .command, key == "c" { lightbox.copy(); return true }
    if flags == .command || flags.isEmpty {
      switch key {
      case "+", "=": lightbox.zoom(by: 1.2); return true
      case "-", "−": lightbox.zoom(by: 1 / 1.2); return true
      default: break
      }
    }
    guard flags.isEmpty else { return false }
    switch event.keyCode {
    case 53, 49: dismiss?()
    case 123: lightbox.step(-1)
    case 124: lightbox.step(1)
    default:
      switch key {
      case "0": lightbox.resetFit()
      case "1": lightbox.actualSize()
      default: return false
      }
    }
    return true
  }
}
