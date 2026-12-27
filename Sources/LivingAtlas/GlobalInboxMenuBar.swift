import AppKit
import AtlasCore
import SwiftUI

struct OpenGlobalInboxButton: View {
  @Environment(\.openWindow) private var openWindow
  let session: Session
  let title: String

  var body: some View {
    Button(title) {
      session.area = .inbox
      session.inbox.reload()
      NSApp.activate()
      openWindow(id: "workspace")
    }
  }
}

struct GlobalInboxPopoverView<OpenInbox: View>: View {
  @ObservedObject var controller: GlobalInboxController
  var draft: String = ""
  var draftImages: [GlobalInboxDraftImage] = []
  var sendToBoard: ((GlobalInboxNote) -> Bool)? = nil
  let openInbox: OpenInbox

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 9) {
        AtlasCompassEmblem(size: 26, icon: "tray.and.arrow.down")
        Text(AtlasL10n.Inbox.title)
          .font(.system(size: 18, weight: .semibold, design: .serif))
          .accessibilityAddTraits(.isHeader)
        InboxPill(title: GlobalInboxHotKey.label)
        Spacer(minLength: 4)
        openInbox.buttonStyle(PaperButton(compact: true))
      }
      GlobalInboxComposer(controller: controller, compact: true, autofocus: true,
        draft: draft, images: draftImages)

      let latest = controller.notes.sorted { lhs, rhs in
        (GlobalInboxStore.date(lhs.createdAt) ?? .distantPast) > (GlobalInboxStore.date(rhs.createdAt) ?? .distantPast)
      }.prefix(3)
      if !latest.isEmpty {
        VStack(spacing: 0) {
          ForEach(latest) { note in
            PaperRule()
            GlobalInboxRecentRow(note: note, controller: controller, sendToBoard: sendToBoard)
          }
        }
      }
    }
    .padding(14)
    .frame(width: 380)
    .background(AtlasPalette.cream)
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
    .foregroundStyle(AtlasPalette.ink)
    .tint(AtlasPalette.blueInk)
    .onAppear { controller.reload() }
  }
}

private struct GlobalInboxRecentRow: View {
  let note: GlobalInboxNote
  let controller: GlobalInboxController
  let sendToBoard: ((GlobalInboxNote) -> Bool)?
  @ViewState private var sent = false

  var body: some View {
    HStack(spacing: 8) {
      if let image = note.images.first {
        InboxThumbnail(image: controller.thumbnail(for: image), width: 38, height: 29)
      } else {
        Image(systemName: "text.alignleft").font(.system(size: 11))
          .foregroundStyle(AtlasPalette.umber)
          .frame(width: 38, height: 29)
          .background(AtlasPalette.paperInset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.65)
          }
      }
      Text(note.firstLine).font(.system(size: 12)).lineLimit(1)
      if !RecallClozeParse.utf16Spans(in: note.body).isEmpty {
        Image(systemName: "lock.shield.fill")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(AtlasPalette.linkGold)
          .help(AtlasL10n.Lens.lock)
          .accessibilityIdentifier("inbox.menubar.cloze.\(note.id)")
      }
      Spacer(minLength: 4)
      if let sendToBoard {
        Button {
          if sendToBoard(note) { sent = true }
        } label: {
          Image(systemName: sent ? "checkmark" : "arrow.up.right")
            .font(.system(size: 11, weight: .semibold))
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .foregroundStyle(sent ? AtlasPalette.sage : AtlasPalette.blueInk)
        }
        .buttonStyle(.plain)
        .help(sent ? AtlasL10n.Inbox.sent : AtlasL10n.Inbox.sendToBoard)
        .accessibilityLabel(sent ? AtlasL10n.Inbox.sent : AtlasL10n.Inbox.sendToBoard)
        .accessibilityIdentifier("inbox.menubar.send.\(note.id)")
        .task(id: sent) {
          guard sent else { return }
          do { try await Task.sleep(for: .seconds(1.5)); sent = false } catch {}
        }
      }
      GlobalInboxNoteCopyButton(note: note, controller: controller)
    }
    .padding(.vertical, 5)
  }
}

struct GlobalInboxNoteCopyButton: View {
  let note: GlobalInboxNote
  let controller: GlobalInboxController
  @ViewState private var copied = false

  var body: some View {
    Button {
      copied = GlobalInboxController.copy(note, from: controller.store)
    } label: {
      Image(systemName: copied ? "checkmark" : "doc.on.doc")
        .font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle())
        .foregroundStyle(copied ? AtlasPalette.sage : AtlasPalette.umber)
    }
    .buttonStyle(.plain)
    .help(copied ? AtlasL10n.Board.已复制 : AtlasL10n.Board.复制)
    .accessibilityLabel(copied ? AtlasL10n.Board.已复制 : AtlasL10n.Board.复制)
    .task(id: copied) {
      guard copied else { return }
      do { try await Task.sleep(for: .seconds(1.5)); copied = false } catch {}
    }
  }
}
