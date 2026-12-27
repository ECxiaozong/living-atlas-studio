import AtlasCore
import AtlasIPC
import SwiftUI

@main
enum LivingAtlasMain {
  @MainActor static func main() {
    if CommandLine.arguments.dropFirst().elementsEqual([BoardOCRWorker.argument]) {
      do {
        try BoardOCRWorker.readImage()
      } catch { exit(EXIT_FAILURE) }
      return
    }
    if let index = CommandLine.arguments.firstIndex(of: "--verify-localizations") {
      do {
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let expected = CommandLine.arguments.dropFirst(index + 1).first.flatMap { $0.hasPrefix("-") ? nil : $0 }
        let ipc = try BoardCLIHelp.verifyResources(inside: resources, language: expected)
        let ui = try AtlasL10n.verifyResources(inside: resources, language: expected)
        let core = try CoreL10n.verifyResources(inside: resources, language: expected)
        print("LivingAtlas \(ui), AtlasCore \(core), AtlasIPC \(ipc) · \(AtlasL10n.Canvas.搜索或执行命令) · \(MapRelation.related_to.label)")
      } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(EXIT_FAILURE)
      }
      return
    }
    LivingAtlasApp.main()
  }
}

struct LivingAtlasApp: App {
  @StateObject private var session = Session(defaults: launchPreferences(), application: NSApplication.shared)

  private static func launchPreferences() -> UserDefaults {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["LIVING_ATLAS_TRIAL_HOME"] ?? env["CFFIXED_USER_HOME"], path.hasPrefix("/") else { return .standard }
    do {
      return try TrialPreferences.open(at: URL(fileURLWithPath: path),
        inheritModelFrom: env["LIVING_ATLAS_TRIAL_MODEL_HOME"].map { URL(fileURLWithPath: $0) })
    } catch { fatalError("无法打开试用偏好：\(error.localizedDescription)") }
  }
  private var initialWindow: CGSize {
    let target = CGSize(width: 1360, height: 900)
    guard let screen = NSScreen.main else { return target }
    return CGSize(
      width: min(target.width, screen.visibleFrame.width),
      height: min(target.height, screen.visibleFrame.height))
  }
  var body: some Scene {
    Window("Living Atlas", id: "workspace") {
      Workspace().environmentObject(session).defaultAppStorage(session.defaults)
        .preferredColorScheme(session.appearancePreference.colorScheme)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in session.agentAccess.attach(store:nil) }
        .background {
          ProjectCloseObserver { session.saveRecoveryPointsOnClose() }
          AtlasWindowChrome()
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 760, minHeight: 550)
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentMinSize)
    .defaultSize(width: initialWindow.width, height: initialWindow.height)
    .commands {
      CanvasHistoryCommands()
      CommandMenu(AtlasL10n.Inbox.title) {
        OpenGlobalInboxButton(session: session, title: AtlasL10n.Inbox.openInbox)
          .keyboardShortcut("i", modifiers: [.command, .shift])
        Button(AtlasL10n.Inbox.floating, action: session.toggleInboxPanel)
          .keyboardShortcut("n", modifiers: [.option, .shift])
      }
      CommandGroup(replacing: .help) {
        Button(AtlasL10n.Navigation.画布操作帮助) { session.canvasHelp = true }
        Button(AtlasL10n.Shortcuts.title, action: session.openBoardShortcuts)
          .keyboardShortcut("/", modifiers: .command)
      }
      CommandMenu(AtlasL10n.Navigation.画布) {
        Button(AtlasL10n.Studio.split, action: session.toggleReadingSplitNotes)
          .keyboardShortcut("s", modifiers: [.command, .option]).disabled(session.store == nil)
        Button(AtlasL10n.Studio.zen, action: session.toggleZenFocusMode)
          .keyboardShortcut("\\", modifiers: [.command, .shift]).disabled(!session.canFocusWorkspace)
        Divider()
        DuplicateCanvasButton().disabled(session.store == nil || session.area != .overview)
        Button(AtlasL10n.BoardTemplates.newBoard()) { session.openBoardTemplatePicker() }
          .keyboardShortcut("n", modifiers: [.command, .option]).disabled(session.store == nil)
        Button(AtlasL10n.Exploration.journal, action: session.requestDailyJournal)
          .keyboardShortcut("d", modifiers: [.shift, .command])
          .disabled(session.store == nil || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.Exploration.neighborhood) { session.neighborhoodRequest = UUID() }
          .keyboardShortcut("h", modifiers: [.shift, .command])
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.Lens.recall) { session.recallRequest = UUID() }
          .keyboardShortcut("r", modifiers: [.option, .command])
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.Lens.graph) { session.graphRequest = UUID() }
          .keyboardShortcut("g", modifiers: [.shift, .command])
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.Table.view) { session.tableKanbanRequest = UUID() }
          .keyboardShortcut("b", modifiers: [.option, .command])
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.CardLinks.capture()) { session.quickCaptureRequest = UUID() }
          .keyboardShortcut(QuickCaptureCardSheet.shortcut, modifiers: QuickCaptureCardSheet.modifiers)
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.Share.menu) { session.openBoardShare() }
          .keyboardShortcut("e", modifiers: [.shift, .command]).disabled(session.store == nil)
        Button(session.assistantShown ? AtlasL10n.Collaborator.close : AtlasL10n.Collaborator.open) { session.toggleAssistant() }
          .disabled(session.store == nil)
          .keyboardShortcut("l", modifiers: .command)
        Button(AtlasL10n.Collaborator.shortcuts) {
          session.assistantShown = true
          session.assistantLocalCommands = true
        }.disabled(session.store == nil || session.assistantPresentation)
          .keyboardShortcut("l", modifiers: [.command, .option])
        Button(AtlasL10n.Navigation.搜索或执行命令) { session.openCanvasPalette() }
          .disabled(session.store == nil).keyboardShortcut("k", modifiers: .command)
        Button(AtlasL10n.BoardMinimap.toggle(isVisible: session.boardMinimapVisible), action: session.toggleBoardMinimap)
          .keyboardShortcut(BoardMinimapView.shortcut, modifiers: BoardMinimapView.modifiers)
          .disabled(session.store == nil || session.area != .overview || session.assistantPresentation || session.boardTourActive)
        Button(AtlasL10n.ReviewHub.open()) { session.openBoardReviewHub() }
          .disabled(session.store == nil)
          .keyboardShortcut(BoardReviewHub.shortcutKey, modifiers: BoardReviewHub.shortcutModifiers)
        Button(session.boardTourActive ? AtlasL10n.Tour.exit : AtlasL10n.Tour.start) { session.boardTourRequest = UUID() }
          .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(session.store == nil || session.area != .overview || session.blackboardActive)
        Button(session.assistantPresentation ? AtlasL10n.Review.退出投屏 : AtlasL10n.Review.投屏演示) {
          session.presentationRequest = UUID()
        }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(session.store == nil || session.area != .overview || session.blackboardActive)
        Button(AtlasL10n.Navigation.全文检索) { session.openCanvasPalette(fullText: true) }
          .disabled(session.store == nil).keyboardShortcut("f", modifiers: [.command, .shift])
        Divider()
        Button(AtlasL10n.Navigation.画布操作帮助) { session.canvasHelp = true }
        Divider()
        SmoothCaretMenuItem().defaultAppStorage(session.defaults)
      }
      CommandGroup(replacing: .newItem) {
        Button(AtlasL10n.Navigation.新建图谱) { session.showNewAtlas = true }.keyboardShortcut("n")
        Button(AtlasL10n.Navigation.打开图谱文件夹) { session.choose(new: false) }.keyboardShortcut("o")
      }
      CommandGroup(replacing: .appSettings) {
        Button(AtlasL10n.Navigation.设置) { session.openSettings() }.keyboardShortcut(",")
        Button(AtlasL10n.Updates.menu) {
          session.openSettings(.general)
          session.updater.checkForUpdates(manual: true)
        }
      }
    }
    MenuBarExtra(AtlasL10n.Inbox.title, systemImage: "tray.and.arrow.down") {
      GlobalInboxPopoverView(
        controller: session.inbox,
        sendToBoard: session.store.map { store in
          { note in
            let camera = (try? store.readViewState(MapCamera.self, key: "map.camera")) ?? MapCamera()
            let point = CGPoint(x: (600 - camera.x) / camera.zoom, y: (380 - camera.y) / camera.zoom)
            guard session.inbox.send(note, into: store, at: point) else { return false }
            NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
            return true
          }
        },
        openInbox: OpenGlobalInboxButton(session: session, title: AtlasL10n.Inbox.openInbox)
      )
        .boardInlineAI(session: session)
        .defaultAppStorage(session.defaults)
        .preferredColorScheme(session.appearancePreference.colorScheme)
    }
    .menuBarExtraStyle(.window)
  }
}

private struct SmoothCaretMenuItem: View {
  @AppStorage("writing.smoothCaret") private var enabled = true
  var body: some View { Toggle(AtlasL10n.Navigation.平滑输入光标, isOn: $enabled) }
}
