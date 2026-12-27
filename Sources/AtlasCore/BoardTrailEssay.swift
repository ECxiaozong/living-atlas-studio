import Foundation
import GRDB

public struct BoardTrailEssayCard: Equatable, Sendable {
  public let id: String
  public let title: String
  public let body: String
  public let pdfCitation: (title: String, pageNumber: Int, citeKey: String)?

  public static func == (lhs: BoardTrailEssayCard, rhs: BoardTrailEssayCard) -> Bool {
    lhs.id == rhs.id && lhs.title == rhs.title && lhs.body == rhs.body
      && lhs.pdfCitation?.title == rhs.pdfCitation?.title
      && lhs.pdfCitation?.pageNumber == rhs.pdfCitation?.pageNumber
      && lhs.pdfCitation?.citeKey == rhs.pdfCitation?.citeKey
  }
}

public struct BoardTrailEssayPreview: Equatable, Sendable {
  public let title: String
  public let markdown: String
  public let orderedCardIDs: [String]
  public let citationCount: Int
}

public struct BoardTrailEssayResult: Equatable, Sendable {
  public let writing: WritingItem
  public let title: String
  public let markdown: String
  public let orderedCardIDs: [String]
  public let citationCount: Int
}

public enum BoardTrailEssayBuilder {
  public struct EdgeCue: Equatable, Sendable {
    public let fromID: String
    public let toID: String
    public let label: String
  }

  public static func assemble(
    title: String,
    cards: [BoardTrailEssayCard],
    edgeCues: [EdgeCue],
    references: [AcademicCitationSource],
    isChinese: Bool
  ) -> String {
    var lines: [String] = []
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanTitle.isEmpty {
      lines.append("# \(cleanTitle)")
      lines.append("")
    }

    var cuesByPair: [String: String] = [:]
    for cue in edgeCues {
      let label = cue.label.trimmingCharacters(in: .whitespacesAndNewlines)
      if !label.isEmpty {
        cuesByPair["\(cue.fromID)->\(cue.toID)"] = label
      }
    }

    for (index, card) in cards.enumerated() {
      if index > 0 {
        let prev = cards[index - 1]
        if let cue = cuesByPair["\(prev.id)->\(card.id)"] {
          lines.append("> *\(cue)*")
          lines.append("")
        }
      }
      let heading = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
      if !heading.isEmpty {
        lines.append("## \(heading)")
        lines.append("")
      }
      let body = card.body.trimmingCharacters(in: .whitespacesAndNewlines)
      if !body.isEmpty {
        lines.append(body)
        lines.append("")
      }
      if let pdf = card.pdfCitation {
        let alreadyCitesPage = body.contains("p.\(pdf.pageNumber)") || body.contains("p. \(pdf.pageNumber)") || body.contains(pdf.title)
        if alreadyCitesPage {
          lines.append("[@\(pdf.citeKey)]")
        } else {
          let sourceLine = isChinese
            ? "—— 摘自 *\(pdf.title)*，第 \(pdf.pageNumber) 页 [@\(pdf.citeKey)]"
            : "— *\(pdf.title)*, p. \(pdf.pageNumber) [@\(pdf.citeKey)]"
          lines.append(sourceLine)
        }
        lines.append("")
      }
    }

    if !references.isEmpty {
      lines.append(isChinese ? "## 参考文献" : "## References")
      lines.append("")
      for ref in references {
        lines.append("- [@\(ref.citeKey)] " + AcademicCitationFormatter.format(ref, style: .apa))
      }
      lines.append("")
    }

    return lines.joined(separator: "\n")
  }
}

extension AtlasStore {
  /// Renders a spatial selection (or the entire active canvas when `cardIDs` is nil/empty) into an
  /// untruncated long-form Markdown essay ordered topologically along directed semantic links and parent
  /// hierarchy, preserving `[[WikiLinks]]`, `{{cloze}}`, and deduplicated APA references — without mutating the store.
  public func renderEssayDraft(
    from cardIDs: [String]? = nil,
    title: String? = nil,
    isChinese: Bool = false,
    minimumCards: Int = 1
  ) throws -> BoardTrailEssayPreview {
    let requestedIDs = cardIDs.map { Array(NSOrderedSet(array: $0).compactMap { $0 as? String }) } ?? []
    if !requestedIDs.isEmpty && requestedIDs.count < minimumCards {
      throw AtlasStoreError.invalid(isChinese ? "请至少选择两张卡片以生成长文草稿。" : "Select at least two cards to compose an essay draft.")
    }

    let assembled = try canvasDatabase.read { db -> (
      ordered: [String],
      entries: [String: MapEntry],
      cards: [String: BoardCard],
      cues: [BoardTrailEssayBuilder.EdgeCue],
      boardTitle: String
    ) in
      let allEntries = try Self.mapEntries(db)
      let selectedEntries: [MapEntry]
      if requestedIDs.isEmpty {
        selectedEntries = allEntries
      } else {
        let idSet = Set(requestedIDs)
        selectedEntries = allEntries.filter { idSet.contains($0.id) }
      }
      guard selectedEntries.count >= minimumCards else {
        throw AtlasStoreError.invalid(isChinese
          ? (requestedIDs.isEmpty ? "当前画板没有可用于成文的卡片。" : "所选卡片已不可用。")
          : (requestedIDs.isEmpty ? "No cards are available on this canvas to compose an essay." : "Selected cards are no longer available."))
      }
      let activeIDs = Set(selectedEntries.map(\.id))
      let byID = Dictionary(uniqueKeysWithValues: selectedEntries.map { ($0.id, $0) })
      let frames = Dictionary(uniqueKeysWithValues: selectedEntries.map { entry in
        (entry.id, CGRect(x: entry.x, y: entry.y, width: 280, height: 140))
      })
      let map = try Self.assembleMap(db, entries: allEntries)
      let defaults = Dictionary(allEntries.map { ($0.target, $0) }, uniquingKeysWith: { first, _ in first })
      var parents = [String: Set<String>]()
      var cues: [BoardTrailEssayBuilder.EdgeCue] = []
      for edge in map.edges where edge.directed {
        guard let (from, to) = edge.entrances(defaults: defaults),
              activeIDs.contains(from.id), activeIDs.contains(to.id), from.id != to.id else { continue }
        parents[to.id, default: []].insert(from.id)
        if !edge.label.isEmpty {
          cues.append(.init(fromID: from.id, toID: to.id, label: edge.label))
        }
      }
      for entry in selectedEntries {
        if let parent = entry.board?.parent, activeIDs.contains(parent), parent != entry.id {
          parents[entry.id, default: []].insert(parent)
        }
      }
      let ordered = CanvasAlignment.topologicalOrder(frames: frames, parents: parents)
      let boardCards = try Self.boardCards(db)
      let boardTitle = try Self.canvasViews(db).first { $0.id == CanvasScope.id }?.title ?? ""
      return (ordered, byID, boardCards, cues, boardTitle)
    }

    let writingDrafts = Dictionary(
      ((try? writings()) ?? []).map { ($0.id, ($0.displayTitle, $0.draft ?? "")) },
      uniquingKeysWith: { first, _ in first }
    )
    var webPages: [String: FrozenWebPage] = [:]
    for entry in assembled.entries.values where entry.kind == "document" {
      if let page = try? frozenWeb(document: entry.target) {
        webPages[entry.target] = page
      }
    }

    let allSources = (try? academicCitationSources(boardOnly: true)) ?? []
    let sourcesByID = Dictionary(uniqueKeysWithValues: allSources.map { ($0.id, $0) })
    var usedCitationIDs = Set<String>()
    var usedCitations: [AcademicCitationSource] = []

    var essayCards: [BoardTrailEssayCard] = []
    for id in assembled.ordered {
      guard let entry = assembled.entries[id] else { continue }
      let cardTitle: String
      let cardBody: String
      if let boardCard = assembled.cards[entry.target] {
        cardTitle = boardCard.title
        cardBody = boardCard.body
      } else if let web = webPages[entry.target] {
        cardTitle = web.title
        cardBody = web.body
      } else if let writing = writingDrafts[entry.target] {
        cardTitle = writing.0
        cardBody = writing.1
      } else {
        cardTitle = entry.id
        cardBody = ""
      }

      var pdfCite: (title: String, pageNumber: Int, citeKey: String)?
      if let excerpt = entry.board?.pdfExcerptSource,
         let source = sourcesByID[excerpt.documentID] {
        pdfCite = (source.title, excerpt.pageIndex + 1, source.citeKey)
        if usedCitationIDs.insert(source.id).inserted {
          usedCitations.append(source)
        }
      } else if let source = sourcesByID[entry.target],
                (source.kind == AcademicCitationSource.Kind.pdf || source.kind == AcademicCitationSource.Kind.web) {
        if usedCitationIDs.insert(source.id).inserted {
          usedCitations.append(source)
        }
      }
      essayCards.append(.init(id: id, title: cardTitle, body: cardBody, pdfCitation: pdfCite))
    }

    let defaultTitle: String
    if let explicit = title?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
      defaultTitle = explicit
    } else if requestedIDs.isEmpty, !assembled.boardTitle.isEmpty {
      defaultTitle = isChinese ? "\(assembled.boardTitle) · 路径草稿" : "\(assembled.boardTitle) — Essay Draft"
    } else if let firstTitle = essayCards.first?.title.trimmingCharacters(in: .whitespacesAndNewlines), !firstTitle.isEmpty {
      defaultTitle = isChinese ? "\(firstTitle) · 路径草稿" : "\(firstTitle) — Essay Draft"
    } else if !assembled.boardTitle.isEmpty {
      defaultTitle = isChinese ? "\(assembled.boardTitle) · 路径草稿" : "\(assembled.boardTitle) — Essay Draft"
    } else {
      defaultTitle = isChinese ? "路径成文草稿" : "Trail Essay Draft"
    }

    let markdown = BoardTrailEssayBuilder.assemble(
      title: defaultTitle,
      cards: essayCards,
      edgeCues: assembled.cues,
      references: usedCitations,
      isChinese: isChinese
    )
    return BoardTrailEssayPreview(
      title: defaultTitle,
      markdown: markdown,
      orderedCardIDs: assembled.ordered,
      citationCount: usedCitations.count
    )
  }

  /// Converts a spatial selection (or neighborhood trail) into an untruncated long-form Markdown draft
  /// ordered topologically along directed semantic links and parent hierarchy, preserving `[[WikiLinks]]`
  /// and automatically compiling deduplicated academic references for cited PDF excerpts.
  public func composeEssayDraft(
    from cardIDs: [String],
    title: String? = nil,
    isChinese: Bool = false
  ) throws -> BoardTrailEssayResult {
    let preview = try renderEssayDraft(from: cardIDs, title: title, isChinese: isChinese, minimumCards: 2)
    let writing = try createWriting(.markdown, initialText: preview.markdown, title: preview.title)
    return BoardTrailEssayResult(
      writing: writing,
      title: preview.title,
      markdown: preview.markdown,
      orderedCardIDs: preview.orderedCardIDs,
      citationCount: preview.citationCount
    )
  }
}
