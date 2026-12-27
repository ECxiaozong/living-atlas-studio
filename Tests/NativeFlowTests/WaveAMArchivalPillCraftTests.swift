import Foundation
import Testing

struct WaveAMArchivalPillCraftTests {
  @Test func zeroBareOrContinuousCapsulesRemainInLivingAtlasUI() throws {
    let sourcesRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // NativeFlowTests
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // LivingAtlasMac
      .appendingPathComponent("Sources/LivingAtlas", isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(
      at: sourcesRoot,
      includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "swift" }
    #expect(!files.isEmpty)

    let bareCapsule = try NSRegularExpression(pattern: #"\bCapsule\(\)"#)
    let continuousCapsule = try NSRegularExpression(pattern: #"\bCapsule\(style:\s*\.continuous\)"#)

    var offenders: [String] = []
    for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let content = try String(contentsOf: file, encoding: .utf8)
      let range = NSRange(content.startIndex..<content.endIndex, in: content)
      if bareCapsule.firstMatch(in: content, range: range) != nil
        || continuousCapsule.firstMatch(in: content, range: range) != nil {
        offenders.append(file.lastPathComponent)
      }
    }
    #expect(offenders.isEmpty, "Found Capsule() / Capsule(style: .continuous) which triggers stroke overshoot artifacts on macOS 26/27: \(offenders.joined(separator: ", "))")
  }
}
