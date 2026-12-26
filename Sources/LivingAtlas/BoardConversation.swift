import AtlasCore
import SwiftUI

@MainActor final class BoardConversation: ObservableObject {
  struct Source: Codable, Identifiable, Equatable {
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

  struct UsageSummary {
    let input, cached, output: Int?
    let calls: Int

    init(_ messages: [Message]) {
      let samples = messages.flatMap(\.usage)
      func total(_ field: KeyPath<RunUsage, Int?>) -> Int? {
        let counts = samples.compactMap { $0[keyPath: field] }.filter { $0 >= 0 }
        guard !counts.isEmpty else { return nil }
        var sum = 0
        for count in counts {
          let addition = sum.addingReportingOverflow(count)
          guard !addition.overflow else { return nil }
          sum = addition.partialValue
        }
        return sum
      }
      input = total(\.input)
      cached = total(\.cachedInput)
      output = total(\.output)
      calls = messages.reduce(0) { $0 + $1.steps.count }
    }
  }

  struct Message: Codable, Identifiable {
    private(set) var id = UUID()
    private(set) var createdAt = Date.now
    let user: Bool
    var text: String
    var modelTurn = false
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
      return input > 0 ? Int((100 * cached / input).rounded()) : nil
    }
  }
  struct Preview: Codable {
    let context: CollaboratorContext
    let edits: [CollaboratorEdit]
    var selected: Set<Int>
  }

  @Published var messages = [Message]() {
    didSet { dirty = true }
  }
  @Published private(set) var history = [PupuThreadSummary]()
  @Published private(set) var activeID = UUID()
  private let store: AtlasStore?
  private var dirty = false
  private var receivedCheckpoint = false
  private var pendingSave: Task<Void, Never>?

  init(store: AtlasStore? = nil) {
    self.store = store
    do {
      history = try store?.pupuThreads() ?? []
      if let first = history.first { restore(try store?.pupuThread(first.id, messages: Message.self)) }
    } catch { self.error = error.localizedDescription }
  }

  func reloadFromAgent() throws {
    guard let store else { return }
    history = try store.pupuThreads()
    guard !running, !dirty, draft.isEmpty, let first = history.first else { return }
    restore(try store.pupuThread(first.id, messages: Message.self))
  }

  private func restore(_ record: PupuThreadRecord<Message>?) {
    activeID = record?.id ?? UUID()
    transcript = record?.conversation ?? PupuConversation()
    messages = record?.messages ?? []
    preview = messages.last.flatMap { $0.applied ? nil : $0.proposal }
    draft = ""
    error = ""
    dirty = false
  }

  // A running tool loop publishes complete request boundaries. Keep those boundaries
  // intact and attach only the visible partial reply when taking a recovery snapshot.
  private func interruptedTranscript() -> PupuConversation {
    var snapshot = transcript
    if !receivedCheckpoint, let question = messages.last(where: { $0.user }) {
      snapshot.appendQuestion(question.text)
    }
    if let reply = messages.last, !reply.user, !reply.text.isEmpty { snapshot.appendReply(reply.text) }
    return snapshot
  }

  func flush() throws {
    pendingSave?.cancel()
    pendingSave = nil
    guard dirty, let store, !messages.isEmpty else { return }
    var display = messages
    display[display.count - 1].preparing = false
    let record = PupuThreadRecord(id: activeID, question: messages.first(where: { $0.user })?.text ?? AtlasL10n.Collaborator.chat,
      messages: display, conversation: running ? interruptedTranscript() : transcript)
    history = try store.savePupuThread(record)
    dirty = false
  }

  @discardableResult private func save() -> Bool {
    do { try flush(); return true }
    catch { self.error = error.localizedDescription; return false }
  }

  private func scheduleSave() {
    guard store != nil, pendingSave == nil else { return }
    pendingSave = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(1)) } catch { return }
      self?.save()
    }
  }

  func select(_ id: UUID) {
    guard id != activeID, let store else { return }
    guard stop() else { return }
    do {
      guard let record = try store.pupuThread(id, messages: Message.self) else { return }
      history = try store.selectPupuThread(id)
      restore(record)
    } catch { self.error = error.localizedDescription }
  }

  func delete(_ id: UUID) {
    guard let store else { return }
    if id == activeID { stop() }
    do {
      history = try store.deletePupuThread(id)
      if id == activeID {
        restore(try history.first.flatMap { try store.pupuThread($0.id, messages: Message.self) })
      }
    } catch { self.error = error.localizedDescription }
  }

  @Published var draft = ""
  @Published var preview: Preview?
  @Published var error = ""
  @Published private(set) var running = false
  private var generation = UUID()
  private var job: Task<Void, Never>?

  private(set) var transcript = PupuConversation()

  func receive(_ event: PupuEvent, at index: Int) {
    if case .checkpoint(let checkpoint) = event {
      transcript = checkpoint
      receivedCheckpoint = true
      dirty = true
    } else { messages[index].receive(event) }
    scheduleSave()
  }

  @discardableResult func stop() -> Bool {
    generation = UUID()
    if running {
      transcript = interruptedTranscript()
      messages[messages.count - 1].preparing = false
    }
    job?.cancel()
    job = nil
    running = false
    return save()
  }

  func reset() {
    guard stop() else { return }
    restore(nil)
  }

  func send(session: Session, store: AtlasStore) {
    let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !running, !question.isEmpty else { return }
    do {
      if let action = PupuLocalAction.match(question) {
        defer { save() }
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
      messages.append(.init(user: false, text: "", modelTurn: true))
      let index = messages.count - 1
      draft = ""; error = ""; running = true; preview = nil
      receivedCheckpoint = false
      save()
      let token = UUID(); generation = token
      job = Task {
        var transcriptNeedsPartialReply = true
        defer { if generation == token { running = false; job = nil; dirty = true; save() } }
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
              receive(event, at: index)
          }
          guard token == generation else { return }
          let output = result.answer
          transcript = result.conversation
          transcriptNeedsPartialReply = false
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
        } catch {
          if token == generation {
            if transcriptNeedsPartialReply { transcript = interruptedTranscript() }
            messages[index].preparing = false
            self.error = error.localizedDescription
          }
        }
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
      save()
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
