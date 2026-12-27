import AppKit
import AtlasCore
import SwiftUI

extension BoardMediaDescriptor {
  var typeLabel: String {
    switch kind {
    case .video: AtlasL10n.Media.video
    case .audio: AtlasL10n.Media.audio
    case .web: webURL == nil ? AtlasL10n.Media.localWeb : AtlasL10n.Media.web
    case .file: fileKind.label
    }
  }

  var icon: String {
    switch kind {
    case .video: "film"
    case .audio: "waveform"
    case .web: webURL == nil ? "doc.richtext" : "globe"
    case .file: fileKind.icon
    }
  }

  var fileKind: BoardLocalFileKind {
    let ext = (fileName as NSString).pathExtension
    return BoardLocalFileKind(pathExtension: ext, isDirectory: source.hasSuffix("/") || ext.lowercased() == "app")
  }
}

func boardMediaTime(_ seconds: Double?) -> String {
  guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int32.max) else { return "–:––" }
  let value = Int(seconds.rounded(.down))
  if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
  return String(format: "%02d:%02d", value / 60, value % 60)
}

struct BoardLiveMediaCard: View {
  let store: AtlasStore
  let entry: MapEntry
  let descriptor: BoardMediaDescriptor
  let title: String
  let selected: Bool
  let coverRevision: Int
  let activate: () -> Void
  let titleDrag: AnyGesture<Void>?
  var onPinTimestamp: ((Double) -> Void)? = nil
  let showError: () -> Void
  @ViewState private var preview: BoardMediaPreview?
  private var audioTrack: BoardAudioPlayerHub.Track? {
    guard descriptor.kind == .audio, let track = BoardAudioPlayerHub.shared.track, track.workspace == store.workspaceID,
      track.canvas == store.canvasID, track.card == entry.id else { return nil }
    return track
  }

  private var key: BoardMediaPreviewCache.Key { .init(workspace: store.directory, descriptor: descriptor) }

  var body: some View {
    let data = preview ?? BoardMediaPreviewCache.shared.cached(key)
    BoardMediaCardFace(descriptor: descriptor, title: title, preview: data, selected: selected,
      action: descriptor.kind == .audio ? playAudio : activate, audioTrack: audioTrack,
      titleDrag: titleDrag, onPinTimestamp: onPinTimestamp)
      .task(id: LoadKey(media: key, revision: descriptor.kind == .web ? coverRevision : 0)) {
        preview = BoardMediaPreviewCache.shared.cached(key)
        let next = await BoardMediaPreviewCache.shared.preview(key, store: store)
        if !Task.isCancelled { preview = next }
      }
  }

  private func playAudio() {
    guard let url = resolveMediaURL(for: descriptor, workspaceRoot: store.directory),
      !url.isFileURL || (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { showError(); return }
    let track = BoardAudioPlayerHub.Track(workspace: store.workspaceID, canvas: store.canvasID, card: entry.id, url: url, source: descriptor.source)
    BoardAudioPlayerHub.shared.toggle(track, duration: preview?.duration ?? descriptor.durationSeconds)
  }

  private struct LoadKey: Hashable {
    let media: BoardMediaPreviewCache.Key
    let revision: Int
  }
}

struct BoardMediaCardFace: View {
  let descriptor: BoardMediaDescriptor
  let title: String
  let preview: BoardMediaPreview?
  var selected = false
  var action: (() -> Void)?
  var audioTrack: BoardAudioPlayerHub.Track?
  var titleDrag: AnyGesture<Void>?
  var onPinTimestamp: ((Double) -> Void)? = nil

  private var duration: Double? { preview?.duration ?? descriptor.durationSeconds }
  private let corner = RoundedRectangle(cornerRadius: 8, style: .continuous)

  var body: some View {
    Group {
      switch descriptor.kind {
      case .video: video
      case .audio: audio
      case .web: web
      case .file: file
      }
    }
    .foregroundStyle(AtlasPalette.ink)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(descriptor.kind == .audio ? AtlasPalette.stickyPaper : AtlasPalette.paper)
    .clipShape(corner)
    .overlay { corner.strokeBorder(selected ? AtlasPalette.linkGold : AtlasPalette.cardLine, lineWidth: selected ? 1.35 : 1) }
    .atlasPaperShadow(lifted: selected)
    .contentShape(Rectangle())
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
  }

  private func cover(_ image: NSImage, fit: Bool = false) -> some View {
    GeometryReader { proxy in
      Image(nsImage: image).resizable()
        .aspectRatio(contentMode: fit ? .fit : .fill)
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
    }.accessibilityHidden(true)
  }

  private var video: some View {
    let hasCover = preview?.image != nil
    return VStack(alignment: .leading, spacing: 0) {
      ZStack {
        LinearGradient(colors: [AtlasPalette.paperHeader, AtlasPalette.ochre.opacity(0.26)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let image = preview?.image {
          cover(image, fit: false)
          LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .center, endPoint: .bottom)
            .allowsHitTesting(false)
        }
        roundControl(icon: "play.fill", title: AtlasL10n.Media.play, onImage: hasCover, action: nil)
          .allowsHitTesting(false)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      .contentShape(Rectangle())
      .onTapGesture { action?() }
      .overlay(alignment: .topLeading) {
        Label(descriptor.typeLabel, systemImage: descriptor.icon)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(hasCover ? .white.opacity(0.92) : AtlasPalette.umber)
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(hasCover ? AnyShapeStyle(.black.opacity(0.56)) : AnyShapeStyle(AtlasPalette.paper.opacity(0.88)), in: Capsule(style: .circular))
          .padding(9)
          .allowsHitTesting(false)
      }
      .overlay(alignment: .bottomTrailing) {
        Text(boardMediaTime(duration)).font(.system(size: 11, weight: .semibold, design: .monospaced))
          .padding(.horizontal, 7.5).padding(.vertical, 4)
          .foregroundStyle(.white).background(.black.opacity(0.72), in: Capsule(style: .circular)).padding(9)
          .allowsHitTesting(false)
      }
      Text(title).font(AtlasTypeface.reading.font(15, weight: .semibold))
        .lineLimit(1).truncationMode(.tail)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .help(descriptor.displayPath)
    }
  }

  private var audio: some View {
    let hub = BoardAudioPlayerHub.shared
    let active = audioTrack != nil && hub.track == audioTrack
    let playing = active && hub.playing
    let total = active && hub.duration > 0 ? hub.duration : duration
    let progress = active && (total ?? 0) > 0 ? min(1, max(0, hub.elapsed / (total ?? 1))) : 0
    let samples = preview?.waveform ?? []
    let bars = samples.isEmpty ? BoardMediaPreviewCache.fallbackWaveform(descriptor.source) : samples
    return HStack(spacing: 12) {
      Button { action?() } label: {
        Image(systemName: playing ? "pause.fill" : "play.fill")
          .font(.system(size: 15, weight: .semibold))
          .frame(width: 44, height: 44)
          .foregroundStyle(playing ? .white : AtlasPalette.ink)
          .background(playing ? AnyShapeStyle(AtlasPalette.blueInk) : AnyShapeStyle(AtlasPalette.paper), in: Circle())
          .overlay {
            Circle().strokeBorder(playing ? AtlasPalette.blueInk.opacity(0.35) : AtlasPalette.line.opacity(0.75), lineWidth: 1)
          }
      }
      .buttonStyle(.plain)
      .disabled(action == nil)
      .help(playing ? AtlasL10n.Media.pause : AtlasL10n.Media.play)
      .accessibilityLabel(playing ? AtlasL10n.Media.pause : AtlasL10n.Media.play)

      VStack(alignment: .leading, spacing: 7) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          audioTitle
          Text(action == nil ? boardMediaTime(total) : "\(boardMediaTime(active ? hub.elapsed : 0)) / \(boardMediaTime(total))")
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(AtlasPalette.umber)
            .fixedSize()
          if let onPinTimestamp {
            Button {
              let seconds = active ? hub.elapsed : 0
              let stamp = BoardInlineMarkdown.formatMediaTimestamp(seconds)
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString("[\(stamp)]", forType: .string)
              onPinTimestamp(seconds)
            } label: {
              Image(systemName: "clock.badge.checkmark")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AtlasPalette.linkGold)
                .frame(width: 22, height: 22)
                .background(AtlasPalette.gold.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .help(AtlasL10n.Media.pinTimestamp)
            .accessibilityLabel(AtlasL10n.Media.pinTimestamp)
            .accessibilityIdentifier("media.audio.pinTimestamp")
          }
        }
        wave(bars, progress: progress, active: active) { ratio in
          guard let total, total > 0 else { return }
          if !active { action?() }
          hub.seek(ratio * total)
        }
        if active && hub.failed {
          Text(AtlasL10n.Media.playbackFailed).font(.caption).foregroundStyle(AtlasPalette.terracotta).lineLimit(1)
        }
      }
    }
    .padding(.horizontal, 14).padding(.vertical, 12)
    .background(alignment: .bottomLeading) {
      if active, let webView = hub.audioWebView {
        BoardWebHost(webView: webView).frame(width: 1, height: 1).opacity(0.01)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
    }
  }

  @ViewBuilder private var audioTitle: some View {
    let label = Text(title).font(AtlasTypeface.reading.font(15, weight: .semibold)).lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    if let titleDrag { label.gesture(titleDrag) } else { label }
  }

  private func wave(_ samples: [CGFloat], progress: Double, active: Bool, seek: @escaping (Double) -> Void) -> some View {
    GeometryReader { proxy in
      Canvas { context, size in
        let step = size.width / CGFloat(max(1, samples.count))
        let width = max(1.5, min(3.2, step * 0.56))
        for (index, sample) in samples.enumerated() {
          let height = max(3, sample * (size.height - 2))
          let x = CGFloat(index) * step + (step - width) / 2
          let bar = CGRect(x: x, y: (size.height - height) / 2, width: width, height: height)
          let played = Double(index) / Double(max(1, samples.count)) < progress
          context.fill(Path(roundedRect: bar, cornerRadius: width / 2),
            with: .color(played ? AtlasPalette.blueInk : AtlasPalette.ochre.opacity(active ? 0.58 : 0.48)))
        }
        if active && progress > 0 {
          let playheadX = min(size.width - 1, max(1, CGFloat(progress) * size.width))
          let line = CGRect(x: playheadX - 0.75, y: 0, width: 1.5, height: size.height)
          context.fill(Path(roundedRect: line, cornerRadius: 0.75), with: .color(AtlasPalette.blueInk))
        }
      }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard action != nil, proxy.size.width > 0 else { return }
            let ratio = min(1, max(0, Double(value.location.x / proxy.size.width)))
            seek(ratio)
          }
      )
      .accessibilityLabel(AtlasL10n.Media.seek)
    }
    .frame(height: 34)
  }

  private var web: some View {
    let hasCover = preview?.image != nil
    return VStack(alignment: .leading, spacing: 0) {
      ZStack {
        LinearGradient(colors: [AtlasPalette.paperInset, AtlasPalette.paperHeader],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let image = preview?.image {
          cover(image)
          LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
            .allowsHitTesting(false)
        } else {
          VStack(spacing: 6) {
            Image(systemName: descriptor.icon).font(.system(size: 30, weight: .ultraLight))
              .foregroundStyle(AtlasPalette.umber.opacity(0.65))
            if let host = descriptor.webURL?.host {
              Text(host).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber.opacity(0.8))
                .lineLimit(1).truncationMode(.middle).padding(.horizontal, 16)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      .overlay(alignment: .topLeading) {
        Label(descriptor.typeLabel, systemImage: descriptor.icon)
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(hasCover ? .white.opacity(0.92) : AtlasPalette.umber)
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(hasCover ? AnyShapeStyle(.black.opacity(0.56)) : AnyShapeStyle(AtlasPalette.paper.opacity(0.88)), in: Capsule(style: .circular))
          .padding(9)
          .allowsHitTesting(false)
      }
      .overlay(alignment: .bottomTrailing) {
        if let action {
          Button(action: action) {
            Label(AtlasL10n.Media.preview, systemImage: "arrow.up.right")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(hasCover ? .white : AtlasPalette.ink)
              .padding(.horizontal, 10).padding(.vertical, 5)
              .background(hasCover ? AnyShapeStyle(.black.opacity(0.68)) : AnyShapeStyle(AtlasPalette.paper.opacity(0.95)), in: Capsule(style: .circular))
              .overlay {
                Capsule(style: .circular).strokeBorder(hasCover ? .white.opacity(0.28) : AtlasPalette.line.opacity(0.8), lineWidth: 0.75)
              }
          }
          .buttonStyle(.plain)
          .padding(9)
        }
      }
      Text(title).font(AtlasTypeface.reading.font(15, weight: .semibold))
        .lineLimit(1).truncationMode(.tail)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .help(descriptor.displayPath)
    }
  }

  private var file: some View {
    let kind = preview?.fileKind ?? descriptor.fileKind
    let hasCover = preview?.image != nil
    let badge = preview?.pageCount.map(AtlasL10n.Media.pdfPages) ?? kind.label
    return VStack(alignment: .leading, spacing: 0) {
      ZStack {
        LinearGradient(colors: [AtlasPalette.paperInset, AtlasPalette.paperHeader],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        if let image = preview?.image {
          if preview?.isPDFCover == true {
            Color(nsColor: AtlasTheme.srgb(0xF5EFE1))
          }
          cover(image, fit: preview?.isPDFCover == true)
        } else {
          VStack(spacing: 5) {
            if let icon = preview?.fileIcon {
              Image(nsImage: icon).resizable().scaledToFit().frame(width: 64, height: 64)
            } else {
              Image(systemName: kind.icon).font(.system(size: 37, weight: .light)).frame(width: 64, height: 64)
            }
            Text(descriptor.fileName).font(.system(size: 11))
              .lineLimit(1).truncationMode(.middle).padding(.horizontal, 16)
          }
          .foregroundStyle(AtlasPalette.umber)
          .accessibilityHidden(true)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      .overlay(alignment: .topLeading) {
        Label(badge, systemImage: kind.icon)
          .font(.system(size: 10.5, weight: .medium))
          .padding(.horizontal, 8).padding(.vertical, 4)
          .modifier(FileMediaCapsule(overCover: hasCover))
          .padding(9)
          .allowsHitTesting(false)
      }
      .overlay(alignment: .bottomTrailing) {
        if let action {
          Button(action: action) {
            Label(kind == .pdf ? AtlasL10n.Media.preview : AtlasL10n.Media.open, systemImage: "arrow.up.right")
              .font(.system(size: 11.5, weight: .semibold))
              .padding(.horizontal, 10).padding(.vertical, 5)
              .modifier(FileMediaCapsule(overCover: hasCover))
          }
          .buttonStyle(.plain)
          .padding(9)
        }
      }
      Text(title).font(AtlasTypeface.reading.font(15, weight: .semibold))
        .lineLimit(1).truncationMode(.tail)
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
    .help(descriptor.displayPath)
  }

  private struct FileMediaCapsule: ViewModifier {
    let overCover: Bool

    func body(content: Content) -> some View {
      content
        .foregroundStyle(overCover ? .white : AtlasPalette.ink)
        .background((overCover ? Color.black.opacity(0.65) : AtlasPalette.paper.opacity(0.76)), in: Capsule(style: .circular))
        .background(.regularMaterial, in: Capsule(style: .circular))
        .overlay {
          Capsule(style: .circular).strokeBorder(overCover ? .white.opacity(0.28) : AtlasPalette.line.opacity(0.8), lineWidth: 0.75)
        }
    }
  }

  @ViewBuilder private func roundControl(icon: String, title: String, onImage: Bool = false, action: (() -> Void)?) -> some View {
    let symbol = Image(systemName: icon).font(.system(size: 14, weight: .semibold))
      .frame(width: 38, height: 38)
      .foregroundStyle(onImage ? .white : AtlasPalette.ink)
      .background(onImage ? .black.opacity(0.66) : AtlasPalette.paper, in: Circle())
      .overlay { Circle().strokeBorder(onImage ? .white.opacity(0.65) : AtlasPalette.line.opacity(0.65)) }
    if let action {
      Button(action: action) { symbol }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    } else {
      symbol.accessibilityHidden(true)
    }
  }
}
