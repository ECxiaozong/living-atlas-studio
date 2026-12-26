import Foundation
import Testing
@testable import AtlasCore

struct CanvasAlignmentTests {
  @Test func layoutsFitUnequalSizesAtEveryColumnTransition() {
    for count in [2, 3, 4, 5, 9, 10, 16, 17, 300] {
      var frames = [String: CGRect]()
      for i in 0..<count {
        frames[String(i)] = CGRect(x: -120 + (i % 5) * 40, y: -90 + (i / 5) * 30,
          width: i % 7 == 0 ? 1600 : 50 + i, height: i % 6 == 0 ? 1050 : 80 + i)
      }
      for action in [CanvasAlignment.arrangeGrid, .arrangeFlowTree] {
        let positions = action.align(frames)
        let boxes = frames.map { CGRect(origin: positions[$0.key]!, size: $0.value.size) }
        #expect(boxes.reduce(CGRect.null) { $0.union($1) }.origin == CGPoint(x: -120, y: -90))
        let columns = min(4, max(2, Int(ceil(sqrt(Double(count))))))
        #expect(Set(boxes.map(\.minX)).count == (action == .arrangeGrid ? columns : 1))
        for (i, box) in boxes.enumerated() {
          let padded = box.insetBy(dx: -27.99, dy: -27.99)
          #expect(!boxes.dropFirst(i + 1).contains { padded.intersects($0) })
        }
      }
    }
  }

  @Test func readingOrderBreaksCoincidentTiesByID() {
    let same = CGRect(x: 0, y: 0, width: 220, height: 170)
    let frames = ["z": same, "a": same, "c": same, "b": same]
    let grid = CanvasAlignment.arrangeGrid.align(frames)
    #expect(grid["a"] == .zero)
    #expect(grid["b"] == CGPoint(x: 248, y: 0))
    #expect(grid["c"] == CGPoint(x: 0, y: 198))
    #expect(grid["z"] == CGPoint(x: 248, y: 198))
  }
}

struct BoardSynthesisTests {
  @Test func localTemplatesExtractSharedPassagesAndOpenTasks() {
    let cards = [
      BoardSynthesisSource(cardID: "a", title: "Coast", kindLabel: "Note", excerpt: "Tide peaks at noon. Wind | Waves"),
      BoardSynthesisSource(cardID: "b", title: "Harbor", kindLabel: "Note", excerpt: "Tide peaks at noon. - [ ] Measure depth")
    ]
    let table = BoardSynthesisBuilder.offlineMarkdown(sources: cards, intent: .consensus, isChinese: false)
    #expect(table.contains("Tide peaks at noon — [[Coast]] [[Harbor]]"))
    #expect(table.contains("Wind \\| Waves"))
    let tasks = BoardSynthesisBuilder.offlineMarkdown(sources: cards, intent: .actions, isChinese: false)
    #expect(tasks.contains("- [ ] Measure depth [[Harbor]]"))
  }

  @Test func requestPolicyMatchesLanguageAcrossAdapters() throws {
    let profile = try ProviderProfile(address: "http://localhost:8001", model: "test")
    let profiles = try [profile, ProviderProfile(codexModel: "local"),
                        ProviderProfile(subscriptionAccount: "test", model: "test")]
    let sources = [BoardSynthesisSource(cardID: "a", title: "Field notes", kindLabel: "Note",
      excerpt: String(repeating: "🌱", count: 2000))]
    for profile in profiles {
      let packet = try BoardSynthesisBuilder.prepare(profile: profile, sources: sources, intent: .brief, isChinese: false)
      #expect(packet.materials.first?.text.contains("[[Field notes]]") == true)
      #expect(packet.materials.first?.text.filter { $0 == "🌱" }.count == 1600)
      let wire = try #require(JSONSerialization.jsonObject(with: packet.body) as? [String: Any])
      let system = wire["instructions"] as? String ?? (wire["messages"] as? [[String: String]])?.first?["content"]
      #expect(system == packet.systemPrompt)
      #expect(system?.contains("English") == true)
      #expect(system?.contains("Markdown") == true)
    }
  }
}
