import AppKit
import AtlasCore
import SwiftUI

struct AnswerSourcePage: Identifiable {
  let id = UUID()
  let runID, body, title: String
  var initial: NSRange?
  var historical = false
}
struct AnswerSourcePanel: View {
  let page: AnswerSourcePage
  var actionLabel: String? = nil
  let ask: (AnswerExcerpt) -> Void
  @Environment(\.dismiss) var dismiss
  @ViewState private var selected: NSRange?
  @ViewState private var issue = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 8) {
            Text(page.title).font(AtlasTypeface.reading.font(20).weight(.medium))
            if page.historical {
              Text(AtlasL10n.Library.历史版本)
                .font(.system(size: 10.5, weight: .medium, design: .serif))
                .foregroundStyle(AtlasPalette.umber)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(AtlasPalette.umber.opacity(0.11), in: Capsule(style: .circular))
                .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.umber.opacity(0.28), lineWidth: 0.65) }
            }
          }
          Text(page.historical ? AtlasL10n.Library.核对提问时的回答原文 : AtlasL10n.Library.拖选这次追问所依据的原句)
            .font(.system(size: 12)).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        Button(AtlasL10n.Library.关闭) { dismiss() }.buttonStyle(PaperButton(compact: true))
      }
      PaperRule()
      SourceText(bodyText: page.body, initial: page.initial, changed: { selected = $0 })
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.85)
        }
      HStack {
        if !issue.isEmpty { Text(issue).font(.caption).foregroundStyle(AtlasPalette.terracotta) }
        Spacer()
        Button(actionLabel ?? (page.historical ? AtlasL10n.Library.从当时版本追问 : AtlasL10n.Library.用所选片段追问)) {
          let text = page.body as NSString
          guard let range = selected ?? page.initial, range.length > 0,
            NSMaxRange(range) <= text.length
          else { return }
          let start = text.substring(to: range.location).unicodeScalars.count
          do {
            let excerpt = try AnswerExcerpt(
              runID: page.runID, body: page.body, start: start,
              end: start + text.substring(with: range).unicodeScalars.count)
            ask(excerpt)
            dismiss()
          } catch { issue = error.localizedDescription }
        }.buttonStyle(PaperButton(primary: true)).disabled(
          (selected ?? page.initial)?.length ?? 0 == 0)
      }
    }.padding(22).frame(minWidth: 540, minHeight: 390).background(AtlasPalette.paper)
  }
}
struct SourceText: NSViewRepresentable {
  let bodyText: String, initial: NSRange?
  let changed: (NSRange) -> Void
  final class Observer: NSObject, NSTextViewDelegate {
    var changed: ((NSRange) -> Void)?
    func textViewDidChangeSelection(_ n: Notification) {
      if let v = n.object as? NSTextView { changed?(v.selectedRange()) }
    }
  }
  func makeCoordinator() -> Observer { Observer() }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = true
    scroll.backgroundColor = NSColor(calibratedRed: 0.965, green: 0.941, blue: 0.894, alpha: 1)
    let view = scroll.documentView as! NSTextView
    view.isEditable = false
    view.isSelectable = true
    view.isRichText = true
    view.drawsBackground = true
    view.backgroundColor = NSColor(calibratedRed: 0.980, green: 0.965, blue: 0.929, alpha: 1)
    view.textStorage?.setAttributedString(Self.styledSource(bodyText))
    view.textContainerInset = NSSize(width: 18, height: 16)
    view.selectedTextAttributes = [
      .backgroundColor: NSColor(calibratedRed: 0.945, green: 0.824, blue: 0.490, alpha: 0.62),
      .foregroundColor: NSColor(calibratedRed: 0.145, green: 0.173, blue: 0.192, alpha: 1),
    ]
    view.setAccessibilityLabel(AtlasL10n.Library.回答原句)
    view.delegate = context.coordinator
    if let initial {
      view.setSelectedRange(initial)
      DispatchQueue.main.async {
        view.window?.makeFirstResponder(view)
        view.scrollRangeToVisible(initial)
      }
    }
    return scroll
  }

  /// Styles blockquote lines, inline code spans and bold markers purely via NSAttributedString
  /// attributes without altering a single UTF-16 character so AnswerExcerpt offsets stay exact.
  static func styledSource(_ raw: String) -> NSAttributedString {
    let baseInk = NSColor(calibratedRed: 0.145, green: 0.173, blue: 0.192, alpha: 1)
    let umberInk = NSColor(calibratedRed: 0.467, green: 0.380, blue: 0.286, alpha: 1)
    let mutedSyntax = NSColor(calibratedRed: 0.467, green: 0.380, blue: 0.286, alpha: 0.30)
    let codeBg = NSColor(calibratedRed: 0.935, green: 0.906, blue: 0.847, alpha: 0.85)
    let quoteInk = NSColor(calibratedRed: 0.310, green: 0.255, blue: 0.196, alpha: 0.92)

    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 6.5
    paragraph.paragraphSpacing = 4

    let attr = NSMutableAttributedString(
      string: raw,
      attributes: [
        .font: AtlasTypeface.reading.native(15.5),
        .foregroundColor: baseInk,
        .paragraphStyle: paragraph,
      ]
    )
    let ns = raw as NSString
    let full = NSRange(location: 0, length: ns.length)

    // 1. Style blockquote lines (`> ...`) with warm archival indentation while keeping exact offsets
    let quoteParagraph = NSMutableParagraphStyle()
    quoteParagraph.lineSpacing = 6
    quoteParagraph.paragraphSpacing = 4
    quoteParagraph.firstLineHeadIndent = 10
    quoteParagraph.headIndent = 16
    ns.enumerateSubstrings(in: full, options: .byLines) { line, range, _, _ in
      guard let line, line.hasPrefix(">") else { return }
      attr.addAttributes([
        .paragraphStyle: quoteParagraph,
        .foregroundColor: quoteInk,
      ], range: range)
      let markerLen = line.hasPrefix("> ") ? 2 : 1
      attr.addAttribute(.foregroundColor, value: umberInk.withAlphaComponent(0.45), range: NSRange(location: range.location, length: min(markerLen, range.length)))
    }

    // 2. Style inline code spans (`...`) with monospace font and soft parchment well
    if let codeRegex = try? NSRegularExpression(pattern: "`([^`\\n]+)`") {
      for match in codeRegex.matches(in: raw, range: full) {
        let whole = match.range
        let inner = match.range(at: 1)
        attr.addAttributes([
          .font: AtlasTypeface.code.native(14),
          .backgroundColor: codeBg,
          .foregroundColor: baseInk,
        ], range: inner)
        attr.addAttributes([
          .font: AtlasTypeface.code.native(11),
          .foregroundColor: mutedSyntax,
          .backgroundColor: codeBg,
        ], range: NSRange(location: whole.location, length: 1))
        attr.addAttributes([
          .font: AtlasTypeface.code.native(11),
          .foregroundColor: mutedSyntax,
          .backgroundColor: codeBg,
        ], range: NSRange(location: whole.location + whole.length - 1, length: 1))
      }
    }

    // 3. Style bold spans (**...**) softly without mutating text
    if let boldRegex = try? NSRegularExpression(pattern: "\\*\\*([^\\*\\n]+)\\*\\*") {
      let boldFont = NSFontManager.shared.convert(AtlasTypeface.reading.native(15.5), toHaveTrait: .boldFontMask)
      for match in boldRegex.matches(in: raw, range: full) {
        let whole = match.range
        let inner = match.range(at: 1)
        attr.addAttribute(.font, value: boldFont, range: inner)
        attr.addAttribute(.foregroundColor, value: mutedSyntax, range: NSRange(location: whole.location, length: 2))
        attr.addAttribute(.foregroundColor, value: mutedSyntax, range: NSRange(location: whole.location + whole.length - 2, length: 2))
      }
    }
    return attr
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.changed = changed
  }
}
