import Foundation

public enum LectureStudioPlugin {
  public static let pluginID = "atlas-lecture-studio"
}

extension LocalPluginRegistry {
  public static func isLectureStudioEnabled(in directory: URL = defaultDirectory, defaults: UserDefaults = .standard) -> Bool {
    isPluginEnabled(LectureStudioPlugin.pluginID, in: directory, defaults: defaults)
  }

  @discardableResult
  public static func installLectureStudio(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let copy = CoreL10n.Lecture.self
    let manifest = LocalPluginManifest(schemaVersion: 2, id: LectureStudioPlugin.pluginID, name: copy.studioName,
      version: "1.0.0", description: copy.studioSummary, args: nil, icon: "graduationcap",
      keywords: "lecture classroom blackboard teaching prompter 授课 黑板 网课 提词器 课堂", timeoutSeconds: nil,
      widget: .init(entry: "index.html", actionLabel: copy.studioName, inline: .init(supported: true),
        sidebar: .init(supported: true, label: copy.studioName, icon: "graduationcap", keepAlive: true)))
    return try installBundledSample(manifest, in: directory) { folder in
      for (resource, name) in [("LectureStudio", "lecture.js"), ("MeetingTimer", "timer.css")] {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: resource) else {
          throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
      }
      let segments = [copy.predict, copy.explain, copy.practice, copy.recap]
      let checklist = segments.map { "<label><input type=\"checkbox\"><span>\($0)</span></label>" }.joined()
      let html = """
        <!doctype html><html lang="\(CoreL10n.language)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(copy.studioName)</title><link rel="stylesheet" href="timer.css">
        <style>fieldset {border:1px solid var(--brass);border-radius:9px;min-width:0}
        fieldset label {display:flex;align-items:center;padding:4px}
        input:checked + span {text-decoration:line-through}input {accent-color:var(--accent)}</style>
        <script src="lecture.js" defer></script></head><body><main>
        <label>\(copy.segment)<select id="segment">\(segments.map { "<option>\($0)</option>" }.joined())</select></label>
        <section><output id="clock" role="timer"></output>
        <label>\(CoreL10n.Plugins.timerMinutes)<input type="number" id="minutes" min="1" max="180" value="5"></label></section>
        <div class="actions"><button id="toggle" data-start="\(CoreL10n.Plugins.timerStart)"
          data-pause="\(CoreL10n.Plugins.timerPause)"></button><button id="reset">\(CoreL10n.Plugins.timerReset)</button></div>
        <fieldset><legend>\(copy.pacing)</legend>\(checklist)</fieldset>
        <label>\(copy.quickNote)<textarea id="note" maxlength="600" rows="2"></textarea></label>
        <button id="record" disabled>\(copy.mark)</button>
        <small id="status" role="status" data-unbound="\(copy.unbound)" data-sent="\(copy.saved)"
          data-failed="\(copy.failed)"></small></main></body></html>
        """
      try Data(html.utf8).write(to: folder.appendingPathComponent("index.html"))
    }
  }
}
