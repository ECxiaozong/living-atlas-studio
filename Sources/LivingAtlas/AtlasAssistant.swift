import AtlasCore
import SwiftUI

extension Session {
  func assistantContext(in choices: [AtlasStore.OrganizationChoice], referringTo name: String) -> Set<String> {
    if area == .overview { return assistantSelectedEntrances }
    let target: String?
    var version: String?
    switch area {
    case .notes:
      guard let published = assistantNote.version else { return [] }
      target = assistantNote.id; version = published
    case .library: target = shownPDF?.id; version = shownPDF?.versionID
    case .graph where readingPane == .source || (shownPDF != nil && ["文章","文档"].contains(where: name.contains)): target = shownPDF?.id; version = shownPDF?.versionID
    case .graph: target = current?.turnID; version = current?.versionID
    default: target = nil
    }
    return Set(choices.filter { $0.targetID == target && (version == nil || $0.versionID == version) }.map(\.id))
  }
}

/// Only a user-selected entrance is read. This path always stages edits for review,
/// including in an Atlas with a separate automatic organization grant.
@MainActor func assistantOrganizationPreview(store: AtlasStore, choice: AtlasStore.OrganizationChoice,
  displayedRuns: [String: String] = [:], generate: (OrganizationScope) async throws -> OrganizationModelEnvelope) async throws
  -> (detail: String, plan: OrganizationPlan?) {
  let scope = try store.organizationScope(placements: [choice.id], regions: [], allowed: [.rewrite], displayedRuns: displayedRuns)
  guard let article = scope.objects.first, article.version == choice.versionID else {
    throw AtlasStoreError.invalid(AtlasL10n.Organize.材料版本已改变)
  }
  let captured = try await store.organizationScopeWithPDFText(scope)
  let response = try await generate(captured)
  try Task.checkCancellation()
  let detail = ([response.summary] + response.coverage + response.openQuestions.map { AtlasL10n.Organize.待探索($0) }).joined(separator: "\n\n")
  guard !response.edits.isEmpty else { return (detail, nil) }
  let plan = try store.previewOrganization(captured, edits: response.edits, title: response.summary,
    actor: "ai", assessment: response.assessment)
  return (detail, plan)
}

struct AssistantLocalCommands: View {
  typealias Choice = AtlasStore.OrganizationChoice
  @ObservedObject var session: Session
  let store: AtlasStore
  let close: () -> Void
  @FocusState private var inputFocused: Bool
  @ViewState private var phrase = ""
  @ViewState private var intent: AssistantIntent?
  @ViewState private var choices = [Choice]()
  @ViewState private var current = Set<String>()
  @ViewState private var displayedRuns: [String: String] = [:]
  @ViewState private var regionNames: [String: String] = [:]
  @ViewState private var source = ""
  @ViewState private var peer = ""
  @ViewState private var message = ""
  @ViewState private var plan: OrganizationPlan?
  @ViewState private var undoBatch: String?
  @ViewState private var job: Task<Void, Never>?
  @ViewState private var generation = UUID()

  private var sources: [Choice] {
    guard let intent else { return [] }
    return AssistantIntent.matches(intent.object, in: choices, current: current)
  }
  private var peers: [Choice] {
    guard let name = intent?.relativeTo else { return [] }
    return AssistantIntent.matches(name, in: choices, current: current).filter { $0.id != source }
  }
  private func description(of c: Choice) -> String {
    var parts = [c.title.isEmpty ? AtlasL10n.Organize.未命名材料 : c.title]
    if let page = c.physicalPageIndex { parts.append(AtlasL10n.Organize.第页(String(page + 1))) }
    if let version = c.versionOrdinal { parts.append(AtlasL10n.Organize.版本(String(version))) }
    if let region = c.regionID.flatMap({ regionNames[$0] }) { parts.append(region) }
    return parts.joined(separator: " · ")
  }
  private func label(_ c: Choice) -> String {
    let title = description(of: c)
    if choices.contains(where: { $0.id != c.id && description(of: $0) == title }) {
      return title + AtlasL10n.Organize.卡片(String(c.id.suffix(8)))
    }
    return title
  }
  private func choiceMenu(_ title: String, _ options: [Choice], _ binding: Binding<String>) -> some View {
    let currentTitle = options.first(where: { $0.id == binding.wrappedValue }).map(label) ?? AtlasL10n.Organize.请选择
    return HStack(spacing: 10) {
      Text(title)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(AtlasPalette.umber)
        .frame(width: 56, alignment: .leading)
      Menu {
        Button(AtlasL10n.Organize.未选择) { binding.wrappedValue = "" }
        Divider()
        ForEach(options) { option in
          Button(label(option)) { binding.wrappedValue = option.id }
        }
      } label: {
        HStack(spacing: 6) {
          Text(currentTitle)
            .font(AtlasTypeface.reading.font(13))
            .foregroundStyle(binding.wrappedValue.isEmpty ? AtlasPalette.umber : AtlasPalette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(AtlasPalette.umber.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(AtlasMenuButtonStyle(compact: false))
      .accessibilityLabel(title)
    }
  }

  private var exampleChips: [(label: String, prompt: String)] {
    guard let first = choices.first(where: { !$0.title.isEmpty }) else { return [] }
    let title = AtlasL10n.Collaborator.readDocument(first.title)
    var examples = [(AtlasL10n.Organize.打开(title), AtlasL10n.Organize.打开(title))]
    if let other = choices.first(where: { !$0.title.isEmpty && $0.title != first.title }) {
      let move = AtlasL10n.Organize.把移到右侧(title, other.title)
      examples.append((AtlasL10n.Organize.移动材料, move))
    }
    if session.profile != nil { examples.append((AtlasL10n.Organize.整理材料, AtlasL10n.Organize.整理(title))) }
    return examples
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      // Archival recessed command bar with inline primary action
      HStack(spacing: 8) {
        Image(systemName: "sparkles")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(AtlasPalette.gold)
        TextField(AtlasL10n.Organize.告诉噗噗要做什么, text: $phrase)
          .textFieldStyle(.plain)
          .font(AtlasTypeface.reading.font(14))
          .foregroundStyle(AtlasPalette.ink)
          .focused($inputFocused)
          .accessibilityLabel(AtlasL10n.Organize.告诉噗噗要做什么)
          .onSubmit { understand() }
        if job != nil {
          ProgressView().controlSize(.small)
          Button(AtlasL10n.Organize.取消) { cancel(); message = AtlasL10n.Organize.已取消 }
            .buttonStyle(AtlasChipButtonStyle())
        } else {
          Button(AtlasL10n.Organize.继续) { understand() }
            .buttonStyle(PaperButton(primary: intent == nil, compact: true))
            .disabled(phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(AtlasPalette.paperInset.opacity(0.82), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(
            inputFocused ? AtlasPalette.gold.opacity(0.75) : AtlasPalette.line.opacity(0.55),
            lineWidth: inputFocused ? 1.25 : 0.85
          )
      }

      // Structured natural-language confirmation card once intent is parsed
      if let intent {
        VStack(alignment: .leading, spacing: 11) {
          if !sources.isEmpty {
            choiceMenu(AtlasL10n.Organize.选中卡片, sources, $source).disabled(job != nil)
          }
          if intent.action == .move, !peers.isEmpty {
            choiceMenu(AtlasL10n.Organize.目标位置, peers, $peer)
          }
          if intent.action == .organize {
            Text(AtlasL10n.Organize.生成预览时会把所选版本的正文发给当前模型)
              .font(.system(size: 11.5))
              .foregroundStyle(AtlasPalette.umber)
            if session.profile == nil {
              Text(AtlasL10n.Organize.配置模型后可生成整理预览)
                .font(.system(size: 11.5))
                .foregroundStyle(AtlasPalette.terracotta)
            }
          }
          HStack(spacing: 8) {
            Spacer()
            switch intent.action {
            case .open:
              Button(AtlasL10n.Organize.打开所选卡片) { open() }
                .buttonStyle(PaperButton(primary: true, compact: false))
                .disabled(source.isEmpty)
            case .organize:
              Button(AtlasL10n.Organize.生成整理预览) { organize() }
                .buttonStyle(PaperButton(primary: true, compact: false))
                .disabled(source.isEmpty || job != nil || session.profile == nil)
            case .move:
              Button(AtlasL10n.Organize.moveToPosition(intent.position?.label ?? "")) { move() }
                .buttonStyle(PaperButton(primary: true, compact: false))
                .disabled(source.isEmpty || peer.isEmpty || source == peer)
            }
          }
        }
        .padding(13)
        .background(AtlasPalette.paperInset.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.8)
        }
      }

      if !message.isEmpty {
        ScrollView {
          Text(message)
            .font(AtlasTypeface.reading.font(13.5))
            .foregroundStyle(AtlasPalette.ink)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 130)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(AtlasPalette.paperHeader.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.38), lineWidth: 0.75)
        }
      }

      if let undoBatch {
        HStack(spacing: 10) {
          Button(AtlasL10n.Organize.撤销这次移动) {
            perform {
              guard try store.replayMapEdit(redo: false, expectedBatchID: undoBatch) else {
                throw AtlasStoreError.invalid(AtlasL10n.Organize.已有后续画布操作)
              }
              self.undoBatch = nil
              message = AtlasL10n.Organize.已恢复原位置
              NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
            }
          }
          .buttonStyle(PaperButton(compact: true))
          Spacer()
          Button(AtlasL10n.Organize.查看画布结果) {
            session.area = .overview
            close()
          }
          .buttonStyle(PaperButton(primary: true, compact: true))
        }
      }

      if intent == nil, job == nil, message.isEmpty, !exampleChips.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            ForEach(exampleChips, id: \.label) { chip in
              Button(chip.label) {
                phrase = chip.prompt
                inputFocused = true
              }
              .lineLimit(1).help(chip.prompt)
              .buttonStyle(AtlasChipButtonStyle(emphasized: true))
            }
          }
        }
      }
    }
    .padding(8)
    .background(AtlasPalette.paper)
    .foregroundStyle(AtlasPalette.ink)
    .onAppear {
      perform { choices = try store.organizationChoices(displayedRuns: session.area == .overview ? session.assistantVisibleRuns : [:]) }
    }
    .onDisappear { cancel() }
    .onChange(of: phrase) { _, _ in cancel(); intent = nil; message = "" }
    .onChange(of: source) { _, _ in if !peers.contains(where: { $0.id == peer }) { peer = peers.count == 1 ? peers[0].id : "" } }
    .sheet(item: $plan) { p in
      OrganizationDesk.workspace(session, store: store, initialPlanID: p.id) { ref, _ in
        plan = nil; close(); session.ask(reference: ref)
      }
    }
  }

  private func perform(_ work: () throws -> Void) {
    guard session.store === store else { return }
    do { try work() } catch { message = error.localizedDescription }
  }

  private func cancel() { generation = UUID(); job?.cancel(); job = nil }

  private func run(_ status: String, _ work: @escaping @MainActor () async throws -> Void) {
    guard job == nil, session.store === store else { return }
    let token = UUID()
    generation = token
    message = status
    job = Task { @MainActor in
      defer { if token == generation { job = nil } }
      do { try await work() } catch {
        if generation == token, session.store === store { message = error.localizedDescription }
      }
    }
  }

  private func understand() {
    let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, job == nil else { return }
    guard text.utf8.count <= 1600 else { message = AtlasL10n.Organize.请用一句话描述操作; return }
    if let request = AssistantIntent.board(text) {
      session.boardAssistantRequest = .init(name: request.name, sync: request.sync)
      session.area = .overview
      close()
      return
    }
    if let parsed = AssistantIntent.local(text) { perform { try resolve(parsed) }; return }
    guard session.profile != nil else { message = AtlasL10n.Organize.可以离线使用打开整理或把移到下面; return }
    run(AtlasL10n.Organize.正在用当前模型理解这句话) {
      let raw = try await session.interpretRequest(text, instruction: AssistantIntent.instruction)
      try Task.checkCancellation()
      guard session.store === store else { return }
      try resolve(AssistantIntent.decoded(raw, phrase: text))
    }
  }
  private func resolve(_ parsed: AssistantIntent) throws {
    displayedRuns = session.area == .overview ? session.assistantVisibleRuns : [:]
    choices = try store.organizationChoices(displayedRuns: displayedRuns)
    regionNames = Dictionary(uniqueKeysWithValues: try store.organizationRegions().map { ($0.id, $0.title) })
    current = session.assistantContext(in: choices, referringTo: parsed.object)
    intent = parsed
    let missingContext = AssistantIntent.refersToCurrent(parsed.object) && current.isEmpty
    source = sources.count == 1 && !missingContext ? sources[0].id : ""
    peer = peers.count == 1 ? peers[0].id : ""
    message = sources.isEmpty ? AtlasL10n.Organize.画布上找不到(parsed.object) : ""
    if missingContext, !sources.isEmpty { message = AtlasL10n.Organize.请先选择一张画布卡片 }
    if parsed.action == .move, peers.isEmpty { message = AtlasL10n.Organize.请选择另一张画布卡片作为目标位置 }
    if parsed.action == .open, !source.isEmpty { open() }
  }
  private func open() {
    guard session.store === store, sources.contains(where: { $0.id == source }) else { return }
    session.assistantDestination = source
    session.area = .overview
    close()
  }
  private func move() {
    guard let position = intent?.position, let from = sources.first(where: { $0.id == source }),
      let to = peers.first(where: { $0.id == peer }) else { return }
    perform {
      let batch = try store.moveEntrance(from.id, relativeTo: to.id, position: position)
      if let batch { undoBatch = batch }
      message = batch == nil ? AtlasL10n.Organize.卡片已经在这里 : AtlasL10n.Organize.已将移到(from.title, to.title, position.label)
      NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    }
  }
  private func organize() {
    guard let chosen = sources.first(where: { $0.id == source }) else { return }
    run(AtlasL10n.Organize.正在读取所选版本) {
      let result = try await assistantOrganizationPreview(store: store, choice: chosen, displayedRuns: displayedRuns) { scope in
        let response = try await session.organizeArticle(scope)
        try Task.checkCancellation()
        guard session.store === store else { throw CancellationError() }
        return response
      }
      message = result.detail
      plan = result.plan
    }
  }
}
