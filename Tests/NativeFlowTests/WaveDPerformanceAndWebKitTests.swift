import AppKit
import SwiftUI
import Testing
import WebKit
@testable import AtlasCore
@testable import LivingAtlas

@MainActor struct WaveDPerformanceAndWebKitTests {
  private func window() -> NSWindow {
    let result = NSWindow(contentRect: CGRect(x: 20, y: 50, width: 1240, height: 760),
      styleMask: [.titled], backing: .buffered, defer: false)
    result.isReleasedWhenClosed = false
    return result
  }

  @Test func readerConfigurations() async throws {
    let mode = ProcessInfo.processInfo.environment["ATLAS_WAVED_RSS"]
    let sample = mode == "1" || mode == "isolated"
    let window = window()
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    var factory = CanvasReaderFactory(), readers: [WKWebView] = []
    factory.web = { config in
      // Standalone control for interleaved RSS measurements on the same build.
      if mode == "isolated" {
        config.websiteDataStore = .nonPersistent()
        config.processPool = WKWebViewConfiguration().processPool
      }
      let web = WKWebView(frame: .zero, configuration: config)
      readers.append(web)
      return web
    }
    let body = String(repeating: "Reading **Atlas** and writing.\n\n", count: sample ? 100 : 1)
    let page = try WrittenMarkdown.parse(body)
    let count = sample ? 3 : 1
    let host = NSHostingView(rootView: AnyView(HStack {
      ForEach(0..<count, id: \.self) { _ in
        VStack {
          AnswerReader(text: body, canvasWheelEnabled: true)
          WritingPreview(page: page, marks: [], focus: nil, onSelect: { _ in })
        }
      }
    }.environment(\.canvasReaderFactory, factory)))
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    window.layoutIfNeeded()
    try #require(readers.count == count * 2)
    let configs = readers.map(\.configuration)
    for config in configs {
      if mode == "isolated" {
        #expect(config.websiteDataStore !== AtlasWebProcessHost.websiteDataStore)
      } else {
        #expect(config.processPool === AtlasWebProcessHost.processPool)
        #expect(config.websiteDataStore === AtlasWebProcessHost.websiteDataStore)
      }
      #expect(!config.websiteDataStore.isPersistent)
      #expect(!config.defaultWebpagePreferences.allowsContentJavaScript)
      #expect(config.urlSchemeHandler(forURLScheme: AtlasFontScheme.scheme) != nil)
    }
    #expect(configs[0].userContentController !== configs[1].userContentController)
    #expect(configs.filter { $0.urlSchemeHandler(forURLScheme: "atlas-asset") != nil }.count == count)
    if sample {
      try await Task.sleep(for: .seconds(3))
      for reader in readers {
        let ready = try await reader.evaluateJavaScript("document.body.innerText.includes('Reading')") as? Bool
        try #require(ready == true && !reader.visibleRect.isEmpty)
      }
      print("WAVED_RSS_READY", ProcessInfo.processInfo.processIdentifier)
      try await Task.sleep(for: .seconds(3))
    }
    host.rootView = AnyView(EmptyView())
    host.layoutSubtreeIfNeeded()
    let deadline = ContinuousClock.now + .seconds(2)
    while readers.contains(where: { $0.navigationDelegate != nil }) && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    for reader in readers {
      #expect(reader.navigationDelegate == nil && reader.uiDelegate == nil)
      #expect(reader.configuration.userContentController.userScripts.isEmpty)
    }
  }

  private func surface(in view: NSView) -> MapSurface? {
    if let result = view as? MapSurface { return result }
    for child in view.subviews { if let result = surface(in: child) { return result } }
    return nil
  }

  @Test func denseOverview() async throws {
    let domain = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
    defer { defaults.removePersistentDomain(forName: domain); try? FileManager.default.removeItem(at: root) }
    let session = Session(defaults: defaults) { _ in nil }
    try session.open(root, creating: true)
    let store = try #require(session.store)
    let group = try store.createMapRegion(title: "Region", frame: .init(x: 0, y: 0, width: 5100, height: 2900))
    let first = try store.quickCaptureCard(title: "Overview", body: "Canvas", regionID: group, at: .zero)
    let entries = (1..<300).map { index in
      let slot = index == 299 ? 147 : index
      return MapEntry(id: "card-\(index)", kind: first.kind, target: first.target, topic: group,
        x: Double(slot % 20 * 250 + 20), y: Double(slot / 20 * 180 + 80), expanded: true, board: first.board)
    }
    // Preserve the overlap. The public insertion command nudges colliding
    // papers apart, even when they belong to the same batch.
    try store.canvasDatabase.write { db in
      try saveRegionBatch(db, entries.map(AtlasStore.newCanvasPlacement), title: "Overview fixture")
    }
    try #require(try store.atlasMap().entries.count == 300)
    let initial = MapCamera(x: 36, y: 48, zoom: 0.23, overview: true)
    try store.saveViewState(initial, key: "map.camera")
    try session.refresh(store)
    let window = window()
    let clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally() }
    let host = NSHostingView(rootView: MapOverview(s: session, store: store, clipboard: clipboard))
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(400))
    let surface = try #require(surface(in: host))
    let camera = try #require(surface.cameraPresentation?())
    try #require(camera.zoom == initial.zoom)
    let live = try store.atlasMap().entries
    let front = try #require(live.last)
    try #require(front.id == "card-299" && front.x == live[147].x && front.y == live[147].y)
    #expect(live.allSatisfy { surface.bounds.contains(CGPoint(x: initial.x + $0.x * initial.zoom, y: initial.y + $0.y * initial.zoom)) })
    if ProcessInfo.processInfo.environment["ATLAS_WAVED_CLOCK"] == "1" {
      for mode in ["pan", "zoom"] {
        var gaps = [Double](), costs = [Double](), evaluations = 0
        #if DEBUG
        surface.sceneEvaluated = { evaluations += 1 }
        #endif
        for attempt in 0..<20 {
          let direction = attempt.isMultiple(of: 2) ? 1.0 : -1.0
          var previous = 0, last: Double?
          try await DisplayGesture().play(in: surface, steps: 36) { step, _ in
            let start = CACurrentMediaTime()
            if let last { gaps.append((start - last) * 1000) }
            last = start
            let delta = Double(step - previous) * direction
            if mode == "pan" { surface.pan?(delta * 3, 0) }
            else { surface.magnify?(pow(1.004, delta), .init(x: 620, y: 380)) }
            costs.append((CACurrentMediaTime() - start) * 1000)
            previous = step
          }
          try await Task.sleep(for: .milliseconds(380))
          let pose = try #require(surface.cameraPresentation?())
          let offset = direction == 1 ? 1.0 : 0
          if mode == "pan" { #expect(abs(pose.x - initial.x - 108 * offset) < 0.001) }
          else { #expect(abs(pose.zoom - initial.zoom * pow(1.004, 36 * offset)) < 0.001) }
        }
        for (metric, values) in [("callback_gap_ms", gaps), ("input_cost_ms", costs)] {
          let sorted = values.sorted()
          print("WAVED", mode, metric, sorted.count, [0.5,0.95,1].map { sorted[Int(ceil($0 * Double(sorted.count))) - 1] }, "scenes", evaluations)
        }
      }
    }

    // Two placements in the same region occupy this point. Check the actual
    // selected entrance, since their titles and focus camera are identical.
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(policy) }
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    try await Task.sleep(for: .milliseconds(180))
    let point = CGPoint(x: initial.x + (front.x + 80) * initial.zoom, y: initial.y + (front.y + 29) * initial.zoom)
    let position = surface.convert(point, to: nil)
    let hit = host.hitTest(host.superview?.convert(position, from: nil) ?? position)
    let input = try #require(hit as? OverviewHitSurface)
    let buttons = try #require(input.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(buttons.count == 300)
    let button = try #require(buttons.last)
    #expect(button.accessibilityRole() == .button)
    #expect(button.accessibilityLabel() == AtlasL10n.Canvas.locateCard("Overview"))
    #expect(button.accessibilityFrame().contains(window.convertPoint(toScreen: position)))
    #if DEBUG
    let move = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: position, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    input.mouseExited(with: move)
    var changes = 0
    surface.hoverChanged = { changes += 1 }
    input.mouseMoved(with: move)
    input.mouseMoved(with: move)
    input.mouseExited(with: move)
    surface.hoverChanged = nil
    #expect(changes == 2)
    #endif
    if let path = ProcessInfo.processInfo.environment["ATLAS_WAVED_SHOT"] {
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(with: kind, location: surface.convert(point, to: nil),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: kind == .leftMouseDown ? 1 : 2, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0))
      window.sendEvent(event)
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while (surface.cameraPresentation?().zoom ?? 0) < 0.749 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(30))
    }
    #expect((surface.cameraPresentation?().zoom ?? 0) >= 0.749)
    surface.copyObjects?()
    let data = try #require(clipboard.data(forType: CanvasPasteboard.type))
    let payload = try JSONDecoder().decode(CanvasPasteboard.self, from: data)
    #expect(payload.references.map(\.entry.id) == [front.id])
    #expect(payload.references.first?.entry.regionID == group)
  }

  @Test func indexedEdgeObstaclesMatchFullScan() {
    let papers: [MapOverview.EdgePapers.Paper] = (0..<300).map { index in
      let x = (index % 30 - 15) * 80
      return (String(index), CGRect(x: x, y: index / 30 * 70, width: 40 + index % 120, height: 60))
    }
    let index = MapOverview.EdgePapers(papers)
    for x in stride(from: -1250, through: 1280, by: 37) {
      let segment = CGRect(x: x, y: 40, width: 120, height: 230)
      let nearby = index.candidates(from: segment.minX, to: segment.maxX)
      let expected = Set(papers.filter { $0.rect.intersects(segment) }.map(\.id))
      #expect(Set(nearby.filter { $0.rect.intersects(segment) }.map(\.id)) == expected)
    }
  }

  @Test func overviewDrawingAndSpotlight() throws {
    let style = AtlasPalette.regionStyle(for: "test")
    let cards: [DenseOverview.Card] = (0..<300).map { index in
      let rect = CGRect(x: index % 20 * 60, y: index / 20 * 40, width: 56, height: 15)
      let entry = MapEntry(id: String(index), kind: "content", target: "example", topic: "region",
        x: rect.minX * 4, y: rect.minY * 4, expanded: true)
      let paper = BoardNodePaper(level: [.root, .branch, .leaf, .sticky][index % 4],
        mineral: style, selected: index == 1, scale: 0.25)
      return .init(entry: entry, rect: rect, paper: paper, title: "Title \(index)", label: "Card \(index)",
        spotlight: index < 2 ? index == 1 : nil, threadOpacity: index < 3 ? 0.16 : 1)
    }
    var focused: String?
    let view = DenseOverview(cards: cards, zoom: 0.25, focus: { focused = $0.id }, hover: { _, _ in })
    let surface = OverviewHitSurface()
    surface.overview = view
    let buttons = try #require(surface.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(buttons[1].accessibilityPerformPress())
    #expect(focused == cards[1].id)
    #expect(cards[0].opacity == 0.22 && cards[1].opacity == 1 && cards[2].opacity == 0.16)
    #expect(cards[1].paper.selected && cards[1].paper.borderColor == AtlasPalette.linkGold)
    #expect(view.hit(.init(x: 58, y: 10)) == nil)
    for card in cards {
      #expect(view.hit(CGPoint(x: card.rect.midX, y: card.rect.midY))?.id == card.id)
    }
    // Keep scheduling stalls out of the unit assertion. The display-link
    // replay above measures wall time, including missed callbacks.
    var cpu = [Double](), wall = [Double]()
    for _ in 0..<20 {
      let start = CACurrentMediaTime()
      let thread = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
      let renderer = ImageRenderer(content: Canvas { context, _ in view.draw(in: &context) }
        .lineLimit(1).frame(width: 1200, height: 600))
      let image = try #require(renderer.cgImage)
      cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - thread) / 1_000_000)
      wall.append((CACurrentMediaTime() - start) * 1000)
      #expect(image.width == 1200)
    }
    for (metric, samples) in [("cpu", cpu), ("wall", wall)] {
      let sorted = samples.sorted()
      print("WAVED 300 draw ms", metric, sorted[9], sorted[18], sorted[19])
    }
    #expect(cpu.sorted()[9] < 33)
  }
}
