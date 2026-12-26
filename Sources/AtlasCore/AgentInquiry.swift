import AtlasIPC
import Foundation
import GRDB

// The command transports are synchronous. Run provider I/O off the IPC worker and
// wait only in the requesting connection, without holding a database transaction.
private final class FlowResult<T>: @unchecked Sendable {
  let ready = DispatchSemaphore(value: 0)
  var result: Result<T, Error>?
}

extension AtlasAgentService {
  func waitForModel<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    try recheckFlow?()
    let box = FlowResult<T>()
    let executable = preferences.string(forKey: CodexCLI.pathPreference)
    Task.detached {
      defer { box.ready.signal() }
      do { box.result = .success(try await CodexCLI.$agentExecutable.withValue(executable) { try await work() }) }
      catch { box.result = .failure(error) }
    }
    box.ready.wait()
    try recheckFlow?()
    guard let result = box.result else { throw AgentFault.invalid }
    return try result.get()
  }

  func activeModel(_ store: AtlasStore, codex: Bool = false) throws -> ProviderProfile {
    guard try store.readViewState(Bool.self, key: "restore.needs-model-confirmation") != true else { throw AgentFault.denied }
    let active = try preferences.data(forKey: "modelProfile").map { try JSONDecoder().decode(ProviderProfile.self, from: $0) }
    if codex && active?.isCodexCLI != true {
      return try ProviderProfile(codexModel: waitForModel { try await CodexCLI.inspect() })
    }
    guard let active else { throw AgentFault("MODEL_NOT_CONFIGURED", ServiceError.model.localizedDescription) }
    return active
  }

  func runFlow(_ req: AgentRequest, _ root: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    var canvas = req.params["canvas"]?.text
    if canvas == nil, req.method.hasPrefix("inquiry."),
       let key = (req.params["id"] ?? req.params["turn"] ?? req.params["from"])?.text {
      // A placement identifies its own canvas. For a shared turn prefer the active view.
      canvas = try root.database.read { db in
        try String.fetchOne(db, sql: """
          SELECT view_id FROM placement WHERE view_id <> 'reading' AND (id=? OR turn_id=?)
          ORDER BY id=? DESC,view_id=? DESC,rowid LIMIT 1
          """, arguments: [key,key,key,root.canvasID])
      }
    }
    let store = root.canvas(canvas ?? root.canvasID)
    try store.database.read { try AtlasStore.requireCanvas($0, store.canvasID) }
    if req.params["version"] != nil && !grant.history { throw AgentFault.denied }
    let result: AgentValue
    switch req.method.split(separator: ".").first {
    case "doc": result = try documentCommand(req, store)
    case "inquiry": result = try inquiryCommand(req, store, grant)
    case "chat": result = try chatCommand(req, store)
    case "organize": result = try organizeCommand(req, store, grant)
    case "research": result = try researchCommand(req, store)
    case "pupu": result = try pupuCommand(req, store)
    default: throw AgentFault.invalid
    }
    if grantID != nil && (req.applying || req.method == "pupu.send" || req.params["focus"] == .bool(true)) {
      let focus = req.params["focus"] == .bool(true) ? result.fields?["reference_id"]?.text : nil
      DispatchQueue.main.async { [flowChanged] in
        flowChanged?(store, req.method, focus)
        // mutate() posts its own notification for transactional writes.
        if (req.method.hasPrefix("inquiry.") && focus == nil) || ["doc.import-pdf", "chat.import", "pupu.send"].contains(req.method) {
          NotificationCenter.default.post(name: .atlasAgentCommitted, object: store, userInfo: ["method":req.method])
        }
      }
    }
    return result
  }

  private func inquiryCommand(_ req: AgentRequest, _ store: AtlasStore, _ grant: AtlasAgentGrant) throws -> AgentValue {
    let p = req.params
    let runs = try store.runs()
    let byTurn = Dictionary(grouping: runs, by: \.turnID)
    let entries = try store.canvasDatabase.read(AtlasStore.mapEntries)
    var shown = try store.readViewState([String:String].self, key: "map.shown-runs") ?? [:]
    var locations = [String:(id: String, canvas: String)]()
    for entry in entries where entry.kind == "turn" {
      if locations[entry.target] == nil || entry.id == p["id"]?.text {
        locations[entry.target] = (entry.id,store.canvasID)
      }
    }
    if req.method == "inquiry.list", p["canvas"] == nil {
      let other = try store.database.read { db in
        try Row.fetchAll(db, sql: """
          SELECT turn_id,id,view_id FROM placement WHERE turn_id IS NOT NULL
          AND view_id NOT IN ('reading',?) ORDER BY rowid
          """, arguments: [store.canvasID])
      }
      var visited = Set<String>()
      for row in other {
        let turn: String = row["turn_id"], view: String = row["view_id"]
        guard locations[turn] == nil else { continue }
        locations[turn] = (row["id"],view)
        if visited.insert(view).inserted {
          let pins = try store.canvas(view).readViewState([String:String].self, key: "map.shown-runs") ?? [:]
          shown.merge(pins) { current, _ in current }
        }
      }
    }
    func active(_ turn: String, placement: String? = nil) throws -> AtlasRun {
      let pinned = (placement ?? locations[turn]?.id).flatMap { shown[$0] }
      let rows = byTurn[turn] ?? []
      guard let row = rows.first(where: { $0.id == pinned }) ?? rows.first else { throw AgentFault.invalid }
      return row
    }
    func summary(_ row: AtlasRun) -> AgentFields {
      let place = locations[row.turnID]
      return ["turn_id": .string(row.turnID), "question": .string(row.question), "run_id": .string(row.id),
        "answer_version_id": .optional(row.versionID), "run_status": .string(row.status.rawValue),
        "placement_id": .optional(place?.id), "canvas_id": .optional(place?.canvas)]
    }
    func sources(_ turn: String) throws -> [AgentValue] {
      try store.database.read { db in
        try String.fetchAll(db, sql: """
          SELECT reference_id FROM inquiry_reference WHERE turn_id=? ORDER BY role='actual_trigger' DESC,ordinal
          """, arguments: [turn]).map { try AtlasStore.sourceDetails(db, id: $0) }
      }
    }
    func detail(_ run: AtlasRun) throws -> AgentValue {
      var data = summary(run)
      data["answer"] = .string(run.answer)
      data["retry_of"] = .optional(run.retryOf)
      data["provider"] = .optional(run.provider)
      data["model"] = .optional(run.model)
      data["reason"] = .optional(run.reason)
      if let json = try store.materialManifest(run.id) {
        data["context_manifest"] = try JSONDecoder().decode(AgentValue.self, from: Data(json.utf8))
      }
      return .object(data)
    }
    if req.method == "inquiry.list" {
      var seen = Set<String>(), items = [AgentValue]()
      for run in runs where seen.insert(run.turnID).inserted {
        let row = try active(run.turnID)
        var item = summary(row)
        if p["canvas"] != nil && item["placement_id"] == .null { continue }
        let source = try sources(row.turnID).first
        item["reference_id"] = source?.fields?["reference_id"] ?? .null
        if grant.history { item["source"] = source ?? .null }
        items.append(.object(item))
      }
      return .object(["turns": .list(items)])
    }
    if req.method == "inquiry.get" || req.method == "inquiry.locate-source" {
      let key = try req.required(req.method == "inquiry.get" ? "id" : "turn")
      let turn = try store.database.read { try String.fetchOne($0, sql: "SELECT turn_id FROM placement WHERE id=?", arguments: [key]) } ?? key
      let row = try active(turn, placement: key == turn ? nil : key)
      let refs = try sources(turn)
      if req.method == "inquiry.locate-source" {
        guard var result = refs.first?.fields else { throw AgentFault.invalid }
        result["sources"] = .list(refs)
        result["inquiry_turn_id"] = .string(turn)
        return .object(result)
      }
      var result = try detail(row).fields ?? [:]
      result["runs"] = .list(try runs.filter { $0.turnID == turn }.map(detail))
      result["sources"] = .list(refs)
      return .object(result)
    }
    if req.method == "inquiry.select-version" {
      let turn = try req.required("turn"), version = try req.required("version")
      guard let run = runs.first(where: { $0.turnID == turn && $0.versionID == version }) else { throw AgentFault.invalid }
      let result = req.response(summary(run))
      guard req.applying else { return result }
      try store.selectAgentAnswer(run)
      return result
    }
    let old = try p["turn"]?.text.map { try active($0) }
    if let old, runs.contains(where: { $0.turnID == old.turnID && $0.status.isActive }) { throw AgentFault.invalid }
    let question = try old?.question ?? req.required("question")
    let region = try store.agentRegion(p)
    let from = p["from"]?.text
    let entry = entries.first { $0.id == from } ?? entries.first { $0.target == from }
    var source = InquirySource()
    if let from {
      let target = entry?.target ?? from
      if entry == nil, try store.database.read({ db in
        try String.fetchOne(db, sql: "SELECT id FROM placement WHERE id=?", arguments: [from])
      }) != nil { throw AgentFault.invalid }
      if runs.contains(where: { $0.turnID == target }) {
        guard p["page"] == nil else { throw AgentFault.invalid }
        let parent = try active(target, placement: entry?.id)
        if !grant.history && runs.first(where: { $0.turnID == target })?.id != parent.id { throw AgentFault.denied }
        let range = try req.passage(in: parent.answer)
        source.answer = try AnswerExcerpt(runID: parent.id, body: parent.answer, start: range.lowerBound, end: range.upperBound)
      } else if entry?.kind == "content", let projection = try store.chatProjection(nodeID: target) {
        guard grant.history else { throw AgentFault.denied }
        guard let origin = projection.sources.first, projection.sources.count == 1, p["page"] == nil else { throw AgentFault.invalid }
        let original = try store.chatSource(versionID: origin.versionID)
        let range = try req.passage(in: origin.exact)
        guard let native = original.body.atlasUTF16Range(start: origin.start + range.lowerBound, end: origin.start + range.upperBound)
        else { throw AgentFault.invalid }
        source.message = try ChatArchiveExcerpt.capture(original, range: native)
      } else {
        let visible = try entry.flatMap { placement in
          try store.canvasDatabase.read { try store.organizationObject($0, placement.id) }
        }
        if let visible, try store.documentHead(target).1 != visible.version, !grant.history { throw AgentFault.denied }
        source = try store.documentSource(req, document: target, version: visible?.version, pageIndex: visible?.pdfPageIndex)
      }
    } else if req.hasRange || p["page"] != nil { throw AgentFault.invalid }
    let supplied = try p["answer-body"].map { _ in try req.required("answer-body") }
    guard req.applying else {
      return req.response(["question": .string(question), "quote": .string(source.quote), "canvas_id": .string(store.canvasID)])
    }
    let profile = try supplied == nil ? activeModel(store, codex: p["provider"]?.text == "codex-cli") : nil
    let key = try profile.flatMap { try Credentials.read($0) }
    let provider = profile?.endpoint.absoluteString ?? "external-agent"
    let run: AtlasRun
    if let old {
      run = try store.retry(old.id, provider: provider, model: profile?.model ?? "supplied", requestProfile: profile,
                            reusingContext: false, suppliedAnswer: supplied)
    } else {
      let origin = try store.agentOrigin(p, region: region)
      let reference = try source.message.map { try store.chatReference($0) }
      let draft = try store.beginCanvasQuestion(x: origin.x, y: origin.y, text: question, sourcePlacementID: entry?.id,
        regionID: region?.id ?? entry?.regionID, anchor: source.pdf, excerpt: source.answer, reference: reference,
        markdown: source.markdown, automaticBranchPlacement: entry != nil && (region == nil || region?.id == entry?.regionID))
      do {
        run = try store.start(question: question, referenceID: draft.referenceID, provider: provider,
          model: profile?.model ?? "supplied", requestProfile: profile, canvas: draft, suppliedAnswer: supplied)
      } catch { try? store.discardCanvasDraft(draft); throw error }
    }
    var finished = run
    if let profile {
      do {
        try waitForModel {
          try await profile.stream(frozenBody: store.frozenBody(for: run.id), recordedProfile: store.frozenProfile(for: run.id),
            key: key, cliInput: profile.isCodexCLI ? store.frozenCLIInput(for: run.id) : nil,
            onUsage: { try store.recordUsage($0, for: run.id) }, onFinish: { try store.recordFinishReason($0, for: run.id) }
          ) { delta in
            try self.recheckFlow?()
            guard try store.append(delta, to: run.id) else { throw CancellationError() }
          }
        }
        finished = try store.finish(run.id, status: .completed)
      } catch {
        finished = try store.finish(run.id, status: .failed, reason: "provider_error")
        try recheckFlow?()
      }
    }
    if old != nil && finished.versionID != nil { try store.selectAgentAnswer(finished) }
    var result = try detail(finished).fields ?? [:]
    result["placement_id"] = .string(entryID(for: finished, entries: entries))
    result["canvas_id"] = .string(store.canvasID)
    result["sources"] = .list(try sources(finished.turnID))
    result["status"] = .string(finished.status.rawValue)
    return .object(result)
  }

  private func entryID(for run: AtlasRun, entries: [MapEntry]) -> String {
    entries.first(where: { $0.kind == "turn" && $0.target == run.turnID })?.id ?? "map.turn." + run.turnID
  }
}

extension AtlasStore {
  func selectAgentAnswer(_ run: AtlasRun) throws {
    guard let version = run.versionID else { throw AgentFault.invalid }
    try database.write { db in
      try db.execute(sql: """
        UPDATE content_node SET current_version_id=?,content_revision=content_revision+1
        WHERE id=(SELECT answer_node_id FROM inquiry_turn WHERE id=?) AND current_version_id IS NOT ?
        """, arguments: [version,run.turnID,version])
      let rows = try Row.fetchAll(db, sql: "SELECT view_id,id FROM placement WHERE turn_id=?", arguments: [run.turnID])
      for row in rows {
        try CanvasScope.$id.withValue(row["view_id"]) {
          let key = "view." + CanvasScope.key("map.shown-runs")
          let json = try String.fetchOne(db, sql: "SELECT value_json FROM workspace_settings WHERE key=?", arguments: [key]) ?? "{}"
          var pins = try JSONDecoder().decode([String:String].self, from: Data(json.utf8))
          pins[row["id"] as String] = run.id
          try Self.writeViewState(db, key: "map.shown-runs", json: writingJSON(pins))
        }
      }
    }
  }
}
