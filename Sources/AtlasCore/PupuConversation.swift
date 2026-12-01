import AtlasIPC
import Foundation

enum PupuCompatibility: Error {
  case unsupported
  static func mentionsTools(_ detail: String) -> Bool {
    let normalized = detail.lowercased()
    return ["tools", "tool_choice", "function calling", "stream_options"].contains(where: normalized.contains)
  }
}

public struct PupuStep: Codable, Identifiable, Sendable {
  public struct Annotations: Codable, Sendable {
    public let marks, stickers: Int
  }

  public let id: String
  public let name: String
  public var query: String?
  public var cards = [String: String]()
  public var canvasID: String?
  public var annotations: Annotations?
  public var document: PupuDocumentStep?
  public var complete = false
  public var failed = false
}

public enum PupuEvent: Sendable {
  case text(String)
  case step(PupuStep)
  case usage(RunUsage)
  case checkpoint(PupuConversation)
}

public struct PupuConversation: Codable, Sendable {
  private var outline: PupuOutline?
  private var history = [PupuItem]()
  private var profile: ProviderProfile?
  private var native = true
  public init() {}

  public mutating func appendQuestion(_ question: String) { history.append(.user(question)) }

  public mutating func appendLocal(question: String, answer: String) {
    history.append(.user(question))
    appendReply(answer)
  }

  public mutating func appendReply(_ answer: String) {
    history.append(.assistant(answer, [], reasoning: "", responses: nil, provider: nil))
  }

  public struct Turn: Sendable {
    public let conversation: PupuConversation
    public let answer: String
    public let proposal: PupuTools.Result?
  }

  /// Publish only complete exchanges before a send. Cancellation retains every request already
  /// sent, without appending a tool_call that has no corresponding results.
  public func run(question: String, tools: PupuTools, profile: ProviderProfile, key: String?,
                  event: @escaping (PupuEvent) async throws -> Void) async throws -> Turn {
    try await run(question: question, tools: tools, profile: profile, event: event) { body, stream, usage, text in
      try await profile.send(body: body, key: key, agent: stream, onUsage: usage, onText: text)
    }
  }

  typealias Transport = (Data, PupuStream, (RunUsage) throws -> Void, (String) async throws -> Void) async throws -> Void
  func run(question: String, tools: PupuTools, profile: ProviderProfile,
           event: @escaping (PupuEvent) async throws -> Void, send: Transport) async throws -> Turn {
    var next = self
    if next.profile != profile { next.native = !profile.isCodexCLI }
    next.profile = profile
    let snapshot = tools.snapshot
    if let previous = next.outline {
      if let delta = snapshot.outline.delta(from: previous) { next.history.append(.user(delta)) }
    } else { next.history.insert(.user(snapshot.outline.markdown), at: 0) }
    next.outline = snapshot.outline
    if let focus = try snapshot.focus() { next.history.append(.user(focus)) }
    else { next.history.append(.user("[当前范围] 整张画板")) }
    next.history.append(.user(question))

    var seen = Set<String>(), iterations = 0, final = false
    var proposal: PupuTools.Result?
    while true {
      try Task.checkCancellation()
      let body = try PupuProtocol.body(profile: profile, items: next.history, native: next.native, final: final)
      try await event(.checkpoint(next))
      let stream = PupuStream()
      var answer = "", usage: RunUsage?
      do {
        try await send(body, stream, { usage = $0 }) { delta in
          try Task.checkCancellation()
          guard answer.utf8.count + delta.utf8.count <= 256_000 else { throw ServiceError.outputBudget }
          answer += delta
          try await event(.text(answer))
        }
      } catch {
        let unsupported = error is PupuCompatibility ||
          (error as? PlanError)?.rejectsTools == true
        guard next.native, unsupported, answer.isEmpty else { throw error }
        next.native = false
        continue
      }
      try Task.checkCancellation()
      if let usage { try await event(.usage(usage)) }
      var calls = try stream.calls()
      if !next.native {
        struct TextCall: Decodable { let tool: String; let arguments: [String: AgentValue] }
        if let call = try? JSONDecoder().decode(TextCall.self, from: Data(answer.utf8)) {
          calls = [try .init(id: "local-\(next.history.count)", name: call.tool, arguments: pupuJSON(call.arguments))]
        }
      }
      next.history.append(.assistant(answer, calls, reasoning: stream.reasoning, responses: stream.responseItems, provider: profile))
      if calls.isEmpty { return Turn(conversation: next, answer: answer, proposal: proposal) }
      guard !final else { throw AtlasStoreError.invalid(CoreL10n.Collaborator.toolLimit) }
      iterations += 1
      for call in calls {
        try Task.checkCancellation()
        let args = try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8)) as? [String: Any]
        let canonical = try args.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        let signature = call.name + "|" + atlasHash(canonical ?? Data(call.arguments.utf8))
        var step = PupuStep(id: "\(iterations)/" + call.id, name: call.name, query: args?["query"] as? String)
        if let ids = args?["ids"] as? [String], (args?["canvas_id"] as? String ?? snapshot.context.canvas) == snapshot.context.canvas {
          let wanted = Set(ids)
          step.cards = Dictionary(uniqueKeysWithValues: snapshot.context.cards.filter { wanted.contains($0.id) }.map { ($0.id, $0.title) })
          step.canvasID = snapshot.context.canvas
        }
        var reading: Result<PupuTools.DocumentRead, Error>?
        if call.name == "read_document_pages", !seen.contains(signature) {
          reading = Result {
            let args = try JSONDecoder().decode(PupuTools.Arguments.self, from: Data(call.arguments.utf8))
            return try tools.prepareDocument(args)
          }
          step.document = try? reading?.get().step
        }
        try await event(.step(step))
        let output: String
        if !seen.insert(signature).inserted {
          output = "Repeated tool request. Use the prior result and finish."
          final = true; step.failed = true
        } else {
          do {
            let result = try reading?.get().read() ?? tools.execute(call.name, arguments: call.arguments)
            output = result.text
            if result.edits != nil { proposal = result }
            step.cards = result.cards; step.canvasID = result.canvasID
            step.annotations = result.annotations
            step.document = result.document
          } catch is CancellationError { throw CancellationError() } catch {
            output = "Tool error: " + error.localizedDescription
            step.failed = true
          }
        }
        step.complete = true
        next.history.append(.result(call, output))
        try await event(.step(step))
      }
      final = final || iterations >= 6
      if final { next.history.append(.user("[工具轮次结束] 请根据已有资料回答，说明尚未核实之处。")) }
      try await event(.text(""))
    }
  }
}
