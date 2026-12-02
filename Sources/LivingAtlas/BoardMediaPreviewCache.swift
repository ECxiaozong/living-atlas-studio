import AppKit
import AtlasCore
import AVFoundation
import ImageIO

struct BoardMediaPreview {
  var image: NSImage?
  var duration: Double?
  var waveform: [CGFloat] = []
  var nativeVideo = false
}

@MainActor final class BoardMediaPreviewCache {
  static let shared = BoardMediaPreviewCache()

  struct Key: Hashable, Sendable {
    let workspace: URL
    let descriptor: BoardMediaDescriptor
  }

  private final class Cached: NSObject {
    let preview: BoardMediaPreview
    init(_ preview: BoardMediaPreview) { self.preview = preview }
  }

  private struct Probe: Sendable {
    var image: CGImage?
    var duration: Double?
    var waveform: [CGFloat] = []
    var nativeVideo = false
  }

  private let previews = NSCache<NSString, Cached>()
  private var pending: [Key: Task<Probe, Never>] = [:]

  init() {
    previews.totalCostLimit = 48_000_000
    previews.countLimit = 128
  }

  private func cacheKey(_ key: Key) -> NSString {
    let d = key.descriptor
    return [key.workspace.absoluteString, d.kind.rawValue, d.source, d.poster ?? "",
      d.durationSeconds.map { String($0) } ?? ""].joined(separator: "\0") as NSString
  }

  func cached(_ key: Key) -> BoardMediaPreview? {
    previews.object(forKey: cacheKey(key))?.preview
  }

  private func save(_ preview: BoardMediaPreview, for key: Key) {
    let pixels = preview.image.map { Int($0.size.width * $0.size.height) } ?? 0
    previews.setObject(Cached(preview), forKey: cacheKey(key), cost: pixels * 4)
  }

  func saveWebCover(_ image: NSImage, for key: Key) {
    save(.init(image: image), for: key)
  }

  func preview(_ key: Key, store: AtlasStore) async -> BoardMediaPreview {
    if let saved = cached(key) { return saved }
    let task = pending[key] ?? Task.detached(priority: .utility) {
      await Self.probe(key, store: store)
    }
    pending[key] = task
    let result = await task.value
    pending[key] = nil
    if let saved = cached(key) { return saved }
    let preview = BoardMediaPreview(image: result.image.map { NSImage(cgImage: $0, size: .zero) },
      duration: result.duration, waveform: result.waveform, nativeVideo: result.nativeVideo)
    save(preview, for: key)
    return preview
  }

  private nonisolated static func probe(_ key: Key, store: AtlasStore) async -> Probe {
    let media = key.descriptor
    var result = Probe(duration: media.durationSeconds)
    if media.kind == .audio { result.waveform = fallbackWaveform(media.source) }
    if let poster = media.poster {
      let source: CGImageSource?
      if let hash = media.posterAssetHash, let image = try? store.readBoardImage(hash: hash) {
        source = CGImageSourceCreateWithData(image.bytes as CFData, nil)
      } else {
        let local = BoardMediaDescriptor.resolveLocalFile(poster, workspaceRoot: key.workspace)
        source = local.flatMap { url in
          guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
          return CGImageSourceCreateWithURL(url as CFURL, nil)
        }
      }
      if let source {
        result.image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
          kCGImageSourceThumbnailMaxPixelSize: 720, kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
      }
    }
    guard media.kind != .web,
      let url = resolveMediaURL(for: media, workspaceRoot: key.workspace), url.isFileURL,
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return result }
    if media.kind == .audio, let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) {
      result.duration = Double(file.length) / file.processingFormat.sampleRate
      let samples = waveform(file)
      if !samples.isEmpty { result.waveform = samples }
      return result
    }
    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds >= 0 {
      result.duration = duration.seconds
    }
    if media.kind == .video, url.pathExtension.lowercased() != "webm",
       let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty {
      result.nativeVideo = (try? await asset.load(.isPlayable)) == true
      if result.image == nil {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 720, height: 540)
        generator.appliesPreferredTrackTransform = true
        result.image = try? await generator.image(at: .zero).image
      }
    }
    return result
  }

  private nonisolated static func waveform(_ file: AVAudioFile) -> [CGFloat] {
    let bins = 36
    let stride = Double(file.length) / Double(bins)
    guard stride > 0 else { return [] }
    let window = AVAudioFrameCount(max(1, min(2048, stride)))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: window) else { return [] }
    var peaks: [CGFloat] = []
    for bin in 0..<bins {
      file.framePosition = min(file.length - 1, AVAudioFramePosition(Double(bin) * stride))
      do { try file.read(into: buffer, frameCount: window) } catch { return [] }
      guard let samples = buffer.floatChannelData else { return [] }
      var peak: Float = 0
      for channel in 0..<Int(buffer.format.channelCount) {
        for sample in 0..<Int(buffer.frameLength) { peak = max(peak, abs(samples[channel][sample])) }
      }
      peaks.append(CGFloat(peak))
    }
    let scale = max(0.001, peaks.max() ?? 0)
    return peaks.map { min(1, max(0.08, $0 / scale)) }
  }

  nonisolated static func fallbackWaveform(_ source: String) -> [CGFloat] {
    var seed: UInt64 = 14695981039346656037
    for byte in source.utf8 { seed = (seed ^ UInt64(byte)) &* 1099511628211 }
    return (0..<36).map { _ in
      seed = seed &* 6364136223846793005 &+ 1
      return 0.22 + 0.68 * CGFloat((seed >> 32) & 255) / 255
    }
  }
}
