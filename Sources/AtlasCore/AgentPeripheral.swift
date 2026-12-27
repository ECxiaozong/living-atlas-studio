import AtlasIPC
import Foundation

extension AtlasAgentService {
  func peripheral(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let value: AgentValue
    switch req.method.split(separator: ".").first {
    case "board":
      switch req.method {
      case "board.bridges": return try boardBridges(req, store)
      case "board.recall": return try boardRecall(req, store)
      case "board.essay": return try boardEssay(req, store)
      case "board.table": return try boardTable(req, store)
      case "board.citations": return try boardCitations(req, store)
      case "board.journal": return try boardJournal(req, store)
      case "board.backlinks": return try boardBacklinks(req, store)
      case "board.summary": return try boardSummary(req, store)
      default: return try report(req, store)
      }
    case "plugin","widget": value = try pluginCommand(req, store)
    case "config": value = try configuration(req)
    case "sync": value = try syncCommand(req, store)
    default: throw AgentFault.invalid
    }
    if grantID != nil && !["plugin.list","config.get","sync.status"].contains(req.method) && req.params["mode"] != .string("check") {
      DispatchQueue.main.async { [flowChanged] in flowChanged?(store, req.method, nil) }
    }
    return value
  }

  private func report(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params, kind = try req.required("kind")
    let scope = try store.database.read { try BoardReportScope.destination($0, requested: p["board"]?.text ?? p["canvas"]?.text) }
    if let canvas = p["canvas"]?.text, scope.canvasID != canvas { throw AgentFault.invalid }
    let target = store.canvas(scope.canvasID)
    if kind == "full-markdown" || kind == "action-brief" {
      let board = try scope.boardID.map { id -> BoardSummary in
        guard let board = try target.boardSummaries().first(where: { $0.id == id }) else { throw AgentFault.invalid }
        return board
      }
      return .string(try BoardMarkdownSpecExporter.render(store: target, board: board, actionItemsOnly: kind == "action-brief").markdown)
    }
    let report = try BoardDoctor.inspect(target, boardID: scope.boardID ?? scope.canvasID, pluginsDirectory: pluginDirectory)
    switch kind {
    case "unresolved-todos":
      return .string(BoardReviewSummaryMarkdown.openReviewsMarkdown(boardTitle: report.title, marks: report.unresolvedMarks,
        language: CoreL10n.language))
    case "health-todos":
      return .string(BoardReviewSummaryMarkdown.healthChecklistMarkdown(boardTitle: report.title, report: report,
        language: CoreL10n.language))
    default: return .string(BoardReviewSummaryMarkdown.render(report, decisionsOnly: kind == "decision-list"))
    }
  }

  private func boardBridges(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let warmSemantic = p["semantic"] == .bool(true)
    let rawLimit = p["limit"]?.integer ?? 20
    guard rawLimit >= 1 && rawLimit <= 100 else { throw AgentFault.invalid }
    let semanticEmbeddings = warmSemantic ? try store.atlasGraphSemanticEmbeddings(limit: 48) : nil
    let snap = try store.atlasGraphSnapshot(semanticEmbeddings: semanticEmbeddings)
    func nodeJSON(_ node: AtlasGraphNode) -> AgentValue {
      .object([
        "card_id": .string(node.cardID),
        "canvas_id": .string(node.canvasID),
        "canvas_title": .string(node.canvasTitle),
        "title": .string(node.title),
        "region_id": .optional(node.regionID),
        "region_title": .optional(node.regionTitle),
        "degree": .number(Double(node.degree)),
        "is_recall_due": .bool(node.isRecallDue),
        "tags": .list(node.tags.map(AgentValue.string))
      ])
    }
    let bridges = snap.bridgePairs.prefix(rawLimit).map { pair -> AgentValue in
      .object([
        "left": nodeJSON(pair.left),
        "right": nodeJSON(pair.right),
        "shared_signals": .list(pair.sharedSignals.map(AgentValue.string)),
        "graph_distance": pair.graphDistance.map { .number(Double($0)) } ?? .null,
        "score": .number((pair.score * 1000).rounded() / 1000),
        "semantic_similarity": pair.semanticSimilarity.map { .number(($0 * 1000).rounded() / 1000) } ?? .null
      ])
    }
    let hubs = snap.hubs.prefix(rawLimit).map(nodeJSON)
    let orphans = snap.orphans.prefix(rawLimit).map(nodeJSON)
    return .object([
      "node_count": .number(Double(snap.nodes.count)),
      "edge_count": .number(Double(snap.edges.count)),
      "bridge_count": .number(Double(snap.bridgePairs.count)),
      "hub_count": .number(Double(snap.hubs.count)),
      "orphan_count": .number(Double(snap.orphans.count)),
      "bridges": .list(bridges),
      "hubs": .list(hubs),
      "orphans": .list(orphans)
    ])
  }

  private func boardRecall(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let dueOnly = p["due-only"] == .bool(true)
    let canvasFilter = p["canvas"]?.text
    let rawLimit = p["limit"]?.integer ?? 50
    guard rawLimit >= 1 && rawLimit <= 200 else { throw AgentFault.invalid }
    if let canvasFilter {
      guard try store.canvasViews().contains(where: { $0.id == canvasFilter }) else { throw AgentFault.invalid }
    }
    let now = Date()
    let allCards = try store.recallCards()
    let scoped = canvasFilter.map { id in allCards.filter { $0.canvasID == id } } ?? allCards
    let stats = RecallStats(cards: scoped, asOf: now)
    let filtered = (dueOnly ? scoped.filter { $0.dueAt <= now } : scoped)
      .sorted { ($0.dueAt, $0.id) < ($1.dueAt, $1.id) }
    let limited = Array(filtered.prefix(rawLimit))
    if let format = p["format"]?.text {
      switch format {
      case "markdown":
        return .string(RecallDeckExporter.markdown(cards: limited, isChinese: CoreL10n.language == "zh", asOf: now))
      case "anki":
        return .string(RecallDeckExporter.ankiTSV(cards: limited))
      case "json":
        break
      default:
        throw AgentFault.invalid
      }
    }
    let iso = ISO8601DateFormatter()
    let cards = limited.map { card -> AgentValue in
      .object([
        "id": .string(card.id),
        "canvas_id": .string(card.canvasID),
        "placement_id": .string(card.placementID),
        "title": .string(card.title),
        "prompt": .string(card.prompt),
        "answer": .string(card.answer),
        "is_cloze": .bool(card.clozeSource != nil),
        "is_due": .bool(card.dueAt <= now),
        "interval_days": .number((card.intervalDays * 100).rounded() / 100),
        "stability": .number((card.stability * 100).rounded() / 100),
        "difficulty": .number((card.difficulty * 100).rounded() / 100),
        "repetitions": .number(Double(card.repetitions)),
        "lapses": .number(Double(card.lapses)),
        "due_at": .string(iso.string(from: card.dueAt)),
        "last_reviewed_at": card.lastReviewedAt.map { .string(iso.string(from: $0)) } ?? .null
      ])
    }
    return .object([
      "stats": .object([
        "total": .number(Double(stats.total)),
        "due_now": .number(Double(stats.dueNow)),
        "mastered": .number(Double(stats.mastered)),
        "reviewed_today": .number(Double(stats.reviewedToday))
      ]),
      "cards": .list(cards)
    ])
  }

  private func boardEssay(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard try store.canvasViews().contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let cardIDs: [String]? = p["cards"]?.text.map { raw in
      raw.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }
    let preview = try store.canvas(canvasID).renderEssayDraft(
      from: cardIDs,
      title: p["title"]?.text,
      isChinese: CoreL10n.language == "zh",
      minimumCards: 1
    )
    return .object([
      "canvas_id": .string(canvasID),
      "title": .string(preview.title),
      "markdown": .string(preview.markdown),
      "card_count": .number(Double(preview.orderedCardIDs.count)),
      "ordered_card_ids": .list(preview.orderedCardIDs.map(AgentValue.string)),
      "citation_count": .number(Double(preview.citationCount))
    ])
  }

  private func boardTable(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard try store.canvasViews().contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let query = p["query"]?.text ?? ""
    let statusFilter = p["status"]?.text
    let tagFilter = p["tag"]?.text
    let dueOnly = p["due-only"] == .bool(true)
    let sortKey = p["sort"]?.text ?? "title"
    guard let sort = BoardTableSort(rawValue: sortKey) else { throw AgentFault.invalid }
    let ascending = p["descending"] != .bool(true)

    let allRows = try BoardTableProjection.rows(in: store.canvas(canvasID))
    let filtered = BoardTableProjection.filterAndSort(
      allRows, query: query, statusFilter: statusFilter, tagFilter: tagFilter, sort: sort, ascending: ascending
    )
    let rows = dueOnly ? filtered.filter(\.isRecallDue) : filtered
    let isChinese = CoreL10n.language == "zh"

    if let format = p["format"]?.text {
      switch format {
      case "markdown":
        return .string(BoardTableProjection.markdownTable(rows, isChinese: isChinese))
      case "csv":
        return .string(BoardTableProjection.csv(rows, isChinese: isChinese))
      case "json":
        break
      default:
        throw AgentFault.invalid
      }
    }

    let items = rows.map { row -> AgentValue in
      .object([
        "id": .string(row.id),
        "target": .string(row.target),
        "title": .string(row.title),
        "kind": .string(row.kindLabel),
        "region_id": .optional(row.regionID),
        "region_title": .optional(row.regionTitle),
        "status": .optional(row.primaryStatus),
        "tags": .list(row.customTags.map(AgentValue.string)),
        "link_count": .number(Double(row.linkCount)),
        "unresolved_review_count": .number(Double(row.unresolvedReviewCount)),
        "word_count": .number(Double(row.wordCount)),
        "is_synthesis": .bool(row.isSynthesis),
        "has_pdf_source": .bool(row.hasPDFSource),
        "is_recall_due": .bool(row.isRecallDue)
      ])
    }
    return .object([
      "canvas_id": .string(canvasID),
      "total_count": .number(Double(rows.count)),
      "rows": .list(items)
    ])
  }

  private func boardCitations(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let workspaceAll = p["workspace-all"] == .bool(true)
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard try store.canvasViews().contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let sources = try store.canvas(canvasID).academicCitationSources(boardOnly: !workspaceAll)
    if let format = p["format"]?.text {
      switch format {
      case "apa":
        return .string(AcademicCitationFormatter.formatAll(sources, style: .apa))
      case "mla":
        return .string(AcademicCitationFormatter.formatAll(sources, style: .mla))
      case "chicago":
        return .string(AcademicCitationFormatter.formatAll(sources, style: .chicago))
      case "bibtex":
        return .string(AcademicCitationFormatter.formatAll(sources, style: .bibtex))
      case "json":
        break
      default:
        throw AgentFault.invalid
      }
    }
    let items = sources.map { source -> AgentValue in
      let kindString: String = switch source.kind {
      case .pdf: "pdf"
      case .web: "web"
      case .note: "note"
      }
      return .object([
        "id": .string(source.id),
        "kind": .string(kindString),
        "title": .string(source.title),
        "authors": .list(source.authors.map(AgentValue.string)),
        "year": .optional(source.year),
        "url": .optional(source.url),
        "accessed_date": .optional(source.accessedDate),
        "cite_key": .string(source.citeKey),
        "journal": .optional(source.journal),
        "apa": .string(AcademicCitationFormatter.format(source, style: .apa)),
        "bibtex": .string(AcademicCitationFormatter.format(source, style: .bibtex))
      ])
    }
    return .object([
      "scope": .string(workspaceAll ? "workspace" : "board"),
      "canvas_id": .string(canvasID),
      "count": .number(Double(sources.count)),
      "sources": .list(items)
    ])
  }

  private func boardJournal(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard try store.canvasViews().contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let targetDate: Date
    if let rawDate = p["date"]?.text, !rawDate.isEmpty {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "yyyy-MM-dd"
      guard let parsed = formatter.date(from: rawDate) else { throw AgentFault.invalid }
      // Include every Knowledge Lock due through the end of the requested calendar day.
      let cal = Calendar.current
      let start = cal.startOfDay(for: parsed)
      targetDate = cal.date(byAdding: .day, value: 1, to: start)?.addingTimeInterval(-1) ?? parsed
    } else {
      targetDate = .now
    }
    let captures = (try? GlobalInboxStore().list()) ?? []
    let preview = try store.canvas(canvasID).previewDailyJournal(
      date: targetDate,
      captures: captures,
      isChinese: CoreL10n.language == "zh"
    )
    if let format = p["format"]?.text {
      switch format {
      case "markdown":
        return .string(preview.markdown)
      case "json":
        break
      default:
        throw AgentFault.invalid
      }
    }
    return .object([
      "date": .string(preview.dateKey),
      "canvas_id": .string(preview.canvasID),
      "existing_card_id": .optional(preview.existingCardID),
      "capture_count": .number(Double(preview.captureCount)),
      "due_recall_count": .number(Double(preview.dueRecallCount)),
      "markdown": .string(preview.markdown)
    ])
  }

  private func boardBacklinks(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard try store.canvasViews().contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let scoped = store.canvas(canvasID)

    func encodeBacklink(_ item: BoardBacklink) -> AgentValue {
      .object([
        "id": .string(item.id),
        "source_canvas_id": .string(item.sourceCanvasID),
        "source_canvas_title": .string(item.sourceCanvasTitle),
        "source_card_id": .string(item.sourceCardID),
        "source_card_title": .string(item.sourceCardTitle),
        "snippet": .string(item.snippet),
        "is_current_canvas": .bool(item.isCurrentCanvas)
      ])
    }

    if let cardID = p["card"]?.text, !cardID.isEmpty {
      let summary = try scoped.cardGraphSummary(cardID: cardID)
      let links = summary.links.map { link -> AgentValue in
        .object([
          "id": .string(link.id),
          "from_card_id": .string(link.fromCardID),
          "to_card_id": .string(link.toCardID),
          "relation": .string(link.relation.rawValue),
          "note": .string(link.note)
        ])
      }
      let presences = summary.otherBoards.map { presence -> AgentValue in
        .object([
          "canvas_id": .string(presence.canvasID),
          "canvas_title": .string(presence.canvasTitle),
          "placement_id": .string(presence.placementID)
        ])
      }
      let unlinked = summary.unlinkedMentions.map { mention -> AgentValue in
        .object([
          "id": .string(mention.id),
          "source_canvas_id": .string(mention.sourceCanvasID),
          "source_canvas_title": .string(mention.sourceCanvasTitle),
          "source_card_id": .string(mention.sourceCardID),
          "source_card_title": .string(mention.sourceCardTitle),
          "matched_text": .string(mention.matchedText),
          "snippet": .string(mention.snippet),
          "is_current_canvas": .bool(mention.isCurrentCanvas)
        ])
      }
      return .object([
        "mode": .string("card"),
        "canvas_id": .string(canvasID),
        "card_id": .string(cardID),
        "counts": .object([
          "links": .number(Double(summary.links.count)),
          "backlinks": .number(Double(summary.backlinks.count)),
          "other_boards": .number(Double(summary.otherBoards.count)),
          "unlinked_mentions": .number(Double(summary.unlinkedMentions.count))
        ]),
        "links": .list(links),
        "backlinks": .list(summary.backlinks.map(encodeBacklink)),
        "other_boards": .list(presences),
        "unlinked_mentions": .list(unlinked)
      ])
    }

    let writingID = p["writing"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let requestedTitle = p["title"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !writingID.isEmpty || !requestedTitle.isEmpty else { throw AgentFault.invalid }

    let writings = try scoped.writings()
    let resolvedItem: WritingItem?
    if !writingID.isEmpty {
      resolvedItem = writings.first { $0.id == writingID }
      if resolvedItem == nil { throw AgentFault.invalid }
    } else {
      let targetKey = BoardConnectionIndex.normalized(requestedTitle)
      resolvedItem = writings.first { BoardConnectionIndex.normalized($0.displayTitle) == targetKey }
    }

    let docID = resolvedItem?.id ?? ""
    let docTitle = resolvedItem?.displayTitle ?? requestedTitle
    let backlinks = try scoped.writingBacklinks(documentID: docID, title: docTitle)
    return .object([
      "mode": .string("writing"),
      "canvas_id": .string(canvasID),
      "writing_id": .optional(resolvedItem?.id),
      "title": .string(docTitle),
      "counts": .object([
        "links": .number(0),
        "backlinks": .number(Double(backlinks.count)),
        "other_boards": .number(0),
        "unlinked_mentions": .number(0)
      ]),
      "links": .list([]),
      "backlinks": .list(backlinks.map(encodeBacklink)),
      "other_boards": .list([]),
      "unlinked_mentions": .list([])
    ])
  }

  private func boardSummary(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let p = req.params
    let views = try store.canvasViews()
    let canvasID: String
    if let requestedCanvas = p["canvas"]?.text, !requestedCanvas.isEmpty {
      guard views.contains(where: { $0.id == requestedCanvas }) else { throw AgentFault.invalid }
      canvasID = requestedCanvas
    } else {
      canvasID = try store.activeCanvasID()
    }
    let scoped = store.canvas(canvasID)
    let boardTitle = views.first(where: { $0.id == canvasID })?.title ?? ""
    let scene = try scoped.boardSnapshotScene(fullText: true)
    let openReviews = try scoped.boardReviewMarks().filter { !$0.resolved }.count
    let allClozeIDs = try scoped.boardClozePlacementIDs(unlockedOnly: false)
    let unlockedClozeIDs = try scoped.boardClozePlacementIDs(unlockedOnly: true)
    let now = Date()
    let recallCards = try store.recallCards()
    let recallStats = RecallStats(cards: recallCards, asOf: now)
    let boardRecallCards = recallCards.filter { $0.canvasID == canvasID }
    let boardDueCount = boardRecallCards.filter { $0.dueAt <= now }.count
    let docCount = try store.database.read { db in
      try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM document WHERE deleted_at IS NULL") ?? 0
    }
    var tagCounts: [String: Int] = [:]
    for entry in scene.map.entries {
      for tag in Set(entry.placementTags.map(\.name).filter { !$0.isEmpty }) {
        tagCounts[tag, default: 0] += 1
      }
    }
    let topTags = tagCounts.sorted { lhs, rhs in
      if lhs.value != rhs.value { return lhs.value > rhs.value }
      return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
    }.prefix(8)

    let linkCount = scene.map.edges.count
    if let format = p["format"]?.text {
      switch format {
      case "markdown":
        var lines: [String] = [
          "# \(boardTitle.isEmpty ? canvasID : boardTitle)",
          "",
          "- **Boards in Atlas**: \(views.count) · **Documents**: \(docCount)",
          "- **Cards**: \(scene.map.entries.count) · **Regions**: \(scene.groups.count) · **Links**: \(linkCount) · **Open Reviews**: \(openReviews)",
          "- **Cloze Cards**: \(allClozeIDs.count) (\(unlockedClozeIDs.count) unlocked) · **Board Knowledge Locks**: \(boardRecallCards.count) (\(boardDueCount) due)",
          "- **Atlas Knowledge Locks**: \(recallStats.total) total · \(recallStats.dueNow) due · \(recallStats.mastered) mastered · \(recallStats.reviewedToday) reviewed today"
        ]
        if !topTags.isEmpty {
          let rendered = topTags.map { "#\($0.key) (\($0.value))" }.joined(separator: ", ")
          lines.append("- **Top Tags**: \(rendered)")
        }
        return .string(lines.joined(separator: "\n") + "\n")
      case "json":
        break
      default:
        throw AgentFault.invalid
      }
    }

    let recallObj: AgentValue = .object([
      "total": .number(Double(recallStats.total)),
      "due_now": .number(Double(recallStats.dueNow)),
      "mastered": .number(Double(recallStats.mastered)),
      "reviewed_today": .number(Double(recallStats.reviewedToday))
    ])
    let tagList: [AgentValue] = topTags.map {
      .object(["name": .string($0.key), "count": .number(Double($0.value))])
    }
    return .object([
      "canvas_id": .string(canvasID),
      "canvas_title": .string(boardTitle),
      "board_count": .number(Double(views.count)),
      "document_count": .number(Double(docCount)),
      "card_count": .number(Double(scene.map.entries.count)),
      "region_count": .number(Double(scene.groups.count)),
      "link_count": .number(Double(linkCount)),
      "open_review_count": .number(Double(openReviews)),
      "cloze_card_count": .number(Double(allClozeIDs.count)),
      "unlocked_cloze_count": .number(Double(unlockedClozeIDs.count)),
      "board_locked_count": .number(Double(boardRecallCards.count)),
      "board_due_count": .number(Double(boardDueCount)),
      "recall": recallObj,
      "top_tags": .list(tagList)
    ])
  }

  private func pluginCommand(_ req: AgentRequest, _ store: AtlasStore) throws -> AgentValue {
    let plugins = LocalPluginRegistry.discover(in: pluginDirectory)
    let bundled = PluginMarketplaceRegistry.featured
    func info(_ installed: LocalPlugin?, _ listing: PluginMarketplaceRegistry.Item?) -> AgentValue {
      let id = installed?.id ?? listing?.id ?? ""
      var capabilities = Set(listing?.capabilities ?? [])
      if let installed {
        if installed.isCommandPlugin { capabilities.insert("command") }
        if installed.isWidgetPlugin { capabilities.insert("sheet") }
        if installed.isSidebarWorkbenchPlugin { capabilities.insert("workspace") }
        if installed.widget?.inline?.supported == true { capabilities.insert("inline") }
      }
      return .object(["id": .string(id), "name": .string(installed?.name ?? listing?.name ?? id),
        "version": .string(installed?.version ?? listing?.version ?? ""), "featured": .bool(listing != nil),
        "installed": .bool(installed != nil), "capabilities": .list(capabilities.sorted().map(AgentValue.string)),
        "enabled": .bool(installed != nil && LocalPluginRegistry.isEnabled(id, defaults: preferences))])
    }
    if req.method == "plugin.list" {
      let ids = Set(plugins.map(\.id) + bundled.map(\.id))
      return .object(["plugins": .list(ids.sorted().map { id in
        info(plugins.first { $0.id == id }, bundled.first { $0.id == id })
      })])
    }
    let id = req.params["id"]?.text, item = bundled.first { $0.id == id }
    if req.method == "plugin.install" || req.method == "widget.install" {
      let source = req.params["source"]?.text
      guard (id == nil) != (source == nil) else { throw AgentFault.invalid }
      let installed: LocalPlugin
      if let source {
        installed = try LocalPluginRegistry.installLocal(URL(fileURLWithPath: source), in: pluginDirectory)
      } else if let item {
        installed = try waitForModel { try await item.install(into: self.pluginDirectory) }
      } else { throw AgentFault.invalid }
      return info(installed, bundled.first { $0.id == installed.id })
    }
    guard let id, let plugin = plugins.first(where: { $0.id == id }) else { throw AgentFault.invalid }
    switch req.method {
    case "plugin.enable","plugin.disable":
      LocalPluginRegistry.setEnabled(req.method == "plugin.enable", pluginID: id, defaults: preferences)
      preferences.synchronize()
      return info(plugin,item)
    case "plugin.uninstall":
      try LocalPluginRegistry.uninstall(plugin)
      return .object(["id": .string(id), "installed": .bool(false)])
    case "plugin.run":
      guard plugin.isCommandPlugin, LocalPluginRegistry.isEnabled(id, defaults: preferences) else { throw AgentFault.denied }
      let cli = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("atlas")
      let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/atlas")
      let path = FileManager.default.isExecutableFile(atPath: helper.path) ? helper.path : cli?.path ?? "atlas"
      let selection = try waitForModel { await self.selectedCards?(store) ?? [] }
      let context = LocalPluginContext(workspaceID: store.workspaceID, workspaceDirectory: store.directory,
        canvasID: store.canvasID, selectedCardIDs: selection, atlasCLIPath: path, ipcDirectory: ipcDirectory)
      let result = try waitForModel { try await LocalPluginRegistry.run(plugin, context: context) }
      return .object(["stdout": .string(result.stdout),"stderr": .string(result.stderr),
        "exitCode": .number(Double(result.exitCode)), "timed_out": .bool(result.timedOut)])
    default: throw AgentFault.invalid
    }
  }

  package static var themeFile: URL {
    let trial = ProcessInfo.processInfo.environment["LIVING_ATLAS_TRIAL_HOME"]
    let base = trial.map { URL(fileURLWithPath: $0) } ?? URL.applicationSupportDirectory
    return base.appendingPathComponent("Living Atlas/theme.json")
  }

  private func configuration(_ req: AgentRequest) throws -> AgentValue {
    let p = req.params, file = Self.themeFile
    var profile = try preferences.data(forKey: "modelProfile").map { try JSONDecoder().decode(ProviderProfile.self, from: $0) }
    // Permit setting either half of the first profile without inventing a default provider.
    let pendingURL = "modelProfile.pendingURL", pendingModel = "modelProfile.pendingModel"
    var endpoint = profile?.endpoint.absoluteString ?? preferences.string(forKey: pendingURL)
    var modelName = profile?.model ?? preferences.string(forKey: pendingModel)
    var custom = [String: AgentValue]()
    if FileManager.default.fileExists(atPath: file.path) {
      do { custom = try JSONDecoder().decode(AgentFields.self, from: Data(contentsOf: file)) }
      catch { if p["theme"] != nil { throw AgentFault.invalid } }
    }
    if req.method == "config.set" {
      guard !p.isEmpty else { throw AgentFault.invalid }
      if p["provider-url"] != nil || p["model"] != nil {
        if let url = p["provider-url"]?.text {
          guard let validated = try? ProviderProfile(address: url, model: "validation") else { throw AgentFault.invalid }
          endpoint = validated.endpoint.absoluteString
        }
        if let model = p["model"]?.text {
          let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty else { throw AgentFault.invalid }
          modelName = name
        }
        if let model = modelName, let endpoint {
          if p["provider-url"] == nil, profile?.isCodexCLI == true { profile = try ProviderProfile(codexModel: model) }
          else if p["provider-url"] == nil, let account = profile?.subscriptionAccount {
            profile = try ProviderProfile(subscriptionAccount: account, model: model)
          } else { profile = try ProviderProfile(address: endpoint, model: model) }
        }
      }
      if let theme = p["theme"]?.text {
        guard custom["version"] == nil || custom["version"] == .number(1) else { throw AgentFault.invalid }
        custom["version"] = .number(1)
        custom["appearance"] = .string(theme)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(custom).write(to: file, options: .atomic)
        preferences.set(theme, forKey: "appearancePreference")
      }
      if p["model"] != nil || p["provider-url"] != nil {
        if let profile { preferences.set(try JSONEncoder().encode(profile), forKey: "modelProfile") }
        preferences.set(profile == nil ? endpoint : nil, forKey: pendingURL)
        preferences.set(profile == nil ? modelName : nil, forKey: pendingModel)
      }
      if case .bool(let smooth) = p["smooth-cursor"] { preferences.set(smooth, forKey: "writing.smoothCaret") }
      if case .bool(let access) = p["agent-enabled"] { preferences.set(access, forKey: "atlas.agent.enabled.v20") }
      preferences.synchronize()
    }
    // Do not serialize the profile, account registration, credentials or arbitrary theme metadata.
    func values(_ key: String, roles: Set<String>, pattern: String) -> AgentValue {
      let fields = custom[key]?.fields ?? [:]
      return .object(fields.filter { name, value in
        roles.contains(name) && value.text?.range(of: pattern, options: .regularExpression) != nil
      })
    }
    let theme = preferences.string(forKey: "appearancePreference") ?? custom["appearance"]?.text ?? "light"
    return .object(["theme": .string(["dark","system"].contains(theme) ? theme : "light"),
      "colors": values("colors", roles: ["ink","secondaryInk","accent","line","paper","inset","selection"], pattern: #"\A#[0-9a-fA-F]{6}\z"#),
      "fonts": values("fonts", roles: ["reading","code"], pattern: #"\A[A-Za-z0-9 _.-]{1,100}\z"#),
      "provider_url": .optional(endpoint), "model": .optional(modelName),
      "smooth_cursor": .bool(preferences.object(forKey: "writing.smoothCaret") as? Bool ?? true),
      "agent_enabled": .bool(enabled)])
  }
}
