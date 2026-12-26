import AtlasIPC
import Foundation
import GRDB

extension AtlasAgentService {
  func organizeCommand(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let data = req.params["proposal"]?.fields ?? [:]
    let selected = try (req.params["ids"] ?? data["placements"])?.decoded(Set<String>.self)
    let regions = try store.organizationRegions()
    var allowed = OrganizationAction.allCases
    if !grant.removeEntrance { allowed.removeAll { $0 == .removeEntrance } }
    if !grant.create { allowed.removeAll { $0 == .addEntrance } }
    let shown = try store.readViewState([String:String].self, key: "map.shown-runs") ?? [:]
    if req.method == "organize.inspect" {
      let objects: [OrganizationObject] = try store.canvasDatabase.read { db in
        let ids = try AtlasStore.mapEntries(db).map(\.id)
        if let selected, !selected.isSubset(of: ids) { throw AgentFault.invalid }
        return try ids.filter { selected?.contains($0) ?? true }.compactMap {
          try store.organizationObject(db, $0, displayedRunID: shown[$0])
        }
      }
      return .object(["canvas_id": .string(store.canvasID), "objects": try .encoded(objects),
        "regions": try .encoded(regions), "allowed": try .encoded(allowed)])
    }
    let envelope = data["schema_version"] != nil
    let raw = try (data[envelope ? "operations" : "edits"] ?? .null).decoded([AgentFields].self)
    guard !raw.isEmpty, raw.count <= 64 else { throw AgentFault.invalid }
    let targets = Set(raw.flatMap { [$0["target"]?.text, $0["peer"]?.text].compactMap { $0 } })
    let groups = try data["regions"]?.decoded(Set<String>.self) ?? Set(raw.compactMap { $0["region"]?.text })
    let scope = try store.organizationScope(placements: selected ?? targets, regions: groups, allowed: allowed, displayedRuns: shown)
    let title: String
    let edits: [OrganizationEdit]
    if envelope {
      let plan = try OrganizationModelEnvelope.decode(chatJSON(data), within: scope)
      title = plan.summary
      edits = plan.edits
    } else {
      guard Set(data.keys).isSubset(of: ["title","summary","placements","regions","edits"]) else { throw AgentFault.invalid }
      title = try AtlasStore.canvasTitle(data["title"]?.text ?? data["summary"]?.text ?? CoreL10n.Craft.align)
      edits = try raw.enumerated().map { i, fields in
        guard Set(fields.keys).isSubset(of: ["id","action","target","reason","peer","region","body","relation","x","y","requires"])
        else { throw AgentFault.invalid }
        var edit = fields
        if edit["id"] == nil { edit["id"] = .string("edit-\(i)") }
        if edit["requires"] == nil { edit["requires"] = .list([]) }
        return try AgentValue.object(edit).decoded(OrganizationEdit.self)
      }
    }
    guard edits.allSatisfy({ allowed.contains($0.action) }) else { throw AgentFault.denied }
    let explicit = edits.contains { $0.x != nil || $0.y != nil }
    let resolved = try explicit ? edits : store.layoutOrganizationIntents(edits, within: scope)
    try store.verifyOrganization(scope, resolved)
    var result: AgentFields = ["title": .string(title), "canvas_id": .string(store.canvasID), "edits": try .encoded(resolved)]
    guard req.applying else { return req.response(result) }
    return try mutate(req, store) { db in
      let id = writingID()
      try store.recordOrganization(db, id: id, scope: scope, edits: resolved, title: title, actor: "cli")
      guard try store.applyOrganizationInsideTransaction(db, id) == nil else {
        throw AgentFault("VERSION_CONFLICT", CoreL10n.Errors.批次依据已经变化)
      }
      result["batch_id"] = .string(id)
      return req.response(result)
    }
  }

  func researchCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let page: ResearchPage
    if req.method == "research.record-source" {
      let pasted = try ExternalResearch.pasted(req.required("body"), url: ExternalResearch.address(req.required("url")))
      page = ResearchPage(id: pasted.id, title: try req.required("title"), text: pasted.text, method: pasted.method,
                          captured: pasted.captured, url: pasted.url, query: nil)
    } else {
      let input = try req.required("query-or-url")
      let address = try input.contains("://") ? ExternalResearch.address(input) : nil
      guard req.applying else { return req.response(["query_or_url": .string(input)]) }
      guard try store.readViewState(Bool.self, key: "restore.needs-model-confirmation") != true else { throw AgentFault.denied }
      let profile = try ProviderProfile(address: "https://api.deepseek.com", model: "research")
      guard let key = try Credentials.read(profile), !key.isEmpty else {
        throw AgentFault("MODEL_NOT_CONFIGURED", CoreL10n.Errors.请先在模型设置中保存DeepSeek凭据)
      }
      let log = try store.createResearch()
      let url: URL
      if let address { url = address }
      else {
        let action = try store.beginResearchAttempt(log.id, search: true, input: input)
        let candidates: [ResearchCandidate]
        do { candidates = try waitForModel { try await ExternalResearch.search(input, key: key) } }
        catch {
          _ = try store.finishResearchAttempt(log.id, attempt: action.id, error: "search_failed")
          throw error
        }
        let state = try store.finishResearchAttempt(log.id, attempt: action.id, candidates: candidates)
        guard let candidate = state.candidates.first, !state.cancelled else { throw AgentFault.invalid }
        url = candidate.url
      }
      let action = try store.beginResearchAttempt(log.id, search: false, input: url.absoluteString)
      do { page = try waitForModel { try await ExternalResearch.fetch(url, query: address == nil ? input : nil, key: key) } }
      catch {
        _ = try store.finishResearchAttempt(log.id, attempt: action.id, error: "fetch_failed")
        throw error
      }
      guard try !store.finishResearchAttempt(log.id, attempt: action.id, page: page).cancelled else { throw AgentFault.invalid }
    }
    var result: AgentFields = ["url": .string(page.url.absoluteString), "title": .string(page.title), "source_only": .bool(true)]
    if req.applying {
      let ref = try store.freezeWeb(page, quote: page.text, save: false)
      guard let saved = try store.frozenWeb(reference: ref) else { throw AgentFault.invalid }
      result["reference_id"] = .string(ref)
      result["document_id"] = .string(saved.id)
      result["version_id"] = .string(page.id)
      result["body"] = .string(page.text)
    }
    return req.response(result)
  }

  func pupuCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    if req.method == "pupu.list" {
      let threads: [AgentValue] = try store.pupuThreads().map { thread in
        let record = try store.pupuThread(thread.id, messages: AgentValue.self)
        return .object(["thread_id": .string(thread.id.uuidString), "title": .string(thread.title),
          "message_count": .count(thread.messageCount), "messages": .list(record?.messages ?? [])])
      }
      return .object(["threads": .list(threads), "canvas_id": .string(store.canvasID)])
    }
    var prior: PupuThreadRecord<AgentValue>?
    if let raw = req.params["thread"]?.text {
      guard let id = UUID(uuidString: raw), let record = try store.pupuThread(id, messages: AgentValue.self)
      else { throw AgentFault.invalid }
      prior = record
    }
    let message = try req.required("message"), id = prior?.id ?? UUID()
    let previous = prior?.conversation ?? PupuConversation()
    let answer: String
    var conversation = previous
    if req.params["reply-body"] != nil {
      answer = try req.required("reply-body")
      conversation.appendLocal(question: message, answer: answer)
    } else {
      let profile = try activeModel(store), key = try Credentials.read(profile)
      let tools = try PupuTools(snapshot: store.pupuSnapshot())
      let turn = try waitForModel {
        try await previous.run(question: message, tools: tools, profile: profile, key: key, event: { _ in })
      }
      answer = turn.answer
      conversation = turn.conversation
    }
    // Preserve existing GUI message payloads (including proposals and tool steps) losslessly.
    func bubble(_ text: String, user: Bool) -> AgentValue {
      .object(["id": .string(UUID().uuidString), "createdAt": .number(Date.now.timeIntervalSinceReferenceDate),
        "text": .string(text), "user": .bool(user), "modelTurn": .bool(!user), "sources": .list([]),
        "applied": .bool(false), "appliedCount": .count(0), "localExport": .bool(false),
        "preparing": .bool(false), "steps": .list([]), "usage": .list([])])
    }
    let messages = (prior?.messages ?? []) + [bubble(message, user: true), bubble(answer, user: false)]
    let record = PupuThreadRecord(id: id, question: prior?.summary.title ?? message, messages: messages, conversation: conversation)
    _ = try store.savePupuThread(record, matching: prior?.summary.updatedAt)
    return .object(["thread_id": .string(id.uuidString), "reply": .string(answer), "message_count": .count(messages.count),
      "canvas_id": .string(store.canvasID)])
  }
}
