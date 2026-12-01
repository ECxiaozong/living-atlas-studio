import AtlasCore
import SwiftUI

@MainActor final class BoardConversation: ObservableObject {
  struct Source: Identifiable, Equatable {
    let id, title: String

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
    let editing: Bool
    var text: String
    var sources = [Source]()
  }
  struct Preview {
    let context: CollaboratorContext
    let edits: [CollaboratorEdit]
    var selected: Set<Int>
  }

  @Published var messages = [Message]()
  @Published var draft = ""
  @Published var editing = false
  @Published var preview: Preview?
  @Published var error = ""
  @Published private(set) var running = false
  private var generation = UUID()
  private var job: Task<Void, Never>?

  static let editInstruction = """
    根据最后的用户请求返回 {"operations":[...]}。每项 op 为 update、child、sibling、note、question。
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
    messages = []; draft = ""; preview = nil; error = ""; editing = false
  }

  func send(session: Session, store: AtlasStore) {
    let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !running, !question.isEmpty, session.profile != nil else { return }
    do {
      let context = try session.currentCollaboratorContext(store)
      let json = try JSONEncoder().encode(context)
      var materials: [ProviderMaterial] = messages.filter { !$0.editing && !$0.text.isEmpty }.map {
        $0.user ? .previousQuestion($0.text) : .history($0.text)
      }
      materials.append(.quotation(String(decoding: json, as: UTF8.self)))
      let edit = editing
      let prompt = edit ? Self.editInstruction + "\n" + question : question
      messages.append(.init(user: true, editing: edit, text: question))
      let selected = Set(context.selected)
      if !edit {
        messages.append(.init(user: false, editing: false, text: "",
                              sources: context.cards.filter { selected.contains($0.id) }.map(Source.init)))
      }
      draft = ""; error = ""; running = true
      if edit { preview = nil }
      let token = UUID()
      generation = token
      job = Task {
        defer { if generation == token { running = false; job = nil } }
        do {
          var output = ""
          try await session.streamAssistant(question: prompt, materials: materials, editing: edit, in: store) { delta in
            try Task.checkCancellation()
            guard generation == token else { throw CancellationError() }
            guard output.utf8.count + delta.utf8.count <= 256_000 else { throw AtlasStoreError.invalid(AtlasL10n.Navigation.范围解析结果过长) }
            output += delta
            if !edit { messages[messages.count - 1].text = output }
          }
          if edit && token == generation {
            let edits = try CollaboratorEdit.preview(output, in: context)
            preview = .init(context: context, edits: edits, selected: Set(edits.indices))
          } else if token == generation {
            // Only attach other cards if the answer explicitly refers to their ID or quoted title.
            let mentioned = context.cards.filter {
              !selected.contains($0.id) && (output.contains($0.id) || (!$0.title.isEmpty && output.contains("《" + $0.title + "》")))
            }
            messages[messages.count - 1].sources += mentioned.map(Source.init)
          }
        } catch { if token == generation { self.error = error.localizedDescription } }
      }
    } catch { self.error = error.localizedDescription }
  }

  func apply(session: Session, store: AtlasStore) {
    guard let preview, !preview.selected.isEmpty, session.store === store else { return }
    do {
      let edits = preview.edits.enumerated().compactMap { preview.selected.contains($0.offset) ? $0.element : nil }
      let ids = try store.applyCollaboratorEdits(edits, in: preview.context)
      self.preview = nil
      let notice = AtlasL10n.Collaborator.applied(edits.count)
      messages.append(.init(user: false, editing: true, text: notice))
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
