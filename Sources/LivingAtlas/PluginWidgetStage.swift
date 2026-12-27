import AppKit
import AtlasCore
import CoreFoundation
import SwiftUI
import WebKit

@MainActor final class AtlasPluginSchemeHandler: NSObject, WKURLSchemeHandler {
  nonisolated static let scheme = "atlas-plugin"
  let plugin: LocalPlugin
  private var pending: [ObjectIdentifier: Task<Void, Never>] = [:]

  init(plugin: LocalPlugin) { self.plugin = plugin }

  static func entryURL(_ plugin: LocalPlugin) -> URL? {
    guard plugin.isWidgetPlugin, let entry = plugin.widget?.entry else { return nil }
    var components = URLComponents()
    components.scheme = scheme
    components.host = plugin.id
    components.path = "/" + entry
    return components.url
  }

  nonisolated static func owns(_ url: URL, pluginID: String) -> Bool {
    url.scheme == scheme && url.host?.caseInsensitiveCompare(pluginID) == .orderedSame &&
      url.port == nil && url.user == nil && url.password == nil
  }

  nonisolated static func mimeType(for fileExtension: String) -> String {
    switch fileExtension.lowercased() {
    case "html", "htm": "text/html; charset=utf-8"
    case "js", "mjs": "application/javascript; charset=utf-8"
    case "css": "text/css; charset=utf-8"
    case "json": "application/json; charset=utf-8"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "webp": "image/webp"
    case "svg": "image/svg+xml"
    case "woff2": "font/woff2"
    case "ttf": "font/ttf"
    case "wasm": "application/wasm"
    case "mp3": "audio/mpeg"
    case "wav": "audio/wav"
    case "ogg": "audio/ogg"
    default: "application/octet-stream"
    }
  }

  nonisolated static func response(to request: URLRequest, plugin: LocalPlugin) -> (HTTPURLResponse, Data)? {
    guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    var path = String(components.percentEncodedPath.dropFirst())
    if path.isEmpty, let entry = plugin.widget?.entry {
      var file = URLComponents()
      file.path = entry
      path = file.percentEncodedPath
    }
    let method = request.httpMethod ?? "GET"
    let bytes = owns(url, pluginID: plugin.id) && (method == "GET" || method == "HEAD")
      ? LocalPluginRegistry.resolveAsset(plugin: plugin, relativePath: path).flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
      : nil
    let type = bytes == nil ? "text/plain; charset=utf-8" : mimeType(for: ((path.removingPercentEncoding ?? path) as NSString).pathExtension)
    let headers = [
      "Content-Type": type,
      "Access-Control-Allow-Origin": "*",
      "Cache-Control": "no-store",
      "Content-Length": String(bytes?.count ?? 0),
      "X-Content-Type-Options": "nosniff",
      "Content-Security-Policy": "default-src atlas-plugin: data: blob:; script-src atlas-plugin: 'unsafe-inline'; style-src atlas-plugin: 'unsafe-inline'; connect-src atlas-plugin: data: blob:; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"
    ]
    guard let response = HTTPURLResponse(url: url, statusCode: bytes == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
      return nil
    }
    return (response, method == "HEAD" ? Data() : bytes ?? Data())
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
    let key = ObjectIdentifier(urlSchemeTask)
    let request = urlSchemeTask.request
    let plugin = self.plugin
    pending[key] = Task { [weak self] in
      let result = await Task.detached { Self.response(to: request, plugin: plugin) }.value
      guard self?.pending.removeValue(forKey: key) != nil, !Task.isCancelled else { return }
      if let (response, data) = result {
        urlSchemeTask.didReceive(response)
        if !data.isEmpty { urlSchemeTask.didReceive(data) }
        urlSchemeTask.didFinish()
      } else {
        urlSchemeTask.didFailWithError(URLError(.badURL))
      }
    }
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
    pending.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
  }
}

struct PluginWidgetCard: Identifiable {
  let entry: MapEntry?
  let title: String
  let descriptor: BoardWidgetDescriptor
  let plugin: LocalPlugin
  var modeOverride: String? = nil
  var initialFocusTarget: [String: String]? = nil
  let launchID = UUID()

  var id: String { entry?.id ?? "" }
  var devURL: URL? { descriptor.devURL ?? LocalWidgetPluginSpec.developmentURL(plugin.widget?.devUrl) }

  func boundFile(in workspace: URL) -> URL? {
    guard plugin.widget?.allowFileBridge == true else { return nil }
    return descriptor.resolvedFile(in: workspace)
  }
}

enum PluginWidgetPresentation: String { case inline, sheet, workspace }

enum PluginWidgetStatus {
  case notice(String), saved(String), error(String)

  var text: String {
    switch self { case .notice(let text), .saved(let text), .error(let text): text }
  }

  var ink: Color {
    switch self {
    case .notice: AtlasPalette.blueInk
    case .saved: AtlasPalette.sage
    case .error: AtlasPalette.terracotta
    }
  }
}

struct PluginWidgetStageSheet: View {
  let card: PluginWidgetCard
  let store: AtlasStore
  var focusTarget: (String) -> Void = { _ in }
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 900)
    let width = min(CGFloat(card.plugin.widget?.defaultWidth ?? 1040), max(420, screen.width - 48))
    let height = min(CGFloat(card.plugin.widget?.defaultHeight ?? 720), max(320, screen.height - 88))
    PluginWidgetStage(card: card, store: store, presentation: .sheet, focusTarget: focusTarget, close: { dismiss() })
      .frame(width: max(420, width), height: max(320, height))
  }
}

struct PluginWidgetStage: View {
  let card: PluginWidgetCard
  let store: AtlasStore
  let presentation: PluginWidgetPresentation
  var isActive = true
  let focusTarget: (String) -> Void
  let close: () -> Void
  @ViewState private var development = false
  @ViewState private var reload = UUID()
  @ViewState private var status: PluginWidgetStatus?

  private var url: URL? { development ? card.devURL : AtlasPluginSchemeHandler.entryURL(card.plugin) }

  var body: some View {
    let workspace = presentation == .workspace
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Label(workspace ? card.plugin.sidebarLabel : card.descriptor.title ?? card.title,
          systemImage: workspace ? card.plugin.sidebarIcon : card.plugin.icon)
          .font(AtlasTypeface.reading.font(17, weight: .semibold))
          .foregroundStyle(AtlasPalette.ink).lineLimit(1)
        if !workspace {
          AtlasStamp(title: development ? AtlasL10n.Plugins.widgetDevelopment : AtlasL10n.Plugins.widgetLocal,
            ink: AtlasPalette.blueInk)
        }
        if let file = card.boundFile(in: store.directory) {
          AtlasStamp(title: file.lastPathComponent, ink: AtlasPalette.umber).lineLimit(1).help(file.path)
        }
        Spacer(minLength: 2)
        if let status {
          AtlasStamp(title: status.text, ink: status.ink).lineLimit(1).help(status.text)
        }
        if card.devURL != nil {
          Button(development ? AtlasL10n.Plugins.widgetSwitchLocal : AtlasL10n.Plugins.widgetSwitchDevelopment) {
            status = nil
            development.toggle()
            reload = UUID()
          }.buttonStyle(PaperButton(compact: true)).fixedSize()
        }
        Button { status = nil; reload = UUID() } label: {
          Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(PaperButton(compact: true))
        .accessibilityLabel(AtlasL10n.Plugins.widgetReload).help(AtlasL10n.Plugins.widgetReload)
        Button(workspace ? AtlasL10n.Plugins.returnToBoard : AtlasL10n.Center.done, action: close)
          .buttonStyle(PaperButton(primary: true, compact: true)).fixedSize()
      }
      .padding(.horizontal, 14).padding(.vertical, workspace ? 0 : 9)
      .frame(height: workspace ? 36 : nil)
      .background(AtlasPalette.paper)
      Rectangle().fill(AtlasPalette.gold.opacity(0.55)).frame(height: 1)
      if let url {
        PluginWidgetWebView(card: card, store: store, url: url, presentation: presentation, isActive: isActive,
          focusTarget: focusTarget, status: { status = $0 }).id(reload)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct PluginWidgetInlineView: View {
  let card: PluginWidgetCard
  let store: AtlasStore
  let focusTarget: (String) -> Void
  let expand: () -> Void
  let close: () -> Void
  @ViewState private var status: PluginWidgetStatus?

  var body: some View {
    GeometryReader { geometry in
      if let url = AtlasPluginSchemeHandler.entryURL(card.plugin) {
        let spec = card.plugin.widget?.inline
        let size = geometry.size
        let width = max(1, size.width)
        let height = max(1, size.height)
        let scale = min(width / max(width, CGFloat(spec?.minWidth ?? 0)),
          height / max(height, CGFloat(spec?.minHeight ?? 0)))
        PluginWidgetWebView(card: card, store: store, url: url, presentation: .inline,
          focusTarget: focusTarget, status: { status = $0 })
          .frame(width: width / scale, height: height / scale)
          .scaleEffect(scale, anchor: .topLeading)
          .frame(width: size.width, height: size.height, alignment: .topLeading)
      }
    }
    .background(AtlasPalette.paper)
    .overlay(alignment: .topTrailing) {
      HStack(spacing: 8) {
        Button(action: expand) {
          Label(AtlasL10n.Plugins.widgetExpand, systemImage: "arrow.up.left.and.arrow.down.right")
        }
        Button(action: close) { Image(systemName: "xmark") }
          .accessibilityLabel(AtlasL10n.Plugins.widgetClose).help(AtlasL10n.Plugins.widgetClose)
      }
      .buttonStyle(.plain)
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(AtlasPalette.blueInk)
      .padding(.horizontal, 10).padding(.vertical, 6)
      .background(AtlasPalette.paper, in: Capsule(style: .circular))
      .overlay { Capsule(style: .circular).strokeBorder(AtlasPalette.line.opacity(0.55)).allowsHitTesting(false) }
      .padding(7)
    }
    .overlay(alignment: .topLeading) {
      if let status {
        AtlasStamp(title: status.text, ink: status.ink).lineLimit(1).help(status.text)
          .padding(5).background(AtlasPalette.paper, in: Capsule(style: .circular))
          .padding(7).padding(.trailing, 116)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 8))
  }
}

struct PluginWidgetFocusHalo: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var dimmed = false

  var body: some View {
    RoundedRectangle(cornerRadius: 8)
      .strokeBorder(AtlasPalette.brass, lineWidth: 2)
      .shadow(color: AtlasPalette.brass.opacity(0.55), radius: 5)
      .opacity(dimmed ? 0.42 : 0.92)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) { dimmed = true }
      }
  }
}

final class PluginWidgetFocusableWebView: WKWebView {
  static func hasFocus(in window: NSWindow?) -> Bool {
    var view = window?.firstResponder as? NSView
    while let current = view {
      if current is PluginWidgetFocusableWebView { return true }
      view = current.superview
    }
    return false
  }

  var stageIsActive = true {
    didSet {
      guard !stageIsActive, let responder = window?.firstResponder as? NSView,
        responder === self || responder.isDescendant(of: self) else { return }
      window?.makeFirstResponder(nil)
    }
  }

  override var acceptsFirstResponder: Bool { stageIsActive && super.acceptsFirstResponder }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let window else { return }
    DispatchQueue.main.async { [weak self, weak window] in
      if let self, self.stageIsActive, let window, self.window === window { window.makeFirstResponder(self) }
    }
  }
}

private struct PluginWidgetWebView: NSViewRepresentable {
  @Environment(\.colorScheme) private var colorScheme
  let card: PluginWidgetCard
  let store: AtlasStore
  let url: URL
  let presentation: PluginWidgetPresentation
  var isActive = true
  let focusTarget: (String) -> Void
  let status: (PluginWidgetStatus) -> Void

  func makeCoordinator() -> PluginWidgetBridge {
    PluginWidgetBridge(card: card, store: store, url: url, presentation: presentation,
      appearance: AtlasAppearance(colorScheme), focusTarget: focusTarget, status: status)
  }

  func makeNSView(context: Context) -> WKWebView {
    context.coordinator.makeWebView()
  }

  func updateNSView(_ webView: WKWebView, context: Context) {
    context.coordinator.status = status
    context.coordinator.focusTarget = focusTarget
    context.coordinator.update(card: card, store: store, isActive: isActive,
      appearance: AtlasAppearance(colorScheme), web: webView)
  }

  static func dismantleNSView(_ webView: WKWebView, coordinator: PluginWidgetBridge) {
    webView.configuration.userContentController.removeScriptMessageHandler(forName: PluginWidgetBridge.handlerName)
    webView.navigationDelegate = nil
    webView.stopLoading()
  }
}

@MainActor final class PluginWidgetBridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
  static let handlerName = "atlasWidget"
  static let protocolVersion = WidgetProtocolSpec.version
  private(set) var card: PluginWidgetCard
  private(set) var store: AtlasStore
  let url: URL
  private(set) var boundFile: URL?
  let presentation: PluginWidgetPresentation
  private var appearance: AtlasAppearance
  var focusTarget: (String) -> Void
  var status: (PluginWidgetStatus) -> Void

  init(card: PluginWidgetCard, store: AtlasStore, url: URL, presentation: PluginWidgetPresentation = .sheet,
       appearance: AtlasAppearance? = nil,
       focusTarget: @escaping (String) -> Void = { _ in }, status: @escaping (PluginWidgetStatus) -> Void) {
    self.card = card
    self.store = store
    self.url = url
    self.boundFile = card.boundFile(in: store.directory)
    self.presentation = presentation
    self.appearance = appearance ?? AtlasAppearance(NSApp?.effectiveAppearance)
    self.focusTarget = focusTarget
    self.status = status
  }

  // The injected adapter stamps outgoing workspace messages with the binding it last received.
  // Delayed saves from the previous card must never be written into the newly opened file.
  private var bindingID = UUID().uuidString
  private var ready = false
  private var active = true

  func update(card next: PluginWidgetCard, store nextStore: AtlasStore, isActive: Bool,
              appearance nextAppearance: AtlasAppearance, web: WKWebView) {
    if appearance != nextAppearance { web.appearance = nextAppearance.appKitAppearance }
    do {
      let updates: [[String: Any]]
      if presentation == .workspace {
        (web as? PluginWidgetFocusableWebView)?.stageIsActive = isActive
        updates = try workbenchUpdates(card: next, store: nextStore, isActive: isActive, appearance: nextAppearance)
      } else {
        updates = try appearanceUpdates(nextAppearance)
      }
      dispatch(updates, to: web)
    } catch {
      DispatchQueue.main.async { [weak self] in self?.status(.error(AtlasL10n.Plugins.widgetReadFailed)) }
    }
  }

  func appearanceUpdates(_ next: AtlasAppearance) throws -> [[String: Any]] {
    guard appearance != next else { return [] }
    appearance = next
    return ready ? [try contextMessage()] : []
  }

  /// Rebind the existing JS realm. Only a change of project needs a fresh file payload.
  func workbenchUpdates(card next: PluginWidgetCard, store nextStore: AtlasStore, isActive: Bool,
                        appearance nextAppearance: AtlasAppearance? = nil) throws -> [[String: Any]] {
    let resumed = !active
    active = isActive
    let themeChanged = nextAppearance.map { $0 != appearance } ?? false
    if let nextAppearance { appearance = nextAppearance }
    guard isActive else { return ready && themeChanged ? [try contextMessage()] : [] }
    let launched = next.launchID != card.launchID
    let file = launched ? next.boundFile(in: nextStore.directory) : boundFile
    let changedFile = boundFile != file
    if launched && (card.id != next.id || changedFile) { bindingID = UUID().uuidString }
    boundFile = file
    card = next
    store = nextStore
    guard ready, launched || resumed || themeChanged else { return [] }
    var updates: [[String: Any]]
    if changedFile {
      // Require a successful handshake before accepting writes to the new project.
      ready = false
      updates = [try initPayload()]
      ready = true
    } else {
      updates = [try contextMessage()]
    }
    if launched, let match = next.initialFocusTarget, !match.isEmpty {
      updates.append(envelope(["type": WidgetProtocolSpec.HostMessage.focusTarget.rawValue, "match": match]))
    }
    return updates
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    ready = false
  }

  func makeWebView() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.setURLSchemeHandler(AtlasPluginSchemeHandler(plugin: card.plugin), forURLScheme: AtlasPluginSchemeHandler.scheme)
    config.userContentController.addUserScript(.init(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    config.userContentController.add(self, name: Self.handlerName)
    let web = PluginWidgetFocusableWebView(frame: .zero, configuration: config)
    web.appearance = appearance.appKitAppearance
    web.navigationDelegate = self
    web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    return web
  }

  private func accepts(_ candidate: URL?) -> Bool {
    guard let candidate else { return false }
    if url.scheme == AtlasPluginSchemeHandler.scheme {
      return AtlasPluginSchemeHandler.owns(candidate, pluginID: card.plugin.id)
    }
    return LocalWidgetPluginSpec.developmentURL(candidate.absoluteString) != nil &&
      candidate.host?.lowercased() == url.host?.lowercased() && (candidate.port ?? 80) == (url.port ?? 80)
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    decisionHandler(action.targetFrame?.isMainFrame == true && accepts(action.request.url) ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    let allowed = response.isForMainFrame && accepts(response.response.url) && response.canShowMIMEType
    decisionHandler(allowed ? .allow : .cancel)
    if !allowed || (response.response as? HTTPURLResponse).map({ $0.statusCode >= 400 }) == true {
      status(.error(AtlasL10n.Plugins.widgetLoadFailed))
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { showLoadFailure(error) }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { showLoadFailure(error) }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { status(.error(AtlasL10n.Plugins.widgetLoadFailed)) }

  private func showLoadFailure(_ error: Error) {
    if (error as? URLError)?.code != .cancelled { status(.error(AtlasL10n.Plugins.widgetLoadFailed)) }
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.name == Self.handlerName, message.frameInfo.isMainFrame,
      accepts(message.frameInfo.request.url), let web = message.webView,
      let payload = message.body as? [String: Any] else { return }
    if presentation == .workspace, payload["type"] as? String != WidgetProtocolSpec.WidgetMessage.ready.rawValue,
      (!ready || payload["_atlasBinding"] as? String != bindingID) { return }
    let replies = replies(to: payload)
    dispatch(replies, to: web)
  }

  private func dispatch(_ replies: [[String: Any]], to web: WKWebView) {
    guard !replies.isEmpty else { return }
    var arguments: [String: Any] = ["replies": replies]
    arguments["binding"] = presentation == .workspace ? bindingID : ""
    web.callAsyncJavaScript("for (const payload of replies) window.LivingAtlasWidget?.__dispatchFromHost(payload, binding)",
      arguments: arguments, in: nil, in: .page, completionHandler: nil)
  }

  func replies(to payload: [String: Any]) -> [[String: Any]] {
    guard let response = reply(to: payload) else { return [] }
    guard response["type"] as? String == WidgetProtocolSpec.HostMessage.initialize.rawValue else { return [response] }
    ready = true
    if let match = card.initialFocusTarget, !match.isEmpty {
      return [response, envelope(["type": WidgetProtocolSpec.HostMessage.focusTarget.rawValue, "match": match])]
    }
    return [response]
  }

  private func envelope(_ fields: [String: Any]) -> [String: Any] {
    fields.merging(["protocol": Self.protocolVersion]) { _, protocolVersion in protocolVersion }
  }

  func reply(to payload: [String: Any]) -> [String: Any]? {
    guard payload["protocol"] as? String == Self.protocolVersion else { return nil }
    guard let type = (payload["type"] as? String).flatMap(WidgetProtocolSpec.WidgetMessage.init(rawValue:)) else { return nil }
    switch type {
    case .ready:
      do { return try initPayload() }
      catch { status(.error(AtlasL10n.Plugins.widgetReadFailed)) }
    case .save:
      do {
        let count = try save(payload)
        let saved = presentation == .workspace ? AtlasL10n.Plugins.thumbnailsSaved(count) : AtlasL10n.Plugins.widgetThumbnailSaved
        status(.saved(count > 0 ? saved : AtlasL10n.Plugins.widgetSaved))
        return envelope(["type": WidgetProtocolSpec.HostMessage.saved.rawValue, "ok": true])
      } catch {
        let text = AtlasL10n.Plugins.widgetSaveFailed
        status(.error(text))
        return envelope(["type": WidgetProtocolSpec.HostMessage.saved.rawValue, "ok": false, "message": text])
      }
    case .resolveMark:
      guard let id = payload["markId"] as? String, !id.isEmpty else { return nil }
      do {
        try resolveMark(id, resolution: payload["resolution"] as? String)
        return envelope(["type": WidgetProtocolSpec.HostMessage.markResolved.rawValue, "markId": id, "ok": true])
      } catch {
        let text = AtlasL10n.Plugins.widgetMarkResolveFailed
        status(.error(text))
        return envelope(["type": WidgetProtocolSpec.HostMessage.markResolved.rawValue, "markId": id, "ok": false, "message": text])
      }
    case .createMark:
      do {
        let mark = try createMark(payload)
        return envelope(["type": WidgetProtocolSpec.HostMessage.markCreated.rawValue, "ok": true, "mark": Self.markPayload(mark)])
      } catch {
        let text = AtlasL10n.Plugins.widgetMarkCreateFailed
        status(.error(text))
        return envelope(["type": WidgetProtocolSpec.HostMessage.markCreated.rawValue, "ok": false, "message": text])
      }
    case .focusTarget:
      if let match = try? Self.anchor(payload["match"]) { highlightTarget(matching: match) }
    case .roomChanged:
      if let room = payload["room"] as? String, !room.isEmpty { highlightTarget(matching: ["room": room]) }
    case .notify:
      if let text = payload["message"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        status(.notice(String(text.prefix(160))))
      }
    }
    return nil
  }

  private func contextFields() throws -> [String: Any] {
    let descriptor = try currentDescriptor()
    var params = descriptor.params
    if let override = card.modeOverride {
      params["mode"] = override
    } else if presentation == .inline, params["mode"] == nil {
      params["mode"] = "play"
    }
    if presentation == .workspace, params["mode"] == nil {
      params["mode"] = card.plugin.sidebarDefaultMode
    }
    return ["cardId": card.id, "params": params, "hostTheme": AtlasTheme.current.widgetTheme(for: appearance),
      "marks": try reviewMarks().map(Self.markPayload)]
  }

  private func contextMessage() throws -> [String: Any] {
    var context = try contextFields()
    context["type"] = WidgetProtocolSpec.HostMessage.contextChanged.rawValue
    return envelope(context)
  }

  func initPayload() throws -> [String: Any] {
    var payload = try contextFields()
    payload["type"] = WidgetProtocolSpec.HostMessage.initialize.rawValue
    payload["pluginId"] = card.plugin.id
    payload["theme"] = "light"
    payload["presentation"] = presentation.rawValue
    if let boundFile {
      var file: [String: Any] = ["path": boundFile.path]
      if FileManager.default.fileExists(atPath: boundFile.path) {
        guard (try? boundFile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
          throw CocoaError(.fileReadUnsupportedScheme)
        }
        file["content"] = try String(contentsOf: boundFile, encoding: .utf8)
      }
      payload["file"] = file
    }
    return envelope(payload)
  }

  private static func markPayload(_ mark: BoardReviewMark) -> [String: Any] {
    var fields: [String: Any] = ["id": mark.id, "kind": mark.kind.rawValue, "text": mark.note, "resolved": mark.resolved]
    fields["anchor"] = mark.anchor
    return fields
  }

  private static func anchor(_ raw: Any?) throws -> [String: String] {
    guard let fields = raw as? [String: Any], !fields.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    return try fields.mapValues { value -> String in
      if let text = value as? String { return text }
      if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
        number.doubleValue.isFinite { return number.stringValue }
      throw CocoaError(.fileReadCorruptFile)
    }
  }

  private func createMark(_ payload: [String: Any]) throws -> BoardReviewMark {
    guard let kind = (payload["kind"] as? String).flatMap(BoardReviewMark.Kind.init(rawValue:)),
      let text = payload["text"] as? String, let entry = card.entry else { throw CocoaError(.fileReadCorruptFile) }
    let anchor = try Self.anchor(payload["anchor"])
    _ = try currentDescriptor()
    let target = presentation == .workspace ? try roomTarget(anchor, canvasID: store.activeCanvasID()) : nil
    let canvas = store.canvas(target?.canvasID ?? store.canvasID)
    let mark = try canvas.addBoardWidgetReviewMark(entry: target?.entry ?? entry, matching: target?.descriptor ?? card.descriptor,
      kind: kind, note: text, anchor: anchor)
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    status(.saved(AtlasL10n.Plugins.widgetMarkCreated))
    return mark
  }

  private func resolveMark(_ id: String, resolution: String?) throws {
    _ = try currentDescriptor()
    guard let entry = card.entry else { throw CocoaError(.fileNoSuchFile) }
    if presentation == .workspace, let mark = try reviewMarks().first(where: { $0.id == id }),
      let target = try linkedWidgets().first(where: { $0.entry.id == mark.targetID || $0.entry.regionID == mark.targetID }) {
      try store.canvas(target.canvasID).resolveBoardWidgetReviewMark(entry: target.entry, id: id,
        resolution: resolution, matching: target.descriptor)
    } else {
      try store.resolveBoardWidgetReviewMark(entry: entry, id: id, resolution: resolution, matching: card.descriptor)
    }
    NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    status(.saved(AtlasL10n.Plugins.widgetMarkResolved))
  }

  private func highlightTarget(matching match: [String: String]) {
    if presentation == .workspace, (try? currentDescriptor()) != nil, let target = try? roomTarget(match) {
      focusTarget(target.entry.id)
      return
    }
    guard !match.isEmpty, (try? currentDescriptor()) != nil,
      let target = try? linkedWidgets().first(where: { candidate in
        match.allSatisfy { candidate.descriptor.params[$0.key] == $0.value }
      }) else { return }
    focusTarget(target.entry.id)
  }

  private func linkedWidgets() throws -> [BoardWidgetPlacement] {
    guard let boundFile else { return [] }
    let cards = try presentation == .workspace ? store.canvas(store.activeCanvasID()).workspaceWidgets() : store.boardWidgets()
    return cards.filter { $0.descriptor.resolvedFile(in: store.directory) == boundFile }
  }

  private func roomTarget(_ anchor: [String: String], canvasID: String? = nil) throws -> BoardWidgetPlacement? {
    let keys = ["room", "key"].filter { anchor[$0]?.isEmpty == false }
    guard !keys.isEmpty else { return nil }
    return try linkedWidgets().first { candidate in
      (canvasID == nil || candidate.canvasID == canvasID) &&
        keys.allSatisfy { candidate.descriptor.params[$0] == anchor[$0] }
    }
  }

  private func reviewMarks() throws -> [BoardReviewMark] {
    guard let entry = card.entry else { return [] }
    guard presentation == .workspace, boundFile != nil else { return try store.boardWidgetReviewMarks(entry: entry) }
    var targets = Set<String>()
    for linked in try linkedWidgets() {
      targets.insert(linked.entry.id)
      if let region = linked.entry.regionID { targets.insert(region) }
    }
    return try store.boardReviewMarks().filter { targets.contains($0.targetID) }
  }

  private func currentDescriptor() throws -> BoardWidgetDescriptor {
    guard let entry = card.entry else { return card.descriptor }
    guard let descriptor = try store.boardWidgetDescriptor(entry: entry),
      descriptor.hasSameBinding(as: card.descriptor),
      presentation != .workspace || boundFile == nil || descriptor.resolvedFile(in: store.directory) == boundFile else {
      throw CocoaError(.fileNoSuchFile)
    }
    return descriptor
  }

  private func save(_ payload: [String: Any]) throws -> Int {
    guard let entry = card.entry else { throw CocoaError(.fileNoSuchFile) }
    let descriptor = try currentDescriptor()
    let thumbnail = try Self.thumbnailData(payload["thumbnailDataUrl"])
    var thumbnailURLs = payload["thumbnailsByRoom"] as? [String: String] ?? [:]
    thumbnailURLs.merge(payload["thumbnailsByKey"] as? [String: String] ?? [:]) { _, preferred in preferred }
    var params: [String: String]?
    if let rawParams = payload["params"], !(rawParams is NSNull) {
      guard let dict = rawParams as? [String: String] else { throw CocoaError(.fileReadCorruptFile) }
      params = dict
    }
    var results: [String: [AtlasStore.WidgetResult]] = [store.canvasID: [(entry, thumbnail, params, descriptor)]]
    let sharedPreview = presentation == .workspace && thumbnailURLs.isEmpty ? thumbnail : nil
    if boundFile != nil, sharedPreview != nil || !thumbnailURLs.isEmpty {
      for linked in try linkedWidgets() {
        let url = linked.descriptor.thumbnailKeys.lazy.compactMap { thumbnailURLs[$0] }.first
        guard let image = try Self.thumbnailData(url) ?? sharedPreview else { continue }
        if linked.entry.id == card.id {
          if thumbnail == nil { results[store.canvasID]?[0].thumbnailData = image }
        } else {
          results[linked.canvasID, default: []].append((linked.entry, image, nil, linked.descriptor))
        }
      }
    }
    let thumbnails = results.values.reduce(0) { $0 + $1.filter { $0.thumbnailData != nil }.count }
    if let boundFile, let content = payload["content"], !(content is NSNull) {
      let data: Data
      if let text = content as? String {
        data = Data(text.utf8)
      } else {
        guard JSONSerialization.isValidJSONObject(content) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        data = try JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])
      }
      let previous = try previousContents(at: boundFile)
      try data.write(to: boundFile, options: .atomic)
      do {
        try store.updateWorkspaceWidgetResults(results)
      } catch {
        if (try? Data(contentsOf: boundFile)) == data {
          if let previous { try? previous.write(to: boundFile, options: .atomic) }
          else { try? FileManager.default.removeItem(at: boundFile) }
        }
        throw error
      }
    } else {
      try store.updateWorkspaceWidgetResults(results)
    }
    if thumbnails > 0 || params?.isEmpty == false {
      NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
    }
    return thumbnails
  }

  private static func thumbnailData(_ value: Any?) throws -> Data? {
    guard let value, !(value is NSNull) else { return nil }
    let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !text.isEmpty else { return nil }
    let parts = text.split(separator: ",", maxSplits: 1)
    guard parts.count == 2,
      let expected = ["data:image/png;base64": "image/png", "data:image/jpeg;base64": "image/jpeg"][String(parts[0]).lowercased()],
      parts[1].utf8.count <= 134_000_000, let data = Data(base64Encoded: String(parts[1])),
      try BoardImage.decode(data).mime == expected else { throw CocoaError(.fileReadCorruptFile) }
    return data
  }

  private func previousContents(at file: URL) throws -> Data? {
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
      throw CocoaError(.fileWriteUnsupportedScheme)
    }
    return try Data(contentsOf: file)
  }

  private static let script = """
    (() => {
      const subscribers = new Set();
      let binding = "";
      Object.defineProperty(window, 'LivingAtlasWidget', { value: Object.freeze({
        version: '\(protocolVersion)',
        send(payload) {
          window.webkit.messageHandlers.\(handlerName).postMessage(binding ? {...payload, _atlasBinding: binding} : payload);
        },
        onMessage(fn) {
          if (typeof fn !== 'function') throw new TypeError('Expected a message callback');
          subscribers.add(fn);
          return () => subscribers.delete(fn);
        },
        __dispatchFromHost(payload, nextBinding) {
          if (nextBinding && (payload.type === 'init' || payload.type === 'contextChanged')) binding = nextBinding;
          for (const fn of [...subscribers]) {
            try { fn(payload); } catch (error) { console.error(error); }
          }
          window.postMessage(payload, '*');
        }
      }) });
    })();
    """
}
