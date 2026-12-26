import AtlasCore
import Foundation
import SwiftUI
import Combine

actor BoardOCRQueue {
  static let shared = BoardOCRQueue()

  func recognize(_ entry: MapEntry, image: BoardImage?, store: AtlasStore) throws -> String {
    try Task.checkCancellation()
    let asset = try image ?? store.readBoardImage(placement: entry.id)
    return try recognize(asset)
  }

  func recognize(_ asset: BoardImage) throws -> String {
    try Task.checkCancellation()
    do {
      return try asset.recognizeText()
    } catch {
      // PDFKit and Vision can share a failed compute backend in the UI process.
      return try BoardOCRWorker.recognize(asset)
    }
  }
}

enum BoardOCRWorker {
  static let argument = "--board-ocr-worker"

  static func readImage() throws {
    let bytes = FileHandle.standardInput.readDataToEndOfFile()
    let text = try BoardImage.decode(bytes).recognizeText()
    try FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
  }

  static func recognize(_ image: BoardImage) throws -> String {
    let files = FileManager.default
    let running = Bundle.main.executableURL
    let resources = Bundle.module.bundleURL.deletingLastPathComponent()
    var candidates = [resources.appendingPathComponent("LivingAtlas")]
    if let running, running.lastPathComponent == "LivingAtlas" { candidates.insert(running, at: 0) }
    #if DEBUG
    // SwiftPM can embed resources in an xctest bundle beside the built app executable.
    let bundle = resources.deletingLastPathComponent().deletingLastPathComponent()
    if resources.lastPathComponent == "Resources", bundle.pathExtension == "xctest" {
      candidates.append(bundle.deletingLastPathComponent().appendingPathComponent("LivingAtlas"))
    }
    #endif
    guard let executable = candidates.first(where: { files.isExecutableFile(atPath: $0.path) }) else {
      throw AtlasStoreError.invalid(AtlasL10n.Board.无法打开图片识别进程)
    }

    let input = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: input) }
    guard files.createFile(atPath: input.path, contents: image.bytes, attributes: [.posixPermissions: 0o600]) else {
      throw AtlasStoreError.invalid(AtlasL10n.Board.无法读取图片以识别文字)
    }
    let stream = try FileHandle(forReadingFrom: input)
    defer { try? stream.close() }
    let output = Pipe()
    let worker = Process()
    worker.executableURL = executable
    worker.arguments = [argument]
    worker.standardInput = stream
    worker.standardOutput = output
    worker.standardError = FileHandle.nullDevice
    try worker.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    worker.waitUntilExit()
    guard worker.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
      throw AtlasStoreError.invalid(AtlasL10n.Board.无法识别这张图片的文字)
    }
    return text
  }
}


extension BoardOCRQueue {
  func step(_ batch: BlackboardOCRBatch, store: AtlasStore) throws -> BlackboardOCRBatch {
    try store.performOCRStep(batch) { image in try recognize(image) }
  }
}

/// One queue per open session. The app owns the workspace lease. Headless
/// imports leave the same durable tickets for this worker on the next open.
@MainActor final class ProblemRecognition: ObservableObject {
  @Published private(set) var progress: BlackboardOCRBatch?
  private var observation: AnyCancellable?
  private var worker: Task<Void, Never>?
  private weak var root: AtlasStore?
  private var requested = false

  init() {
    observation = NotificationCenter.default.publisher(for: .atlasAgentCommitted).sink { [weak self] note in
      guard let method = note.userInfo?["method"] as? String,
        ["blackboard.layout-problems","blackboard.place-image","card.create"].contains(method),
        let changed = note.object as? AtlasStore else { return }
      Task { @MainActor in
        guard changed.sharesWorkspace(with: self?.root) else { return }
        self?.start()
      }
    }
  }

  func attach(_ store: AtlasStore?) {
    if store?.sharesWorkspace(with: root) == true { root = store; return }
    worker?.cancel()
    worker = nil
    progress = nil
    root = store
    if store != nil { start() }
  }

  private func start() {
    requested = true
    guard worker == nil else { return }
    worker = Task(priority: .utility) { [weak self] in
      guard let self else { return }
      defer { if !Task.isCancelled { worker = nil } }
      do {
        repeat {
          requested = false
          guard let store = root else { return }
          while !Task.isCancelled, var batch = try store.ocrBatch() {
            progress = batch
            while !batch.done {
              try Task.checkCancellation()
              batch = try await BoardOCRQueue.shared.step(batch, store: store)
              try Task.checkCancellation()
              progress = batch
            }
            NotificationCenter.default.post(name: .atlasAgentCommitted, object: store,
              userInfo: ["method":"blackboard.ocr-complete"])
          }
        } while requested && !Task.isCancelled
      } catch {
        if !Task.isCancelled { progress = nil }
      }
    }
  }
}

struct ProblemRecognitionProgress: View {
  @ObservedObject var recognition: ProblemRecognition
  @ViewState private var dismissed: String?
  var body: some View {
    if let batch = recognition.progress, dismissed != batch.id {
      HStack(spacing: 7) {
        if batch.done {
          Image(systemName: batch.failed == 0 ? "checkmark.circle" : "exclamationmark.circle")
        } else {
          ProgressView(value: Double(batch.completed), total: Double(batch.total)).frame(width: 72)
        }
        Text(AtlasL10n.Blackboard.ocrProgress)
        Text("\(batch.completed)/\(batch.total)").monospacedDigit()
        if batch.failed > 0 { Text(AtlasL10n.Blackboard.ocrFailed + " \(batch.failed)") }
        Button { dismissed = batch.id } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
          .accessibilityLabel(AtlasL10n.Center.done)
      }
      .font(.callout).padding(10).paperSheet(cornerRadius: 12, elevated: true)
      .accessibilityIdentifier("blackboard.ocr-progress")
      .task(id: batch.done) {
        if batch.done {
          try? await Task.sleep(for: .seconds(batch.failed > 0 ? 8 : 3))
          if !Task.isCancelled { dismissed = batch.id }
        }
      }
    }
  }
}
