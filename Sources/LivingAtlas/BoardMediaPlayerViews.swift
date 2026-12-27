import AppKit
import AtlasCore
import AVKit
import PDFKit
import SwiftUI
import WebKit

@MainActor @Observable final class BoardAudioPlayerHub {
  static let shared = BoardAudioPlayerHub()

  struct Track: Equatable {
    let workspace, canvas, card: String
    let url: URL
    var source: String? = nil
  }

  private(set) var track: Track?
  private(set) var playing = false
  private(set) var elapsed = 0.0
  private(set) var duration = 0.0
  private(set) var failed = false
  private var player: AVPlayer?
  private var clock: Any?
  private var status: NSKeyValueObservation?
  private var ended: NSObjectProtocol?
  private var webAudio: BoardWebPreviewController?
  private var fallback: Task<Void, Never>?

  var audioWebView: WKWebView? { webAudio?.view }

  func toggle(_ next: Track, duration hint: Double? = nil) {
    if track == next, !failed {
      playing.toggle()
      if let player {
        if playing { player.play() } else { player.pause() }
      } else {
        webAudio?.setAudioPlaying(playing)
      }
      return
    }
    stop()
    track = next
    duration = hint ?? 0
    let item = AVPlayerItem(url: next.url)
    let player = AVPlayer(playerItem: item)
    self.player = player
    player.actionAtItemEnd = .pause
    clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self, weak player] time in
      MainActor.assumeIsolated {
        guard let self, let player, self.player === player else { return }
        if time.seconds.isFinite { self.elapsed = max(0, time.seconds) }
        if let total = player.currentItem?.duration.seconds, total.isFinite, total > 0 { self.duration = total }
      }
    }
    status = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
      Task { @MainActor in
        guard let self, let item, self.player?.currentItem === item, item.status == .failed else { return }
        self.playInWebKit(next)
      }
    }
    ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
      MainActor.assumeIsolated {
        guard let self, let item, self.player?.currentItem === item else { return }
        self.playing = false
        self.seek(0)
      }
    }
    player.play()
    playing = true
  }

  private func playInWebKit(_ track: Track) {
    releaseNativePlayer()
    let controller = BoardWebPreviewController()
    webAudio = controller
    fallback = Task { [weak self] in
      await controller.openMedia(track.url, kind: .audio, autoplay: false) { [weak self] event in
        guard let self, let controller = self.webAudio else { return }
        switch event {
        case .ready:
          controller.setAudioPlaying(self.playing)
        case .time(let elapsed, let duration):
          if let elapsed { self.elapsed = elapsed }
          if let duration { self.duration = duration }
        case .ended:
          self.playing = false
          self.seek(0)
        case .failed:
          self.webAudio?.close()
          self.webAudio = nil
          self.playing = false
          self.failed = true
        }
      }
      if !Task.isCancelled, let self, controller.error != nil {
        controller.close()
        self.webAudio = nil
        self.playing = false
        self.failed = true
      }
    }
  }

  func playAt(_ next: Track, seconds: Double, duration hint: Double? = nil) {
    let target = max(0, seconds)
    if track == next, !failed {
      if duration <= 0, let hint, hint > 0 { duration = hint }
      seek(target)
      if !playing {
        playing = true
        if let player { player.play() } else { webAudio?.setAudioPlaying(true) }
      }
      return
    }
    toggle(next, duration: max(hint ?? 0, target + 1))
    seek(target)
  }

  func seek(_ seconds: Double) {
    guard seconds.isFinite else { return }
    elapsed = duration > 0 ? min(duration, max(0, seconds)) : max(0, seconds)
    if let player {
      player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    } else {
      webAudio?.seekAudio(elapsed)
    }
  }

  func stop(workspace: String, canvas: String) {
    if track?.workspace == workspace, track?.canvas == canvas { stop() }
  }

  private func releaseNativePlayer() {
    player?.pause()
    if let clock { player?.removeTimeObserver(clock) }
    if let ended { NotificationCenter.default.removeObserver(ended) }
    status?.invalidate()
    player?.replaceCurrentItem(with: nil)
    player = nil
    clock = nil
    status = nil
    ended = nil
  }

  func stop() {
    releaseNativePlayer()
    fallback?.cancel()
    fallback = nil
    webAudio?.close()
    webAudio = nil
    track = nil
    playing = false
    elapsed = 0
    duration = 0
    failed = false
  }
}

struct BoardMediaRequest: Identifiable {
  let id = UUID()
  let key: BoardMediaPreviewCache.Key
  let title: String
  let url: URL
  var startSeconds: Double? = nil
  var onPinTimestamp: ((Double) -> Void)? = nil
}

struct BoardVideoPlayerSheet: View {
  let request: BoardMediaRequest
  let store: AtlasStore
  let close: () -> Void
  @ViewState private var native: Bool?
  @ViewState private var web = BoardWebPreviewController()
  @ViewState private var nativeFailed = false
  @ViewState private var playback = BoardNativeVideoPlayback()
  @ViewState private var pinnedStamp: String?

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 11) {
        AtlasCompassEmblem(size: 26, icon: "film")
        Text(request.title)
          .font(.system(size: 14.5, weight: .semibold, design: .serif))
          .foregroundStyle(.white)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 8)
        if let onPin = request.onPinTimestamp {
          Button {
            let seconds = playback.currentSeconds
            let label = BoardInlineMarkdown.formatMediaTimestamp(seconds)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("[\(label)]", forType: .string)
            pinnedStamp = label
            onPin(seconds)
          } label: {
            HStack(spacing: 5) {
              Image(systemName: pinnedStamp == nil ? "clock.badge.checkmark" : "checkmark")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(AtlasPalette.gold)
              Text(pinnedStamp.map { "[\($0)]" } ?? AtlasL10n.Media.pinTimestamp)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
              Text("⌘T")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.horizontal, 10).padding(.vertical, 4.5)
            .background(AtlasPalette.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 99, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 99, style: .continuous)
                .strokeBorder(AtlasPalette.gold.opacity(0.45), lineWidth: 0.8)
            }
          }
          .buttonStyle(.plain)
          .keyboardShortcut("t", modifiers: .command)
          .accessibilityIdentifier("media.video.pinTimestamp")
        }
        Button {
          NSWorkspace.shared.open(request.url)
        } label: {
          Image(systemName: "arrow.up.right.square").frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).foregroundStyle(.white.opacity(0.84))
        .help(AtlasL10n.Media.openExternal).accessibilityLabel(AtlasL10n.Media.openExternal)
        Button {
          stop()
          close()
        } label: {
          Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
            .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).foregroundStyle(.white)
        .keyboardShortcut(.cancelAction)
        .help(AtlasL10n.Media.close).accessibilityLabel(AtlasL10n.Media.close)
      }
      .padding(.horizontal, 18).padding(.vertical, 9)
      .background(Color(red: 18 / 255, green: 21 / 255, blue: 26 / 255).opacity(0.92))
      .overlay(alignment: .bottom) {
        Rectangle()
          .fill(
            LinearGradient(
              colors: [AtlasPalette.gold.opacity(0.08), AtlasPalette.gold.opacity(0.48), AtlasPalette.gold.opacity(0.08)],
              startPoint: .leading, endPoint: .trailing
            )
          )
          .frame(height: 1)
      }

      ZStack {
        Color.black.opacity(0.32)
        if native == true && !nativeFailed {
          BoardNativeVideoView(url: request.url, startSeconds: request.startSeconds, playback: playback) { nativeFailed = true }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if native == false || nativeFailed {
          if web.error != nil {
            Text(AtlasL10n.Media.playbackFailed).foregroundStyle(.white.opacity(0.78))
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else if let view = web.view {
            BoardWebHost(webView: view).frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            ProgressView().controlSize(.regular).frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        } else {
          ProgressView().controlSize(.regular).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(red: 12 / 255, green: 14 / 255, blue: 18 / 255).opacity(0.96))
    .preferredColorScheme(.dark)
    .task {
      if request.url.pathExtension.lowercased() == "webm" {
        native = false
      } else if request.url.isFileURL {
        let preview = await BoardMediaPreviewCache.shared.preview(request.key, store: store)
        guard !Task.isCancelled else { return }
        native = preview.nativeVideo
      } else {
        native = true
      }
    }
    .task(id: native == false || nativeFailed) {
      if native == false || nativeFailed { await web.openMedia(request.url, kind: .video) }
    }
    .onDisappear(perform: stop)
  }

  private func stop() {
    playback.stop()
    web.close()
  }
}

@MainActor private final class BoardNativeVideoPlayback {
  weak var view: AVPlayerView?
  var currentSeconds: Double {
    let t = view?.player?.currentTime().seconds ?? 0
    return t.isFinite && t >= 0 ? t : 0
  }
  func stop() {
    view?.player?.pause()
    view?.player?.replaceCurrentItem(with: nil)
    view?.player = nil
  }
}

private struct BoardNativeVideoView: NSViewRepresentable {
  let url: URL
  var startSeconds: Double? = nil
  let playback: BoardNativeVideoPlayback
  let failed: () -> Void

  final class Coordinator {
    var status: NSKeyValueObservation?
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    playback.view = view
    view.controlsStyle = .floating
    view.showsFullScreenToggleButton = true
    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    view.player = player
    context.coordinator.status = item.observe(\.status, options: [.initial, .new]) { _, change in
      if change.newValue == .failed { Task { @MainActor in failed() } }
    }
    if let startSeconds, startSeconds > 0 {
      player.seek(to: CMTime(seconds: startSeconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    player.play()
    return view
  }

  func updateNSView(_ view: AVPlayerView, context: Context) {}

  static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
    coordinator.status?.invalidate()
    view.player?.pause()
    view.player?.replaceCurrentItem(with: nil)
    view.player = nil
  }
}

struct BoardWebPreviewSheet: View {
  let request: BoardMediaRequest
  let saveCover: (NSImage) -> Void
  let close: () -> Void
  @ViewState private var browser = BoardWebPreviewController()
  @ViewState private var captureFailed = false
  @ViewState private var captured = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        control(AtlasL10n.Media.back, "chevron.left", disabled: !browser.canGoBack) { browser.view?.goBack() }
        control(AtlasL10n.Media.forward, "chevron.right", disabled: !browser.canGoForward) { browser.view?.goForward() }
        control(AtlasL10n.Media.reload, "arrow.clockwise") { browser.view?.reload() }
        Divider().frame(height: 16).padding(.horizontal, 2)
        HStack(spacing: 8) {
          Text(browser.pageTitle ?? request.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
          if let host = browser.location?.host, !host.isEmpty {
            Text(host).font(.system(size: 11)).foregroundStyle(AtlasPalette.umber)
              .padding(.horizontal, 7).padding(.vertical, 3)
              .background(AtlasPalette.paperInset, in: Capsule(style: .circular))
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        control(AtlasL10n.Media.capture, captured ? "checkmark" : "camera", disabled: !browser.loaded) {
          Task {
            captureFailed = !(await browser.capture(saveCover))
            captured = !captureFailed
          }
        }
        control(AtlasL10n.Media.openExternal, "arrow.up.right.square") {
          NSWorkspace.shared.open(browser.location ?? request.url)
        }
        control(AtlasL10n.Media.close, "xmark") { browser.close(); close() }.keyboardShortcut(.cancelAction)
      }
      .padding(.horizontal, 18).padding(.vertical, 9)
      .background(AtlasPalette.paperHeader)
      .overlay(alignment: .bottom) { Rectangle().fill(AtlasPalette.line.opacity(0.45)).frame(height: 1) }
      if let error = browser.error {
        Text(error).foregroundStyle(AtlasPalette.umber).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let view = browser.view {
        BoardWebHost(webView: view).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if captureFailed {
        Text(AtlasL10n.Media.captureFailed).foregroundStyle(AtlasPalette.umber).padding(8)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(AtlasPalette.ink)
    .background(AtlasPalette.paper)
    .task {
      browser.onReady = {
        if BoardMediaPreviewCache.shared.cached(request.key)?.image == nil {
          Task { _ = await browser.capture(saveCover) }
        }
      }
      browser.openPage(request.url)
    }
    .onDisappear { browser.close() }
  }

  private func control(_ title: String, _ icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: icon).frame(width: 22, height: 22) }
      .buttonStyle(.borderless).disabled(disabled).help(title).accessibilityLabel(title)
  }
}

struct BoardWebHost: NSViewRepresentable {
  let webView: WKWebView
  func makeNSView(context: Context) -> WKWebView { webView }
  func updateNSView(_ view: WKWebView, context: Context) {}
}

@MainActor @Observable final class BoardWebPreviewController: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
  private(set) var view: WKWebView?
  private(set) var error: String?
  private(set) var loaded = false
  private(set) var canGoBack = false
  private(set) var canGoForward = false
  private(set) var pageTitle: String?
  private(set) var location: URL?
  var onReady: (() -> Void)?
  private var localRoot: URL?
  private var temporaryDirectory: URL?
  enum MediaEvent {
    case ready, time(Double?, Double?), ended, failed
  }
  private var onMediaEvent: ((MediaEvent) -> Void)?
  private var wrappedMedia = false

  func openPage(_ url: URL) {
    if url.isFileURL {
      let local = url.resolvingSymlinksInPath().standardizedFileURL
      let parent = local.deletingLastPathComponent()
      guard parent.path != "/", (try? local.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
        error = AtlasL10n.Media.webFailed
        return
      }
      localRoot = parent
      makeView().loadFileURL(local, allowingReadAccessTo: parent)
    } else if BoardBookmark.address(url.absoluteString) != nil {
      makeView().load(URLRequest(url: url))
    } else {
      error = AtlasL10n.Media.webFailed
    }
  }

  func openMedia(_ url: URL, kind: BoardMediaDescriptor.Kind, autoplay: Bool = true,
                 onEvent: ((MediaEvent) -> Void)? = nil) async {
    wrappedMedia = true
    onMediaEvent = onEvent
    let markup = { (source: String) in
      let escaped = source.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "<", with: "&lt;")
      let tag = kind == .audio ? "audio" : "video"
      return """
      <!doctype html><html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src file: http: https:; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
      <style>body{margin:0;background:#191713;color:#fffdf8;display:grid;place-items:center;height:100vh}
      video{max-width:100%;width:100%;max-height:100vh}</style>
      <\(tag) id="media" controls \(autoplay ? "autoplay" : "") playsinline></\(tag)>
      <script>
      const media = document.getElementById('media');
      function send(event) {
        window.webkit.messageHandlers.atlasMedia.postMessage({
          event, elapsed: media.currentTime, duration: Number.isFinite(media.duration) ? media.duration : null
        });
      }
      media.addEventListener('loadedmetadata', () => send('time'));
      media.addEventListener('timeupdate', () => send('time'));
      media.addEventListener('canplay', () => send('ready'), {once: true});
      media.addEventListener('ended', () => send('ended'));
      media.addEventListener('error', () => send('failed'));
      </script>
      <span id="source" data-url="\(escaped)"></span>
      <script>media.src = document.getElementById('source').dataset.url;</script>
      </html>
      """
    }
    if !url.isFileURL {
      makeView().loadHTMLString(markup(url.absoluteString), baseURL: nil)
      return
    }
    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
      error = AtlasL10n.Media.playbackFailed
      return
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let filename = "media." + url.pathExtension
    let html = directory.appendingPathComponent("index.html")
    let document = markup(filename)
    let prepared = await Task.detached(priority: .userInitiated) {
      do {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let media = directory.appendingPathComponent(filename)
        do { try fm.linkItem(at: url, to: media) } catch { try fm.copyItem(at: url, to: media) }
        try document.write(to: html, atomically: true, encoding: .utf8)
        return true
      } catch { return false }
    }.value
    guard prepared, !Task.isCancelled else {
      try? FileManager.default.removeItem(at: directory)
      if !Task.isCancelled { error = AtlasL10n.Media.playbackFailed }
      return
    }
    temporaryDirectory = directory
    openPage(html)
  }

  private func makeView() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    if wrappedMedia { config.userContentController.add(self, name: "atlasMedia") }
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = self
    view = web
    return web
  }

  func capture(_ save: (NSImage) -> Void) async -> Bool {
    guard let view, loaded, view.bounds.width > 0, view.bounds.height > 0 else { return false }
    let config = WKSnapshotConfiguration()
    config.snapshotWidth = min(view.bounds.width, 720) as NSNumber
    guard let image = try? await view.takeSnapshot(configuration: config), self.view === view else { return false }
    save(image)
    return true
  }

  func close() {
    if let view {
      view.navigationDelegate = nil
      if wrappedMedia { view.configuration.userContentController.removeScriptMessageHandler(forName: "atlasMedia") }
      view.stopLoading()
      view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
      view.loadHTMLString("", baseURL: nil)
      view.removeFromSuperview()
    }
    view = nil
    onReady = nil
    loaded = false
    localRoot = nil
    onMediaEvent = nil
    wrappedMedia = false
    if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    temporaryDirectory = nil
  }

  func setAudioPlaying(_ playing: Bool) {
    view?.evaluateJavaScript(playing ? "media.play().catch(() => send('failed')); void 0" : "media.pause()") { _, _ in }
  }

  func seekAudio(_ seconds: Double) {
    view?.evaluateJavaScript("media.currentTime = \(seconds)") { _, _ in }
  }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard wrappedMedia, message.frameInfo.isMainFrame, message.webView === view,
      let data = message.body as? [String: Any], let event = data["event"] as? String else { return }
    func seconds(_ key: String) -> Double? {
      guard let number = data[key] as? Double, number.isFinite, number >= 0 else { return nil }
      return number
    }
    switch event {
    case "ready": onMediaEvent?(.ready)
    case "time": onMediaEvent?(.time(seconds("elapsed"), seconds("duration")))
    case "ended": onMediaEvent?(.ended)
    case "failed":
      error = AtlasL10n.Media.playbackFailed
      onMediaEvent?(.failed)
    default: break
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    // WebKit on macOS can leave WKFrameInfo.request nil during initial loadFileURL navigations;
    // bridging it via Swift's non-optional property traps in URLRequest._unconditionallyBridgeFromObjectiveC.
    guard let request = action.value(forKey: "request") as? URLRequest,
      let url = request.url,
      (request.httpMethod ?? "GET") == "GET", action.navigationType != .formSubmitted,
      action.navigationType != .formResubmitted else { decisionHandler(.cancel); return }
    if url.isFileURL {
      let path = url.resolvingSymlinksInPath().standardizedFileURL.path
      let sourceFrame = action.value(forKey: "sourceFrame") as? WKFrameInfo
      let origin = sourceFrame?.value(forKey: "securityOrigin") as? WKSecurityOrigin
      let originProtocol = origin?.protocol.lowercased() ?? ""
      let currentScheme = webView.url?.scheme?.lowercased()
      let localOrigin = (originProtocol.isEmpty || originProtocol == "file" || originProtocol == "about")
        && (currentScheme == nil || currentScheme == "file" || currentScheme == "about")
      guard localOrigin, let root = localRoot, path.hasPrefix(root.path + "/") else {
        decisionHandler(.cancel)
        return
      }
      if action.targetFrame == nil {
        webView.loadFileURL(url, allowingReadAccessTo: root)
        decisionHandler(.cancel)
      } else {
        decisionHandler(.allow)
      }
    } else if BoardBookmark.address(url.absoluteString) != nil || url.absoluteString == "about:blank" {
      if action.targetFrame == nil, url.absoluteString != "about:blank" {
        webView.load(request)
        decisionHandler(.cancel)
      } else {
        decisionHandler(.allow)
      }
    } else {
      decisionHandler(.cancel)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    decisionHandler(response.canShowMIMEType ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    loaded = false
    error = nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loaded = true
    canGoBack = webView.canGoBack
    canGoForward = webView.canGoForward
    pageTitle = webView.title.flatMap { $0.isEmpty ? nil : $0 }
    location = webView.url
    onReady?()
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    guard (error as NSError).code != NSURLErrorCancelled else { return }
    self.error = AtlasL10n.Media.webFailed
    onMediaEvent?(.failed)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    self.webView(webView, didFail: navigation, withError: error)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    loaded = false
    error = AtlasL10n.Media.webFailed
    onMediaEvent?(.failed)
  }
}

@MainActor final class BoardMediaTheaterPresenter {
  private var panel: MediaTheaterPanel?

  var isPresented: Bool { panel != nil }

  func show(_ request: BoardMediaRequest, store: AtlasStore, over surface: NSView, fromDetail: Bool = false,
            saveCover: @escaping (NSImage) -> Void, onDismiss: @escaping () -> Void = {}) {
    dismiss(restoreFocus: false)
    guard let window = surface.window else { return }
    let source = fromDetail ? window.attachedSheet ?? window : window
    let panel = MediaTheaterPanel(hostWindow: window, source: source)
    self.panel = panel

    let close: () -> Void = { [weak self] in
      self?.dismiss()
      onDismiss()
    }
    panel.dismiss = close
    panel.sourceClosed = { [weak self] in
      self?.dismiss(restoreFocus: false)
      onDismiss()
    }

    let rootView: AnyView
    switch request.key.descriptor.kind {
    case .web:
      rootView = AnyView(BoardWebPreviewSheet(request: request, saveCover: saveCover, close: close))
    case .file:
      let pdf = PDFView()
      pdf.displayMode = .singlePageContinuous
      pdf.autoScales = true
      pdf.setAccessibilityLabel(AtlasL10n.Library.PDF阅读区)
      if let document = PDFDocument(url: request.url), !document.isLocked, document.pageCount > 0 {
        pdf.document = document
      }
      panel.releaseContent = { [weak pdf] in pdf?.document = nil }
      rootView = AnyView(BoardPDFPreviewSheet(url: request.url, title: request.title, pdf: pdf, close: close))
    case .audio, .video:
      rootView = AnyView(BoardVideoPlayerSheet(request: request, store: store, close: close))
    }
    let hosting = NSHostingView(rootView: rootView)
    hosting.sizingOptions = []
    hosting.wantsLayer = true
    hosting.layer?.masksToBounds = true
    hosting.layer?.cornerCurve = .continuous
    panel.contentView = hosting
    panel.fitWindow()
    source.addChildWindow(panel, ordered: .above)
    panel.makeKeyAndOrderFront(nil)
  }

  func dismiss(restoreFocus: Bool = true) {
    guard let panel else { return }
    self.panel = nil
    panel.restoreFocusOnClose = restoreFocus
    panel.close()
  }
}

@MainActor private final class MediaTheaterPanel: NSPanel {
  private weak var hostWindow: NSWindow?
  private weak var source: NSWindow?
  private weak var previousResponder: NSResponder?
  var restoreFocusOnClose = true
  var dismiss: (() -> Void)?
  var sourceClosed: (() -> Void)?
  var releaseContent: (() -> Void)?

  init(hostWindow: NSWindow, source: NSWindow) {
    self.hostWindow = hostWindow
    self.source = source
    self.previousResponder = source.firstResponder
    super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isMovable = false
    worksWhenModal = true
    hidesOnDeactivate = false
    collectionBehavior.insert(.fullScreenAuxiliary)
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didResizeNotification, object: hostWindow)
    center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didMoveNotification, object: hostWindow)
    center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didEndLiveResizeNotification, object: hostWindow)
    center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didEnterFullScreenNotification, object: hostWindow)
    center.addObserver(self, selector: #selector(fitWindow), name: NSWindow.didExitFullScreenNotification, object: hostWindow)
    center.addObserver(self, selector: #selector(parentClosed), name: NSWindow.willCloseNotification, object: source)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  @objc func fitWindow() {
    guard let hostWindow else { return }
    let rect = hostWindow.frame
    if !rect.isEmpty { setFrame(rect, display: true) }
    let radius: CGFloat
    if hostWindow.styleMask.contains(.fullScreen) {
      radius = 0
    } else if let themeRadius = hostWindow.contentView?.superview?.layer?.cornerRadius, themeRadius > 0 {
      radius = themeRadius
    } else {
      radius = 12
    }
    contentView?.layer?.cornerRadius = radius
  }

  @objc private func parentClosed() { sourceClosed?() }

  override func close() {
    NotificationCenter.default.removeObserver(self)
    contentView = nil
    releaseContent?()
    releaseContent = nil
    parent?.removeChildWindow(self)
    super.close()
    guard restoreFocusOnClose, let source, source.isVisible else { return }
    source.makeKey()
    if let previousResponder { source.makeFirstResponder(previousResponder) }
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == 53,
      event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
      dismiss?()
      return
    }
    super.sendEvent(event)
  }
}
