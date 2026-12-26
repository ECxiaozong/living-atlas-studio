import AtlasCore
import Foundation

enum StarterWorksheet {
  private typealias C = AtlasL10n.Classroom

  @discardableResult
  static func load(into store: AtlasStore) throws -> BoardTourRoute {
    guard try store.atlasMap().entries.isEmpty, try store.boardTourRoute()?.stops.isEmpty != false else {
      throw AtlasStoreError.invalid(C.sampleNeedsEmptyBoard)
    }
    if try !store.blackboardSettings().enabled { try store.setBlackboardSettings(.init(true)) }
    let problems = [
      (C.quadraticTitle, C.quadraticPrompt, C.quadraticNotes, C.quadraticAnswer),
      (C.triangleTitle, C.trianglePrompt, C.triangleNotes, C.triangleAnswer),
      (C.tangentTitle, C.tangentPrompt, C.tangentNotes, C.tangentAnswer)
    ]
    var stops = [BoardTourStop]()
    var y: CGFloat = 0
    for (title, prompt, notes, answer) in problems {
      let entry = try store.addBoardNote(at: CGPoint(x: 0, y: y), body: prompt, exact: true)
      try store.resizeMapEntry(entry, width: 660, height: 180)
      try store.editBoardCard(entry, title: title, body: prompt)
      try store.restyleLectureText(entry, ink: BlackboardSettings.inks[0])
      var stop = BoardTourStop(title: title, speakerNote: notes, targetKind: .card(id: entry.id), curtain: true)
      stop.fixedZoom = 1
      stop.curtainSummary = answer
      stops.append(stop)
      y += 180 + 1600
    }
    let route = BoardTourRoute(stops: stops)
    try store.saveBoardTourRoute(route)
    return route
  }
}
