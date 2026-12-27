import AtlasCore
import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

extension AtlasRun {
  var referenceLabel: String? {
    guard sourceReferenceID != nil else { return nil }
    if let sourceQuote, !sourceQuote.isEmpty { return sourceQuote }
    return AtlasL10n.Navigation.返回引用原件
  }
  var statusText: String {
    switch status {
    case .preparing: return AtlasL10n.Navigation.准备上下文
    case .queued: return AtlasL10n.Navigation.等待首段
    case .streaming: return AtlasL10n.Navigation.生成中
    case .completed: return AtlasL10n.Navigation.已完成
    case .failed: return AtlasL10n.Navigation.生成失败
    case .cancelled: return answer.isEmpty ? AtlasL10n.Navigation.已停止 : AtlasL10n.Navigation.已停止2
    case .interrupted: return AtlasL10n.Navigation.上次生成中断
    }
  }
}

struct Workspace: View {
  @EnvironmentObject var s: Session
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var railNamespace
  @ViewState private var noteExcerpt: PendingPDFNoteExcerpt?
  @ViewState private var sourceSelection: PDFAnchor?
  enum Panel:String,Identifiable {case research, chat; var id:String{rawValue}}
  @ViewState private var panel:Panel?
  @ViewState private var canvasAction: CanvasAction?
  @ViewState private var canvasOrganization = false
  @ViewState private var canvasPresentation = false
  @ViewState private var boardSpotlightOpen = false
  @ViewState private var libraryArea = Session.Area.library

  @ViewState private var pendingRelationVisit: RelationEntranceVisit?
  @ViewState private var requestedRelationVisit: RelationEntranceVisit?
  @ViewState private var requestedCanvasRun: String?

  private struct TaskRow: Identifiable {
    let run: AtlasRun
    let attempt: Int
    var id: String { run.id }
    var detail: String {
      let version = run.version.map { AtlasL10n.Navigation.版本(String($0)) } ?? ""
      return AtlasL10n.Navigation.第次生成(String(attempt), version, run.statusText)
    }
    var ink: Color {
      switch run.status {
      case .queued, .preparing, .streaming: AtlasPalette.gold
      case .completed: AtlasPalette.sage
      case .failed, .interrupted: AtlasPalette.terracotta
      case .cancelled: AtlasPalette.umber
      }
    }
  }
  private var taskButtonTitle: String {
    AtlasL10n.Navigation.进行中(String(s.active.count))
  }
  private var taskRows: [TaskRow] {
    var attempts: [String: Int] = [:]
    let rows: [TaskRow] = s.runs.reversed().map { run in
      attempts[run.turnID, default: 0] += 1
      return TaskRow(run: run, attempt: attempts[run.turnID, default: 1])
    }.reversed()
    return rows.filter { $0.run.status.isActive } + rows.filter { !$0.run.status.isActive }
  }
  private func locateTask(_ run: AtlasRun) {
    requestedCanvasRun = run.id
    s.area = .overview
  }

  private var desktop: some View {
    let zen = s.zenFocusMode && s.canFocusWorkspace
    let borderless = canvasPresentation || s.blackboardActive || zen
    return VStack(spacing: 0) {
      if !borderless { windowBar.transition(.opacity) }
      HStack(spacing: 0) {
        if !borderless { navigation.transition(.opacity) }
        ZStack {
          if s.area != .inbox && (s.store == nil || s.area != .overview) {
            MapGround(prominentTerrain: s.store == nil)
          }
          if let store = s.store {
            MapOverview(s: s, store: store, action: $canvasAction, workspaceSheet: panel?.rawValue, importChat: { panel = .chat },
              externalResearch: { panel = .research }, canvasSearch: $s.fullCanvasSearch,
              canvasOrganization: $canvasOrganization, requestedRun: $requestedCanvasRun,
              relationVisit: $requestedRelationVisit, isVisible: s.area == .overview, presentationMode: $canvasPresentation,
              spotlightOpen: $boardSpotlightOpen)
              .id(store.workspaceID + "." + store.canvasID)
              // Keep the sidebar transition out of the native readers' layout transaction.
              .animation(nil, value: s.assistantShown)
              .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
                if s.canvasViews.count > 1 && !borderless {
                  CanvasSwitcher(session: s, active: store.canvasID)
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
              }
              .opacity(s.area == .overview ? 1 : 0)
              .allowsHitTesting(s.area == .overview)
              .accessibilityHidden(s.area != .overview)
            if s.area == .history {
              history(store).id(store.workspaceID)
            } else if s.area != .overview && s.area != .workbench && s.area != .inbox {
              VStack(spacing: 0) {
                if !zen {
                  if s.area == .graph {
                    HStack {
                      Button { s.closeFocusedReading() } label: { Label(AtlasL10n.Navigation.返回, systemImage: "arrow.left") }
                        .keyboardShortcut("[", modifiers: .command)
                      Spacer()
                      readingLayoutOptions(store)
                    }.buttonStyle(AtlasChipButtonStyle()).padding(.horizontal, 16).frame(height: 45)
                  } else {
                    libraryBar(store).frame(height: 45)
                  }
                }

                if s.readingSplitNotes && (s.area == .library || s.area == .notes) {
                  splitStudio(store)
                } else if s.area == .notes {
                  writingDesk(store)
                } else {
                  worktable(store).id(store.workspaceID)
                }
              }.padding(.top, zen ? 34 : 0)
            }
            PluginWorkbenchHost(session: s)
          } else if s.area != .inbox {
            VStack(spacing: 20) {
              ZStack {
                Circle()
                  .fill(
                    RadialGradient(
                      colors: [AtlasPalette.gold.opacity(0.22), AtlasPalette.blueInk.opacity(0.05)],
                      center: .center, startRadius: 4, endRadius: 28
                    )
                  )
                  .frame(width: 54, height: 54)
                  .overlay {
                    Circle().strokeBorder(
                      LinearGradient(
                        colors: [Color.white.opacity(0.85), AtlasPalette.gold.opacity(0.45)],
                        startPoint: .top, endPoint: .bottom
                      ),
                      lineWidth: 0.9
                    )
                  }
                AtlasArt.compass.resizable().scaledToFit().frame(width: 28, height: 28)
              }
              VStack(spacing: 7) {
                Text(AtlasL10n.Navigation.我的图谱)
                  .font(AtlasTypeface.reading.font(27).weight(.medium))
                  .foregroundStyle(AtlasPalette.ink)
                Text(AtlasL10n.Navigation.从一个问题)
                  .font(.system(size: 13.5))
                  .foregroundStyle(AtlasPalette.umber)
              }
              HStack(spacing: 10) {
                Button { s.showNewAtlas = true } label: {
                  Label(AtlasL10n.Navigation.新建图谱, systemImage: "plus")
                }
                .buttonStyle(PaperButton(primary: true))
                Button { s.choose(new: false) } label: {
                  Label(AtlasL10n.Navigation.打开已有文件夹, systemImage: "folder")
                }
                .buttonStyle(PaperButton())
              }
              .padding(.top, 2)
              Button(action: s.exploreStarterAtlas) {
                Label(AtlasL10n.Navigation.exploreStarter, systemImage: "map")
              }.buttonStyle(AtlasChipButtonStyle())
              if !s.recentAtlases.isEmpty {
                PaperRule(opacity: 0.24).padding(.top, 4)
                VStack(alignment: .leading, spacing: 6) {
                  Text(AtlasL10n.Navigation.最近图谱)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AtlasPalette.umber.opacity(0.85))
                  ForEach(Array(s.recentAtlases.prefix(3)), id: \.path) { url in
                    Button {
                      s.perform { try s.open(url) }
                    } label: {
                      HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                          .font(.system(size: 11))
                          .foregroundStyle(AtlasPalette.gold)
                        Text(Session.atlasName(url))
                          .font(.system(size: 12.5, weight: .medium))
                          .foregroundStyle(AtlasPalette.ink)
                          .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(url.deletingLastPathComponent().lastPathComponent)
                          .font(.system(size: 11))
                          .foregroundStyle(AtlasPalette.umber.opacity(0.75))
                          .lineLimit(1)
                        Image(systemName: "chevron.right")
                          .font(.system(size: 9.5, weight: .semibold))
                          .foregroundStyle(AtlasPalette.umber.opacity(0.55))
                      }
                      .padding(.horizontal, 11)
                      .padding(.vertical, 7.5)
                      .background(AtlasPalette.paperInset.opacity(0.60), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                      .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                          .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.7)
                      }
                    }
                    .buttonStyle(.plain)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .padding(.horizontal, 38)
            .padding(.vertical, 34)
            .frame(width: 448)
            .atlasGlassCard(cornerRadius: 24)
          }
          if s.area == .inbox {
            GlobalInboxView(controller: s.inbox, board: s.store) { board in
              NotificationCenter.default.post(name: .atlasLifecycleChanged, object: board)
            }
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        if let store = s.store, s.assistantShown && !zen && !canvasPresentation && s.area != .workbench && s.area != .inbox {
          AtlasAssistant(session: s, store: store)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
      }.animation(AtlasMotion.surface(reduceMotion), value: s.assistantShown)
    }
    .background(AtlasPalette.cream)
    .overlay(alignment: .topTrailing) {
      if zen {
        Button(action: s.toggleZenFocusMode) {
          HStack(spacing: 7) {
            Circle().fill(AtlasPalette.gold).frame(width: 5.5, height: 5.5)
            Text(AtlasL10n.Studio.exit)
              .font(.system(size: 12, weight: .medium))
            Text("⇧⌘\\")
              .font(.system(size: 10.5, weight: .medium, design: .monospaced))
              .foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 5.5).padding(.vertical, 1.5)
              .background(AtlasPalette.paperInset.opacity(0.8), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          }
          .padding(.horizontal, 12).padding(.vertical, 5.5)
          .background(.thinMaterial, in: Capsule(style: .circular))
          .background(AtlasPalette.paper.opacity(0.76), in: Capsule(style: .circular))
          .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.85) }
        }
        .buttonStyle(.plain).padding(.top, 6).padding(.trailing, 12)
        .accessibilityIdentifier("workspace.zen.exit")
      }
    }
    .ignoresSafeArea(.all, edges: borderless ? .top : [])
    .foregroundStyle(AtlasPalette.ink)
  }
  var body:some View {desktop
    .task { s.refreshSidebarPlugins(); s.openFirstAtlas() }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLocalPluginsChanged)) { _ in s.refreshSidebarPlugins() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in s.refreshSidebarPlugins() }
    .onChange(of: canvasPresentation) { _, active in s.setAssistantPresentation(active) }
    .sheet(isPresented: $s.canvasHelp) { CanvasGuide() }
    .sheet(isPresented: $s.boardShortcutsOpen) { BoardShortcutsSheet() }
    .onChange(of: s.area, initial: true) { _, area in
      if area == .notes || area == .library { libraryArea = area }
      if area != .overview { canvasPresentation = false }
    }
    .onChange(of: s.store?.workspaceID) { _, _ in canvasOrganization = false; s.commandPalette = false; canvasPresentation = false; sourceSelection = nil; requestedCanvasRun = nil; pendingRelationVisit = nil; requestedRelationVisit = nil }
    .onChange(of: s.store.map { $0.workspaceID + "." + $0.canvasID }) { _, _ in
      boardSpotlightOpen = false
      s.boardReviewHubOpen = false
      canvasPresentation = false
      s.boardTourActive = false
    }
    .sheet(item: $s.citationList) { list in
      if let store = s.store { CanvasCitationPanel(store: store, citations: list.citations, focused: list.focused) }
    }
    .sheet(item: $s.canvasEditor) { request in CanvasEditorSheet(session: s, request: request) }
    .sheet(isPresented: $s.showNewAtlas) {
      NewAtlasSheet(session: s) { startAction in
        switch startAction {
        case .blank: break
        case .importFile: runOnCanvas(.material)
        case .template: s.openBoardTemplatePicker()
        }
      }
    }
    .sheet(item: $s.relationSource, onDismiss: {
      if let pendingRelationVisit {
        requestedRelationVisit = pendingRelationVisit
        self.pendingRelationVisit = nil
      }
    }) { source in
      if let store = s.store {
        CanvasRelationPanel(source: source, store: store, locate: s.area == .overview ? { pendingRelationVisit = $0 } : nil)
      }
    }
    .sheet(item: $s.chatOriginList) { list in
      if let store = s.store {
        ChatOriginSheet(
          store: store, list: list,
          onQuestion: {
            s.chatOriginList = nil
            s.ask(reference: $0)
          })
      }
    }
    .sheet(item:$panel){id in if let store=s.store {tool(id,store:store)}}
    .sheet(item:$s.searchOrigin){item in
      VStack(alignment:.leading,spacing:12){
        HStack(spacing:10){
          AtlasCompassEmblem(size:30,icon:"doc.text.magnifyingglass")
          Text(item.source.hit.title).font(.system(size:19,weight:.medium,design:.serif))
          Spacer()
          Button(AtlasL10n.Navigation.关闭){s.searchOrigin=nil}.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
        }
        PaperRule(opacity:0.5)
        SourceText(bodyText:item.source.fullText,initial:item.source.matchRange ?? item.source.range,changed:{_ in})
          .padding(8)
          .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75) }
      }.padding(22).frame(minWidth:540,minHeight:410).background(AtlasPalette.paper)
        .overlay(alignment:.top){
          Rectangle()
            .fill(LinearGradient(colors:[AtlasPalette.gold.opacity(0.08),AtlasPalette.gold.opacity(0.58),AtlasPalette.gold.opacity(0.08)],startPoint:.leading,endPoint:.trailing))
            .frame(height:1.5)
        }
    }
    .sheet(item:$s.webSource){page in
      VStack(alignment:.leading,spacing:12){
        HStack(spacing:10) {
          AtlasCompassEmblem(size:30,icon:"globe")
          VStack(alignment:.leading,spacing:2){
            Text(page.title).font(.system(size:19,weight:.medium,design:.serif))
            Text(page.url+" · "+page.captured).font(.caption).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
          }
          Spacer()
          Button(AtlasL10n.Navigation.关闭){s.webSource=nil}.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
        }
        PaperRule(opacity:0.5)
        SourceText(bodyText:page.body,initial:page.selectedRange,changed:{_ in})
          .padding(8)
          .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.42), lineWidth: 0.75) }
      }.padding(22).frame(minWidth:560,minHeight:430).background(AtlasPalette.paper)
        .overlay(alignment:.top){
          Rectangle()
            .fill(LinearGradient(colors:[AtlasPalette.gold.opacity(0.08),AtlasPalette.gold.opacity(0.58),AtlasPalette.gold.opacity(0.08)],startPoint:.leading,endPoint:.trailing))
            .frame(height:1.5)
        }
    }
    .sheet(isPresented: $s.settings) { SettingsCenterView().environmentObject(s) }
    .boardInlineAI(session: s, store: s.store)
    .modifier(InstalledUpdatePresentation(updater: s.updater))
    .alert(
      AtlasL10n.Navigation.这一步未完成, isPresented: Binding(get: { !s.error.isEmpty }, set: { if !$0 { s.error = "" } })
    ) {
      Button(AtlasL10n.Navigation.好) { s.error = "" }
    } message: {
      Text(s.error)
    }
  }

  @ViewBuilder private func tool(_ id:Panel,store:AtlasStore)->some View {
    switch id {
    case .research:
      ResearchDesk(store:store,ask:{ref in panel=nil;s.ask(reference:ref)})
    case .chat:
      ChatArchiveImportView(store:store,onQuestion:{ref in panel=nil;s.ask(reference:ref)})
    }
  }

  private var windowBar: some View {
    GeometryReader { geometry in
      windowBar(width: geometry.size.width)
    }.frame(height: 50)
  }

  private func windowBar(width: CGFloat) -> some View {
    let compact = width < 1080
    let narrow = width < 890
    return HStack(spacing: narrow ? 6 : (compact ? 9 : 12)) {
      HStack(spacing: narrow ? 4 : 7) {
        AtlasArt.compass.resizable().scaledToFit().frame(width: 20, height: 20)
          .accessibilityHidden(true)
        if !narrow {
          Text("Living Atlas")
            .font(.custom("Georgia-Italic", size: compact ? 16.5 : 18.5))
            .foregroundStyle(Color(red: 0.969, green: 0.945, blue: 0.894))
            .tracking(0.3).fixedSize()
        }
      }
      .allowsHitTesting(false)
      Rectangle().fill(AtlasPalette.gold.opacity(0.30)).frame(width: 1, height: 16)
        .padding(.horizontal, 2)
        .allowsHitTesting(false)
      Menu {
        Button {
          s.showNewAtlas = true
        } label: {
          Label(AtlasL10n.Navigation.新建图谱, systemImage: "plus.rectangle.on.folder")
        }
        Button {
          s.choose(new: false)
        } label: {
          Label(AtlasL10n.Navigation.打开图谱文件夹, systemImage: "folder")
        }
        let otherRecents = s.recentAtlases.filter { $0.standardizedFileURL.path != s.folder?.standardizedFileURL.path }
        if !otherRecents.isEmpty {
          Divider()
          Section(AtlasL10n.Navigation.最近图谱) {
            ForEach(otherRecents, id: \.path) { url in
              Button(Session.atlasName(url)) {
                s.perform { try s.open(url) }
              }
            }
          }
        }
        Divider()
        if s.store != nil { Button(AtlasL10n.Share.menu) { s.openBoardShare() } }
        if s.store != nil { Button(AtlasL10n.Navigation.图谱备份与数据) { s.openSettings(.backup) } }
        Button(AtlasL10n.Center.agent) { s.openSettings(.agent) }
        Button(AtlasL10n.Navigation.设置2) { s.openSettings() }
      } label: {
        AtlasMenuPillLabel(
          title: s.folder.map(Session.atlasName) ?? AtlasL10n.Navigation.我的图谱,
          icon: "folder",
          compact: false, dark: true
        ).frame(maxWidth: narrow ? 88 : (compact ? 126 : 175), alignment: .leading)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(AtlasMenuButtonStyle(dark: true, compact: false, capsule: true))
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityLabel(s.folder.map(Session.atlasName) ?? AtlasL10n.Navigation.我的图谱)

      if s.store != nil {
        Menu {
          Button { runOnCanvas(.ask) } label: {
            Label(AtlasL10n.Navigation.提问, systemImage: "bubble.left.and.text.bubble.right")
          }
          Button { runOnCanvas(.material) } label: {
            Label(AtlasL10n.Navigation.导入文件, systemImage: "doc.badge.plus")
          }
          Button { panel = .chat } label: {
            Label(AtlasL10n.Canvas.导入旧聊天, systemImage: "tray.and.arrow.down")
          }
          Button { runOnCanvas(.card) } label: {
            Label(AtlasL10n.Navigation.新卡片, systemImage: "square.and.pencil")
          }
          Divider()
          Button { s.canvasEditor = .create } label: {
            Label(AtlasL10n.Boards.create, systemImage: "rectangle.badge.plus")
          }
          .keyboardShortcut("n", modifiers: [.command, .shift])
          Button { s.openBoardTemplatePicker() } label: {
            Label(AtlasL10n.BoardTemplates.newBoard(), systemImage: "rectangle.3.group")
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "plus").foregroundStyle(AtlasPalette.color(0xFFE0A4))
            Text(AtlasL10n.Navigation.新建)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
          }
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .buttonStyle(AtlasBookButtonStyle(brass: true))
        .fixedSize().accessibilityLabel(AtlasL10n.Navigation.新建)

        if s.classroomControlsVisible {
          Button {
            if s.blackboardActive { s.liveCanvas.send { $0.endOneClickClass(showSummary: true) } }
            else { s.toggleOneClickClass() }
          } label: {
            Label(s.blackboardActive ? AtlasL10n.Classroom.endClass : AtlasL10n.Classroom.startClass,
              systemImage: s.blackboardActive ? "stop.circle.fill" : "pencil.and.outline")
              .fontWeight(.semibold)
          }
          .buttonStyle(TopBarPillButtonStyle(active: s.blackboardActive, dark: true))
          .fixedSize().accessibilityIdentifier("blackboard.oneClickClass")
        }
      }
      Spacer(minLength: 10)
      if !s.saving.isEmpty && s.saving != AtlasL10n.Navigation.已保存 {
        Text(s.saving).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
          .task(id: s.saving) {
            guard s.saving == AtlasL10n.GitHubSync.finished else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if s.saving == AtlasL10n.GitHubSync.finished { s.saving = "" }
          }
      }
      if s.store != nil, let plugin = s.githubPlugin {
        GitHubSyncPill(model: s.githubSync, open: { s.openSidebarPlugin(plugin) },
          sync: { Task { await s.syncGitHubNow(openWorkbenchOnFailure: false) } })
      }
      UpdateReadyBanner(updater: s.updater, compact: narrow)
      if s.store != nil && s.area == .overview && s.currentCanvasHasContent {
        Button { canvasOrganization = true } label: {
          HStack(spacing: 5) {
            Image(systemName: "wand.and.stars").font(.system(size: 11.5, weight: .medium))
            if !narrow { Text(AtlasL10n.Canvas.整理材料) }
          }
        }
        .buttonStyle(TopBarPillButtonStyle(active: canvasOrganization))
        .fixedSize()
        .accessibilityLabel(AtlasL10n.Canvas.整理材料)
        .help(AtlasL10n.Canvas.整理材料)
      }
      if s.store != nil {
        Button { s.openCanvasPalette() } label: {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium))
            Text(compact ? AtlasL10n.Navigation.搜索或执行命令2 : AtlasL10n.Navigation.搜索或执行命令)
              .font(AtlasTypeface.reading.font(12.5))
            Text("⌘K").font(.system(size: 10, weight: .medium, design: .rounded))
              .padding(.horizontal, 5).padding(.vertical, 2)
              .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 4))
          }.foregroundStyle(AtlasPalette.umber)
        }
        .buttonStyle(TopBarPillButtonStyle()).fixedSize()
        .accessibilityLabel(AtlasL10n.Navigation.搜索或执行命令2)
      }
      if s.store != nil {
        if !s.active.isEmpty {
          Button { s.area = .history } label: {
            HStack(spacing: 6) {
              Circle().fill(AtlasPalette.gold).frame(width: 6, height: 6)
                .atlasWorkingBreath(active: true)
              Text(taskButtonTitle).monospacedDigit()
            }
          }
          .buttonStyle(TopBarPillButtonStyle(active: s.area == .history))
          .accessibilityLabel(taskButtonTitle)

        }
        if s.area != .workbench {
          Button { s.toggleAssistant() } label: {
            TaskCompanion(pose: s.assistantShown ? .exploring : .calm, size: 22)
          }
          .buttonStyle(TopBarPillButtonStyle(active: s.assistantShown))
          .accessibilityLabel(AtlasL10n.Collaborator.title).help(s.assistantShown ? AtlasL10n.Collaborator.collapse : AtlasL10n.Collaborator.ask)
        }
      }
    }
    .padding(.leading, 78)
    .padding(.trailing, narrow ? 10 : 16)
    .frame(width: width, height: 50)
    .background {
      ZStack(alignment: .bottom) {
        // Luminous ink-to-parchment watercolor skyline transition (deep maritime left anchor -> sunlit parchment right sky)
        LinearGradient(
          stops: [
            .init(color: AtlasPalette.adaptive(0x192635, 0x1B2630), location: 0),
            .init(color: AtlasPalette.adaptive(0x253C50, 0x263541), location: 0.33),
            .init(color: AtlasPalette.adaptive(0x5B7382, 0x2D3C48), location: 0.47),
            .init(color: AtlasPalette.adaptive(0xDDD3BF, WarmObsidian.paperHeader), location: 0.68),
            .init(color: AtlasPalette.cream, location: 1),
          ],
          startPoint: .leading,
          endPoint: .trailing
        )
        AtlasTitlebarDragArea()
        // Soft hand-painted alpine ridge dissolving along the misty horizon
        GeometryReader { proxy in
          AtlasArt.topMountains
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: min(640, proxy.size.width * 0.56), height: 52, alignment: .bottom)
            .opacity(0.42)
            .blendMode(.multiply)
            .mask(
              LinearGradient(
                stops: [
                  .init(color: .clear, location: 0.0),
                  .init(color: .black, location: 0.24),
                  .init(color: .black, location: 0.80),
                  .init(color: .clear, location: 1.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
              )
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .offset(x: 40)
            .clipped()
        }.allowsHitTesting(false)
        // Subtle binding hairline separating top skyline from parchment map
        LinearGradient(
          stops: [
            .init(color: AtlasPalette.gold.opacity(0.38), location: 0.0),
            .init(color: AtlasPalette.line.opacity(0.62), location: 0.55),
            .init(color: AtlasPalette.line.opacity(0.48), location: 1.0),
          ],
          startPoint: .leading,
          endPoint: .trailing
        )
        .frame(height: 1)
      }
    }
  }

  private func runOnCanvas(_ action: CanvasAction) {
    s.area = .overview
    canvasAction = action
  }

  private func readingLayoutOptions(_ store: AtlasStore) -> some View {
    Menu(AtlasL10n.Navigation.阅读视图) {
      ForEach([75, 100, 125, 150], id: \.self) { percent in
        Button("\(percent)%") { s.zoomCanvas(to: Double(percent) / 100) }
      }
      Button(AtlasL10n.Navigation.卡片归位) {
        for key in ["library", "explore"] {
          NotificationCenter.default.post(name: .atlasResetSheet, object: nil,
            userInfo: ["project": store.workspaceID, "area": key])
        }
      }
    }.menuStyle(.borderlessButton).fixedSize()
  }

  private func writingDesk(_ store: AtlasStore) -> some View {
    WritingDesk(store: store, initialReferenceID: s.writingReference, initialItemID: s.pendingWritingItemID,
      onQuestion: { s.ask(reference: $0) },
      onOpenCard: { canvasID, cardID in
        s.perform { try s.switchCanvas(canvasID, jump: .entry(cardID)) }
      },
      placeInCanvas: { try s.placeFromLibrary($0.id, kind: $0.kind == .markdown ? "document" : "content") },
      onVisibleVersion: { s.assistantNote = ($0, $1) },
      hideSidebar: s.readingSplitNotes || s.zenFocusMode, pendingExcerpt: s.readingSplitNotes ? noteExcerpt : nil)
      .id(store.workspaceID)
  }

  private func splitStudio(_ store: AtlasStore) -> some View {
    GeometryReader { proxy in
      let available = max(0, proxy.size.width - 1)
      HStack(spacing: 0) {
        ReadingPaper(s: s, store: store, selection: $sourceSelection, insertToNote: { noteExcerpt = $0 })
          .frame(width: available * 0.52)
        Rectangle().fill(AtlasPalette.line.opacity(0.6)).frame(width: 1)
        writingDesk(store).frame(width: available * 0.48)
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("library.splitStudio")
    }
    .id(store.workspaceID)
    .onDisappear { noteExcerpt = nil }
  }

  private func libraryBar(_ store: AtlasStore) -> some View {
    HStack(spacing: 10) {
      AtlasSegmentedControl(
        selection: Binding(get: { s.area == .notes }, set: { notes in
          s.area = notes ? .notes : .library
          if !notes { s.readingPane = .source }
        }),
        options: [
          .init(value: false, title: AtlasL10n.Navigation.原文, icon: "doc.richtext"),
          .init(value: true, title: AtlasL10n.Navigation.笔记, icon: "pencil.and.outline")
        ],
        compact: true
      )
      .frame(width: 164)
      Button(action: s.toggleReadingSplitNotes) {
        Label(AtlasL10n.Studio.split, systemImage: "rectangle.split.2x1")
      }
      .buttonStyle(AtlasChipButtonStyle(emphasized: s.readingSplitNotes))
      .accessibilityAddTraits(s.readingSplitNotes ? .isSelected : [])
      .accessibilityIdentifier("library.splitNotes.toggle")
      Spacer(minLength: 0)
      if s.area == .library, let pdf = s.shownPDF {
        Button(AtlasL10n.Boards.current) { s.perform { try s.placeFromLibrary(pdf.id, kind: "document") } }
        if !s.readingSplitNotes { readingLayoutOptions(store) }
      }
      Divider().frame(height: 18)
      ViewThatFits(in: .horizontal) {
        libraryActions.labelStyle(.titleAndIcon).fixedSize()
        libraryActions.labelStyle(.iconOnly)
      }
    }.buttonStyle(AtlasChipButtonStyle()).padding(.horizontal, 16).padding(.vertical, 9)
  }

  private var libraryActions: some View {
    HStack(spacing: 6) {
      Button { panel = .chat } label: { Label(AtlasL10n.Library.importChat, systemImage: "bubble.left.and.bubble.right") }
        .help(AtlasL10n.Library.importChat)
      Button { panel = .research } label: { Label(AtlasL10n.Library.externalResearch, systemImage: "globe") }
        .help(AtlasL10n.Library.externalResearch)
    }
  }

  private var navigation: some View {
    VStack(spacing: 6) {
      ForEach([Session.Area.overview, .library, .history], id: \.self) { area in
        let icon = [Session.Area.overview: "map", .library: "books.vertical", .history: "clock"][area]!
        let active = s.store != nil && (area == .overview ? (s.area == .overview || s.area == .graph)
          : (area == .library ? (s.area == .library || s.area == .notes) : s.area == area))
        Button {
          if area == .library { s.readingPane = .source }
          withAnimation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.76)) { s.area = area == .library ? libraryArea : area }
        } label: {
          RailNavItem(title: area.navigationTitle, icon: icon, active: active, indicatorNamespace: railNamespace)
        }
        .disabled(s.store == nil)
        .help(area.navigationTitle)
      }
      Rectangle().fill(Color.white.opacity(0.12)).frame(width: 28, height: 1).padding(.vertical, 4)
      Button {
        withAnimation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.76)) { s.area = .inbox }
      } label: {
        RailNavItem(title: Session.Area.inbox.navigationTitle, icon: "tray.and.arrow.down", active: s.area == .inbox, indicatorNamespace: railNamespace)
      }
      .help(Session.Area.inbox.navigationTitle)
      if !s.sidebarPlugins.isEmpty {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 28, height: 1).padding(.vertical, 4)
        ScrollView {
          VStack(spacing: 6) {
            ForEach(s.sidebarPlugins) { plugin in
              Button { s.openSidebarPlugin(plugin) } label: {
                RailNavItem(title: plugin.sidebarLabel, icon: plugin.sidebarIcon,
                  active: s.workbenches.contains { $0.id == s.activeWorkbenchID && $0.card.plugin.id == plugin.id },
                  indicatorNamespace: railNamespace)
              }
              .disabled(s.store == nil)
              .help(plugin.sidebarLabel)
            }
          }
        }.scrollIndicators(.hidden)
      }
      Spacer(minLength: 0)
      Button {
        s.openSettings(s.profile == nil ? .models : .general)
      } label: {
        RailNavItem(title: AtlasL10n.Center.title, icon: "gearshape", active: s.settings, indicatorNamespace: railNamespace)
      }
      .accessibilityLabel(AtlasL10n.Center.title)
      .help(AtlasL10n.Navigation.设置2)
    }
    .padding(.vertical, 14)
    .frame(width: 72)
    .background {
      ZStack(alignment: .trailing) {
        AtlasPalette.rail
        Rectangle().fill(Color.black.opacity(0.28)).frame(width: 1)
      }
    }
    .buttonStyle(.plain)
  }

  private func history(_ store: AtlasStore) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 36, icon: "clock")
        Text(AtlasL10n.Navigation.记录)
          .font(.system(size: 21, weight: .semibold, design: .serif))
          .foregroundStyle(AtlasPalette.ink)
      }
      PaperRule()
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          BoardRevisionHistory(store: store) { card in
            s.perform { try s.switchCanvas(card.canvasID, jump: .entry(card.id)) }
          }
          PaperRule()
          generationHistory
        }
      }
    }
    .padding(24)
    .paperSheet(cornerRadius: 14, elevated: true)
    .overlay {
      VStack(spacing: 0) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1.5)
        Spacer(minLength: 0)
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .allowsHitTesting(false)
    }
    .padding(30)
  }

  private var generationHistory: some View {
    VStack(alignment: .leading, spacing: 8) {
      if s.runs.isEmpty {
        Text(AtlasL10n.Navigation.暂无生成记录)
          .font(.callout).foregroundStyle(AtlasPalette.umber)
        Button(AtlasL10n.Navigation.提问) { runOnCanvas(.ask) }
          .buttonStyle(PaperButton(primary: true, compact: true))
      } else {
        Text(AtlasL10n.Navigation.共条生成记录("\(s.runs.count)"))
          .font(AtlasTypeface.reading.font(16).weight(.medium)).foregroundStyle(AtlasPalette.ink)
        ForEach(taskRows) { row in
          Button {
            locateTask(row.run)
          } label: {
            HStack(alignment: .center, spacing: 10) {
              Circle()
                .fill(
                  row.run.status == .failed ? AtlasPalette.terracotta
                    : (row.run.status.isActive ? AtlasPalette.gold : AtlasPalette.blueInk.opacity(0.75))
                )
                .frame(width: 6.5, height: 6.5)
              Text(row.run.question)
                .font(AtlasTypeface.reading.font(14.5))
                .foregroundStyle(AtlasPalette.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
              Text(row.detail)
                .font(.system(size: 11.5))
                .foregroundStyle(AtlasPalette.umber)
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(AtlasPalette.paperInset.opacity(0.50), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AtlasPalette.line.opacity(0.35), lineWidth: 0.7)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(row.run.question + " · " + row.detail)
          .contextMenu {
            Button(AtlasL10n.Navigation.在图谱中定位) { locateTask(row.run) }
            Button(AtlasL10n.Navigation.专注阅读) { s.openQuestion(row.run) }
          }
        }
      }
    }
  }

  private func worktable(_ store: AtlasStore) -> some View {
    GeometryReader { proxy in
      let library = s.area == .library
      let compact = proxy.size.width < 804
      let tight = proxy.size.width < 1030
      VStack(spacing: 0) {
        if compact && !library {
          AtlasSegmentedControl(
            selection: $s.readingPane,
            options: [
              .init(value: Session.ReadingPane.source, title: AtlasL10n.Navigation.原文),
              .init(value: Session.ReadingPane.task, title: Session.Area.graph.navigationTitle)
            ],
            compact: true
          )
          .frame(width: 218).padding(.top, 10)
        }
        HStack(alignment: .top, spacing: tight ? 0 : 16) {
          if library || !compact || s.readingPane == .source {
            ReadingPaper(s: s, store: store, selection: $sourceSelection)
            .frame(
              width: library || compact
                ? nil : (tight ? (proxy.size.width - 4) * 0.53 : (proxy.size.width - 64) * 0.6)
            )
            .padding(.top, library || compact ? 0 : 8)
            .padding(.bottom, library || compact ? 0 : min(112, max(12, proxy.size.height - 600) * 0.43))
          }
          if !library && (!compact || s.readingPane == .task) {
            SheetCanvas(
              store: store, key: "explore", target: s.current.map { .turn($0.turnID) },
              zoom: s.canvasZoom, zoomChanged: s.zoomCanvas, failure: { s.error = $0 }
            ) { move, reset in
              ExplorationPaper(s: s, store: store, move: move, reset: reset)
            }
            .padding(.bottom, compact ? 0 : min(34, max(0, proxy.size.height - 680) * 0.22))
          }
        }
        .padding(.horizontal, library ? 0 : (tight ? 2 : 14))
        .padding(.top, library || compact ? 0 : 7)
        .padding(.bottom, library ? 0 : (compact ? 3 : 12))
        .overlay {
          if !library, !compact, let file = s.shownPDF, let anchor = s.displayedCitation,
            file.versionID == anchor.versionID
          {
            CitationThread(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true)
          }
        }
      }
    }
  }
}

private struct RailNavItem: View {
  let title: String
  let icon: String
  let active: Bool
  var indicatorNamespace: Namespace.ID? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var hovering = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return VStack(spacing: 4.5) {
      Image(systemName: icon)
        .font(.system(size: 16, weight: active ? .semibold : .regular))
      Text(title)
        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .padding(.horizontal, 2)
    }
    .foregroundStyle(
      active
        ? Color(red: 0.992, green: 0.968, blue: 0.915)
        : Color(red: 0.945, green: 0.922, blue: 0.875).opacity(hovering ? 0.94 : 0.62)
    )
    .frame(width: 60, height: 50)
    .background {
      if active {
        ZStack {
          shape.fill(Color.white.opacity(0.14))
          shape.fill(
            LinearGradient(
              colors: [Color.white.opacity(0.24), AtlasPalette.gold.opacity(0.10), .clear],
              startPoint: .top,
              endPoint: .bottom
            )
          )
        }
        .matchedGeometryEffect(id: "rail.active.glass", in: indicatorNamespace ?? fallbackNamespace)
      } else if hovering {
        shape.fill(Color.white.opacity(0.07))
      }
    }
    .overlay {
      if active {
        shape.strokeBorder(
          LinearGradient(
            colors: [Color.white.opacity(0.48), AtlasPalette.gold.opacity(0.28), Color.white.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
          ),
          lineWidth: 0.9
        )
      }
    }
    .shadow(color: active ? Color.black.opacity(0.28) : .clear, radius: 9, y: 3)
    .scaleEffect(hovering && !active && !reduceMotion ? 1.03 : 1)
    .contentShape(shape)
    .onHover { hovering = $0 }
    .animation(AtlasMotion.tactile(reduceMotion), value: hovering)
    .animation(AtlasMotion.tactile(reduceMotion), value: active)
  }

  @Namespace private var fallbackNamespace
}

struct ChatOriginSheet: View {
  let store: AtlasStore
  let list: Session.ChatOriginList
  let onQuestion: (String) -> Void
  @ViewState private var choice = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if list.origins.count > 1 {
        AtlasSectionCard(title: AtlasL10n.Navigation.原始消息) {
          if list.origins.count > 6 {
            ScrollView { originChoices.padding(2) }.frame(height: 92)
          } else {
            originChoices
          }
        }
        .padding(.horizontal, 22).padding(.top, 18)
      }
      if list.origins.indices.contains(choice) {
        ChatArchiveImportView(
          store: store, sourceExcerpt: list.origins[choice], onQuestion: onQuestion
        ).id(choice)
      }
    }.background(AtlasPalette.paper)
  }

  private var originChoices: some View {
    AtlasFlowLayout {
      ForEach(list.origins.indices, id: \.self) { index in
        let quote = list.origins[index].exact.replacingOccurrences(of: "\n", with: " ")
        let preview = String(quote.prefix(28)) + (quote.count > 28 ? "…" : "")
        AtlasPillOption(title: preview, icon: "text.quote", selected: choice == index) { choice = index }
          .accessibilityLabel(quote)
      }
    }
  }
}

struct NewAtlasSheet: View {
  enum StartMode: CaseIterable, Identifiable {
    case blank, importFile, template
    var id: Self { self }
    var icon: String {
      switch self {
      case .blank: "sparkles"
      case .importFile: "doc.badge.plus"
      case .template: "rectangle.3.group"
      }
    }
    var title: String {
      switch self {
      case .blank: AtlasL10n.Navigation.提问
      case .importFile: AtlasL10n.Navigation.importMode
      case .template: AtlasL10n.BoardTemplates.start
      }
    }
  }

  @ObservedObject var session: Session
  var onCreated: (StartMode) -> Void = { _ in }
  @Environment(\.dismiss) private var dismiss
  @ViewState private var name = AtlasL10n.Navigation.阅读札记
  @ViewState private var customParent: URL?
  @ViewState private var startMode: StartMode = .blank
  @FocusState private var nameFocused: Bool

  private var targetParent: URL {
    customParent ?? session.defaultAtlasParent()
  }

  private var displayFolder: String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let full = targetParent.path
    return full.hasPrefix(home) ? "~" + full.dropFirst(home.count) : full
  }

  private func pickCustomLocation() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = targetParent
    panel.prompt = AtlasL10n.Navigation.存放在这里
    panel.message = AtlasL10n.Navigation.选择新图谱所在的父目录
    if panel.runModal() == .OK, let url = panel.url {
      customParent = url
    }
  }

  private func submit() {
    if session.createAtlas(named: name, in: customParent) {
      let chosen = startMode
      dismiss()
      if chosen != .blank {
        DispatchQueue.main.async { onCreated(chosen) }
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        ZStack {
          Circle()
            .fill(AtlasPalette.gold.opacity(0.16))
            .frame(width: 38, height: 38)
            .overlay { Circle().strokeBorder(AtlasPalette.gold.opacity(0.35), lineWidth: 0.8) }
          AtlasArt.compass
            .resizable()
            .scaledToFit()
            .frame(width: 20, height: 20)
        }
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(AtlasL10n.Navigation.新建图谱2)
            .font(AtlasTypeface.reading.font(20).weight(.semibold))
            .foregroundStyle(AtlasPalette.ink)
          Text(AtlasL10n.Navigation.从一个问题)
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
        }
      }

      VStack(alignment: .leading, spacing: 8) {
        Text(AtlasL10n.Navigation.图谱名称)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.umber)
        TextField(AtlasL10n.Navigation.例如, text: $name)
          .textFieldStyle(.plain)
          .font(AtlasTypeface.reading.font(15.5))
          .foregroundStyle(AtlasPalette.ink)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(AtlasPalette.paperInset.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(
                nameFocused ? AtlasPalette.blueInk.opacity(0.65) : AtlasPalette.line.opacity(0.45),
                lineWidth: nameFocused ? 1.25 : 0.85
              )
          }
          .focused($nameFocused)
          .onSubmit(submit)
          .accessibilityLabel(AtlasL10n.Navigation.图谱名称)

        HStack(spacing: 6) {
          Image(systemName: "folder")
            .font(.system(size: 10.5))
            .foregroundStyle(AtlasPalette.umber.opacity(0.78))
          Text(AtlasL10n.Navigation.存放在("\(displayFolder)"))
            .font(.system(size: 11.5))
            .foregroundStyle(AtlasPalette.umber.opacity(0.84))
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Button(AtlasL10n.Navigation.更改位置, action: pickCustomLocation)
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(AtlasPalette.blueInk)
        }
        .padding(.top, 2)
      }

      VStack(alignment: .leading, spacing: 8) {
        Text(AtlasL10n.Navigation.startWith)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(AtlasPalette.umber)
        HStack(spacing: 7) {
          ForEach(StartMode.allCases) { mode in
            AtlasPillOption(title: mode.title, icon: mode.icon, selected: startMode == mode) {
              startMode = mode
            }
          }
        }
      }

      PaperRule(opacity: 0.25)

      HStack(spacing: 10) {
        Spacer()
        Button(AtlasL10n.Navigation.取消) { dismiss() }
          .buttonStyle(PaperButton(compact: true))
          .keyboardShortcut(.cancelAction)
        Button(AtlasL10n.Navigation.创建并进入, action: submit)
          .buttonStyle(PaperButton(primary: true, compact: true))
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 468)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      ZStack {
        AtlasPalette.paper
        LinearGradient(
          colors: [Color.white.opacity(0.45), .clear, AtlasPalette.paperInset.opacity(0.35)],
          startPoint: .top, endPoint: .bottom
        )
      }
    }
    .ignoresSafeArea(.all)
    .onAppear {
      DispatchQueue.main.async { nameFocused = true }
    }
  }
}
