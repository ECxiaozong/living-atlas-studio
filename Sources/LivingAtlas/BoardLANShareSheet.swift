import AppKit
import AtlasCore
import CoreImage.CIFilterBuiltins
import SwiftUI

@MainActor
final class PhoneShareSession: ObservableObject {
  @Published private(set) var info: BoardLANBridge.RunningInfo?
  @Published private(set) var received = 0
  @Published private(set) var starting = false
  @Published private(set) var error: String?
  private let bindHost: String?
  init(bindHost: String? = nil) { self.bindHost = bindHost }

  private var bridge: BoardLANBridge?
  private var generation: UUID?
  private var startTask: Task<Void, Never>?

  func start(session: Session, store: AtlasStore, center: CGPoint, port: UInt16 = 0, agentInitiated: Bool = false) {
    stop()
    let id = UUID()
    generation = id
    received = 0
    error = nil
    starting = true

    let server = BoardLANBridge(bindHost: bindHost, onFailure: { [weak self] error in
      Task { @MainActor in
        guard let self, self.generation == id else { return }
        self.stop()
        self.error = error.localizedDescription
      }
    }, htmlProvider: { @MainActor [weak self, weak session] in
      guard let session, self?.generation == id, session.store === store else { throw CancellationError() }
      guard !agentInitiated || session.agentAccess.permissions(for: store) == .full else { throw CancellationError() }
      try Task.checkCancellation()
      let exporter = try BoardShareExporter(store)
      return try await exporter.htmlDocument(selected: Set(exporter.plan.sections.map(\.id)), phonePreview: true)
    }, onQuickNote: { @MainActor [weak self, weak session] input in
      guard let self, let session, self.generation == id, session.store === store else { throw CancellationError() }
      guard !agentInitiated || session.agentAccess.permissions(for: store) == .full else { throw CancellationError() }
      try Task.checkCancellation()
      let card = try store.capturePhoneNote(input, at: center)
      self.received += 1
      // The card has committed even if refreshing a different piece of session state fails.
      do { try session.refreshAfterLifecycle(store) }
      catch {
        session.error = error.localizedDescription
        NotificationCenter.default.post(name: .atlasLifecycleChanged, object: store)
      }
      return card.id
    })
    bridge = server
    startTask = Task {
      guard generation == id, !Task.isCancelled else { return }
      do {
        let running = try await server.start(port: port)
        guard generation == id else { server.stop(); return }
        info = running
        starting = false
      } catch {
        guard generation == id else { return }
        stop()
        self.error = error.localizedDescription
      }
    }
  }

  func stop() {
    generation = nil
    startTask?.cancel()
    bridge?.stop()
    startTask = nil
    bridge = nil
    info = nil
    starting = false
  }
}

enum BoardLANQRCode {
  static func image(_ url: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(url.utf8)
    filter.correctionLevel = "M"
    guard let code = filter.outputImage,
          let modules = code.cgImage ?? CIContext().createCGImage(code, from: code.extent) else { return nil }
    let quietZone = 4, scale = 5
    let side = (modules.width + quietZone * 2) * scale
    guard let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                 bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    bitmap.setFillColor(gray: 1, alpha: 1)
    bitmap.fill(CGRect(x: 0, y: 0, width: side, height: side))
    bitmap.interpolationQuality = .none
    bitmap.draw(modules, in: CGRect(x: quietZone * scale, y: quietZone * scale,
      width: modules.width * scale, height: modules.height * scale))
    guard let result = bitmap.makeImage() else { return nil }
    return NSImage(cgImage: result, size: NSSize(width: side, height: side))
  }
}

struct BoardLANShareSheet: View {
  @ObservedObject var session: Session
  let store: AtlasStore
  let center: CGPoint
  @ObservedObject private var sharing: PhoneShareSession

  init(session: Session, store: AtlasStore, center: CGPoint) {
    self.session = session
    self.store = store
    self.center = center
    self.sharing = session.phoneSharing
  }
  @ViewState private var address: BoardLANAddress.Candidate?
  @ViewState private var qr: NSImage?
  @ViewState private var copied = false
  @ViewState private var feedbackTask: Task<Void, Never>?
  @Environment(\.dismiss) private var dismiss

  private var url: String? {
    guard let info = sharing.info, let address else { return nil }
    return info.url(for: address)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      AtlasSheetHeader(title: CoreL10n.LAN.preview, icon: "iphone.radiowaves.left.and.right") {
        if sharing.info != nil { AtlasStamp(title: AtlasL10n.LAN.received(sharing.received), ink: AtlasPalette.sage) }
      }
      AtlasSectionCard {
        VStack(spacing: 10) {
          if let info = sharing.info {
            pairingDetails(info)
          } else if sharing.starting {
            ProgressView(AtlasL10n.LAN.starting).controlSize(.small)
          } else if let error = sharing.error {
            Text(error).foregroundStyle(AtlasPalette.terracotta).textSelection(.enabled)
          } else {
            Button(AtlasL10n.LAN.retry, action: start).buttonStyle(PaperButton(primary: true, compact: true))
          }
        }
        .frame(maxWidth: .infinity, minHeight: 340)
      }
      Text(AtlasL10n.LAN.notice).font(.callout).foregroundStyle(AtlasPalette.umber)
      PaperRule()
      HStack {
        Button(AtlasL10n.Center.done) { sharing.stop(); dismiss() }
          .keyboardShortcut(.cancelAction).buttonStyle(PaperButton(compact: true))
        Spacer()
        if sharing.info != nil || sharing.starting {
          Button(AtlasL10n.LAN.stop) { sharing.stop() }.buttonStyle(PaperButton(compact: true))
        } else if sharing.error != nil {
          Button(AtlasL10n.LAN.retry, action: start).buttonStyle(PaperButton(primary: true, compact: true))
        }
      }
    }
    .padding(22).frame(width: 458).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.cream)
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
    .onAppear { if sharing.info == nil && !sharing.starting { start() } }
    .onChange(of: sharing.info?.token, initial: true) { _, _ in address = sharing.info?.addresses.first }
    .onChange(of: url) { _, value in
      feedbackTask?.cancel()
      copied = false
      qr = value.flatMap(BoardLANQRCode.image)
    }
    .onChange(of: session.store.map(ObjectIdentifier.init)) { _, _ in sharing.stop(); dismiss() }
    .onDisappear { sharing.stop(); feedbackTask?.cancel() }
  }

  @ViewBuilder private func pairingDetails(_ info: BoardLANBridge.RunningInfo) -> some View {
    Text(AtlasL10n.LAN.scan).font(.caption.weight(.semibold)).foregroundStyle(AtlasPalette.umber)
      .accessibilityAddTraits(.isHeader)
    if let qr {
      let plaque = RoundedRectangle(cornerRadius: 14, style: .continuous)
      Image(nsImage: qr).resizable().interpolation(.none).aspectRatio(1, contentMode: .fit)
        .frame(width: 196, height: 196).padding(14)
        .background(Color.white, in: plaque)
        .overlay { plaque.strokeBorder(AtlasPalette.gold.opacity(0.55), lineWidth: 1.0) }
        .padding(4)
        .background(AtlasPalette.paperInset.opacity(0.65), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 17, style: .continuous)
            .strokeBorder(AtlasPalette.line.opacity(0.45), lineWidth: 0.75)
        }
        .shadow(color: AtlasPalette.shadowInk.opacity(0.10), radius: 12, y: 5)
        .frame(maxWidth: .infinity).accessibilityLabel(AtlasL10n.LAN.scan)
    }
    if info.addresses.count > 1 {
      HStack {
        Text(AtlasL10n.LAN.network).foregroundStyle(AtlasPalette.umber)
        Menu {
          ForEach(info.addresses, id: \.self) { item in Button(item.label) { address = item } }
        } label: {
          AtlasMenuPillLabel(title: address?.label ?? AtlasL10n.LAN.network)
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AtlasMenuButtonStyle(compact: true))
      }
    } else if let address { Text(address.label).font(.caption).foregroundStyle(AtlasPalette.umber) }
    if let url {
      HStack(spacing: 8) {
        Text(url).font(AtlasTypeface.code.font(11.5)).lineLimit(1).truncationMode(.middle)
          .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        Button(copied ? AtlasL10n.LAN.copied : AtlasL10n.LAN.copy) { copy(url) }
          .buttonStyle(PaperButton(compact: true)).fixedSize()
      }
      .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 4).modifier(AtlasInputWell())
    }
  }

  private func start() { sharing.start(session: session, store: store, center: center) }

  private func copy(_ url: String) {
    NSPasteboard.general.clearContents()
    copied = NSPasteboard.general.setString(url, forType: .string)
    feedbackTask?.cancel()
    feedbackTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { copied = false }
    }
  }
}
