import AppKit
import AtlasCore
import SwiftUI

/// Native character selection. A locator opened from a conversion reselects the exact stored span.
struct ChatSelectableMessage: NSViewRepresentable {
  let source: ChatArchiveSource
  var highlighted: NSRange?
  let didSelect: (NSRange?) -> Void

  final class Coordinator: NSObject, NSTextViewDelegate {
    var owner: ChatSelectableMessage
    var displayed: String?
    var lastHighlight: NSRange?
    init(_ owner: ChatSelectableMessage) { self.owner = owner }
    func textViewDidChangeSelection(_ note: Notification) {
      guard let text = note.object as? NSTextView else { return }
      let selected = text.selectedRange()
      DispatchQueue.main.async { self.owner.didSelect(selected.length > 0 ? selected : nil) }
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    guard let t = scroll.documentView as? NSTextView else { return scroll }
    t.isEditable = false
    t.isSelectable = true
    t.drawsBackground = false
    t.delegate = context.coordinator
    t.font = NSFont.systemFont(ofSize: 15)
    t.textColor = NSColor(AtlasPalette.ink)
    t.textContainerInset = NSSize(width: 8, height: 8)
    t.setAccessibilityLabel(AtlasL10n.Library.原消息正文)
    scroll.drawsBackground = false
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.owner = self
    guard let t = scroll.documentView as? NSTextView else { return }
    let changedSource = context.coordinator.displayed != source.id
    if changedSource {
      context.coordinator.displayed = source.id
      t.string = source.body
    }
    guard changedSource || context.coordinator.lastHighlight != highlighted else { return }
    context.coordinator.lastHighlight = highlighted
    if let r = highlighted, NSMaxRange(r) <= (source.body as NSString).length {
      t.setSelectedRange(r)
      t.scrollRangeToVisible(r)
    }
  }
}

struct ChatProjectionComposer: View {
  let store: AtlasStore
  let sources: [ChatArchiveSource]
  let onPlan: (ChatProjectionPlan) -> Void
  let onClose: () -> Void
  @ViewState private var sourceID = ""
  @ViewState private var selection: NSRange?
  @ViewState private var collected: [ChatArchiveExcerpt] = []
  @ViewState private var kind: ChatProjectionKind = .excerpt
  @ViewState private var title = ""
  @ViewState private var draft = ""
  @ViewState private var items: [ChatProjectionItem] = []
  @ViewState private var problem = ""
  private var current: ChatArchiveSource? {
    sources.first(where: { $0.id == sourceID }) ?? sources.first
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      AtlasSheetHeader(title: AtlasL10n.Library.从原消息整理, subtitle: AtlasL10n.Library.摘录保留原句, icon: "text.quote") {
        Button(AtlasL10n.Library.返回聊天记录, action: onClose).buttonStyle(PaperButton(compact: true))
      }
      Menu {
        ForEach(sources) { item in
          Button(messageLabel(item)) { sourceID = item.id }
        }
      } label: {
        AtlasMenuPillLabel(title: current.map(messageLabel) ?? AtlasL10n.Library.原消息, icon: "bubble.left", compact: true)
      }
      .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
      .accessibilityLabel(AtlasL10n.Library.原消息)
      .onAppear { sourceID = sources.first?.id ?? "" }
      .onChange(of: sourceID) { _, _ in selection = nil }
      if let source = current {
        ChatSelectableMessage(source: source) { selection = $0 }
          .frame(minHeight: 110, maxHeight: 170).modifier(AtlasInputWell())
        HStack(spacing: 8) {
          Button(AtlasL10n.Library.取所选片段) { if let range = selection { collect(source, range) } }
            .buttonStyle(PaperButton(compact: true))
            .disabled(selection == nil)
          Button(AtlasL10n.Library.取整条消息) {
            collect(source, NSRange(location: 0, length: (source.body as NSString).length))
          }
          .buttonStyle(AtlasChipButtonStyle(emphasized: !source.body.isEmpty))
          .disabled(source.body.isEmpty)
        }
      }
      ForEach(Array(collected.enumerated()), id: \.offset) { i, e in
        HStack(spacing: 8) {
          Text(e.exact).font(AtlasTypeface.reading.font(13)).lineLimit(2)
          Spacer()
          Button(AtlasL10n.Library.移除) { collected.remove(at: i) }
            .buttonStyle(AtlasChipButtonStyle())
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(AtlasPalette.paperInset.opacity(0.60), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      }
      if kind == .excerpt && collected.count > 1 {
        Text(AtlasL10n.Library.原文摘录仅支持单个片段)
          .font(.system(size: 11.5))
          .foregroundStyle(AtlasPalette.terracotta)
      }
      AtlasSectionCard(title: AtlasL10n.Library.条目类型) {
        AtlasFlowLayout {
          ForEach(ChatProjectionKind.allCases, id: \.self) { option in
            AtlasPillOption(title: option.label, selected: kind == option) { kind = option }
          }
        }
      }
      AtlasTextField(AtlasL10n.Library.条目标题, text: $title)
      if kind != .excerpt {
        AtlasTextArea(text: $draft, placeholder: AtlasL10n.Library.写下补充内容, label: AtlasL10n.Library.我的补写正文).frame(height: 84)
      }
      Button(kind == .excerpt ? AtlasL10n.Library.加入原文摘录 : AtlasL10n.Library.加入我的补写) {
        guard !collected.isEmpty else { return }
        let text = kind == .excerpt ? collected[0].exact : draft
        items.append(
          .init(
            kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: text,
            sources: collected))
        collected = []
        draft = ""
        title = ""
        problem = ""
      }
      .buttonStyle(PaperButton(compact: true))
      .disabled(
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || collected.isEmpty
          || (kind == .excerpt
            ? collected.count != 1 : draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      )
      if !items.isEmpty {
        PaperRule()
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
          HStack {
            Text("\(item.kind.label) · \(item.title)").font(AtlasTypeface.reading.font(13.5))
            Spacer()
            Button(AtlasL10n.Library.移除条目) { items.remove(at: i) }
              .buttonStyle(AtlasChipButtonStyle())
          }
        }
        Button(AtlasL10n.Library.预览项变更("\(items.count)")) {
          do {
            onPlan(
              try store.proposeChatProjection(items, permittedVersionIDs: Set(sources.map(\.id))))
          } catch { problem = error.localizedDescription }
        }.buttonStyle(PaperButton(primary: true))
      }
      if !problem.isEmpty { Text(problem).font(.system(size: 12)).foregroundStyle(AtlasPalette.terracotta) }
    }
  }
  private func messageLabel(_ source: ChatArchiveSource) -> String {
    let preview = source.body.trimmingCharacters(in: .whitespacesAndNewlines)
    return ChatArchiveImportView.roleName(source.role) + " · " + (preview.isEmpty ? AtlasL10n.Library.无正文 : String(preview.prefix(40)))
  }

  private func collect(_ source: ChatArchiveSource, _ range: NSRange) {
    do {
      let e = try ChatArchiveExcerpt.capture(source, range: range)
      if !collected.contains(e) { collected.append(e) }
      if title.isEmpty { title = String(e.exact.prefix(22)) }
      problem = ""
    } catch { problem = error.localizedDescription }
  }
}
