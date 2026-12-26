import AtlasCore
import SwiftUI

struct CardRelationsPopover: View {
  let card: MapEntry
  let title: String
  let candidates: [Candidate]
  let load: () throws -> [BoardCardLink]
  let connect: (String, MapRelation) throws -> Void
  let remove: (String) throws -> Void
  let open: (String) -> Void
  let close: () -> Void

  struct Candidate: Identifiable {
    let id, title: String
    let region: String?
  }

  @ViewState private var links: [BoardCardLink] = []
  @ViewState private var query = ""
  @ViewState private var target: String?
  @ViewState private var relation: MapRelation = .related_to
  @ViewState private var error: String?
  @ViewState private var loaded = false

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
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          Text(AtlasL10n.CardLinks.panel).font(.headline)
          Text(title).font(.subheadline).foregroundStyle(AtlasPalette.umber).lineLimit(1)
        }
        Spacer()
        Button(action: close) {
          Image(systemName: "xmark").frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .foregroundStyle(AtlasPalette.umber)
        .accessibilityLabel(AtlasL10n.Canvas.关闭)
      }
      if !links.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            linkSection(AtlasL10n.CardLinks.outgoing, links: links.filter { $0.fromCardID == card.id }, outgoing: true)
            linkSection(AtlasL10n.CardLinks.incoming, links: links.filter { $0.toCardID == card.id }, outgoing: false)
          }
        }
        .frame(maxHeight: 230)
      } else if loaded {
        Text(AtlasL10n.CardLinks.empty).font(.subheadline).foregroundStyle(AtlasPalette.umber)
      }
      Rectangle().fill(AtlasPalette.line.opacity(0.55)).frame(height: 0.8)
      TextField(AtlasL10n.CardLinks.search, text: $query,
        prompt: Text(AtlasL10n.CardLinks.search).foregroundStyle(AtlasPalette.umber))
        .textFieldStyle(.plain)
        .padding(8)
        .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.55), 0.8)))
        .onChange(of: query) { _, _ in target = nil }
      if let candidate = candidates.first(where: { $0.id == target }) {
        HStack(spacing: 6) {
          candidateLabel(candidate)
          Button { target = nil } label: {
            Image(systemName: "xmark").frame(width: 22, height: 22)
          }.buttonStyle(AssistantGhostStyle(pill: true)).accessibilityLabel(AtlasL10n.CardLinks.clearTarget)
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 3)
        .background(AtlasPalette.gold.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(AtlasPalette.gold.opacity(0.38)))
      } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        if matches.isEmpty {
          Text(AtlasL10n.CardLinks.noMatches).font(.subheadline).foregroundStyle(AtlasPalette.umber)
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 3) {
              ForEach(matches) { candidate in
                Button { target = candidate.id } label: { candidateLabel(candidate) }.buttonStyle(.plain)
              }
            }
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
    .frame(width: 406)
    .background(AtlasPalette.paper)
    .task { reload() }
    .onReceive(NotificationCenter.default.publisher(for: .atlasAgentCommitted)) { _ in reload() }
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
            .background(AtlasPalette.paperInset, in: Capsule())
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
      links = try load()
      loaded = true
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
