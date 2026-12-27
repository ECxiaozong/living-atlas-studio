import AtlasCore
import SwiftUI

struct CardRelationsPopover: View {
  let card: MapEntry
  let title: String
  let candidates: [Candidate]
  let load: () throws -> BoardCardGraphSummary
  var convert: ((BoardUnlinkedMention) throws -> Void)? = nil
  let connect: (String, MapRelation) throws -> Void
  let remove: (String) throws -> Void
  let open: (String) -> Void
  let jump: (String, String) -> Void
  let close: () -> Void
  var onFocusNeighborhood: (() -> Void)? = nil
  var isRecallLocked: Bool = false
  var onToggleRecall: (() -> Void)? = nil

  struct Candidate: Identifiable {
    let id, title: String
    let region: String?
  }

  @ViewState private var summary: BoardCardGraphSummary?
  private var links: [BoardCardLink] { summary?.links ?? [] }
  @ViewState private var recallOverride: Bool?
  @ViewState private var expandedMentions: Bool?
  private var effectiveRecallLocked: Bool { recallOverride ?? isRecallLocked }
  @ViewState private var query = ""
  @ViewState private var target: String?
  @ViewState private var relation: MapRelation = .related_to
  @ViewState private var error: String?
  @FocusState private var searchFocused: Bool

  private var matches: [Candidate] {
    let terms = query.split(whereSeparator: \.isWhitespace)
    guard !terms.isEmpty else { return [] }
    return candidates.filter { candidate in
      let searchable = candidate.title + " " + (candidate.region ?? "")
      return terms.allSatisfy { searchable.localizedStandardContains(String($0)) }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 10) {
        AtlasCompassEmblem(size: 28, icon: "point.3.connected.trianglepath.dotted")
        VStack(alignment: .leading, spacing: 2) {
          Text(AtlasL10n.CardLinks.panel)
            .font(.system(size: 16.5, weight: .semibold, design: .serif))
          Text(title)
            .font(.system(size: 12))
            .foregroundStyle(AtlasPalette.umber)
            .lineLimit(1)
        }
        Spacer()
        if let onToggleRecall {
          Button {
            recallOverride = !effectiveRecallLocked
            onToggleRecall()
          } label: {
            Image(systemName: effectiveRecallLocked ? "lock.shield.fill" : "lock.shield")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(effectiveRecallLocked ? AtlasPalette.linkGold : AtlasPalette.umber)
              .frame(width: 26, height: 26)
              .background(
                effectiveRecallLocked ? AtlasPalette.gold.opacity(0.16) : AtlasPalette.paperInset,
                in: Capsule(style: .circular)
              )
              .overlay {
                Capsule(style: .circular).strokeBorder(
                  effectiveRecallLocked ? AtlasPalette.gold.opacity(0.50) : AtlasPalette.line.opacity(0.45),
                  lineWidth: 0.75
                )
              }
          }
          .buttonStyle(.plain)
          .help(effectiveRecallLocked ? AtlasL10n.Lens.unlock : AtlasL10n.Lens.lock)
          .accessibilityLabel(effectiveRecallLocked ? AtlasL10n.Lens.unlock : AtlasL10n.Lens.lock)
          .accessibilityIdentifier("card.relations.toggleRecall")
        }
        if let onFocusNeighborhood {
          Button(AtlasL10n.Exploration.focus) { close(); onFocusNeighborhood() }
            .buttonStyle(AtlasChipButtonStyle()).accessibilityIdentifier("card.relations.focusNeighborhood")
        }
        Button(action: close) {
          Image(systemName: "xmark").font(.system(size: 11.5, weight: .medium)).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .foregroundStyle(AtlasPalette.umber)
        .accessibilityLabel(AtlasL10n.Canvas.关闭)
      }
      PaperRule(opacity: 0.5)
      if let summary, !links.isEmpty || !summary.backlinks.isEmpty || !summary.otherBoards.isEmpty || !summary.unlinkedMentions.isEmpty {
        ViewThatFits(in: .vertical) {
          relationsContent(summary)
          ScrollView {
            relationsContent(summary)
          }
          .frame(height: 290)
        }
        .frame(maxHeight: 290, alignment: .top)
      } else if summary != nil {
        Text(AtlasL10n.CardLinks.empty).font(.subheadline).foregroundStyle(AtlasPalette.umber)
      }
      PaperRule()
      TextField(AtlasL10n.CardLinks.search, text: $query,
        prompt: Text(AtlasL10n.CardLinks.search).foregroundStyle(AtlasPalette.umber))
        .textFieldStyle(.plain)
        .padding(8)
        .modifier(AtlasInputWell(focused: searchFocused, border: (AtlasPalette.line.opacity(0.55), 0.8)))
        .focused($searchFocused)
        .onChange(of: query) { _, _ in target = nil }
      if let candidate = candidates.first(where: { $0.id == target }) {
        HStack(spacing: 6) {
          candidateLabel(candidate)
          Button { target = nil } label: {
            Image(systemName: "xmark").frame(width: 22, height: 22)
          }.buttonStyle(AssistantGhostStyle(pill: true)).accessibilityLabel(AtlasL10n.CardLinks.clearTarget)
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 3)
        .background(AtlasPalette.gold.opacity(0.12), in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.38)))
      } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        if matches.isEmpty {
          Text(AtlasL10n.CardLinks.noMatches).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        } else {
          let matchList = VStack(alignment: .leading, spacing: 3) {
            ForEach(matches) { candidate in
              Button { target = candidate.id } label: { candidateLabel(candidate) }.buttonStyle(.plain)
            }
          }
          ViewThatFits(in: .vertical) {
            matchList
            ScrollView { matchList }.frame(height: 126)
          }
          .frame(maxHeight: 126)
        }
      }
      HStack {
        Text(AtlasL10n.CardLinks.relation).foregroundStyle(AtlasPalette.umber)
        Menu {
          ForEach(MapRelation.allCases) { item in Button(item.label) { relation = item } }
        } label: {
          AtlasMenuPillLabel(title: relation.label)
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
        Spacer()
        Button(AtlasL10n.CardLinks.connect) {
          guard let target else { return }
          change {
            try connect(target, relation)
            query = ""
            self.target = nil
          }
        }
        .buttonStyle(PaperButton(primary: true, compact: true))
        .disabled(target == nil)
      }
      if let error {
        Text(error).font(.subheadline).foregroundStyle(AtlasPalette.terracotta)
      }
    }
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .padding(16)
    .frame(width: 416)
    .fixedSize(horizontal: false, vertical: true)
    .background(AtlasPalette.paper)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.58), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .task { reload() }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { _ in reload() }
  }

  private func relationsContent(_ summary: BoardCardGraphSummary) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      let neighbors = neighbors(in: summary)
      if !neighbors.isEmpty { miniGraph(neighbors) }
      if !links.isEmpty { heading(AtlasL10n.Synthesis.explicit, links.count) }
      linkSection(AtlasL10n.CardLinks.outgoing, links: links.filter { $0.fromCardID == card.id }, outgoing: true)
      linkSection(AtlasL10n.CardLinks.incoming, links: links.filter { $0.toCardID == card.id }, outgoing: false)
      graphSections(summary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func heading(_ title: String, _ count: Int) -> some View {
    HStack(spacing: 6) {
      Text(title).font(.subheadline.weight(.semibold))
      Text(String(count))
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(AtlasPalette.umber)
        .padding(.horizontal, 6.5).padding(.vertical, 1.5)
        .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.65) }
    }.accessibilityElement(children: .combine)
  }

  @ViewBuilder private func graphSections(_ graph: BoardCardGraphSummary) -> some View {
    if !graph.backlinks.isEmpty {
      heading(AtlasL10n.Synthesis.backlinks, graph.backlinks.count)
      ForEach(graph.backlinks) { source in
        Button { jump(source.sourceCanvasID, source.sourceCardID) } label: {
          VStack(alignment: .leading, spacing: 3) {
            HStack {
              Text(source.sourceCardTitle).foregroundStyle(AtlasPalette.blueInk)
              if !source.isCurrentCanvas {
                Text(source.sourceCanvasTitle).font(.caption).foregroundStyle(AtlasPalette.umber)
                  .padding(.horizontal, 6).background(AtlasPalette.paperInset, in: Capsule(style: .circular))
              }
            }
            Text(source.snippet).font(.caption).foregroundStyle(AtlasPalette.umber)
          }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel([source.sourceCardTitle, source.sourceCanvasTitle, source.snippet].joined(separator: " · "))
          .accessibilityIdentifier("card.backlink." + source.sourceCardID)
      }
    }
    if !graph.unlinkedMentions.isEmpty {
      DisclosureGroup(isExpanded: Binding(get: { expandedMentions ?? (graph.unlinkedMentions.count <= 3) },
        set: { expandedMentions = $0 })) {
        ForEach(graph.unlinkedMentions) { mention in
          HStack(spacing: 8) {
            Button { jump(mention.sourceCanvasID, mention.sourceCardID) } label: {
              VStack(alignment: .leading, spacing: 3) {
                HStack {
                  Text(mention.sourceCardTitle).foregroundStyle(AtlasPalette.blueInk)
                  if !mention.isCurrentCanvas {
                    Text(mention.sourceCanvasTitle).font(.caption).foregroundStyle(AtlasPalette.umber)
                  }
                }.lineLimit(1)
                Text(mention.snippet, highlighting: mention.matchedText)
                  .font(.caption).foregroundStyle(AtlasPalette.umber).lineLimit(2)
              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let convert {
              Button(AtlasL10n.CardLinks.linkMention) { change { try convert(mention) } }
                .buttonStyle(AtlasChipButtonStyle(emphasized: true)).fixedSize()
                .accessibilityIdentifier("card.links.convertUnlinked." + mention.sourceCardID)
            }
          }.padding(.vertical, 3)
        }
      } label: {
        heading(AtlasL10n.CardLinks.unlinked, graph.unlinkedMentions.count)
          .accessibilityIdentifier("card.links.unlinked")
      }
    }
    if !graph.otherBoards.isEmpty {
      heading(AtlasL10n.Synthesis.presence, graph.otherBoards.count)
      ForEach(graph.otherBoards) { board in
        Button { jump(board.canvasID, board.placementID) } label: {
          Label(board.canvasTitle, systemImage: "rectangle.on.rectangle").lineLimit(1)
            .foregroundStyle(AtlasPalette.umber).padding(.horizontal, 10).padding(.vertical, 5)
            .background(AtlasPalette.gold.opacity(0.12), in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.4)))
        }.buttonStyle(.plain).accessibilityIdentifier("card.presence." + board.placementID)
      }
    }
  }

  private func candidateLabel(_ candidate: Candidate) -> some View {
    HStack {
      Text(candidate.title, highlighting: query).lineLimit(1)
      Spacer(minLength: 8)
      if let region = candidate.region {
        Text(region, highlighting: query).font(.caption).foregroundStyle(AtlasPalette.umber).lineLimit(1)
      }
    }
    .padding(.vertical, 4)
    .contentShape(Rectangle())
  }

  @ViewBuilder private func linkSection(_ heading: String, links: [BoardCardLink], outgoing: Bool) -> some View {
    if !links.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text(heading).font(.caption.weight(.semibold))
          Text(verbatim: String(links.count)).font(.caption).monospacedDigit()
            .padding(.horizontal, 6)
            .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
        }
        .foregroundStyle(AtlasPalette.umber)
        .accessibilityElement(children: .combine)
        ForEach(links) { link in
          HStack(alignment: .top, spacing: 10) {
            Button {
              open(outgoing ? link.toCardID : link.fromCardID)
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(outgoing ? link.toTitle : link.fromTitle).lineLimit(1).foregroundStyle(AtlasPalette.blueInk)
                if !link.note.isEmpty {
                  Text(link.note).font(.caption).lineLimit(2).foregroundStyle(AtlasPalette.umber)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text(link.relationLabel).font(.caption).foregroundStyle(AtlasPalette.umber).lineLimit(1)
            Button {
              change { try remove(link.id) }
            } label: {
              Image(systemName: "minus.circle").foregroundStyle(AtlasPalette.umber)
            }
            .buttonStyle(.plain)
            .help(AtlasL10n.CardLinks.remove)
            .accessibilityLabel(AtlasL10n.CardLinks.remove)
          }
          .padding(.vertical, 4)
        }
      }
    }
  }

  private func reload() {
    do {
      summary = try load()
      error = nil
    } catch {
      self.error = AtlasL10n.CardLinks.loadFailed
    }
  }

  private func change(_ mutation: () throws -> Void) {
    do {
      try mutation()
      reload()
    } catch let AtlasStoreError.invalid(message) {
      error = message
    } catch {
      self.error = AtlasL10n.CardLinks.saveLinkFailed
    }
  }
}

private extension CardRelationsPopover {
  struct Neighbor: Identifiable {
    let id, title: String
    var boardID: String?
    var boardTitle: String?
  }

  func neighbors(in graph: BoardCardGraphSummary) -> [Neighbor] {
    var seen: Set<String> = [card.id]
    let semantic = graph.links.map { link in
      link.fromCardID == card.id ? Neighbor(id: link.toCardID, title: link.toTitle)
        : Neighbor(id: link.fromCardID, title: link.fromTitle)
    }
    let incoming = graph.backlinks.map { source in
      Neighbor(id: source.sourceCardID, title: source.sourceCardTitle,
        boardID: source.isCurrentCanvas ? nil : source.sourceCanvasID,
        boardTitle: source.isCurrentCanvas ? nil : source.sourceCanvasTitle)
    }
    return Array((semantic + incoming).filter { seen.insert($0.id).inserted }.prefix(12))
  }

  func miniGraph(_ neighbors: [Neighbor]) -> some View {
    GeometryReader { proxy in
      let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
      let rx = max(68, center.x - 52)
      let ry: CGFloat = 80
      let points = neighbors.indices.map { index in
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(neighbors.count)
        return CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle))
      }
      ZStack {
        Canvas { context, _ in
          // Subtle astrolabe orbit ring
          let ringRect = CGRect(x: center.x - rx * 0.72, y: center.y - ry * 0.72, width: rx * 1.44, height: ry * 1.44)
          context.stroke(Path(ellipseIn: ringRect), with: .color(AtlasPalette.gold.opacity(0.18)),
                         style: StrokeStyle(lineWidth: 0.75, dash: [3, 5]))
          // Gentle quadratic Bezier spokes
          for (idx, point) in points.enumerated() {
            var spoke = Path()
            spoke.move(to: center)
            let dx = point.x - center.x, dy = point.y - center.y
            let ctrl = CGPoint(x: (center.x + point.x) / 2 - dy * 0.08, y: (center.y + point.y) / 2 + dx * 0.08)
            spoke.addQuadCurve(to: point, control: ctrl)
            let isCross = neighbors[idx].boardID != nil
            context.stroke(spoke, with: .color(isCross ? AtlasPalette.linkGold.opacity(0.55) : AtlasPalette.umber.opacity(0.32)),
                           style: StrokeStyle(lineWidth: isCross ? 1.25 : 1.0, dash: isCross ? [4, 3] : []))
          }
        }.allowsHitTesting(false)
        Text(title)
          .font(AtlasTypeface.reading.font(12.5).weight(.semibold))
          .lineLimit(1)
          .frame(maxWidth: 144)
          .padding(.horizontal, 14).padding(.vertical, 6.5)
          .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AtlasPalette.gold.opacity(0.92), lineWidth: 1.4))
          .overlay {
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
              .strokeBorder(AtlasPalette.gold.opacity(0.32), lineWidth: 0.7)
              .padding(2.5)
          }
          .shadow(color: AtlasPalette.shadowInk.opacity(0.08), radius: 4, y: 1.5)
          .position(center)
        ForEach(Array(neighbors.enumerated()), id: \.element.id) { index, node in
          let isCross = node.boardID != nil
          Button {
            if let board = node.boardID { jump(board, node.id) } else { open(node.id) }
          } label: {
            VStack(spacing: 1.5) {
              Text(node.title).font(.system(size: 11, weight: .medium))
              if let badge = node.boardTitle {
                Text(badge).font(.system(size: 9.5, weight: .medium)).foregroundStyle(AtlasPalette.linkGold)
                  .padding(.horizontal, 5).padding(.vertical, 1)
                  .background(AtlasPalette.gold.opacity(0.16), in: Capsule(style: .circular))
              }
            }.lineLimit(1).frame(maxWidth: 84).padding(.horizontal, 7).padding(.vertical, 4.5)
              .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
              .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(isCross ? AtlasPalette.linkGold.opacity(0.65) : AtlasPalette.sage.opacity(0.75),
                    style: StrokeStyle(lineWidth: 0.9, dash: isCross ? [3, 2] : []))
              }
              .shadow(color: AtlasPalette.shadowInk.opacity(0.06), radius: 2.5, y: 1)
          }
          .buttonStyle(.plain).help([node.title, node.boardTitle].compactMap { $0 }.joined(separator: " · "))
          .accessibilityIdentifier("card.relations.node." + node.id).position(points[index])
        }
      }
    }
    .frame(height: 214)
    .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .strokeBorder(AtlasPalette.line.opacity(0.5), lineWidth: 0.75)
        .allowsHitTesting(false)
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("card.relations.miniGraph")
  }
}
