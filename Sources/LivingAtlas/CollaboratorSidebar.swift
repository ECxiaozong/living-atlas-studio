import AtlasCore
import SwiftUI

struct AtlasAssistant: View {
  @ObservedObject var session: Session
  let store: AtlasStore
  var body: some View {
    CollaboratorSidebar(session: session, store: store, thread: session.conversation(for: store))
      .id(store.directory.appendingPathComponent(store.canvasID))
  }
}

struct CollaboratorSidebar: View {
  typealias L = AtlasL10n.Collaborator
  @ObservedObject var session: Session
  let store: AtlasStore
  @ObservedObject var thread: BoardConversation
  @Environment(\.colorScheme) private var colorScheme
  @ViewState private var width: CGFloat
  @ViewState private var selection: AssistantSelection?
  @ViewState private var focusRequest = UUID()
  @ViewState private var focused = false
  @ViewState private var showingHistory = false
  @ViewState private var followsBottom = true
  @ViewState private var previousContentFrame: CGRect?

  init(session: Session, store: AtlasStore, thread: BoardConversation) {
    self.session = session
    self.store = store
    self.thread = thread
    _width = ViewState(initialValue: session.assistantWidth)
  }

  private func refreshSelection() {
    guard session.area == .overview, !session.assistantUnpinned,
      !session.assistantSelectedEntrances.isEmpty || session.assistantGroup != nil,
      let scope = try? session.currentCollaboratorContext(store) else { selection = nil; return }
    selection = AssistantSelection(scope)
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        TaskCompanion(pose: thread.running ? .working : .calm, size: 28).accessibilityHidden(true)
        Text(L.title).font(.system(size: 15.5, weight: .semibold, design: .serif)).foregroundStyle(AtlasPalette.blueInk)
        Spacer()
        icon("clock.arrow.circlepath", L.history) { showingHistory.toggle() }
          .popover(isPresented: $showingHistory) { historyList }
        icon("square.and.pencil", L.newChat) { thread.reset(); focusRequest = UUID() }
          .disabled(thread.messages.isEmpty && thread.error.isEmpty)
          .accessibilityIdentifier("pupu.newChat")
        icon("sidebar.right", L.collapse) { session.toggleAssistant() }
      }.padding(.horizontal, 14).frame(height: 46)
        .background(.thinMaterial).background(AtlasPalette.paperHeader.opacity(0.85))
        .overlay(alignment: .top) {
          Rectangle()
            .fill(
              LinearGradient(
                colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.48), AtlasPalette.gold.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing
              )
            )
            .frame(height: 1.2)
        }
        .overlay(alignment: .bottom) { AtlasPalette.line.opacity(0.32).frame(height: 0.5) }

      let messages = thread.messages
      if messages.isEmpty && thread.error.isEmpty {
        emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        transcript(messages)
      }
      composer.padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 6)
    }
    .frame(width: width).frame(maxHeight: .infinity)
    .foregroundStyle(AtlasPalette.ink)
    .background {
      AtlasPalette.barFill
      AtlasArt.paper.resizable().opacity(colorScheme == .dark ? 0.03 : 0.075).accessibilityHidden(true)
    }
    .overlay(alignment: .leading) {
      SidebarResizeHandle(width: width) { next in width = next; session.assistantWidth = next }
        .frame(width: 8)
        .overlay(alignment: .leading) { AtlasPalette.line.opacity(0.7).frame(width: 1).allowsHitTesting(false) }
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("assistant.sidebar")
    .onAppear { refreshSelection() }
    .onChange(of: session.assistantSelectedEntrances) { refreshSelection() }
    .onChange(of: session.assistantGroup) { refreshSelection() }
    .onChange(of: session.assistantUnpinned) { refreshSelection() }
    .onChange(of: session.area) { refreshSelection() }
    .onReceive(NotificationCenter.default.publisher(for: .atlasLifecycleChanged)) { _ in refreshSelection() }
    .popover(isPresented: $session.assistantLocalCommands) {
      AssistantLocalCommands(session: session, store: store) { session.assistantLocalCommands = false }
        .padding(16).frame(width: 350).background(AtlasPalette.barFill)
    }
  }

  private var emptyState: some View {
    ViewThatFits(in: .vertical) {
      welcome
      ScrollView { welcome.padding(.vertical, 10) }
    }
  }

  private var welcome: some View {
    VStack(spacing: 0) {
      ZStack {
        AtlasArt.motifPeaks.resizable().scaledToFit().frame(width: 174).opacity(0.26).offset(y: 14)
        TaskCompanion(pose: .exploring, size: 64).offset(y: -7)
      }.padding(.horizontal, 12).frame(height: 92).accessibilityHidden(true)
      Text(L.intro).font(AtlasTypeface.reading.font(21).weight(.medium))
        .foregroundStyle(AtlasPalette.blueInk).padding(.top, 5).padding(.bottom, 12)
      AtlasPalette.line.opacity(0.42).frame(width: 40, height: 1).padding(.bottom, 16)
      VStack(spacing: 7) {
        suggestion(L.summary, "text.alignleft")
        suggestion(L.exportExample, "doc.text")
        suggestion(L.riskExample, "exclamationmark.bubble")
        suggestion(L.questions, "questionmark.bubble")
      }
    }
  }

  private func suggestion(_ title: String, _ symbol: String) -> some View {
    Button {
      thread.draft = title
      focusRequest = UUID()
    } label: {
      HStack(spacing: 9) {
        Image(systemName: symbol).frame(width: 15).foregroundStyle(AtlasPalette.umber)
        Text(title)
        Spacer(minLength: 6)
        Image(systemName: "arrow.up.left").font(.system(size: 9)).foregroundStyle(AtlasPalette.umber.opacity(0.7))
      }.font(.system(size: 12)).padding(.horizontal, 12).frame(maxWidth: 260, minHeight: 30)
    }.buttonStyle(AssistantGhostStyle(pill: true))
  }

  private func transcript(_ messages: [BoardConversation.Message]) -> some View {
    GeometryReader { viewport in
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 19) {
            ForEach(messages) { message in
              if message.user {
                Text(message.text).font(.system(size: 13.5)).lineSpacing(2.5).textSelection(.enabled)
                  .padding(.horizontal, 12).padding(.vertical, 9)
                  .foregroundStyle(AtlasPalette.blueInk)
                  .background(AtlasPalette.paperHeader, in: RoundedRectangle(cornerRadius: 13))
                  .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(AtlasPalette.line.opacity(0.30)) }
                  .frame(maxWidth: (width - 32) * 0.84, alignment: .trailing)
                  .frame(maxWidth: .infinity, alignment: .trailing)
              } else {
                VStack(alignment: .leading, spacing: 10) {
                  HStack(spacing: 6) {
                    TaskCompanion(pose: .calm, size: 22).accessibilityHidden(true)
                    Text(L.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(AtlasPalette.blueInk)
                    Spacer(minLength: 4)
                    Text(message.createdAt, style: .time).font(.caption2).foregroundStyle(AtlasPalette.umber)
                    if message.modelTurn { PupuUsageBadge(message: message, thread: thread) }
                  }
                  if !message.steps.isEmpty {
                    PupuToolSteps(steps: message.steps, running: thread.running && message.id == messages.last?.id) { canvas, id in
                      session.perform {
                        if let canvas, canvas != store.canvasID { try session.switchCanvas(canvas, jump: .entry(id)) }
                        else { session.area = .overview; session.assistantDestination = id }
                      }
                    }
                  }
                  if !message.text.isEmpty {
                    AssistantReply(message: message, streaming: thread.running && message.id == messages.last?.id,
                      locate: { id in session.area = .overview; session.assistantDestination = id },
                      paste: { thread.paste(message, session: session, store: store) })
                  }
                  if message.localExport { PupuExportCard(session: session, store: store) }
                  if let format = message.shareFormat { PupuShareCard(session: session, format: format) }
                  if message.preparing {
                    HStack(spacing: 6) {
                      ProgressView().controlSize(.small)
                      Text(L.generating).font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(AtlasPalette.paperHeader.opacity(0.8), in: Capsule(style: .circular))
                  }
                  if let proposal = message.proposal {
                    AssistantProposal(preview: proposal, toggle: { i in
                      guard let index = thread.messages.firstIndex(where: { $0.id == message.id }), !thread.messages[index].applied else { return }
                      if thread.messages[index].proposal?.selected.contains(i) == true { thread.messages[index].proposal?.selected.remove(i) }
                      else { thread.messages[index].proposal?.selected.insert(i) }
                      session.perform { try thread.flush() }
                    }, apply: { thread.apply(session: session, store: store, messageID: message.id) })
                      .disabled(message.applied)
                    if message.applied { Label(L.applied(message.appliedCount), systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(AtlasPalette.sage) }
                  }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                  .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 12))
                  .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(AtlasPalette.line.opacity(0.42)) }
                  .shadow(color: AtlasPalette.shadowInk.opacity(0.06), radius: 3, y: 1)
              }
            }
            if thread.running && messages.last?.text.isEmpty == true && messages.last?.preparing == false && messages.last?.steps.isEmpty == true {
              Label(L.thinking, systemImage: "ellipsis.bubble").font(.callout).foregroundStyle(AtlasPalette.umber)
            }
            if !thread.error.isEmpty {
              errorBanner
            }
            Color.clear.frame(height: 1).id("bottom")
          }.padding(.horizontal, 14).padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading)
            .background {
              GeometryReader { geometry in
                Color.clear.preference(key: TranscriptFrame.self, value: geometry.frame(in: .named("assistant.transcript")))
              }
            }
        }
        .coordinateSpace(name: "assistant.transcript")
        .onPreferenceChange(TranscriptFrame.self) { frame in
          guard frame.height > 0 else { return }
          let nearBottom = frame.maxY <= viewport.size.height + 40
          let old = previousContentFrame
          previousContentFrame = frame
          // A reflow (for example, replacing a streaming placeholder) isn't a user scroll.
          if let old, old.height == frame.height, frame.minY > old.minY + 0.5 && !nearBottom {
            followsBottom = false
          }
          if nearBottom { followsBottom = true }
          if followsBottom && old?.height != frame.height { proxy.scrollTo("bottom", anchor: .bottom) }
        }
        .onChange(of: messages.last(where: { $0.user })?.id) {
          followsBottom = true
          proxy.scrollTo("bottom", anchor: .bottom)
        }
        .onChange(of: !thread.error.isEmpty || messages.last?.proposal != nil) { _, hasActions in
          if hasActions && followsBottom { proxy.scrollTo("bottom", anchor: .bottom) }
        }
        .onAppear { previousContentFrame = nil; followsBottom = true }
      }
    }
  }

  private struct TranscriptFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
  }

  private var historyList: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(L.history).font(AtlasTypeface.reading.font(17)).foregroundStyle(AtlasPalette.blueInk)
      if thread.history.isEmpty {
        Text(L.emptyHistory).font(.callout).foregroundStyle(AtlasPalette.umber)
      } else {
        ScrollView {
          VStack(spacing: 3) {
            ForEach(thread.history) { record in
              HStack(spacing: 4) {
                Button {
                  thread.select(record.id)
                  showingHistory = false
                } label: {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(record.title).lineLimit(1).font(.callout.weight(.medium))
                    HStack {
                      Text(L.messageCount(record.messageCount))
                      Text(L.relativeTime(record.updatedAt))
                    }.font(.caption2).foregroundStyle(AtlasPalette.umber)
                  }.padding(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(AssistantGhostStyle())
                  .accessibilityAddTraits(record.id == thread.activeID ? .isSelected : [])
                icon("trash", L.deleteThread(record.title)) { thread.delete(record.id) }
              }.padding(.horizontal, 4)
                .background(record.id == thread.activeID ? AtlasPalette.gold.opacity(0.16) : .clear,
                  in: RoundedRectangle(cornerRadius: 7))
            }
          }
        }.frame(height: min(CGFloat(thread.history.count) * 48, 300))
      }
    }.padding(14).frame(width: 280, alignment: .leading).background(AtlasPalette.paper)
  }

  private var errorBanner: some View {
    let card = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return HStack(alignment: .top, spacing: 9) {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AtlasPalette.terracotta)
      VStack(alignment: .leading, spacing: 9) {
        Text(thread.error).font(.callout).textSelection(.enabled)
        if session.profile == nil {
          Button(L.configure + "…") { session.openSettings(.models) }
            .buttonStyle(PaperButton(primary: true, compact: true))
            .accessibilityIdentifier("pupu.error.openModels")
        } else if !thread.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          Button(AtlasL10n.Canvas.重试) { thread.send(session: session, store: store) }
            .buttonStyle(PaperButton(compact: true)).disabled(thread.running)
        }
      }
      Spacer(minLength: 0)
      icon("xmark", AtlasL10n.Canvas.关闭) { thread.error = "" }
    }
    .padding(12)
    .background(AtlasPalette.paper, in: card)
    .overlay(card.strokeBorder(AtlasPalette.terracotta.opacity(0.38), lineWidth: 1))
  }

  private var composer: some View {
    let prompt = L.placeholder
    let canSend = !thread.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    return VStack(alignment: .leading, spacing: 10) {
      // Measure with the native editor’s font and available line width.
      Text(verbatim: thread.draft + "\u{200B}").font(.system(size: 14)).lineLimit(2...8)
        .fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true)
        .frame(minHeight: 38, maxHeight: 130)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
          Composer(value: thread.draft, focusRequest: focusRequest, blur: { focused = false },
            sidebarPrompt: prompt, onFocus: { focused = true }, changed: { thread.draft = $0 },
            send: { thread.send(session: session, store: store) })
        }
      HStack(spacing: 6) {
        if let selection {
          Button { session.assistantUnpinned = true } label: {
            HStack(spacing: 5) {
              Image(systemName: selection.symbol)
              Text(selection.title).lineLimit(1).truncationMode(.tail)
              Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14)
            }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).frame(height: 22)
          }.buttonStyle(AssistantGhostStyle(pill: true)).accessibilityLabel(selection.title + " · " + L.unpin)
            .help(selection.summary + "\n" + L.unpin)
            .frame(maxWidth: width * 0.36, alignment: .leading)
        } else {
          HStack(spacing: 4) {
            Image(systemName: "rectangle.3.group").font(.system(size: 9.5))
            Text(L.wholeBoard)
          }
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(AtlasPalette.umber)
          .padding(.horizontal, 8).frame(height: 24)
          .background(AtlasPalette.paperHeader.opacity(0.7), in: Capsule(style: .circular))
          .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }
        Button { session.openSettings(.models) } label: {
          HStack(spacing: 5) {
            Circle().fill(session.profile == nil ? AtlasPalette.umber : AtlasPalette.sage).frame(width: 5, height: 5)
            Text(modelLabel).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
          }.font(.system(size: 10.5, weight: .medium)).padding(.horizontal, 7).frame(height: 24)
        }.buttonStyle(AssistantGhostStyle(pill: true)).help(AtlasL10n.Center.models + " · " + modelLabel)
          .accessibilityLabel(AtlasL10n.Center.models + " · " + modelLabel)
        Spacer(minLength: 0)
        Button {
          if thread.running { thread.stop() } else { thread.send(session: session, store: store) }
        } label: {
          Image(systemName: thread.running ? "stop.fill" : "arrow.up")
            .font(.system(size: thread.running ? 11 : 15, weight: .semibold))
            .foregroundStyle(thread.running || canSend ? AtlasPalette.cream : AtlasPalette.railInk)
            .frame(width: 28, height: 28)
            .background(thread.running ? AtlasPalette.terracotta : canSend ? AtlasPalette.blueInk : AtlasPalette.cardLine.opacity(0.72), in: Circle())
        }.buttonStyle(.plain).disabled(!canSend && !thread.running)
          .help(thread.running ? L.stop : L.sendHint).accessibilityLabel(thread.running ? L.stop : L.send)
      }.frame(height: 28)
    }.padding(12)
      .background(shape.fill(LinearGradient(colors: [AtlasPalette.paper, AtlasPalette.barFill],
        startPoint: .topLeading, endPoint: .bottomTrailing)))
      .overlay { shape.strokeBorder(focused ? AtlasPalette.gold : AtlasPalette.line.opacity(0.70), lineWidth: 1) }
      .shadow(color: AtlasPalette.umber.opacity(0.08), radius: 2, y: 1)
      .shadow(color: AtlasPalette.shadowInk.opacity(0.06), radius: 7, y: 3)
  }

  private var modelLabel: String {
    guard let profile = session.profile else { return L.configure }
    if profile.isCodexCLI { return L.cliModel(profile.model) }
    return profile.usesAPIKey ? L.apiModel(profile.model) : L.subscriptionModel(profile.model)
  }

  private func icon(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 26, height: 26) }
      .buttonStyle(AssistantGhostStyle()).accessibilityLabel(title).help(title)
  }
}

struct AssistantSelection {
  typealias L = AtlasL10n.Collaborator
  let title, summary, symbol: String

  init?(_ scope: CollaboratorContext) {
    if scope.selected.count > 1 {
      title = L.multiple(scope.selected.count)
      let selected = Set(scope.selected)
      summary = scope.cards.filter { selected.contains($0.id) }.map { BoardConversation.Source($0).title }.joined(separator: " · ")
      symbol = "rectangle.stack"
    } else if let id = scope.selected.first, let card = scope.cards.first(where: { $0.id == id }) {
      title = L.card(BoardConversation.Source(card).title)
      summary = String((card.body.isEmpty ? card.title : card.body).prefix(240))
      symbol = "rectangle.on.rectangle"
    } else if let id = scope.group, let name = scope.groups[id] {
      title = L.groupChip(name)
      summary = L.group(name, scope.cards.filter { $0.group == id }.count)
      symbol = "square.grid.2x2"
    } else { return nil }
  }
}

private struct SidebarResizeHandle: NSViewRepresentable {
  let width: CGFloat
  let resized: (CGFloat) -> Void

  func makeNSView(context: Context) -> Handle {
    let handle = Handle()
    handle.setAccessibilityLabel(AtlasL10n.Collaborator.resize)
    handle.identifier = .init("assistant.resize")
    return handle
  }

  func updateNSView(_ handle: Handle, context: Context) {
    handle.width = width
    handle.resized = resized
  }

  final class Handle: NSView {
    var width: CGFloat = 360
    var resized: ((CGFloat) -> Void)?
    private var initial: (x: CGFloat, width: CGFloat)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) { initial = (event.locationInWindow.x, width) }
    override func mouseDragged(with event: NSEvent) {
      guard let initial else { return }
      resized?(min(480, max(310, initial.width + initial.x - event.locationInWindow.x)))
    }
    override func mouseUp(with event: NSEvent) { initial = nil }
  }
}

private struct PupuToolSteps: View {
  typealias L = AtlasL10n.Collaborator
  let steps: [PupuStep]
  let running: Bool
  let locate: (String?, String) -> Void
  @ViewState private var expanded = false

  private func title(_ step: PupuStep) -> String {
    if let count = step.annotations { return L.annotations(count.marks, count.stickers) }
    if let document = step.document {
      let passage: String
      if let pages = document.pages {
        passage = pages.lowerBound == pages.upperBound ? L.documentPage(document.title, pages.lowerBound)
          : L.documentPages(document.title, pages.lowerBound, pages.upperBound)
      } else { passage = L.readDocument(document.title) }
      if step.failed { return passage }
      return step.complete ? L.didRead(passage) : L.reading(passage)
    }
    return switch step.name {
    case "list_documents": L.listDocuments
    case "read_document_pages": L.readDocumentText
    case "read_cards": L.readCards
    case "search_workspace": L.searchMaterials
    case "list_marks_and_sketches": L.readMarks
    case "list_canvases": L.listBoards
    case "read_canvas_outline": L.readOutline
    case "propose_board_edits": L.previewEdits
    default: L.toolFailed
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Button { expanded.toggle() } label: {
        HStack(spacing: 5) {
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
          if running, let last = steps.last, !last.complete {
            Text([title(last), last.cards.values.sorted().first ?? last.query].compactMap { $0 }.joined(separator: " · "))
          } else { Text(L.toolSteps(steps.count)) }
        }.lineLimit(1)
      }.buttonStyle(.plain)
      if expanded {
        ForEach(steps) { step in
          VStack(alignment: .leading, spacing: 3) {
            Label([title(step), step.query].compactMap { $0 }.joined(separator: " · "),
              systemImage: step.failed ? "exclamationmark.circle" : step.complete ? "checkmark" : "ellipsis")
            ForEach(step.cards.keys.sorted(), id: \.self) { id in
              Button { locate(step.canvasID, id) } label: {
                Text(step.cards[id] ?? id).lineLimit(1).padding(.horizontal, 8).frame(minHeight: 22)
              }.buttonStyle(AssistantGhostStyle(pill: true))
            }
          }
        }
      }
    }.font(.caption).foregroundStyle(AtlasPalette.umber)
      .padding(.horizontal, 8).padding(.vertical, 5)
      .background(AtlasPalette.paperHeader.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
  }
}

private struct PupuUsageBadge: View {
  typealias L = AtlasL10n.Collaborator
  let message: BoardConversation.Message
  @ObservedObject var thread: BoardConversation
  @ViewState private var expanded = false

  var body: some View {
    Button(message.cachePercent.map(L.cacheHit) ?? L.usage) { expanded.toggle() }
      .buttonStyle(.plain).font(.caption2).foregroundStyle(AtlasPalette.umber)
      .padding(.horizontal, 6).padding(.vertical, 3).background(AtlasPalette.paperHeader, in: Capsule(style: .circular))
      .help(L.usage)
      .popover(isPresented: $expanded) {
        let turn = BoardConversation.UsageSummary([message])
        let session = BoardConversation.UsageSummary(thread.messages)
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
          GridRow { Text(L.usage); Text(L.turn); Text(L.session) }.fontWeight(.semibold)
          row(L.inputTokens, turn.input, session.input)
          row(L.cachedTokens, turn.cached, session.cached)
          row(L.outputTokens, turn.output, session.output)
          row(L.toolCalls, turn.calls, session.calls)
        }.font(.caption).monospacedDigit().padding(12)
      }
  }

  @ViewBuilder private func row(_ title: String, _ turn: Int?, _ session: Int?) -> some View {
    if turn != nil || session != nil {
      GridRow {
        Text(title)
        Text(turn.map(String.init) ?? "—")
        Text(session.map(String.init) ?? "—")
      }
    }
  }
}
