import AppKit
import CryptoKit
import SwiftUI
import Testing
@testable import LivingAtlas

@MainActor struct TaskCompanionTests {
  @Test func eachPoseRendersDistinctArtworkAtBothScalesAndMotionSettings() throws {
    for scale: CGFloat in [1, 2] {
      var fingerprints = Set<Data>()
      for pose in CompanionPose.allCases {
        func render(reducingMotion: Bool) throws -> Data {
          let renderer = ImageRenderer(content: TaskCompanion(pose: pose)
            .environment(\.displayScale, scale)
            // Test-host override; the app uses the system preference.
            .environment(\._accessibilityReduceMotion, reducingMotion))
          renderer.scale = scale
          let cg = try #require(renderer.cgImage)
          #expect(cg.width == Int(56 * scale) && cg.height == cg.width)
          var rgba = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
          try rgba.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
              bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
          }
          let alpha = stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
          let peak = alpha.max() ?? 0
          #expect(alpha[0] == 0 && peak > 230)
          return Data(SHA256.hash(data: Data(rgba)))
        }
        let full = try render(reducingMotion: false)
        #expect(try render(reducingMotion: true) == full)
        fingerprints.insert(full)
      }
      #expect(fingerprints.count == CompanionPose.allCases.count)
    }
  }
}

@MainActor struct TrialPreferencesTests {
  @Test func eachParticipantKeepsTheirHintsAndInheritsOnlyTheHostModel() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let host = root.appendingPathComponent("准备检查")
    let first = root.appendingPathComponent("P01")
    let other = root.appendingPathComponent("P02")
    defer {
      for url in [host, first, other] {
        if let id = try? String(contentsOf: url.appendingPathComponent("preferences-id"), encoding: .utf8) {
          UserDefaults.standard.removePersistentDomain(forName: "local.livingatlas.trial." + id)
        }
      }
      try? FileManager.default.removeItem(at: root)
    }
    let prep = try TrialPreferences.open(at: host, inheritModelFrom: nil)
    let model = Data("test-profile".utf8)
    prep.set(model, forKey: "modelProfile")
    prep.set(15, forKey: CanvasHint.seenKey)
    let one = try TrialPreferences.open(at: first, inheritModelFrom: host)
    #expect(one.data(forKey: "modelProfile") == model)
    #expect(one.integer(forKey: CanvasHint.seenKey) == 0)
    one.set(true, forKey: CanvasHint.skipKey)
    #expect(try TrialPreferences.open(at: first, inheritModelFrom: host).bool(forKey: CanvasHint.skipKey))
    let two = try TrialPreferences.open(at: other, inheritModelFrom: host)
    #expect(!two.bool(forKey: CanvasHint.skipKey))
    #expect(two.integer(forKey: CanvasHint.seenKey) == 0)
  }
}
