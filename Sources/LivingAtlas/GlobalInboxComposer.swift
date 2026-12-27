import AppKit
import AtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct GlobalInboxDraftImage: Identifiable {
  let id = UUID()
  let data: Data
  let image: NSImage
  var attachment: GlobalInboxImageAttachment { .init(data: data) }
}

struct GlobalInboxComposer: View {
  @ObservedObject var controller: GlobalInboxController
  let compact: Bool
  var autofocus: Bool
  var onSaved: () -> Void

  @ViewState private var bodyText: String
  @ViewState private var images: [GlobalInboxDraftImage]
  @ViewState private var error: String?
  @ViewState private var saved: UUID?

  init(controller: GlobalInboxController, compact: Bool = false, autofocus: Bool = false,
       draft: String = "", images: [GlobalInboxDraftImage] = [], onSaved: @escaping () -> Void = {}) {
    self.controller = controller
    self.compact = compact
    self.autofocus = autofocus
    self.onSaved = onSaved
    _bodyText = ViewState(initialValue: draft)
    _images = ViewState(initialValue: images)
  }

  private var canSave: Bool { !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      GlobalInboxEditor(text: $bodyText, placeholder: AtlasL10n.Inbox.placeholder,
        focus: autofocus, height: compact ? 82 : 100, paste: paste, drop: addFiles, save: submit)

      GlobalInboxImageStrip(images: $images, compact: compact)
      let tags = GlobalInboxTags.extract(from: bodyText)
      let clozeCount = RecallClozeParse.utf16Spans(in: bodyText).count
      if !tags.isEmpty || clozeCount > 0 {
        ScrollView(.horizontal) {
          HStack(spacing: 5) {
            if clozeCount > 0 {
              HStack(spacing: 4) {
                Image(systemName: "lock.shield.fill")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(AtlasPalette.ochre)
                Text(verbatim: "{{\(clozeCount)}}")
                  .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                  .foregroundStyle(AtlasPalette.linkGold)
              }
              .padding(.horizontal, 8).padding(.vertical, 3.5)
              .background(AtlasPalette.gold.opacity(0.14), in: Capsule(style: .circular))
              .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.7) }
              .accessibilityIdentifier("inbox.composer.clozeBadge")
            }
            ForEach(tags, id: \.self) { InboxPill(title: "#" + $0) }
          }
        }.scrollIndicators(.hidden)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          GlobalInboxImageActions(paste: paste, addFiles: addFiles)
          Spacer()
          saveButton
        }
        VStack(alignment: .leading, spacing: 8) {
          GlobalInboxImageActions(paste: paste, addFiles: addFiles)
          HStack { Spacer(); saveButton }
        }
      }
      if let error {
        Text(error).font(.caption).foregroundStyle(AtlasPalette.terracotta)
      } else if saved != nil {
        Label(AtlasL10n.Inbox.saved, systemImage: "checkmark").font(.caption).foregroundStyle(AtlasPalette.sage)
      }
    }
    .padding(compact ? 12 : 16)
    .background(AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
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
    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(AtlasPalette.line.opacity(0.7), lineWidth: 0.75).allowsHitTesting(false) }
    .dropDestination(for: URL.self) { urls, _ in addFiles(urls) }
    .task(id: saved) {
      guard saved != nil else { return }
      do { try await Task.sleep(for: .seconds(2)); saved = nil } catch {}
    }
  }

  @ViewBuilder private var saveButton: some View {
    Text(AtlasL10n.Inbox.saveHint).font(.caption).foregroundStyle(AtlasPalette.umber)
    Button(AtlasL10n.Inbox.save, action: submit)
      .buttonStyle(PaperButton(primary: true, compact: true))
      .keyboardShortcut(.return, modifiers: .command)
      .disabled(!canSave)
      .accessibilityIdentifier("inbox.capture.save")
  }

  private func paste() -> Bool {
    GlobalInboxImageInput.paste(into: &images, error: &error)
  }

  private func addFiles(_ urls: [URL]) -> Bool {
    GlobalInboxImageInput.add(urls, into: &images, error: &error)
  }

  private func submit() {
    guard canSave else { return }
    do {
      try controller.save(body: bodyText, images: images.map(\.attachment))
      bodyText = ""
      images = []
      error = nil
      saved = UUID()
      onSaved()
    } catch {
      self.error = controller.lastError ?? AtlasL10n.Inbox.saveFailed
    }
  }
}

struct GlobalInboxEditor: View {
  @Binding var text: String
  let placeholder: String
  var focus = false
  let height: CGFloat
  var paste: (() -> Bool)? = nil
  var drop: (([URL]) -> Bool)? = nil
  var save: (() -> Void)? = nil

  var body: some View {
    BoardTextEditor(text: $text, placeholder: AtlasL10n.Inbox.body, focus: focus,
      onPasteImage: paste, onDropImages: drop, onSave: save)
      .overlay(alignment: .topLeading) {
        if text.isEmpty {
          Text(placeholder)
            .font(.system(size: BoardTextEditor.fontSize))
            .foregroundStyle(AtlasPalette.umber.opacity(0.48))
            .padding(.horizontal, BoardTextEditor.inset.width + BoardTextEditor.fragmentPadding)
            .padding(.top, BoardTextEditor.inset.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .frame(height: height)
      .modifier(AtlasInputWell(border: (AtlasPalette.line.opacity(0.55), 0.75)))
      .accessibilityIdentifier("inbox.capture.body")
  }
}

struct InboxPill: View {
  let title: String
  var selected = false

  var body: some View {
    Text(title)
      .font(.caption.weight(selected ? .semibold : .regular))
      .foregroundStyle(selected ? AtlasPalette.ink : AtlasPalette.umber)
      .padding(.horizontal, 9).padding(.vertical, 4)
      .background(selected ? AtlasPalette.paperHeader : AtlasPalette.paper, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AtlasPalette.line.opacity(selected ? 0.9 : 0.55), lineWidth: 0.75) }
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}

struct GlobalInboxImageStrip: View {
  @Binding var images: [GlobalInboxDraftImage]
  var compact = false

  var body: some View {
    if !images.isEmpty {
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          ForEach(images) { item in
            InboxThumbnail(image: item.image, width: compact ? 53 : 74, height: compact ? 44 : 54)
              .overlay(alignment: .topTrailing) {
                Button { images.removeAll { $0.id == item.id } } label: {
                  Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .frame(width: 17, height: 17)
                    .background(AtlasPalette.paper, in: Circle())
                    .contentShape(Circle())
                }
                .buttonStyle(.plain).padding(3)
                .help(AtlasL10n.Inbox.removeImage)
                .accessibilityLabel(AtlasL10n.Inbox.removeImage)
              }
          }
        }
      }.scrollIndicators(.hidden)
    }
  }
}

struct InboxThumbnail: View {
  let image: NSImage?
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6)
    ZStack {
      AtlasPalette.paperInset
      if let image {
        Image(nsImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: "photo").foregroundStyle(AtlasPalette.umber)
          .accessibilityLabel(AtlasL10n.Inbox.imageMissing)
      }
    }
    .frame(width: width, height: height)
    .clipShape(shape)
    .overlay { shape.strokeBorder(AtlasPalette.line.opacity(0.65), lineWidth: 0.75) }
  }
}

@MainActor enum GlobalInboxImageInput {
  private(set) static var choosingFiles = false

  static func chooseFiles() -> [URL] {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.image]
    picker.allowsMultipleSelection = true
    choosingFiles = true
    defer { choosingFiles = false }
    return picker.runModal() == .OK ? picker.urls : []
  }

  static func paste(into images: inout [GlobalInboxDraftImage], error: inout String?) -> Bool {
    guard GlobalInboxController.clipboardHasImage() else { return false }
    guard let (data, image) = GlobalInboxController.clipboardImageData() else {
      error = AtlasL10n.Inbox.imageUnavailable
      return true
    }
    if !images.contains(where: { $0.data == data }) { images.append(.init(data: data, image: image)) }
    error = nil
    return true
  }

  static func add(_ urls: [URL], into images: inout [GlobalInboxDraftImage], error: inout String?) -> Bool {
    var failed = false
    var accepted = false
    for url in urls {
      let permitted = url.startAccessingSecurityScopedResource()
      defer { if permitted { url.stopAccessingSecurityScopedResource() } }
      guard url.isFileURL,
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        values.isRegularFile == true, let size = values.fileSize, (1...100_000_000).contains(size),
        let raw = try? Data(contentsOf: url, options: .mappedIfSafe),
        let attachment = decode(raw) else { failed = true; continue }
      accepted = true
      if !images.contains(where: { $0.data == attachment.data }) { images.append(attachment) }
    }
    error = failed ? AtlasL10n.Inbox.imageUnavailable : nil
    return accepted
  }

  private static func decode(_ bytes: Data) -> GlobalInboxDraftImage? {
    if let board = try? BoardImage.decode(bytes), let image = NSImage(data: board.bytes) {
      return .init(data: board.bytes, image: image)
    }
    guard let (data, image) = GlobalInboxController.pngImage(bytes),
      (try? BoardImage.decode(data)) != nil else { return nil }
    return .init(data: data, image: image)
  }
}

struct GlobalInboxImageActions: View {
  let paste: () -> Bool
  let addFiles: ([URL]) -> Bool
  @ViewState private var clipboardImage = false

  var body: some View {
    HStack(spacing: 6) {
      Button {
        let urls = GlobalInboxImageInput.chooseFiles()
        if !urls.isEmpty { _ = addFiles(urls) }
      } label: {
        Label(AtlasL10n.Inbox.addImage, systemImage: "photo")
      }.buttonStyle(PaperButton(compact: true))

      if clipboardImage {
        Button { _ = paste() } label: {
          Label(AtlasL10n.Inbox.pasteImage, systemImage: "clipboard")
        }
        .buttonStyle(PaperButton(compact: true))
      }
    }
    .task {
      let pasteboard = NSPasteboard.general
      var previous: Int?
      while !Task.isCancelled {
        if pasteboard.changeCount != previous {
          previous = pasteboard.changeCount
          clipboardImage = GlobalInboxController.clipboardHasImage(pasteboard)
        }
        do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
      }
    }
  }
}
