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
    var steps = [PupuStep]()
    var usage = [RunUsage]()
    @MainActor mutating func receive(_ event: PupuEvent) {
      switch event {
      case .text(let output):
        let parsed = BoardConversation.response(output, streaming: true)
        text = parsed.text
        preparing = parsed.json != nil
      case .step(let step):
        if let i = steps.firstIndex(where: { $0.id == step.id }) { steps[i] = step }
        else { steps.append(step) }
        preparing = false
      case .usage(let sample): usage.append(sample)
      case .checkpoint: break
      }
    }
    var cachePercent: Int? {
      let reported = usage.compactMap { sample -> (Int, Int)? in
        guard let input = sample.input, input > 0, let cached = sample.cachedInput else { return nil }
        return (input, min(input, max(0, cached)))
      }
      let input = reported.reduce(0.0) { $0 + Double($1.0) }
      let cached = reported.reduce(0.0) { $0 + Double($1.1) }
      return cached > 0 ? Int((100 * cached / input).rounded()) : nil
    }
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

  private var transcript = PupuConversation()

  func stop() {
    generation = UUID()
    if running, let last = messages.last {
      if !last.text.isEmpty { transcript.appendReply(last.text) }
      messages[messages.count - 1].preparing = false
    }
    job?.cancel()
    job = nil
    running = false
  }

  func reset() {
    stop()
    transcript = PupuConversation()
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
        if let reply = messages.last {
          transcript.appendLocal(question: question, answer: reply.text.isEmpty ? AtlasL10n.Collaborator.openedExport : reply.text)
        }
        return
      }
      let (profile, key) = try session.assistantProvider(in: store)
      let useSelection = !session.assistantUnpinned && session.area == .overview
      let selected = useSelection ? session.assistantSelectedEntrances : []
      let group = useSelection && selected.isEmpty ? session.assistantGroup : nil
      let runs = session.assistantVisibleRuns
      messages.append(.init(user: true, text: question))
      messages.append(.init(user: false, text: ""))
      let index = messages.count - 1
      draft = ""; error = ""; running = true; preview = nil
      let token = UUID(); generation = token
      job = Task {
        defer { if generation == token { running = false; job = nil } }
        do {
          let snapshot = try await Self.capture(store, selected: selected, group: group, runs: runs)
          try Task.checkCancellation()
          guard generation == token else { return }
          let context = snapshot.context
          messages[index].sources = context.cards.filter { selected.contains($0.id) }.map(Source.init)
          let tools = PupuTools(snapshot: snapshot)
          let result = try await transcript.run(question: question, tools: tools,
            profile: profile, key: key) { [self] event in
              try Task.checkCancellation()
              guard generation == token else { throw CancellationError() }
              if case .checkpoint(let checkpoint) = event { transcript = checkpoint }
              else { messages[index].receive(event) }
          }
          guard token == generation else { return }
          let output = result.answer
          transcript = result.conversation
          let parsed = Self.response(output, streaming: false)
          messages[index].text = parsed.text
          messages[index].preparing = false
          let review = try parsed.json.map(tools.preview) ?? result.proposal
          if let edits = review?.edits, let scope = review?.scope {
            let proposal = Preview(context: scope, edits: edits, selected: Set(edits.indices))
            messages[index].proposal = proposal; preview = proposal
            if messages[index].text.isEmpty { messages[index].text = AtlasL10n.Collaborator.proposalSummary }
          }
          let mentioned = context.cards.filter {
            !selected.contains($0.id) && (output.contains($0.id) || (!$0.title.isEmpty && output.contains("《" + $0.title + "》")))
          }
          messages[index].sources += mentioned.map(Source.init)
        } catch { if token == generation { messages[index].preparing = false; self.error = error.localizedDescription } }
      }
    } catch { self.error = error.localizedDescription }
  }

  private nonisolated static func capture(_ store: AtlasStore, selected: Set<String>, group: String?,
                                          runs: [String: String]) async throws -> PupuSnapshot {
    try store.pupuSnapshot(selected: selected, group: group, displayedRuns: runs)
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
