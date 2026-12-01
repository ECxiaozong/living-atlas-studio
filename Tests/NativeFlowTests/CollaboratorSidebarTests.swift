import AppKit
import AtlasCore
import SwiftUI
import Testing

@testable import LivingAtlas

extension BoardOfficeTests {
  @Test func collaboratorNativeConversationPreviewAndUndo() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    try fixture.authorize()
    let session = fixture.session, store = fixture.store
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let draft = try String(contentsOf: root.appendingPathComponent("验证/白板双列与清晰阅读_v16_1/云潮商队-演练原稿.md"), encoding: .utf8)
    _ = try fixture.call(["board", "create", "--title", "云潮商队", "--markdown", "-", "--apply"], input: draft)
    let wind = try fixture.card("wind"), encounter = try fixture.card("encounter")
    let group = try #require(wind.regionID)
    let baseline = try store.atlasMap().entries
    let groups = try store.canvasRegions()
    let contents = try store.boardCards()
    let replay = try CanvasStreamReplay()
    defer { replay.close() }
    func wait(_ label: String, until check: () -> Bool) async throws {
      let end = Date.now.addingTimeInterval(8)
      while Date.now < end {
        if check() { return }
        try await Task.sleep(for: .milliseconds(30))
      }
      throw AtlasStoreError.invalid(label)
    }
    try await wait("SSE listener") { (replay.listener.port?.rawValue ?? 0) > 0 }
    let port = try #require(replay.listener.port)
    try session.saveProfile(ProviderProfile(address: "http://127.0.0.1:\(port.rawValue)", model: "本地回放"))
    session.area = .overview
    let app = NSApplication.shared
    let previous = app.activationPolicy()
    app.setActivationPolicy(.regular)
    defer { app.setActivationPolicy(previous) }
    let screen = try #require(NSScreen.main)
    let size = CGSize(width: min(screen.frame.width, 1500), height: min(screen.frame.height, 900))
    let window = nativeWindow(Workspace().environmentObject(session).defaultAppStorage(session.defaults)
      .preferredColorScheme(.light).ignoresSafeArea(.container, edges: .top), size: size)
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    app.activate(ignoringOtherApps: true)
    try await settle(window, 450)
    let host = try #require(window.contentView)
    let surface = try #require(native(MapSurface.self, in: host))
    func shortcut(_ char: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = .command) throws {
      try #require(window.makeFirstResponder(surface))
      try key(window, char, code: code, mods: mods)
    }
    // SwiftUI's in-process accessibility tree can be empty in a Swift Testing host.
    // Read the actual sidebar pixels and click the native control at the word's position.
    func sidebarText(_ label: String) throws -> CGPoint? {
      let rect = CGRect(x: host.bounds.maxX - session.assistantWidth, y: host.bounds.minY,
                        width: session.assistantWidth, height: host.bounds.height)
      let image = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
      host.cacheDisplay(in: rect, to: image)
      let input = fixture.root.appendingPathComponent("sidebar.png")
      try #require(image.representation(using: .png, properties: [:])).write(to: input)
      let worker = Process(), output = Pipe()
      worker.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
      worker.arguments = [try #require(Bundle.module.url(forResource: "ReadWindowLabels", withExtension: "swift")).path,
                          input.path, label, "--word"]
      worker.standardOutput = output
      try worker.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      worker.waitUntilExit()
      try #require(worker.terminationStatus == 0)
      if let box = try JSONDecoder().decode([CGRect].self, from: data).first {
        return CGPoint(x: rect.minX + box.midX * rect.width, y: (1 - box.midY) * rect.height)
      }
      return nil
    }
    func press(_ label: String) throws {
      let point = try #require(try sidebarText(label), "Missing visible control \(label)")
      try click(window, x: point.x, y: point.y)
    }
    func shot(_ name: String) throws { try capture(window, name, environment: "ATLAS_V17_SHOTS") }

    #expect(!session.assistantShown)
    let wide = surface.bounds.width
    session.assistantDestination = encounter.id
    try await settle(window, 730)
    session.openCanvasPalette()
    try await settle(window, 200)
    let search = try #require(window.firstResponder as? NSTextView)
    search.insertText("画板", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle(window, 250)
    try shot("01-侧边栏默认收起与画板术语统一")
    try key(window, "\u{1b}", code: 53)
    try await settle(window)
    try shortcut("l", 37)
    try await settle(window, 740)
    #expect(session.assistantShown && abs(wide - surface.bounds.width - 360) < 2)
    func resizeSidebar(by delta: CGFloat) async throws {
      let edge = CGPoint(x: host.bounds.width - session.assistantWidth + 3, y: host.bounds.midY)
      let handle = try #require(host.hitTest(edge))
      try #require(handle.identifier?.rawValue == "assistant.resize")
      let start = host.convert(edge, to: nil)
      for (type, dx) in [(NSEvent.EventType.leftMouseDown, CGFloat.zero), (.leftMouseDragged, delta), (.leftMouseUp, delta)] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x + dx, y: start.y),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 2, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        switch type {
        case .leftMouseDown: handle.mouseDown(with: event)
        case .leftMouseDragged: handle.mouseDragged(with: event)
        default: handle.mouseUp(with: event)
        }
        try await settle(window, 60)
      }
    }
    try await resizeSidebar(by: -155)
    #expect(session.assistantWidth == 480)
    try await resizeSidebar(by: 200)
    #expect(session.assistantWidth == 310)
    try await resizeSidebar(by: -50)
    #expect(session.assistantWidth == 360)
    let thread = session.conversation(for: store)
    let margin = host.bounds.maxX - session.assistantWidth
    // A suggestion fills the real editor. Shift-Return inserts a line break without sending.
    try press(AtlasL10n.Collaborator.summary)
    try await settle(window)
    #expect(thread.draft == AtlasL10n.Collaborator.summary)
    let input = try #require(window.firstResponder as? QuestionText)
    try key(window, "\r", code: 36, mods: .shift)
    #expect(thread.draft.hasSuffix("\n") && replay.requests.isEmpty)
    let scroll = try #require(input.enclosingScrollView)
    let initialHeight = scroll.bounds.height
    thread.draft = Array(repeating: "一行", count: 6).joined(separator: "\n")
    try await settle(window)
    let sixLines = scroll.bounds.height
    thread.draft += String(repeating: "\n再写一行", count: 10)
    try await settle(window)
    #expect(initialHeight >= 38 && sixLines > initialHeight * 2)
    #expect(scroll.bounds.height >= sixLines && scroll.bounds.height <= 130)
    thread.draft = ""
    try await settle(window)
    if session.assistantGroup != nil || !session.assistantSelectedEntrances.isEmpty {
      let editor = host.convert(input.bounds, from: input)
      try click(window, x: margin + 43, y: editor.minY - 21)
      try await settle(window)
    }
    #expect(try AssistantSelection(session.currentCollaboratorContext(store)) == nil)
    try capture(window, "01-AI助手-空态与一体式输入卡", environment: "ATLAS_V201_SHOTS")
    session.settingsSection = .general
    try press("本地回放")
    try await settle(window)
    #expect(session.settings && session.settingsSection == .models)
    session.settings = false
    try await settle(window)
    try shortcut("l", 37)
    try await settle(window, 740)
    #expect(!session.assistantShown && abs(surface.bounds.width - wide) < 2)
    try shortcut("l", 37)
    try await settle(window)
    try shortcut("p", 35, [.command, .option])
    try await settle(window)
    #expect(!session.assistantShown && surface.isPresenting)
    try shortcut("p", 35, [.command, .option])
    try await settle(window, 550)
    #expect(session.assistantShown && !surface.isPresenting)

    let active = store
    session.openCanvasPalette()
    try await settle(window, 200)
    let field = try #require(window.firstResponder as? NSTextView)
    field.insertText("核心循环", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle(window, 180)
    try key(window, "\r", code: 36)
    try await settle(window, 450)
    #expect(session.assistantGroup == group)
    #expect(try session.currentCollaboratorContext(active).groups[group] == "核心循环")
    session.assistantDestination = wind.id
    try await settle(window, 700)
    #expect(session.assistantSelectedEntrances == [wind.id])
    let editor = try #require(native(QuestionText.self, in: host))
    let editorFrame = host.convert(editor.bounds, from: editor)
    try click(window, x: margin + 42, y: editorFrame.minY - 21)
    try await settle(window, 100)
    #expect(try session.currentCollaboratorContext(active).selected.isEmpty)
    session.assistantDestination = encounter.id
    try await settle(window, 200)
    session.assistantDestination = wind.id
    try await settle(window, 620)
    #expect(try session.currentCollaboratorContext(active).selected == [wind.id])
    let chip = try #require(AssistantSelection(session.currentCollaboratorContext(active)))
    #expect(!chip.title.contains("\n") && chip.title.count < chip.summary.count)

    func request(_ text: String, index: Int, first: String, last: String) async throws {
      thread.draft = text
      try await settle(window, 70)
      if index == 0 {
        try #require(window.makeFirstResponder(editor))
        try key(window, "\r", code: 36)
      } else {
        try click(window, x: host.bounds.maxX - 38, y: host.bounds.height - 38)
      }
      try await wait("request \(index)") { replay.requests.count > index || !thread.error.isEmpty }
      try #require(thread.error.isEmpty, "\(thread.error)")
      try replay.emit(first, to: index)
      if first.contains("```atlas-edits") {
        try await wait("streaming proposal") { thread.messages.last?.preparing == true && thread.running }
      } else {
        try await wait("streaming prefix") { thread.messages.last?.text == first && thread.running }
      }
      try replay.emit(last, to: index, finish: true)
      try await wait("response \(index)") { !thread.running }
      try #require(thread.error.isEmpty, "\(thread.error)")
      try await settle(window, 300)
    }
    try await request("顺风时，行动费用原本怎么设计？", index: 0,
      first: "**移动与闪避各减 1 点风压。**", last: "\n\n省下的风压可以留给防御，代价是火炮精度下降。")
    try await request("和第一回合的教学会冲突吗？", index: 1,
      first: "### 分两步教顺风", last: "\n- **首回合**只开放调帆与护盾，让玩家看到移动费用 `−1`。\n- **解锁火炮后**再提示精度下降，让玩家自己权衡这一炮。")
    let requestBody = String(decoding: replay.requests[1], as: UTF8.self)
    #expect(requestBody.contains(wind.id) && requestBody.contains(encounter.id) && requestBody.contains("各减 1 点"))
    #expect(try active.atlasMap().entries == baseline)
    try shot("02-右侧AI侧边栏带节点上下文多轮问答")
    #expect(thread.messages.last?.sources.first?.id == wind.id)
    thread.draft = "把这两步写成教学提示。"
    try await settle(window)
    try capture(window, "02-AI助手-问答对话与单行上下文Chip", environment: "ATLAS_V201_SHOTS")
    session.assistantDestination = encounter.id
    try await settle(window, 580)
    #expect(session.assistantSelectedEntrances == [encounter.id])
    let sourceTitle = try #require(thread.messages.last?.sources.first?.title)
    try press(sourceTitle)
    try await settle(window, 580)
    #expect(session.assistantSelectedEntrances == [wind.id])
    try press(AtlasL10n.Collaborator.copy)
    #expect(thread.messages.contains { !$0.user && $0.text == NSPasteboard.general.string(forType: .string) })
    try await settle(window)
    try press(AtlasL10n.Collaborator.paste)
    try await settle(window, 540)
    #expect(try active.atlasMap().entries.count == baseline.count + 1)
    try assertClear(active)
    try shortcut("z", 6)
    try await settle(window)
    #expect(try active.atlasMap().entries == baseline)

    session.assistantDestination = wind.id
    try await settle(window, 570)
    let plan = """
      {"operations":[{"op":"update","target":"\(wind.id)","title":"顺风减费","body":"顺风时，移动与闪避各减 2 点风压。"},
      {"op":"child","target":"\(wind.id)","title":"风暴衰减","body":"进入雷暴带后，顺风折扣减半。"},
      {"op":"note","target":"\(wind.id)","title":"首局平衡","body":"待评审：连续闪避是否会耗尽敌方回合？"}]}
      """
    try await request("顺风减费改为 2 点，拆出风暴衰减子卡，再加一张首局平衡便签。", index: 2, first: "这是修改方案。\n\n```atlas-edits\n", last: plan + "\n```")
    #expect(thread.preview?.edits.count == 3)
    #expect(thread.messages.last?.text == "这是修改方案。")
    #expect(thread.messages.last?.proposal?.edits.count == 3)
    #expect(try active.boardCards() == contents && active.atlasMap().entries == baseline)
    try shot("03-右侧编辑画板模式与变更预览卡")
    try capture(window, "03-AI助手-改画板提案预览", environment: "ATLAS_V201_SHOTS")
    try press(AtlasL10n.Collaborator.apply)
    try await settle(window, 650)
    try #require(thread.error.isEmpty, "\(thread.error)")
    let result = try active.atlasMap().entries, cards = try active.boardCards()
    #expect(result.count == baseline.count + 2 && cards[wind.target]?.title == "顺风减费")
    #expect(result.contains { $0.board?.parent == wind.id && cards[$0.target]?.title == "风暴衰减" })
    #expect(result.contains { $0.board?.role == .note && $0.regionID == group && cards[$0.target]?.title == "首局平衡" })
    try assertClear(active)
    try shot("04-一键应用编辑后左侧画板实时更新与撤销")
    let proc = Process(), output = Pipe()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    proc.arguments = ["-readonly", active.directory.appendingPathComponent("workspace.sqlite").path,
      "SELECT schema_version FROM schema_meta; PRAGMA integrity_check; SELECT count(*) FROM pragma_foreign_key_check;"]
    proc.standardOutput = output
    try proc.run(); proc.waitUntilExit()
    #expect(proc.terminationStatus == 0)
    #expect(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "1\nok\n0\n")
    try shortcut("z", 6)
    try await settle(window)
    #expect(try active.atlasMap().entries == baseline && active.boardCards() == contents)
    #expect(try active.canvasRegions().map(\.frame) == groups.map(\.frame))
    let other = try active.createCanvasView(title: "旁注")
    try session.switchCanvas(other.id)
    #expect(session.conversation(for: try #require(session.store)).messages.isEmpty)
    try session.switchCanvas(active.canvasID)
    #expect(session.conversation(for: try #require(session.store)) === thread)
    thread.reset()
    #expect(thread.messages.isEmpty && thread.preview == nil)
    // Stop a real streaming turn using the same circular control as Send.
    thread.draft = "再想一想"
    try await settle(window)
    try click(window, x: host.bounds.maxX - 38, y: host.bounds.height - 38)
    try await wait("final request") { replay.requests.count == 4 && thread.running }
    try replay.emit("先保留这个问题。", to: 3)
    try await wait("partial reply") { thread.messages.last?.text == "先保留这个问题。" }
    try click(window, x: host.bounds.maxX - 38, y: host.bounds.height - 38)
    try await settle(window)
    #expect(!thread.running && thread.messages.last?.text == "先保留这个问题。")
  }
}

@MainActor struct CollaboratorPreviewTests {
  @Test func checkedSubsetQuestionAndStaleTargets() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let entry = try store.addBoardNote(at: .zero, body: "留出回合结束窗口")
    let other = try store.addBoardNote(at: CGPoint(x: 600, y: 0), body: "独立意见")
    let selection = try store.collaboratorContext(cards: [entry.id, other.id], group: nil)
    #expect(Set(selection.selected) == [entry.id, other.id])
    let context = try store.collaboratorContext(cards: [entry.id], group: nil)
    let original = try store.atlasMap().entries
    let edits = [
      CollaboratorEdit(op: .sibling, target: entry.id, title: "平衡复核", body: "复查延迟"),
      .init(op: .update, target: entry.id, title: "节奏", body: nil, tags: [.init("待定", .ochre)]),
      .init(op: .question, target: entry.id, title: nil, body: "玩家能看到倒计时吗？")
    ]
    for reply in [#"{"operations":[{"op":"delete","target":"x"}]}"#,
                  #"{"operations":[{"op":"child","title":"空目标"}]}"#,
                  #"{"operations":[{"op":"update","target":"outside","body":"越界"}]}"#] {
      #expect(throws: (any Error).self) { try CollaboratorEdit.preview(reply, in: context) }
    }
    _ = try store.applyCollaboratorEdits(Array(edits.dropFirst()), in: context)
    #expect(try store.atlasMap().entries.count == original.count)
    #expect(try store.boardReviewMarks().map(\.targetID) == [entry.id])
    #expect(try store.atlasMap().entries.first { $0.id == entry.id }?.board?.tags.first?.name == "待定")
    #expect(throws: (any Error).self) { try store.applyCollaboratorEdits(edits, in: context) }
    #expect(try store.replayMapEdit(redo: false))
    #expect(try store.boardReviewMarks().isEmpty && store.atlasMap().entries == original)
    let fresh = try store.collaboratorContext(cards: [entry.id], group: nil)
    let id = try #require(try store.applyCollaboratorEdits([edits[0]], in: fresh).first)
    let sibling = try #require(try store.atlasMap().entries.first { $0.id == id })
    #expect(sibling.board?.parent == entry.board?.parent && sibling.regionID == entry.regionID)
    let remote = try store.createCanvasView(title: "另一张画板")
    #expect(throws: (any Error).self) { try store.canvas(remote.id).applyCollaboratorEdits([edits[0]], in: fresh) }
  }
}

@MainActor struct CollaboratorSidebarTests {
  @Test func localActionsAndStreamingResponses() throws {
    #expect(PupuLocalAction.match("导出成 markdown") == .markdown)
    #expect(PupuLocalAction.match("帮我导出文档") == .markdown)
    #expect(PupuLocalAction.match("解释一下怎么导出 markdown") == nil)
    #expect(PupuLocalAction.match("定位到核心循环") == .open("核心循环"))
    let partial = BoardConversation.response("建议如下：\n```atlas-edits\n{\"operations\":[", streaming: true)
    #expect(partial.text == "建议如下：")
    #expect(partial.json != nil)
    let raw = BoardConversation.response(#"{"operations":[]}"#, streaming: false)
    #expect(raw.text.isEmpty && raw.json != nil)
    let fenced = BoardConversation.response("说明\n```atlas-edits\n{\"operations\":[]}\n```", streaming: false)
    #expect(fenced.text == "说明" && fenced.json == #"{"operations":[]}"#)
  }

  @Test func offlineExportUsesFullBoard() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AtlasStore(directory: directory)
    let body = String(repeating: "完整内容", count: 300)
    _ = try store.addBoardNote(at: .zero, body: body)
    let exporter = try BoardShareExporter(store)
    let destination = directory.appendingPathComponent("board.md")
    let result = try exporter.markdown(to: destination, selected: Set(exporter.plan.sections.map(\.id)))
    #expect(result.markdown.contains(body))
    #expect(try String(contentsOf: destination, encoding: .utf8) == result.markdown)
    #expect(!result.markdown.contains("〔原文截断〕"))
    let bundleFolder = directory.appendingPathComponent("导出包测试", isDirectory: true)
    let packaged = try exporter.markdownPackage(to: bundleFolder, selected: Set(exporter.plan.sections.map(\.id)))
    let packagedMD = bundleFolder.appendingPathComponent("导出包测试.md")
    #expect(FileManager.default.fileExists(atPath: packagedMD.path))
    #expect(try String(contentsOf: packagedMD, encoding: .utf8) == packaged.markdown)
  }
}
