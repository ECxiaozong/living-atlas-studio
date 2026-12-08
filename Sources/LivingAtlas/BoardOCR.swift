import AtlasCore
import Foundation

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
