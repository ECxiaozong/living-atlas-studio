@testable import AtlasCore
import AtlasIPC
import Foundation
import Testing

@MainActor struct BoardOutlineCLITests {
  private let command = ["board", "outline"]

  @Test func readOnlyGrantCanInspectLooseCardsAndObjectGrantsAreDenied() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try AtlasStore(directory: root)
    let card = try store.quickCaptureCard(title: "候鸟笔记", body: "", reviewKind: .question, at: .zero)
    let service = AtlasAgentService()
    let request = AgentRequest(method: AgentBoardOutline.method, workspace: store.workspaceID,
      params: ["query": .string("候鸟")], capability: "")
    var grant = AtlasAgentGrant()
    grant.objects = nil
    let result = try service.dispatch(request, store: store, grant: grant)
    #expect(result.fields?["regionCount"] == .number(0))
    #expect(result.fields?["cardCount"] == .number(1))
    #expect(result.fields?["openReviewCount"] == .number(1))
    grant.objects = [card.target]
    #expect(throws: AgentFault.denied) { try service.dispatch(request, store: store, grant: grant) }
  }

  @Test func rejectsMalformedArgumentsBeforeConnecting() throws {
    let cli = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent(".build/debug/atlas")
    let paths = AgentPaths(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    for args in [["--query"], ["--workspace", ""], ["--query", "--workspace"], ["--canvas", "other"],
                 ["--format"], ["--format", "html"], ["--format", "html", "--format", "json"]] {
      _ = try BoardOfficeTests.runCLI(cli, paths: paths, command + args, error: "INVALID_REQUEST")
    }
  }

  @Test func markdownDispatchUsesCurrentCanvasAndReviewFilter() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let canvas = try f.store.createCanvasView(title: "Reading")
    let store = f.store.canvas(canvas.id)
    _ = try store.quickCaptureCard(title: "Field sample", body: "", reviewKind: .todo, at: .zero)
    _ = try store.quickCaptureCard(title: "Field notes", body: "", at: .zero)
    _ = try store.quickCaptureCard(title: "Glossary", body: "", reviewKind: .todo, at: .zero)
    let request = AgentRequest(method: AgentBoardOutline.method, workspace: store.workspaceID,
      params: ["format": .string("markdown"), "query": .string("Field"), "only-open-reviews": .bool(true)], capability: "")
    var grant = AtlasAgentGrant()
    grant.objects = nil
    let result = try f.service.dispatch(request, store: store, grant: grant)
    let expected = try store.boardOutline().filtered(by: "Field", onlyWithOpenReviews: true).markdown(boardTitle: "Reading")
    #expect(result == .string(expected))
  }

  @Test func readsAndFiltersAPersistedOutlineWithReadOnlyAccess() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    var grant = AtlasAgentGrant()
    grant.objects = nil
    try checkOutline(f) { query, onlyOpen in
      var params = query.map { ["query": AgentValue.string($0)] } ?? [:]
      if onlyOpen { params["only-open-reviews"] = .bool(true) }
      let request = AgentRequest(method: AgentBoardOutline.method, workspace: f.store.workspaceID,
        params: params, capability: "")
      return try f.service.dispatch(request, store: f.store.canvas(f.store.activeCanvasID()), grant: grant)
    }
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func reportsActiveCanvasAndFiltersTitlesRegionsAndTags() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    try checkOutline(f) { query, onlyOpen in
      let args = (query.map { ["--query", $0] } ?? []) + (onlyOpen ? ["--only-open-reviews"] : [])
      return try f.call(command + ["--workspace", f.store.directory.path] + args)
    }
    let byDefault = try f.call(command)
    #expect(try f.call(command + ["--workspace", f.store.workspaceID]) == byDefault)
    #expect(try f.call(command + ["--format", "json"]) == byDefault)
    let outline = try f.store.canvas(f.store.activeCanvasID()).boardOutline()
    for onlyOpen in [false, true] {
      let args = command + ["--format", "markdown"] + (onlyOpen ? ["--only-open-reviews"] : [])
      let stdout = try BoardOfficeTests.cliOutput(f.cli, paths: f.paths, args)
      let expected = outline.filtered(by: "", onlyWithOpenReviews: onlyOpen).markdown(boardTitle: "Reading")
      #expect(stdout == Data(expected.utf8))
    }
  }

  private func checkOutline(_ f: BoardOfficeTests.Fixture, read: (String?, Bool) throws -> AgentValue) throws {
    _ = try f.store.quickCaptureCard(title: "Other canvas", body: "", reviewKind: .todo, at: .zero)
    let current = try f.store.createCanvasView(title: "Reading")
    try f.store.activateCanvas(current.id)
    let store = f.store.canvas(current.id)
    let empty: AgentValue = .object(["regionCount": .number(0), "cardCount": .number(0),
      "openReviewCount": .number(0), "sections": .list([])])
    #expect(try read(nil, false) == empty)

    let region = try store.createMapRegion(title: "河床", frame: CGRect(x: 0, y: 0, width: 620, height: 480))
    let first = try store.quickCaptureCard(title: "**Sediment**", body: "Only in body", status: .init("风险", .terracotta),
      regionID: region, reviewKind: .todo, at: .zero)
    let second = try store.quickCaptureCard(title: "粒度样本", body: "", regionID: region, at: .zero)
    let loose = try store.quickCaptureCard(title: "Field notes", body: "", reviewKind: .question, at: .zero)
    try store.addBoardReviewMark(targetID: region, note: "Check units")
    let closed = try store.addBoardReviewMark(targetID: second.id, note: "Done")
    try store.resolveBoardReviewMark(closed)

    func card(_ id: String, _ title: String, reviews: Int = 0, status: String? = nil) -> AgentValue {
      .object(["id": .string(id), "title": .string(title), "openReviewCount": .number(Double(reviews)),
        "status": status.map(AgentValue.string) ?? .null, "tags": .list(status.map { [.string($0)] } ?? [])])
    }
    let sediment = card(first.id, "Sediment", reviews: 1, status: "风险")
    let sample = card(second.id, "粒度样本")
    func group(_ cards: [AgentValue], reviews: Int) -> AgentValue {
      .object(["id": .string(region), "regionId": .string(region), "title": .string("河床"),
        "openReviewCount": .number(Double(reviews)), "cards": .list(cards)])
    }
    let looseGroup: AgentValue = .object(["id": .string("outline.loose"), "regionId": .null,
      "title": .string(CoreL10n.Outline.looseCards), "openReviewCount": .number(1),
      "cards": .list([card(loose.id, "Field notes", reviews: 1)])])
    func result(_ sections: [AgentValue], cards: Int, reviews: Int) -> AgentValue {
      .object(["regionCount": .number(1), "cardCount": .number(Double(cards)),
        "openReviewCount": .number(Double(reviews)), "sections": .list(sections)])
    }

    let both = group([sediment, sample], reviews: 2)
    let full = result([both, looseGroup], cards: 3, reviews: 3)
    #expect(try read(nil, false) == full)
    #expect(try read(" ", false) == full)
    #expect(try read("河床", false) == result([both], cards: 2, reviews: 2))
    #expect(try read("粒度", false) == result([group([sample], reviews: 1)], cards: 1, reviews: 1))
    for query in [" sEDiM ", "风险"] {
      #expect(try read(query, false) == result([group([sediment], reviews: 2)], cards: 1, reviews: 2))
    }
    #expect(try read("Only in body", false) == empty)
    let open = group([sediment], reviews: 2)
    #expect(try read(nil, true) == result([open, looseGroup], cards: 2, reviews: 3))
    #expect(try read("河床", true) == result([open], cards: 1, reviews: 2))
    #expect(try read("风险", true) == result([open], cards: 1, reviews: 2))
    #expect(try read("粒度", true) == empty)
    let mark = try #require(try store.boardReviewMarks().first { $0.targetID == first.id })
    try store.resolveBoardReviewMark(mark)
    #expect(try read("河床", true) == result([group([], reviews: 1)], cards: 0, reviews: 1))
  }

  @Test(.enabled(if: BoardDoctorTests.localSocketAvailable(), "Requires a local Unix socket"))
  func deniesWrongWorkspaceAndObjectScopedGrants() throws {
    let f = try BoardOfficeTests.Fixture()
    defer { f.cleanUp() }
    let card = try f.store.quickCaptureCard(title: "Field notes", body: "", at: .zero)
    for workspace in [UUID().uuidString, f.root.path] {
      #expect(try f.call(command + ["--workspace", workspace], error: "CAPABILITY_DENIED") == .null)
    }
    for objects: Set<String> in [[], [card.target]] {
      try f.authorize(objects: objects)
      #expect(try f.call(command + ["--query", "Field"], error: "CAPABILITY_DENIED") == .null)
    }
  }
}
