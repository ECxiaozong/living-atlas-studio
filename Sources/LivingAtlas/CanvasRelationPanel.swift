import AtlasCore
import SwiftUI

struct RelationEntranceVisit: Identifiable {
  let id = UUID()
  let entrance: String
  let source: CanvasRelationSource
}

struct CanvasRelationPanel: View {
  let source: CanvasRelationSource
  let store: AtlasStore
  var locate: ((RelationEntranceVisit) -> Void)?
  @ViewState private var entrances: [String: String] = [:]
  @ViewState private var locationError: String?
  @ViewState private var opened: CanvasRelationSource.Endpoint?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: opened?.title ?? source.title, icon: "point.3.connected.trianglepath.dotted") {
        if opened != nil { Button(AtlasL10n.Canvas.返回关系) { opened = nil }.buttonStyle(AtlasChipButtonStyle()) }
        Button(AtlasL10n.Canvas.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true)).keyboardShortcut(.cancelAction)
      }
      if let opened, let kind = documentKind(opened) {
        if let ordinal = opened.ordinal { AtlasStamp(title: AtlasL10n.Canvas.版本(String(ordinal))) }
        CanvasCitationDetail(store: store, endpoint: opened, kind: kind).id(opened.id)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if let locationError { Text(locationError).foregroundStyle(AtlasPalette.umber) }
            Text((source.from.title ?? String(source.from.quote.prefix(60))) + (source.directed ? " → " : " ↔ ") +
                 (source.to.title ?? String(source.to.quote.prefix(60))))
              .font(.system(.headline, design: .serif)).textSelection(.enabled)
            let basis = ["direct_source": AtlasL10n.Canvas.直接来源, "synthesis": AtlasL10n.Canvas.综合判断, "exploratory": AtlasL10n.Canvas.探索性联想]
            AtlasFlowLayout {
              AtlasStamp(title: source.kind.label, ink: source.kind.paperInk)
              AtlasStamp(title: basis[source.epistemicKind] ?? AtlasL10n.Canvas.依据性质未知)
              AtlasStamp(title: source.directed ? AtlasL10n.Canvas.有方向 : AtlasL10n.Canvas.无方向)
            }
            if !source.explanation.isEmpty { Text(source.explanation).textSelection(.enabled) }
            AtlasDisclosureCard(title: AtlasL10n.Canvas.关系版本与提出者) {
              let actor = ["user": AtlasL10n.Canvas.用户, "ai": "AI", "cli": AtlasL10n.Canvas.命令行, "system": AtlasL10n.Canvas.系统, "importer": AtlasL10n.Canvas.导入记录]
              Text(AtlasL10n.Canvas.relationCredit(source.ordinal, actor[source.actorKind] ?? source.actorKind))
                .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            }
            endpoint(source.from, title: source.directed ? AtlasL10n.Canvas.起点依据 : AtlasL10n.Canvas.第一项依据)
            endpoint(source.to, title: source.directed ? AtlasL10n.Canvas.终点依据 : AtlasL10n.Canvas.第二项依据)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.padding(20).frame(minWidth: opened == nil ? 480 : 580, minHeight: opened == nil ? 320 : 440).background(AtlasPalette.paper)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(
          LinearGradient(
            colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.55), AtlasPalette.gold.opacity(0.08)],
            startPoint: .leading, endPoint: .trailing
          )
        )
        .frame(height: 1.5)
    }
    .onAppear {
      guard locate != nil else { return }
      do { entrances = try store.relationEntrances(source) }
      catch { locationError = error.localizedDescription }
    }
  }
  private func documentKind(_ value: CanvasRelationSource.Endpoint) -> CanvasCitation.Kind? {
    guard ["whole", "text", "pdf_rects"].contains(value.selector ?? "") else { return nil }
    return value.documentKind.flatMap(CanvasCitation.Kind.init(rawValue:))
  }
  private func endpoint(_ value: CanvasRelationSource.Endpoint, title: String) -> some View {
    AtlasSectionCard {
      Text(title + (value.ordinal.map { AtlasL10n.Canvas.版本2(String($0)) } ?? ""))
        .font(AtlasTypeface.reading.font(15).weight(.medium))
      if let title = value.title {
        Text(title).font(.system(size: 12.5)).foregroundStyle(AtlasPalette.umber)
      }
      if value.selector == "whole" {
        Text(AtlasL10n.Canvas.整份文档).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
      } else {
        if value.selector == "pdf_rects" || value.selector == "text" {
          Text(AtlasL10n.Canvas.选定片段).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
        }
        AtlasQuoteCallout(text: value.quote, lineLimit: nil).textSelection(.enabled)
      }
      HStack(spacing: 8) {
        if documentKind(value) != nil {
          Button(AtlasL10n.Canvas.打开当时的原文) { opened = value }
            .buttonStyle(PaperButton(compact: true))
            .accessibilityLabel(AtlasL10n.Canvas.打开原文(title))
        }
        if let locate, locationError == nil {
          if let entrance = entrances[value.id] {
            Button(AtlasL10n.Canvas.定位画布卡片) { locate(.init(entrance: entrance, source: source)); dismiss() }
              .buttonStyle(AtlasChipButtonStyle(emphasized: true))
              .accessibilityLabel(AtlasL10n.Canvas.定位的画布卡片(title))
          } else {
            Text(AtlasL10n.Canvas.这张画布卡片已不存在).font(.system(size: 11.5)).foregroundStyle(AtlasPalette.umber)
          }
        }
      }
    }
  }
}

struct CanvasRelationFields: View {
  let edge: MapEdge
  let save: (MapRelation, String, Bool) -> Void
  @ViewState private var note: String
  let compact: Bool

  init(edge: MapEdge, compact: Bool = false, save: @escaping (MapRelation, String, Bool) -> Void) {
    self.edge = edge
    self.compact = compact
    self.save = save
    _note = ViewState(initialValue: edge.explanation)
  }

  private var kind: MapRelation { edge.relationKind ?? .related_to }

  var body: some View {
    if compact {
      HStack(spacing: 5) {
        Menu {
          ForEach(MapRelation.allCases) { relation in
            Button(relation.label) { save(relation, note, false) }
          }
          if edge.directed {
            Divider()
            Button(AtlasL10n.Canvas.互换方向) { save(kind, note, true) }
          }
        } label: { Text(edge.label) }
          .fixedSize().help(AtlasL10n.Canvas.关系2)
        AtlasTextField(AtlasL10n.Canvas.关系说明, text: $note)
          .onSubmit { if note != edge.explanation { save(kind, note, false) } }
        if note != edge.explanation {
          Button { save(kind, note, false) } label: { Image(systemName: "checkmark") }
            .buttonStyle(AtlasChipButtonStyle()).accessibilityLabel(AtlasL10n.Canvas.保存说明)
        }
      }
    } else {
    VStack(alignment: .leading, spacing: 8) {
      AtlasFlowLayout {
        ForEach(MapRelation.allCases) { relation in
          AtlasPillOption(title: relation.label, ink: relation.paperInk, selected: kind == relation) {
            if relation != kind { save(relation, note, false) }
          }.accessibilityLabel(relation.label)
        }
      }
      AtlasTextField(AtlasL10n.Canvas.关系说明, text: $note)
        .onSubmit { if note != edge.explanation { save(kind, note, false) } }
      HStack {
        if edge.directed {
          Button(AtlasL10n.Canvas.互换方向) { save(kind, note, true) }.buttonStyle(AtlasChipButtonStyle())
        }
        Spacer()
        Button(AtlasL10n.Canvas.保存说明) { save(kind, note, false) }
          .buttonStyle(AtlasChipButtonStyle()).disabled(note == edge.explanation)
      }
    }
    }
  }
}

extension MapRelation {
  var paperInk: Color {
    switch self {
    case .compares: AtlasPalette.blueInk
    case .depends_on: BoardTag.Color.ochre.ink
    case .related_to: AtlasPalette.umber
    case .supports: AtlasPalette.sage
    case .critiques, .contradicts: AtlasPalette.terracotta
    case .analogous_to, .reinterprets: BoardTag.Color.plum.ink
    }
  }
}

struct CanvasRelationOptions: View {
  @Binding var kind: MapRelation

  var body: some View {
    AtlasSectionCard(title: AtlasL10n.Canvas.关系2) {
      AtlasFlowLayout {
        ForEach(MapRelation.allCases) { relation in
          AtlasPillOption(title: relation.label, icon: relation.directed ? "arrow.right" : "arrow.left.and.right",
            ink: relation.paperInk, selected: kind == relation) { kind = relation }
            .accessibilityLabel(relation.label)
            .accessibilityHint(relation.directed ? AtlasL10n.Canvas.从起点指向终点 : AtlasL10n.Canvas.无方向)
        }
      }
    }
  }
}
