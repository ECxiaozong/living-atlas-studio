import AtlasCore
import SwiftUI

/// Teacher-only data stays outside the project, sync engine, shared preview and handouts.
struct StudentJournal {
  struct Entry: Codable {
    let date: Date
    let stop: String
    let placement: String?
    let text: String
  }
  let defaults: UserDefaults
  let workspace, canvas: String
  var telemetry: ClassroomTelemetry.Context? = nil
  private func key(_ id: String) -> String { "presenter.private.v1.\(workspace).\(canvas).\(id)" }
  func entries(_ stop: BoardTourStop) -> [Entry] {
    guard let data = defaults.data(forKey: key(stop.id)) else { return [] }
    return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
  }
  func record(_ text: String, at stop: BoardTourStop) throws {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return }
    let placement: String?
    if case .card(let id) = stop.targetKind { placement = id } else { placement = nil }
    let entry = Entry(date: .now, stop: stop.id, placement: placement, text: value)
    defaults.set(try JSONEncoder().encode(entries(stop) + [entry]), forKey: key(stop.id))
    telemetry?.record(.journal, .teleprompter)
  }
}

struct ObservationBar: View {
  @ObservedObject var controls: PresenterControls
  let journal: StudentJournal
  let stop: BoardTourStop
  let beginTyping, resume: () -> Void
  @ViewState private var showHistory = false
  @ViewState private var confirmation: UUID?

  private var draft: String {
    (controls.drafts[stop.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // Keep the drawer non-activating until the teacher requests a field editor.
  @ViewBuilder private var observation: some View {
    if controls.typing {
      ObservationField(text: Binding(get: { controls.drafts[stop.id] ?? "" },
        set: { controls.drafts[stop.id] = $0 }), submit: save, resume: resume)
    } else {
      let draft = controls.drafts[stop.id] ?? ""
      Button(action: beginTyping) {
        Text(draft.isEmpty ? AtlasL10n.Blackboard.observation : draft)
          .font(.system(size: 12.5)).foregroundStyle(.white.opacity(draft.isEmpty ? 0.6 : 0.94))
          .lineLimit(1).frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityIdentifier("presenter.observation")
    }
  }

  private func save() {
    guard !draft.isEmpty else { return }
    do {
      try journal.record(draft, at: stop)
      confirmation = UUID()
      controls.drafts[stop.id] = nil
      resume()
    } catch { NSSound.beep() }
  }

  var body: some View {
    HStack(spacing: 6) {
      observation
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        }
      Button(action: save) {
        Image(systemName: confirmation == nil ? "plus.circle.fill" : "checkmark.circle.fill")
          .font(.system(size: 13.5))
          .foregroundStyle(confirmation == nil ? Color.white.opacity(draft.isEmpty ? 0.38 : 0.82) : .mint)
          .frame(width: 26, height: 26)
          .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      }.buttonStyle(.plain).disabled(draft.isEmpty)
        .help(AtlasL10n.Lecture.save).accessibilityLabel(confirmation == nil ? AtlasL10n.Lecture.save : AtlasL10n.Classroom.savedNote)
        .task(id: confirmation) {
          guard confirmation != nil else { return }
          try? await Task.sleep(for: .milliseconds(1200))
          if !Task.isCancelled { confirmation = nil }
        }
      Button { showHistory.toggle() } label: {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 12.5))
          .foregroundStyle(Color.white.opacity(0.75))
          .frame(width: 26, height: 26)
          .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      }
      .buttonStyle(.plain)
      .help(AtlasL10n.Blackboard.observation)
      .accessibilityLabel(AtlasL10n.Blackboard.observation)
      .popover(isPresented: $showHistory) {
        let entries = journal.entries(stop)
        VStack(alignment: .leading, spacing: 10) {
          Text(AtlasL10n.Blackboard.observation).font(.headline)
          Divider()
          if entries.isEmpty {
            Text(AtlasL10n.Blackboard.noObservations).foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            ScrollView {
              ForEach(entries, id: \.date) { item in
                Text(item.date.formatted() + " · " + item.text).frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
        }.padding().frame(width: 310, height: 170)
          .background(PrivateHistory())
      }
    }
  }
}

/// Give only the one editable field keyboard focus, before AppKit installs its field editor.
struct ObservationField: NSViewRepresentable {
  @Binding var text: String
  let submit, resume: () -> Void
  final class Field: NSTextField, NSTextFieldDelegate {
    var owner: ObservationField?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.makeFirstResponder(self)
    }
    func controlTextDidChange(_ obj: Notification) { owner?.text = stringValue }
    func controlTextDidEndEditing(_ obj: Notification) {
      if obj.userInfo?["NSTextMovement"] as? Int == NSTextMovement.return.rawValue {
        owner?.text = stringValue
        owner?.submit()
        stringValue = owner?.text ?? ""
      }
      owner?.resume()
    }
  }
  func makeNSView(context: Context) -> Field {
    let field = Field()
    field.delegate = field
    field.usesSingleLineMode = true
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.textColor = NSColor(calibratedWhite: 0.94, alpha: 1)
    field.font = .systemFont(ofSize: 12.5)
    field.placeholderAttributedString = NSAttributedString(
      string: AtlasL10n.Blackboard.observation,
      attributes: [.foregroundColor: NSColor(calibratedWhite: 0.60, alpha: 1), .font: NSFont.systemFont(ofSize: 12.5)]
    )
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }
  func updateNSView(_ field: Field, context: Context) {
    field.owner = self
    if field.stringValue != text { field.stringValue = text }
  }
}

private struct PrivateHistory: NSViewRepresentable {
  final class Shield: NSView {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.sharingType = .none }
  }
  func makeNSView(context: Context) -> Shield { Shield() }
  func updateNSView(_ view: Shield, context: Context) {}
}
