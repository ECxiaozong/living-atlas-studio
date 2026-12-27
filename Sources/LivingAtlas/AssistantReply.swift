import AtlasCore
import SwiftUI

struct AssistantGhostStyle: ButtonStyle {
  var pill = false
  func makeBody(configuration: Configuration) -> some View {
    Face(configuration: configuration, pill: pill)
  }

  private struct Face: View {
    let configuration: Configuration
    let pill: Bool
    @ViewState private var hovering = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
      let shape = RoundedRectangle(cornerRadius: pill ? 22 : 6, style: .continuous)
      let highlighted = hovering || configuration.isPressed
      configuration.label
        .foregroundStyle(highlighted ? AtlasPalette.blueInk : AtlasPalette.railInk)
        .background(highlighted ? AtlasPalette.paperHeader : (pill ? AtlasPalette.paper.opacity(0.76) : .clear), in: shape)
        .overlay { shape.strokeBorder(AtlasPalette.line.opacity(highlighted ? 0.72 : (pill ? 0.43 : 0)), lineWidth: 0.8) }
        .contentShape(shape).opacity(enabled ? 1 : 0.55)
        .onHover { hovering = $0 }
    }
  }
}

struct AssistantReply: View {
  typealias L = AtlasL10n.Collaborator
  let message: BoardConversation.Message
  let streaming: Bool
  let locate: (String) -> Void
  let paste: () -> Void
  @ViewState private var height: CGFloat = 24
  @ViewState private var copied: UUID?

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      AnswerReader(text: message.text, streaming: streaming, zoom: 0.91,
                   measured: { height = max(22, $0) }, naturalCanvasHeight: true, wrapCodeBlocks: true)
        .frame(height: height)
      AtlasPalette.line.opacity(0.32).frame(height: 0.5).padding(.vertical, 4)
      if let first = message.sources.first {
        HStack(spacing: 5) {
          Button { locate(first.id) } label: {
            HStack(spacing: 5) {
              Image(systemName: "rectangle.on.rectangle")
              Text(first.title).lineLimit(1)
              Image(systemName: "arrow.up.right").font(.system(size: 8))
            }.font(.system(size: 10.5)).padding(.horizontal, 8).frame(height: 21)
          }.buttonStyle(AssistantGhostStyle(pill: true)).help(L.source(first.title))
            .accessibilityLabel(L.source(first.title))
          if message.sources.count > 1 {
            Menu {
              ForEach(message.sources.dropFirst()) { source in Button(source.title) { locate(source.id) } }
            } label: { Text(verbatim: "+\(message.sources.count - 1)") }
              .fixedSize().menuStyle(.borderlessButton).font(.caption)
              .accessibilityLabel(AtlasL10n.Collaborator.multiple(message.sources.count - 1))
          }
        }
      }
      HStack(spacing: 4) {
        Button {
          NSPasteboard.general.clearContents()
          if NSPasteboard.general.setString(message.text, forType: .string) { copied = UUID() }
        } label: {
          Label(copied == nil ? L.copy : L.copied, systemImage: copied == nil ? "doc.on.doc" : "checkmark")
            .padding(.horizontal, 6).frame(height: 24)
        }.help(L.copy)
        Button(action: paste) {
          Label(L.paste, systemImage: "rectangle.badge.plus").padding(.horizontal, 6).frame(height: 24)
        }.help(L.paste)
      }.labelStyle(.titleAndIcon).font(.system(size: 11)).buttonStyle(AssistantGhostStyle()).disabled(streaming)
    }
    .task(id: copied) {
      guard copied != nil else { return }
      do { try await Task.sleep(for: .seconds(1.5)); copied = nil } catch {}
    }
  }
}

struct AssistantProposal: View {
  typealias L = AtlasL10n.Collaborator
  let preview: BoardConversation.Preview
  let toggle: (Int) -> Void
  let apply: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(L.preview, systemImage: "square.stack.3d.up")
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(AtlasPalette.blueInk)
      ForEach(preview.edits.indices, id: \.self) { i in
        let edit = preview.edits[i]
        let target = preview.context.cards.first { $0.id == edit.target }
        let selected = preview.selected.contains(i)
        Button { toggle(i) } label: {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
              .foregroundStyle(selected ? AtlasPalette.blueInk : AtlasPalette.line)
            VStack(alignment: .leading, spacing: 5) {
              let ink = edit.op == .update ? AtlasPalette.terracotta : AtlasPalette.sage
              Text(kind(edit.op)).font(.system(size: 10, weight: .semibold)).foregroundStyle(ink)
                .padding(.horizontal, 6).frame(height: 17).background(ink.opacity(0.09), in: Capsule(style: .circular))
              if edit.op == .connect,
                let from = preview.context.cards.first(where: { $0.id == edit.from }),
                let to = preview.context.cards.first(where: { $0.id == edit.to }) {
                Text(L.connection(BoardConversation.Source(from).title, BoardConversation.Source(to).title,
                  edit.label ?? MapRelation.related_to.label)).font(.system(size: 13, weight: .semibold))
                if let reason = edit.explanation { Text(reason).font(.caption) }
              }
              if edit.op == .update, let target {
                if edit.title != nil { old(target.title) }
                if edit.body != nil && (edit.title == nil || target.title != target.body) { old(target.body) }
                if edit.tags != nil && !target.tags.isEmpty { old(target.tags.map(\.name).joined(separator: " · ")) }
              }
              if let title = edit.title ?? (edit.op == .update ? target?.title : nil) {
                Text(title).font(.system(size: 13, weight: .semibold))
              }
              if let body = edit.body { Text(body).font(.system(size: 12.5)).lineSpacing(2) }
              if let tags = edit.tags { Text(tags.map(\.name).joined(separator: " · ")).font(.caption) }
              if let parent = linkedParent(edit, target: target) {
                Label(L.linked(BoardConversation.Source(parent).title), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                  .font(.system(size: 10)).foregroundStyle(AtlasPalette.blueInk)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.opacity(selected ? 1 : 0.63).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
      HStack {
        Button(L.apply, action: apply).buttonStyle(PaperButton(primary: true, compact: true))
          .disabled(preview.selected.isEmpty)
        Spacer()
        Text(L.undoHint).font(.system(size: 10)).foregroundStyle(AtlasPalette.umber)
      }
    }.padding(13).paperSheet(cornerRadius: 12, elevated: true)
  }

  private func linkedParent(_ edit: CollaboratorEdit, target: CollaboratorContext.Card?) -> CollaboratorContext.Card? {
    if edit.op == .child { return target }
    guard edit.op == .sibling, let id = target?.parent else { return nil }
    return preview.context.cards.first { $0.id == id }
  }

  private func old(_ text: String) -> some View {
    Text(text).strikethrough().foregroundStyle(AtlasPalette.umber).font(.system(size: 11.5))
      .accessibilityLabel(L.before + " " + text)
  }

  private func kind(_ kind: CollaboratorEdit.Kind) -> String {
    switch kind {
    case .connect: L.connect
    case .update: L.update
    case .note: L.note
    case .question: L.mark
    case .child, .sibling: L.add
    }
  }
}
