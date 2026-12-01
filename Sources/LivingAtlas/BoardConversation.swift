import AtlasCore
import SwiftUI

@MainActor final class BoardConversation: ObservableObject {
  struct Source: Identifiable, Equatable {
    let id, title: String

    init(id: String, title: String) { self.id = id; self.title = title }

    init(_ card: CollaboratorContext.Card) {
      id = card.id
      let reading = BoardReadingText(title: card.title, body: card.body)
      let line = reading.title.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
      let name = line.trimmingCharacters(in: .whitespaces)
      if name.isEmpty { title = AtlasL10n.Boards.untitled }
      else if name.last == "，" || name.last == "；" { title = String(name.dropLast()) }
      else { title = name }
    }
  }

  struct Message: Identifiable {
    let id = UUID()
    let user: Bool
    var text: String
    var sources = [Source]()
    var proposal: Preview?
    var applied = false
    var appliedCount = 0
    var localExport = false
    var shareFormat: String?
    var preparing = false
  }
  struct Preview {
    let context: CollaboratorContext
    let edits: [CollaboratorEdit]
    var selected: Set<Int>
  }

  @Published var messages = [Message]()
  @Published var draft = ""
  @Published var preview: Preview?
  @Published var error = ""
  @Published private(set) var running = false
  private var generation = UUID()
  private var job: Task<Void, Never>?

  static let editInstruction = """
    默认用清晰自然的中文 Markdown 回答。用户要求修改、新增、补充、标注、评审或整理画板内容时，先简短说明方案，再在回复末尾用独立的 ```atlas-edits 代码块输出 {"operations":[...]}。每项 op 为 update、child、sibling、note、question。
    target 是上下文中 inScope 为 true 的卡片 id，或选中的分组 id；整张画板可使用分组 id 或不指定 target 新增。
    update 仅对 editable 卡片，可选 title、body、tags。child 和 sibling 需要 title，可提供 body。
    note 需要 body。question 只提供 target 与 body。tags 是 [{"name":"风险","color":"terracotta"}]，
    color 可为 terracotta/sage/ochre/slate/plum。不要提供坐标、删除或执行命令。
    """

  func stop() {
    generation = UUID()
    job?.cancel()
    job = nil
    running = false
  }

  func reset() {
    stop()
    messages = []; draft = ""; preview = nil; error = ""
  }

  func send(session: Session, store: AtlasStore) {
    let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !running, !question.isEmpty else { return }
    do {
      if let action = PupuLocalAction.match(question) {
        messages.append(.init(user: true, text: question))
        draft = ""; error = ""
        switch action {
        case .markdown:
          _ = try BoardMarkdownSpecExporter.render(store: store)
          messages.append(.init(user: false, text: "", localExport: true))
        case .share(let format):
          messages.append(.init(user: false, text: "", shareFormat: format))
        case .open(let name):
          let context = try store.collaboratorContext(cards: [], group: nil)
          let cards = context.cards.filter { $0.title.localizedCaseInsensitiveContains(name) }
          let groups = context.groups.filter { $0.value.localizedCaseInsensitiveContains(name) }
          if cards.count + groups.count == 1 {
            let source = cards.first.map(Source.init) ?? groups.first.map { Source(id: $0.key, title: $0.value) }!
            session.area = .overview; session.assistantDestination = source.id
            messages.append(.init(user: false, text: AtlasL10n.Collaborator.located, sources: [source]))
          } else {
            messages.append(.init(user: false, text: AtlasL10n.Collaborator.notLocated))
          }
        }
        return
      }
      guard session.profile != nil else { error = AtlasL10n.Navigation.请先设置模型; return }
      let context = try session.currentCollaboratorContext(store)
      let json = try JSONEncoder().encode(context)
      var materials: [ProviderMaterial] = messages.filter { !$0.text.isEmpty }.map {
        $0.user ? .previousQuestion($0.text) : .history($0.text)
      }
      materials.append(.quotation(String(decoding: json, as: UTF8.self)))
      messages.append(.init(user: true, text: question))
      let selected = Set(context.selected)
      messages.append(.init(user: false, text: "",
                            sources: context.cards.filter { selected.contains($0.id) }.map(Source.init)))
      let index = messages.count - 1
      draft = ""; error = ""; running = true; preview = nil
      let token = UUID(); generation = token
      job = Task {
        defer { if generation == token { running = false; job = nil } }
        do {
          var output = ""
          try await session.streamAssistant(question: Self.editInstruction + "\n" + question, materials: materials, editing: false, in: store) { delta in
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            guard output.utf8.count + delta.utf8.count <= 256_000 else { throw AtlasStoreError.invalid(AtlasL10n.Navigation.范围解析结果过长) }
            output += delta
            let parsed = Self.response(output, streaming: true)
            messages[index].text = parsed.text
            messages[index].preparing = parsed.json != nil
          }
          guard token == generation else { return }
          let parsed = Self.response(output, streaming: false)
          messages[index].text = parsed.text
          messages[index].preparing = false
          if let json = parsed.json {
            let edits = try CollaboratorEdit.preview(json, in: context)
            let proposal = Preview(context: context, edits: edits, selected: Set(edits.indices))
            messages[index].proposal = proposal; preview = proposal
            if messages[index].text.isEmpty { messages[index].text = AtlasL10n.Collaborator.proposalSummary }
          }
          let mentioned = context.cards.filter {
            !selected.contains($0.id) && (output.contains($0.id) || (!$0.title.isEmpty && output.contains("《" + $0.title + "》")))
          }
          messages[index].sources += mentioned.map(Source.init)
        } catch { if token == generation { self.error = error.localizedDescription } }
      }
    } catch { self.error = error.localizedDescription }
  }

  static func response(_ output: String, streaming: Bool) -> (text: String, json: String?) {
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("{") { return ("", trimmed) }
    for marker in ["```atlas-edits", "```json"] {
      if let start = output.range(of: marker) {
        let rest = output[start.upperBound...]
        if marker == "```json" {
          let candidate = rest.trimmingCharacters(in: .whitespacesAndNewlines)
          let compact = candidate.filter { !$0.isWhitespace }
          guard output[..<start.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                compact.hasPrefix("{\"operations\"") else { continue }
        }
        let end = rest.range(of: "```")
        let json = String(rest[..<(end?.lowerBound ?? rest.endIndex)]).trimmingCharacters(in: .whitespacesAndNewlines)
        let before = String(output[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (before, json)
      }
    }
    // Hold partial opening fences until their language is known.
    if streaming, let start = output.range(of: "```", options: .backwards),
       !output[start.upperBound...].contains("\n"),
       "atlas-edits".hasPrefix(String(output[start.upperBound...])) {
      return (String(output[..<start.lowerBound]), nil)
    }
    return (output, nil)
  }

  func apply(session: Session, store: AtlasStore, messageID: UUID? = nil) {
    let index = messageID.flatMap { id in messages.firstIndex { $0.id == id } }
    guard let preview = index.flatMap({ messages[$0].proposal }) ?? preview, !preview.selected.isEmpty, session.store === store else { return }
    do {
      let edits = preview.edits.enumerated().compactMap { preview.selected.contains($0.offset) ? $0.element : nil }
      let ids = try store.applyCollaboratorEdits(edits, in: preview.context)
      self.preview = nil
      if let index { messages[index].applied = true; messages[index].appliedCount = edits.count }
      let notice = AtlasL10n.Collaborator.applied(edits.count)
      if index == nil { messages.append(.init(user: false, text: notice)) }
      announce(session, store, ids, origin: preview.context.selected.first, notice: notice)
    } catch { self.error = error.localizedDescription }
  }

  func paste(_ message: Message, session: Session, store: AtlasStore) {
    guard session.store === store, !message.text.isEmpty else { return }
    do {
      let scope = try session.currentCollaboratorContext(store)
      let title = String((message.text.split(separator: "\n").first.map(String.init) ?? message.text)
        .trimmingCharacters(in: CharacterSet(charactersIn: "#* ")).prefix(80))
      let target = scope.selected.first ?? scope.group
      let edit = CollaboratorEdit(op: .child, target: target, title: title.isEmpty ? AtlasL10n.Collaborator.chat : title,
                                  body: message.text)
      let ids = try store.applyCollaboratorEdits([edit], in: scope)
      announce(session, store, ids, origin: target, notice: AtlasL10n.Collaborator.pasted)
    } catch { self.error = error.localizedDescription }
  }

  private func announce(_ session: Session, _ store: AtlasStore, _ ids: [String], origin: String?, notice: String) {
    error = ""
    session.area = .overview
    session.assistantArrival = .init(canvas: store.canvasID, origin: origin, changed: ids, notice: notice)
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
  }
}

extension Session {
  func currentCollaboratorContext(_ store: AtlasStore) throws -> CollaboratorContext {
    let useSelection = !assistantUnpinned && area == .overview
    let ids = useSelection ? assistantSelectedEntrances : []
    return try store.collaboratorContext(cards: ids, group: useSelection && ids.isEmpty ? assistantGroup : nil,
                                         displayedRuns: assistantVisibleRuns)
  }
}
