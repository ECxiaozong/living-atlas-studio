import AppKit
import AtlasCore
import SwiftUI

private typealias C = AtlasL10n.Classroom

struct EndOfClassSummary: Identifiable, Sendable {
  let lesson: ClassroomLessonSession
  let preparedCount, strokeCount: Int
  let taught, untaught: Int
  let hasWork: Bool
  let observationStop: BoardTourStop
  var id: String { lesson.id }
  var duration: Int { max(0, Int(lesson.endedAt.timeIntervalSince(lesson.startedAt))) }
  var notes: HandoutExportOptions {
    .init(mode: .classroomNotes, includeReferences: false, includeDiagrams: true,
          includeInk: true, order: .taught, sessionID: id)
  }

  init(lesson: ClassroomLessonSession, ownership: BlackboardProblemOwnership,
       marks: [CanvasSketchElement], stop: BoardTourStop?, now: Date = .now) {
    var frozen = lesson
    frozen.advance(to: nil, at: now)
    self.lesson = frozen
    let prepared = Set(ownership.units.filter { $0.primary != nil }.map(\.problemID))
    let currentMarks = marks.filter { $0.sessionID == lesson.id && !$0.isClassroomTap && $0.isPreparationGuide != true }
    let covered = Set(frozen.taughtProblemIDs).union(currentMarks.compactMap(\.problemGroupID))
    preparedCount = prepared.count
    // A diagram may contain many marks. Count it once, as in the visit log.
    let drawn = currentMarks.filter { $0.diagramID == nil }.count + Set(currentMarks.compactMap(\.diagramID)).count
    strokeCount = max(drawn, frozen.visits.reduce(0) { $0 + $1.strokeCount + $1.diagramCount })
    taught = covered.intersection(prepared).count
    untaught = prepared.subtracting(covered).count
    hasWork = taught > 0 || frozen.visits.contains { $0.strokeCount > 0 || $0.diagramCount > 0 }
      || !currentMarks.isEmpty
    observationStop = stop ?? BoardTourStop(id: "lesson." + lesson.id, title: C.recap, targetKind: .init(viewport: .zero))
  }

  func estimate(in store: AtlasStore) throws -> Int {
    try store.previewHandout(options: notes, currentLesson: lesson).pageCount
  }

  func export(in store: AtlasStore) throws -> HandoutExportResult {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HHmmss"
    let stem = C.notesFilename + " " + formatter.string(from: lesson.endedAt)
    var index = 1
    while true {
      let suffix = index == 1 ? "" : " (\(index))"
      let url = store.directory.appendingPathComponent(stem + suffix + ".pdf")
      if !FileManager.default.fileExists(atPath: url.path) {
        do {
          return try store.exportHandout(to: url, options: notes, overwrite: false, currentLesson: lesson)
        } catch CocoaError.fileWriteFileExists {
          // Another export won the race for this name.
        }
      }
      index += 1
    }
  }

  func record(_ text: String, in journal: StudentJournal) throws {
    try journal.record(text, at: observationStop)
  }
}

struct EndOfClassSheet: View {
  let summary: EndOfClassSummary
  let store: AtlasStore
  let journal: StudentJournal
  let exported, finish: () -> Void
  var onResumeClass: (() -> Void)? = nil
  @ViewState private var estimate: Int?
  @ViewState private var delivery: HandoutExportResult?
  @ViewState private var observation = ""
  @ViewState private var saved = false
  @ViewState private var busy = false
  @ViewState private var message: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .firstTextBaseline) {
        Text(C.recap).font(AtlasTypeface.reading.font(26).weight(.semibold))
        Spacer()
        Label(C.clock(summary.duration / 60, summary.duration % 60), systemImage: "clock")
          .monospacedDigit().foregroundStyle(AtlasPalette.umber).help(C.duration)
      }
      PaperRule()
      HStack(spacing: 14) {
        if summary.preparedCount == 0 {
          Text(C.freehandCount(summary.strokeCount)).font(.callout.weight(.semibold))
            .foregroundStyle(AtlasPalette.sage).padding(.horizontal, 10).padding(.vertical, 5)
            .background(AtlasPalette.sage.opacity(0.11), in: Capsule())
        } else {
          Text(C.coveredCount(summary.taught)).font(.headline).foregroundStyle(AtlasPalette.sage)
          Text(C.remainingCount(summary.untaught)).foregroundStyle(AtlasPalette.umber)
        }
        Spacer()
        Text(C.estimatedPages).font(.callout)
        Text(estimate.map(String.init) ?? "–").font(.headline.monospacedDigit())
      }
      if let delivery { fileChip(delivery) }
      else {
        Button { export(advanced: false) } label: {
          Label(C.exportNotes, systemImage: "arrow.down.doc").frame(maxWidth: .infinity, minHeight: 24)
        }.buttonStyle(PaperButton(primary: true)).disabled(busy)
          .accessibilityIdentifier("blackboard.exportNotes")
      }
      HStack {
        if busy { ProgressView().controlSize(.small) }
        if let delivery {
          Button(C.showFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: delivery.output)]) }
            .buttonStyle(AtlasChipButtonStyle())
        }
        Spacer()
        Button(C.advancedExport) { export(advanced: true) }.buttonStyle(AtlasChipButtonStyle()).disabled(busy)
      }
      PaperRule()
      TextField(C.journalHint, text: $observation)
        .textFieldStyle(.plain).padding(.horizontal, 10).padding(.vertical, 8)
        .modifier(AtlasInputWell()).onSubmit { saveNote() }
        .accessibilityIdentifier("blackboard.summary.observation")
      if let message { Text(message).font(.callout).foregroundStyle(AtlasPalette.terracotta) }
      HStack {
        if let onResumeClass {
          Button(C.continueClass, action: onResumeClass)
            .buttonStyle(PaperButton()).keyboardShortcut(.cancelAction).disabled(busy)
            .accessibilityIdentifier("blackboard.continueClass")
        }
        if saved { Label(C.savedNote, systemImage: "checkmark").font(.callout).foregroundStyle(AtlasPalette.sage) }
        Spacer()
        Button(C.finishNow) { saveNote(ending: true) }.buttonStyle(PaperButton()).disabled(busy)
          .accessibilityIdentifier("blackboard.finishClass")
      }
    }
    .padding(26).frame(width: 510).foregroundStyle(AtlasPalette.ink).background(AtlasPalette.paper)
    .task {
      do { estimate = try await Task.detached { [store, summary] in try summary.estimate(in: store) }.value }
      catch { message = error.localizedDescription }
    }
  }

  private func fileChip(_ result: HandoutExportResult) -> some View {
    let url = URL(fileURLWithPath: result.output)
    let card = RoundedRectangle(cornerRadius: 11, style: .continuous)
    return Button {
      NSWorkspace.shared.open(url)
    } label: {
      HStack(spacing: 10) {
        Image(systemName: "doc.richtext.fill").font(.title2).foregroundStyle(AtlasPalette.terracotta)
        Text(url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        Text(C.pages(result.pageCount)).monospacedDigit().foregroundStyle(AtlasPalette.umber)
        Image(systemName: "arrow.up.right").font(.caption)
      }.padding(13).background(AtlasPalette.gold.opacity(0.13), in: card)
        .overlay(card.strokeBorder(AtlasPalette.gold.opacity(0.4), lineWidth: 1))
        .contentShape(card)
    }.buttonStyle(.plain).help(C.dragFile)
      .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
  }

  private func export(advanced: Bool) {
    let destination: (URL, HandoutExportOptions)?
    if advanced {
      destination = ClassroomPanels.destination(.pdf, store: store, mode: .classroomNotes, lesson: summary.lesson)
      guard destination != nil else { return }
    } else { destination = nil }
    busy = true
    message = nil
    Task {
      defer { busy = false }
      do {
        delivery = try await Task.detached(priority: .userInitiated) { [store, summary] in
          if let (url, options) = destination {
            return try store.exportHandout(to: url, options: options, overwrite: true, currentLesson: summary.lesson)
          }
          return try summary.export(in: store)
        }.value
        exported()
      } catch { message = error.localizedDescription }
    }
  }

  private func saveNote(ending: Bool = false) {
    do {
      if !observation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        try summary.record(observation, in: journal)
        observation = ""
        saved = true
      }
      if ending { finish() }
    } catch { message = error.localizedDescription }
  }
}
