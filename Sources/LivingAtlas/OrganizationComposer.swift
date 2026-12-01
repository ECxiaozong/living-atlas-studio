import AtlasCore
import SwiftUI

struct OrganizationComposer: View {
  let scope: OrganizationScope
  @Binding var edits: [OrganizationEdit]
  @ViewState private var target = ""
  @ViewState private var peer = ""
  @ViewState private var chosenRegion = ""
  @ViewState private var type = OrganizationAction.move
  @ViewState private var relation = MapRelation.compares
  @ViewState private var reason = ""
  @ViewState private var words = ""
  @ViewState private var x = ""
  @ViewState private var y = ""
  @ViewState private var prerequisite = ""
  @ViewState private var issue = ""
  private var object: OrganizationObject? { scope.objects.first { $0.id == target } }
  private var targets: [OrganizationObject] { scope.objects.filter { scope.canEdit($0, action: type) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      AtlasSectionCard(title: AtlasL10n.Organize.修改) {
        AtlasFlowLayout {
          ForEach(scope.allowed, id: \.self) { action in
            AtlasPillOption(title: action.label, selected: action == type) { type = action }
          }
        }
      }
      if targets.isEmpty {
        Text(AtlasL10n.Organize.所选范围内没有适用于("\(type.label)"))
          .font(.system(size: 12))
          .foregroundStyle(AtlasPalette.umber)
      } else {
        choiceMenu(AtlasL10n.Organize.材料, selection: $target, options: targets.map { ($0.id, displayTitle($0)) })
      }
      if let o = object {
        if type == .move || type == .addEntrance {
          HStack(spacing: 8) {
            Text(AtlasL10n.Organize.横坐标)
            AtlasTextField(AtlasL10n.Organize.横坐标, text: $x)
            Text(AtlasL10n.Organize.纵坐标)
            AtlasTextField(AtlasL10n.Organize.纵坐标, text: $y)
          }
          if Double(x)?.isFinite != true { Text(AtlasL10n.Organize.横坐标需要填写数字).font(.caption) }
          if Double(y)?.isFinite != true { Text(AtlasL10n.Organize.纵坐标需要填写数字).font(.caption) }
        }
        if type == .rewrite {
          Text(o.body).font(AtlasTypeface.reading.font(13)).foregroundStyle(AtlasPalette.umber).textSelection(.enabled)
          AtlasTextArea(text: $words, placeholder: AtlasL10n.Organize.修改后的正文, label: AtlasL10n.Organize.修改后的正文).frame(height: 90)
        }
        if type == .addEntrance {
          choiceMenu(AtlasL10n.Organize.分组, selection: $chosenRegion, options: scope.regions.map { ($0.id, $0.title) })
        }
        if type == .relate {
          let peers = scope.objects.filter { $0.target != o.target && scope.canEdit($0, action: .relate) }
          choiceMenu(AtlasL10n.Organize.另一材料, selection: $peer, options: peers.map { ($0.id, displayTitle($0)) })
          CanvasRelationOptions(kind: $relation)
        }
      }
      AtlasTextField(AtlasL10n.Organize.为什么需要这项修改, text: $reason)
      if !edits.isEmpty {
        choiceMenu(AtlasL10n.Organize.需要先采用, selection: $prerequisite,
          options: [("", AtlasL10n.Organize.无前置项)] + edits.map { ($0.id, $0.action.label + " · " + $0.reason) })
      }
      Button(AtlasL10n.Organize.加入提案) { add() }
        .buttonStyle(PaperButton(compact: true))
        .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || object == nil)
      if !issue.isEmpty { Text(issue).font(.system(size: 12)).foregroundStyle(AtlasPalette.terracotta) }
      ForEach(edits) { e in
        HStack {
          Text(e.action.label + " · " + e.reason).font(AtlasTypeface.reading.font(13))
          Spacer()
          Button(AtlasL10n.Organize.移出) {
            edits.removeAll { $0.id == e.id }
            prerequisite = ""
          }
          .buttonStyle(AtlasChipButtonStyle())
          .disabled(edits.contains { $0.requires.contains(e.id) })
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(AtlasPalette.paperInset.opacity(0.50), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      }
    }.onAppear {
      type = scope.allowed.first ?? .move
      chosenRegion = scope.regions.first?.id ?? ""
      target = targets.first?.id ?? ""
      sync()
    }.onChange(of: target) { _, _ in sync() }.onChange(of: type) { _, _ in
      if !targets.contains(where: { $0.id == target }) { target = targets.first?.id ?? "" }
      sync()
    }
  }
  private func displayTitle(_ object: OrganizationObject) -> String {
    object.title.isEmpty ? AtlasL10n.Organize.无标题卡片 : object.title
  }

  private func choiceMenu(_ label: String, selection: Binding<String>, options: [(id: String, title: String)]) -> some View {
    HStack(spacing: 8) {
      Text(label).foregroundStyle(AtlasPalette.umber)
      Menu {
        ForEach(options, id: \.id) { option in
          Button { selection.wrappedValue = option.id } label: {
            if selection.wrappedValue == option.id { Label(option.title, systemImage: "checkmark") }
            else { Text(option.title) }
          }
        }
      } label: {
        AtlasMenuPillLabel(title: options.first { $0.id == selection.wrappedValue }?.title ?? AtlasL10n.Organize.未选择)
      }
      .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
      .accessibilityLabel(label)
      .disabled(options.isEmpty)
    }
  }

  private func sync() {
    guard let o = object else { return }
    x = String(Int(o.x) + 288)
    y = String(Int(o.y) + (type == .move ? 0 : 144))
    peer = scope.objects.first { $0.target != o.target && scope.canEdit($0, action: .relate) }?.id ?? ""
    words = o.body
  }
  private func add() {
    guard let o = object else { return }
    let px = Double(x)
    let py = Double(y)
    if (type == .move || type == .addEntrance) && (px?.isFinite != true || py?.isFinite != true) {
      return
    }
    if type == .rewrite && (!o.mayRewrite || words == o.body) {
      issue = AtlasL10n.Organize.请选择解释或笔记
      return
    }
    if type == .relate && peer.isEmpty || type == .addEntrance && chosenRegion.isEmpty {
      issue = AtlasL10n.Organize.请再选一张卡片或一个分组
      return
    }
    edits.append(
      .init(
        action: type, target: o.id, reason: reason, peer: type == .relate ? peer : nil,
        region: type == .addEntrance ? chosenRegion : nil, body: type == .rewrite ? words : nil,
        relation: type == .relate ? relation.rawValue : nil,
        x: type == .move || type == .addEntrance ? px : nil,
        y: type == .move || type == .addEntrance ? py : nil,
        requires: prerequisite.isEmpty ? [] : [prerequisite]))
    issue = ""
    reason = ""
    prerequisite = ""
  }
}
