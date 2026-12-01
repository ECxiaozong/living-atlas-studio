import AtlasCore
import SwiftUI

struct BoardTemplatePickerSheet: View {
  let canFillCurrent: Bool
  let availableHeight: CGFloat
  let create: (BoardTemplateCatalog.Template, String, Bool) throws -> Void

  @Environment(\.dismiss) private var dismiss
  @ViewState private var selected = BoardTemplateCatalog.templates[0]
  @ViewState private var title = BoardTemplateCatalog.templates[0].title
  @ViewState private var error: String?

  private var validTitle: Bool { (1...240).contains(title.trimmingCharacters(in: .whitespacesAndNewlines).count) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSheetHeader(AtlasL10n.BoardTemplates.gallery, icon: "square.grid.2x2")
      ScrollView {
        LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
          ForEach(BoardTemplateCatalog.templates, content: templateCard)
        }
        .padding(2)
      }
      .frame(height: min(510, max(170, availableHeight - 225)))

      PaperRule()
      VStack(alignment: .leading, spacing: 5) {
        Text(AtlasL10n.Boards.title)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(AtlasPalette.ink)
        AtlasTextField(AtlasL10n.Boards.title, text: $title)
      }
      .onChange(of: title) { _, _ in error = nil }

      if let error {
        Text(error)
          .font(.system(size: 12))
          .foregroundStyle(AtlasPalette.terracotta)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(spacing: 8) {
        Button(AtlasL10n.Navigation.取消) { dismiss() }
          .buttonStyle(PaperButton()).keyboardShortcut(.cancelAction)
        Spacer()
        if canFillCurrent {
          Button(AtlasL10n.BoardTemplates.fill) { submit(inCurrent: true) }
            .buttonStyle(PaperButton()).disabled(!validTitle)
        }
        Button(AtlasL10n.BoardTemplates.create) { submit(inCurrent: false) }
          .buttonStyle(PaperButton(primary: true)).keyboardShortcut(.defaultAction).disabled(!validTitle)
      }
    }
    .padding(22)
    .frame(width: 690)
    .background(AtlasPalette.cream)
  }

  private func templateCard(_ template: BoardTemplateCatalog.Template) -> some View {
    let picked = selected.id == template.id
    let style = AtlasPalette.regionStyle(for: template.id)
    let frame = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let regionTitles = template.regionTitles()
    return Button {
      if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title == selected.title {
        title = template.title
      }
      selected = template
      error = nil
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 8) {
          Image(systemName: template.icon)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(style.badgeInk)
            .frame(width: 28, height: 28)
            .background(style.badgeBg, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
          Spacer()
          Text(AtlasL10n.BoardTemplates.regionCount(regionTitles.count))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(AtlasPalette.umber)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(AtlasPalette.paperHeader, in: Capsule())
          Image(systemName: picked ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 13))
            .foregroundStyle(picked ? AtlasPalette.blueInk : AtlasPalette.umber)
            .accessibilityHidden(true)
        }
        Text(template.title)
          .font(AtlasTypeface.reading.font(16).weight(.semibold))
          .foregroundStyle(AtlasPalette.ink)
        Text(template.summary)
          .font(.system(size: 11.5))
          .foregroundStyle(AtlasPalette.umber)
          .fixedSize(horizontal: false, vertical: true)
        PaperRule()
        Text(regionTitles.joined(separator: " · "))
          .font(.system(size: 11))
          .foregroundStyle(AtlasPalette.railInk)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(12)
      .frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
      .background(picked ? AtlasPalette.paperInset : AtlasPalette.paper, in: frame)
      .overlay { frame.strokeBorder(picked ? AtlasPalette.blueInk : AtlasPalette.cardLine, lineWidth: picked ? 1.5 : 1) }
      .contentShape(frame)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(picked ? .isSelected : [])
  }

  private func submit(inCurrent: Bool) {
    do {
      try create(selected, title, inCurrent)
      dismiss()
    } catch {
      self.error = error.localizedDescription
    }
  }
}

extension MapOverview {
  func createTemplateBoard(_ template: BoardTemplateCatalog.Template, title: String, inCurrent: Bool) throws {
    try s.canvasQuestionBuffer.flush()
    let result = try store.createBoard(from: template, title: title, inCurrentCanvas: inCurrent)
    presentationMode.wrappedValue = false
    s.boardTemplatePicker = false
    if result.canvasID != store.canvasID {
      try s.switchCanvas(result.canvasID, jump: .board(result.boardID))
    } else {
      s.canvasViews = try store.canvasViews()
      update()
      setThreadFocus(nil)
      fitDesignBoard(result.boardID)
      focusLayout()
    }
  }
}
