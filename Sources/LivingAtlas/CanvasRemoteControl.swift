import AtlasCore
import AtlasIPC
import SwiftUI

private typealias Parameters = [String: AgentValue]

extension Session {
  func mountedCanvas(_ target: AtlasStore) -> MapOverview? {
    var mounted: MapOverview?
    liveCanvas.send { view in
      if target.sharesWorkspace(with: view.store), target.canvasID == view.store.canvasID {
        mounted = view
      }
    }
    return mounted
  }

  func control(_ request: AgentRequest, target: AtlasStore) async throws -> AgentValue {
    guard let current = store, target.sharesWorkspace(with: current), target.canvasID == current.canvasID else {
      throw AgentFault.denied
    }
    if request.method.hasPrefix("share.") {
      if request.method == "share.stop" { phoneSharing.stop() }
      if request.method == "share.start" {
        let port = request.params["port"]?.integer
        if let port, !(1...65535).contains(port) { throw AgentFault.invalid }
        if let info = phoneSharing.info, let port, port != Int(info.port) { throw AgentFault.invalid }
        if phoneSharing.info == nil && !phoneSharing.starting {
          let point = mountedCanvas(target).map { $0.worldPoint(CGPoint(x: $0.canvasSize.width/2, y: $0.canvasSize.height/2)) }
          phoneSharing.start(session: self, store: current, center: point ?? .zero, port: UInt16(port ?? 0), agentInitiated: true)
        }
        let deadline = Date.now.addingTimeInterval(10)
        while phoneSharing.starting && Date.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        guard current === store, agentAccess.permissions(for: current) == .full else {
          phoneSharing.stop()
          throw AgentFault.denied
        }
        guard !phoneSharing.starting, phoneSharing.info != nil else {
          phoneSharing.stop()
          throw AgentFault("SHARE_FAILED", CoreL10n.LAN.startFailed)
        }
      }
      var reply: Parameters = ["running": .bool(phoneSharing.info != nil), "starting": .bool(phoneSharing.starting),
        "received": .number(Double(phoneSharing.received))]
      if let info = phoneSharing.info {
        reply["port"] = .number(Double(info.port))
        if request.method == "share.start" {
          let urls = info.addresses.map { AgentValue.string(info.url(for: $0)) }
          reply["url"] = urls.first
          reply["urls"] = .list(urls)
          reply["token"] = .string(info.token)
        }
      }
      return .object(reply)
    }
    guard var view = mountedCanvas(current) else { throw AgentFault("UI_NOT_READY", AgentFault.absent.message) }
    if !["ui.state","ui.actions","ui.journal","ui.controls","ui.perform"].contains(request.method) && request.params["close"] != .bool(true) {
      area = .overview
      view.isVisible = true
    }
    return try view.remoteAction(request)
  }
}

extension MapOverview {
  func remoteAction(_ request: AgentRequest) throws -> AgentValue {
    let p = request.params
    switch request.method {
    case "ui.state": break
    case "ui.actions": return try listActions(p)
    case "ui.controls","ui.perform":
      let window = p["window"]?.text == "presenter" ? presenter : coordinates.surface?.window
      guard let window, window.isVisible, window.attachedSheet == nil, NSApp.modalWindow == nil,
        window.contentView != nil else { throw AgentFault.invalid }
      let rows = NativeControlIndex(window: window, scope: store.workspaceID + "/" + store.canvasID)
      if request.method == "ui.perform" { return try rows.perform(p) }
      return try page(rows.list(query: p["query"]?.text ?? ""), key: "controls", params: p)
    case "ui.journal": return try journalCommand(p)
    case "ui.drawing": try controlDrawing(p)
    case "ui.history":
      guard let replay = coordinates.surface?.replayLayout else { throw AgentFault.invalid }
      replay(p["action"] == .string("redo"))
    case "ui.blackboard":
      guard p["mode"] != nil || p["pin"] != nil else { throw AgentFault.invalid }
      if let mode = p["mode"] { try changeBlackboard(BlackboardSettings(mode == .string("blackboard"))) }
      if case .bool(let enabled) = p["pin"] { pinQuestion = enabled }
    case "ui.camera": try changeCamera(p)
    case "ui.focus":
      guard ["card","turn","region"].filter({ p[$0] != nil }).count == 1 else { throw AgentFault.invalid }
      if let key = p["region"]?.text {
        locateDirectoryDestination(.region(try destinationID(key, region: true)))
      } else if let key = p["card"]?.text {
        locateDirectoryDestination(.entry(try destinationID(key)))
      } else {
        guard let entry = entries.first(where: { $0.kind == "turn" && $0.target == p["turn"]?.text }) else { throw AgentFault.invalid }
        locateDirectoryDestination(.entry(entry.id))
      }
    case "ui.select":
      let cards = try p["cards"]?.decoded([String].self) ?? []
      let groups = try p["regions"]?.decoded([String].self) ?? []
      guard (p["clear"] == .bool(true)) == (cards.isEmpty && groups.isEmpty),
        Set(cards).isSubset(of: entries.map(\.id)), Set(groups).isSubset(of: regions.map(\.id))
      else { throw AgentFault.invalid }
      selection = cards.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
      selectedRegions = Set(groups)
      focusedReader = nil
    case "ui.spotlight":
      guard canUseSpotlight else { throw AgentFault.invalid }
      if p["clear"] == .bool(true) {
        guard p.count == 1 else { throw AgentFault.invalid }
        closeSpotlight()
      } else {
        let name = p["status"]?.text
        let preset = BoardSpotlightFilter.Preset(rawValue: name == "approved" ? "finalized" : name ?? "all") ?? .all
        spotlightFilter = .init(preset: preset, query: p["query"]?.text ?? "", tag: p["tag"]?.text ?? "",
                                onlyOpenReviews: p["only-open-reviews"] == .bool(true))
        spotlightCursor = nil
        spotlightOpen.wrappedValue = true
      }
    case "ui.open": try setPanel(p["panel"]?.text, open: p["close"] != .bool(true))
    case "ui.reader":
      guard (p["close"] == .bool(true)) != (p["open"] != nil) else { throw AgentFault.invalid }
      if let key = p["open"]?.text { try showReader(key) } else { quickReader = nil }
    case "ui.tour": try controlTour(p)
    case "ui.teleprompter": try controlPresenter(p)
    case "ui.command":
      guard let id = p["id"]?.text else { throw AgentFault.invalid }
      let matches = commandPaletteItems().filter { $0.id == id }
      guard matches.count == 1, let item = matches.first else { throw AgentFault.invalid }
      s.commandPalette = false
      item.run()
    default: throw AgentFault.invalid
    }
    return remoteState()
  }

  private func destinationID(_ query: String, region: Bool = false) throws -> String {
    guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentFault.invalid }
    let resolver = BoardTargetResolver(regions: regions, entries: entries, cards: boardCards)
    var ids = resolver.matchingIDs(query, selector: region ? "region" : "card")
    if ids.isEmpty {
      ids = region ? regions.filter { $0.title.localizedStandardContains(query) }.map(\.id)
        : entries.filter { $0.id == query || $0.target == query || title($0).localizedStandardContains(query) }.map(\.id)
    }
    guard ids.count == 1, let id = ids.first else { throw AgentFault.invalid }
    return id
  }

  private func changeCamera(_ p: Parameters) throws {
    guard !p.isEmpty, (p["x"] == nil) == (p["y"] == nil) else { throw AgentFault.invalid }
    var next = pendingGlideTarget ?? gestureCamera.target ?? camera
    let mode = p["mode"]?.text
    if mode == "return-reading" {
      guard p.count == 1 else { throw AgentFault.invalid }
      if next.overview && (next.readingPlace != nil || next.distant) { toggleOverview(); return }
      next.overview = false
    }
    if let fit = p["fit"]?.text {
      guard p["zoom"] == nil, p["x"] == nil else { throw AgentFault.invalid }
      let frames = (fit == "all" ? entries : chosen).map(reserved)
        + regions.filter { fit == "all" || selectedRegions.contains($0.id) }.map(\.frame)
      let bounds = frames.reduce(CGRect.null) { $0.union($1) }
      guard let fitted = framedCamera(bounds, inset: 40, maxZoom: mode == "distant" ? 0.42 : 1.25,
                                      overview: next.overview) else { throw AgentFault.invalid }
      next = fitted
    }
    if mode == "reading" {
      next.overview = false
      if next.distant && p["fit"] == nil { next.scale(0.82 / next.zoom, at: CGPoint(x: canvasSize.width/2,y: canvasSize.height/2)) }
    } else if mode == "overview" || mode == "distant" {
      next.readingPlace = camera.readingPlace ?? .init(x: camera.x, y: camera.y, zoom: camera.zoom,
        viewport: canvasSize, selection: selection, regions: selectedRegions, focus: focusedReader)
      next.overview = true
      if mode == "distant" && !next.distant {
        next.scale(0.4 / next.zoom, at: CGPoint(x: canvasSize.width/2,y: canvasSize.height/2))
      }
    }
    if case .number(let zoom) = p["zoom"] {
      guard (MapCamera.minimumZoom...MapCamera.maximumZoom).contains(zoom), mode != "distant" || zoom <= 0.42 else {
        throw AgentFault.invalid
      }
      next.zoom = zoom
    }
    if case .number(let x) = p["x"], case .number(let y) = p["y"] {
      guard abs(x) < 1e12, abs(y) < 1e12 else { throw AgentFault.invalid }
      next.x = x
      next.y = y
    }
    if case .bool(let lock) = p["lock-zoom"] {
      var settings = blackboard
      settings.zoomLocked = lock
      try changeBlackboard(settings)
      if p.count == 1 { return }
    }
    glideCamera(to: next, persistTarget: !lecturing)
  }

  private func setPanel(_ name: String?, open: Bool) throws {
    switch name {
    case "outline":
      if open { guard canOpenOutline else { throw AgentFault.invalid }; openBoardOutline() }
      else { outlineOpen = false }
    case "review-hub":
      if open { s.openBoardReviewHub() } else { s.boardReviewHubOpen = false }
    case "diff-inspector":
      if open { s.area = .history } else if s.area == .history { s.area = .overview }
    case "search": canvasSearch.wrappedValue = open
    case "command-palette": s.commandPalette = open
    case "settings":
      if open { s.openSettings() } else { s.settings = false }
    case "shortcuts":
      if open { s.openBoardShortcuts() } else { s.boardShortcutsOpen = false }
    case "minimap": if s.boardMinimapVisible != open { s.toggleBoardMinimap() }
    case "quick-capture":
      if open { guard allowsCardStudio else { throw AgentFault.invalid }; openQuickCapture() }
      else { closeQuickCapture() }
    case "global-inbox":
      if open { s.area = .inbox } else if s.area == .inbox { s.area = .overview }
    default: throw AgentFault.invalid
    }
  }

  private func showReader(_ key: String) throws {
    if let entry = entries.first(where: { $0.id == key || $0.target == key }) { openReader(.card(entry)); return }
    if let pdf = try store.pdfs().first(where: { $0.id == key }) {
      openReader(.pdf(.resolve(version: pdf.versionID, store: store, from: nil, entries: entries,
        regions: regions, visits: documentVisits, displayed: file)))
    } else if let item = try? store.writing(id: key), item.kind == .markdown, let version = item.currentVersionID {
      openReader(.markdown(try .resolve(document: key, version: version, quote: "", focus: nil, whole: true,
        store: store, from: nil, entries: entries, regions: regions, visits: documentVisits)))
    } else {
      let id = try destinationID(key)
      guard let entry = entries.first(where: { $0.id == id }) else { throw AgentFault.invalid }
      openReader(.card(entry))
    }
  }
}

extension MapOverview {
  private func controlTour(_ p: Parameters) throws {
    let action = p["action"]?.text
    guard (action == "jump") == (p["stop"] != nil), (action == "tool") == (p["tool"] != nil),
          p["enabled"] == nil || action == "spotlight" else { throw AgentFault.invalid }
    if action != "pen", ["preset","color","width","opacity","thinning"].contains(where: { p[$0] != nil }) {
      throw AgentFault.invalid
    }
    if action == "start" {
      guard canStartBoardTour else { throw AgentFault.invalid }
      if boardTour == nil { startBoardTour(byRegion: false) }
      return
    }
    guard let tour = boardTour else { throw AgentFault.invalid }
    switch action {
    case "next","previous":
      let direction: BoardTourPlayback.Direction = action == "next" ? .next : .previous
      guard tour.canStep(direction) else { throw AgentFault.invalid }
      stepTour(direction)
    case "jump":
      guard let key = p["stop"]?.text else { throw AgentFault.invalid }
      if tour.route.stops.contains(where: { $0.id == key }) { selectTourStop(key) }
      else if let n = Int(key), n > 0 && n <= tour.route.stops.count { selectTourStop(tour.route.stops[n-1].id) }
      else { throw AgentFault.invalid }
    case "reveal": boardTour?.reveal()
    case "spotlight":
      if case .bool(let enabled) = p["enabled"] { boardTour?.spotlight = enabled }
      else { boardTour?.spotlight.toggle() }
    case "tool":
      guard let tool = CanvasSketchTool(rawValue: p["tool"]?.text ?? "") else { throw AgentFault.invalid }
      if sketchTool != tool { useLectureTool(tool) }
    case "pen":
      try controlDrawing(p)
    case "undo-scratchpad": replayScratch(redo: false)
    case "redo-scratchpad": replayScratch(redo: true)
    case "clear-scratchpad": clearScratch()
    case "save-scratchpad": commitScratch()
    case "stop": finishBoardTour()
    default: throw AgentFault.invalid
    }
  }

  private func controlDrawing(_ p: Parameters) throws {
    guard let action = p["action"]?.text else { throw AgentFault.invalid }
    let arguments: [String: Set<String>] = [
      "tool": ["tool"], "select": ["id","ids"], "erase": ["points"], "reset-pen": ["preset"],
      "pen": ["preset","color","width","opacity","thinning"]
    ]
    guard Set(p.keys).subtracting(["action"]).isSubset(of: arguments[action] ?? []) else { throw AgentFault.invalid }
    switch action {
    case "pen":
      var style = sketchStyle
      if let slot = p["preset"]?.integer {
        guard (1...5).contains(slot) else { throw AgentFault.invalid }
        style = .savedPen(slot, defaults: s.defaults)
      }
      if let color = p["color"]?.text {
        guard CanvasSketchElement.validColor(color) else { throw AgentFault.invalid }
        style.strokeHex = color.uppercased()
      }
      if case .number(let width) = p["width"] {
        guard CanvasSketchStyle.widthRange.contains(width) else { throw AgentFault.invalid }
        style.width = width
      }
      if case .number(let opacity) = p["opacity"] {
        guard (0.05...1).contains(opacity) else { throw AgentFault.invalid }
        style.strokeOpacity = opacity
      }
      if case .number(let thinning) = p["thinning"] {
        guard !style.highlighter, (0...1).contains(thinning) else { throw AgentFault.invalid }
        style.thinning = thinning
      }
      if lecturing { useLectureTool(.pen) } else { activateSketchTool(.pen) }
      if let slot = style.slot, slot != sketchStyle.slot { choosePen(slot) }
      penBinding.wrappedValue = style
    case "tool":
      guard let name = p["tool"]?.text, let tool = CanvasSketchTool(rawValue: name) else { throw AgentFault.invalid }
      if lecturing { useLectureTool(tool) } else { activateSketchTool(tool) }
    case "cycle-pen": cyclePen()
    case "reset-pen":
      guard let slot = p["preset"]?.integer, (1...5).contains(slot) else { throw AgentFault.invalid }
      CanvasSketchStyle.pen(slot).savePen(defaults: s.defaults)
      choosePen(slot)
    case "cancel": sketchController.cancelActive()
    case "close":
      sketchController.cancelActive()
      sketchTool = .select
      sketchBarOpen = false
    case "actual-size": actualWritingSize()
    case "frames":
      guard !lecturing else { throw AgentFault.invalid }
      toggleFramePreview()
    case "add-frame": appendLectureFrame()
    case "select":
      guard (p["id"] == nil) != (p["ids"] == nil) else { throw AgentFault.invalid }
      let ids = try p["ids"]?.decoded([String].self) ?? [p["id"]?.text ?? ""]
      guard !ids.isEmpty, Set(ids).isSubset(of: editableSketches.map(\.id)) else { throw AgentFault.invalid }
      sketchController.cancelActive()
      activateSketchTool(.select)
      sketchController.selection.ids = Set(ids)
    case "duplicate":
      guard duplicateSketchSelection() else { throw AgentFault.invalid }
    case "copy":
      guard copySketchSelection() else { throw AgentFault.invalid }
    case "paste":
      guard pasteSketchSelection() else { throw AgentFault.invalid }
    case "erase":
      guard let points = try? p["points"]?.decoded([CanvasSketchPoint].self),
        (1...4096).contains(points.count), points.allSatisfy({ abs($0.x) < 1e8 && abs($0.y) < 1e8 }) else { throw AgentFault.invalid }
      let zoom = (gestureCamera.target ?? camera).zoom
      var ids = Set<String>()
      var previous = points[0].cgPoint
      for sample in points {
        let to = sample.cgPoint
        let near = sketchController.eraseCandidates(in: editableSketches, temporary: lecturing, from: previous, to: to, zoom: zoom)
        ids.formUnion(CanvasSketchController.eraseHits(in: near, from: previous, to: to, zoom: zoom, size: sketchController.eraserSize, skipping: ids))
        previous = to
      }
      if !ids.isEmpty {
        if lecturing { editScratch { $0.removeAll { ids.contains($0.id) } } }
        else if try store.removeCanvasSketches(ids: ids) { update() }
      }
    default: throw AgentFault.invalid
    }
  }

  private func controlPresenter(_ p: Parameters) throws {
    let action = p["action"]?.text
    let allowed: [String: Set<String>] = ["capture-shield":["shield"], "compact":["enabled"], "tools":["enabled"],
      "auto-dim":["enabled"], "opacity":["opacity"], "font-size":["size"], "check":["step","enabled"]]
    guard let action, Set(p.keys).subtracting(["action"]).isSubset(of: allowed[action] ?? []) else { throw AgentFault.invalid }
    if action == "close" { presenter?.close(); return }
    guard lecturing else { throw AgentFault.invalid }
    if action == "open" { if presenter == nil { togglePresenter() }; return }
    guard let presenter else { throw AgentFault.invalid }
    let controls = presenter.controls
    switch action {
    case "compact", "auto-dim", "tools":
      guard case .bool(let enabled) = p["enabled"] else { throw AgentFault.invalid }
      if action == "compact" { presenter.setCompact(enabled) }
      else if action == "tools" { controls.tools = enabled }
      else { controls.autoDim = enabled; presenter.dim(hover: presenter.frame.contains(NSEvent.mouseLocation)) }
    case "opacity":
      guard case .number(let value) = p["opacity"], (0.35...1).contains(value) else { throw AgentFault.invalid }
      controls.autoDim = false
      controls.opacity = value
      presenter.dim(hover: false)
    case "font-size":
      guard case .number(let value) = p["size"], (14...54).contains(value) else { throw AgentFault.invalid }
      controls.fontSize = value
    case "check":
      guard let stop = playback.current, let step = p["step"]?.integer, step > 0,
        step <= LectureMath.steps(stop.speakerNote).count, case .bool(let enabled) = p["enabled"] else { throw AgentFault.invalid }
      controls.progress[stop.id, default: [:]][String(step-1)] = enabled
    case "reset-progress":
      guard let stop = playback.current else { throw AgentFault.invalid }
      controls.progress[stop.id] = nil
    case "timer-start": controls.start()
    case "timer-pause": controls.pause()
    case "timer-reset": controls.reset()
    case "font-up": controls.resize(2)
    case "font-down": controls.resize(-2)
    case "capture-shield":
      guard p["shield"] == .bool(true) else { throw AgentFault.invalid }
    default: throw AgentFault.invalid
    }
  }

  private func remoteState() -> AgentValue {
    let pose = pendingGlideTarget ?? gestureCamera.target ?? camera
    let sheets: [(Bool,String)] = [
      (workspaceSheet != nil, workspaceSheet ?? ""), (s.webSource != nil, "web-source"),
      (s.relationSource != nil, "relation-source"), (s.chatOriginList != nil, "chat-origin"),
      (s.searchOrigin != nil, "search-origin"), (answerPage != nil, "answer"),
      (versionChoice != nil, "versions"), (openProjection != nil, "projection"),
      (s.settings,"settings"), (s.boardShortcutsOpen,"shortcuts"), (s.canvasHelp,"help"),
      (s.boardTemplatePicker,"board-templates"), (s.canvasEditor != nil,"canvas-editor"),
      (s.citationList != nil,"citations"), (s.showNewAtlas,"new-atlas"),
      (s.shareBoard,"share"), (phoneShare,"phone-preview"), (outlineOpen,"outline"),
      (quickReader != nil,"reader"), (s.fullCanvasSearch,"search"), (canvasOrganization.wrappedValue,"organize"),
      (boardDetail != nil,"board-detail"), (activeWidgetCard != nil,"widget")
    ]
    let sheet = sheets.first(where: { $0.0 })?.1
    let panels: [(Bool,String)] = sheets + [
      (s.commandPalette,"command-palette"), (s.boardReviewHubOpen,"review-hub"),
      (boardReview != nil,"board-review"), (canvasDiffPreview != nil,"organization-diff"),
      (s.area == .history,"diff-inspector"), (s.area == .inbox,"global-inbox"),
      (quickCaptureOpen,"quick-capture"), (cardRelationsEntry != nil,"card-links"),
      (meetingReview,"review"), (showsSpotlight,"spotlight"), (s.assistantShown,"assistant"),
      (s.boardMinimapVisible && !lecturing,"minimap")
    ]
    let active = panels.filter { $0.0 }.map { $0.1 }
    let cards = AgentValue.list(selection.map(AgentValue.string))
    let groups = AgentValue.list(selectedRegions.sorted().map(AgentValue.string))
    let tour = boardTour
    var state: Parameters = [
      "workspace_id": .string(store.workspaceID), "canvas_id": .string(store.canvasID),
      "blackboard_mode": .bool(blackboard.enabled),
      "camera": .object(["zoom_locked": .bool(blackboard.zoomLocked), "x": .number(pose.x),"y": .number(pose.y),"zoom": .number(pose.zoom),
        "overview": .bool(pose.overview),"distant": .bool(pose.distant)]),
      "selection": .object(["card_ids": cards,"region_ids": groups]), "card_ids": cards,"region_ids": groups,
      "active_sheet": sheet.map(AgentValue.string) ?? .null,
      "active_modal": (sheet ?? (s.commandPalette ? "command-palette" : nil)).map(AgentValue.string) ?? .null,
      "active_panel": active.first.map(AgentValue.string) ?? .null, "panels": .list(active.map(AgentValue.string)),
      "reader": quickReader.map { .string($0.id) } ?? .null,
      "presentation_mode": .bool(presentationMode.wrappedValue), "tour_active": .bool(tour != nil),
      "sketch_tool": .string(sketchTool.rawValue), "teleprompter_open": .bool(presenter != nil),
      "spotlight": .object(["open": .bool(showsSpotlight),"query": .string(spotlightFilter.query),
        "tag": .string(spotlightFilter.tag), "preset": .string(spotlightFilter.preset.rawValue),
        "only_open_reviews": .bool(spotlightFilter.onlyOpenReviews || spotlightFilter.preset == .unresolved),
        "card_ids": .list(spotlightMatches.map(AgentValue.string))])
    ]
    state["drawing_open"] = .bool(sketchBarOpen)
    state["frame_preview"] = .bool(framePreview != nil)
    state["selected_sketch_ids"] = .list(sketchController.selection.ids.sorted().map(AgentValue.string))
    state["selected_sketch"] = sketchController.selection.id.map(AgentValue.string) ?? .null
    if blackboard.enabled {
      state["pin_question"] = .bool(pinQuestion)
      state["question_numbers"] = .list(problems.enumerated().map { .string($0.element.railNumber($0.offset)) })
      let pinned = pinQuestion ? PinnedProblem.visible(pinnedItems, camera: gestureCamera.target ?? camera, tour: boardTour, top: pinInset) : nil
      state["pinned_stop_id"] = pinned.map { .string($0.stop.id) } ?? .null
    }
    state["can_undo_scratchpad"] = .bool(!scratchUndo.isEmpty)
    state["can_redo_scratchpad"] = .bool(!scratchRedo.isEmpty)
    state["pen"] = .object(["color": .string(sketchStyle.colorHex), "width": .number(sketchStyle.width),
        "opacity": .number(sketchStyle.sample().inkOpacity), "highlighter": .bool(sketchStyle.highlighter),
        "thinning": sketchStyle.thinning.map(AgentValue.number) ?? .null,
        "preset": sketchStyle.slot.map { .number(Double($0)) } ?? .null])
    if let tour {
      state["tour"] = .object(["index": .number(Double(tour.index)), "position": .number(Double(tour.index+1)),
        "count": .number(Double(tour.route.stops.count)), "stop_id": tour.current.map { .string($0.id) } ?? .null,
        "title": tour.current.map { .string($0.title) } ?? .null, "curtain": .bool(tour.covered),
        "spotlight": .bool(tour.spotlight), "tool": .string(sketchTool.rawValue), "scratch_count": .number(Double(scratch.count))])
    }
    if let controls = presenter?.controls {
      let elapsed = controls.elapsed + max(0, controls.started.map { Date.now.timeIntervalSince($0) } ?? 0)
      let steps = playback.current.map { stop in
        LectureMath.steps(stop.speakerNote).enumerated().map { n, initial in
          AgentValue.bool(controls.progress[stop.id]?[String(n)] ?? initial)
        }
      } ?? []
      state["teleprompter"] = .object(["timer_running": .bool(controls.started != nil), "elapsed": .number(elapsed),
        "compact": .bool(controls.compact), "tools": .bool(controls.tools), "auto_dim": .bool(controls.autoDim),
        "opacity": .number(controls.opacity), "steps": .list(steps),
        "font_size": .number(controls.fontSize), "shield": .bool(true), "capture_prevention_guaranteed": .bool(false)])
    }
    return .object(state)
  }
}

extension MapOverview {
  private func page(_ result: [AgentValue], key: String, params: Parameters) throws -> AgentValue {
    let limit = params["limit"]?.integer ?? 100, offset = params["offset"]?.integer ?? 0
    guard (1...300).contains(limit), offset >= 0 else { throw AgentFault.invalid }
    let entries = Array(result.dropFirst(offset).prefix(limit))
    return .object([key: .list(entries), "total": .number(Double(result.count)),
      "next_offset": offset < result.count - entries.count ? .number(Double(offset + entries.count)) : .null])
  }

  fileprivate func listActions(_ p: Parameters) throws -> AgentValue {
    let query = p["query"]?.text ?? ""
    let items = commandPaletteItems().filter { item in
      query.isEmpty || [item.id,item.title,item.subtitle ?? "",item.keywords].joined(separator: " ").localizedCaseInsensitiveContains(query)
    }
    let rows: [AgentValue] = items.map { item in
      .object(["id": .string(item.id), "title": .string(item.title),
        "group": .string(String(describing: item.group)), "shortcut": item.shortcut.map(AgentValue.string) ?? .null,
        "method": .string(CanvasCommandPalette.cliCommandMap[item.id] ?? "ui.command")])
    }
    return try page(rows, key: "actions", params: p)
  }

  fileprivate func journalCommand(_ p: Parameters) throws -> AgentValue {
    let add = p["action"] == .string("add"), search = p["action"] == .string("search")
    let filter = p["query"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard add == (p["text"] != nil), search == (p["query"] != nil), !search || !filter.isEmpty,
      !add || (p["limit"] == nil && p["offset"] == nil) else { throw AgentFault.invalid }
    let selected = p["canvas"]?.text ?? (search ? nil : store.canvasID)
    let requested = p["stop"]?.text
    let views = try store.canvasViews().filter { selected == nil || $0.id == selected }
    guard !views.isEmpty, requested == nil || selected != nil else { throw AgentFault.invalid }
    var results = [(Date, AgentValue)]()
    var found = false
    for view in views {
      let canvas = store.canvas(view.id)
      let current = view.id == store.canvasID && lecturing ? playback : nil
      let route = try current?.route ?? canvas.boardTourRoute()
      guard let stops = route?.stops else { continue }
      let journal = StudentJournal(defaults: s.defaults, workspace: store.workspaceID, canvas: view.id)
      let target = requested.flatMap { key in stops.firstIndex(where: { $0.id == key }) ??
        Int(key).flatMap { n in n > 0 && n <= stops.count ? n-1 : nil } }
      if requested != nil && target == nil { throw AgentFault.invalid }
      if add {
        guard let position = target ?? current?.index, stops.indices.contains(position),
          let text = p["text"]?.text, text.count <= 4096,
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentFault.invalid }
        let stop = stops[position]
        try journal.record(text, at: stop)
        return .object(["canvas_id": .string(view.id), "stop_id": .string(stop.id), "saved": .bool(true)])
      }
      var tags = [String: [String]]()
      if search {
        for entry in try canvas.atlasMap().entries { tags[entry.id] = entry.board?.tags.map(\.name) }
      }
      for (i,stop) in stops.enumerated() where target == nil || i == target {
        found = true
        for note in journal.entries(stop) {
          let topics = note.placement.flatMap { tags[$0] } ?? []
          let haystack = ([view.title,stop.title,note.text] + topics).joined(separator: " ")
          guard filter.split(whereSeparator: { $0.isWhitespace }).allSatisfy({ haystack.localizedCaseInsensitiveContains(String($0)) }) else { continue }
          results.append((note.date, .object(["canvas_id": .string(view.id), "canvas_title": .string(view.title),
            "stop_id": .string(stop.id), "title": .string(stop.title), "position": .number(Double(i+1)),
            "date": .string(note.date.ISO8601Format()), "text": .string(note.text)])))
        }
      }
    }
    guard !add, requested == nil || found else { throw AgentFault.invalid }
    return try page(results.sorted { $0.0 > $1.0 }.map { $0.1 }, key: "entries", params: p)
  }
}
