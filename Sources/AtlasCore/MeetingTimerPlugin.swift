import Foundation

extension LocalPluginRegistry {
  @discardableResult
  public static func installMeetingTimer(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let copy = CoreL10n.Plugins.self
    let manifest = LocalPluginManifest(schemaVersion: 2, id: "atlas-meeting-timer", name: copy.timerName,
      version: "1.0.0", description: copy.timerSummary, args: nil, icon: "timer", keywords: nil, timeoutSeconds: nil,
      widget: .init(entry: "index.html", actionLabel: copy.timerName, inline: .init(supported: true),
        sidebar: .init(supported: true, label: copy.timerShort, icon: "timer", keepAlive: true)))
    return try installBundledSample(manifest, in: directory) { folder in
      for name in ["timer.js", "timer.css"] {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "MeetingTimer") else {
          throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
      }
      let html = """
        <!doctype html><html lang="\(CoreL10n.language)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(copy.timerName)</title><link rel="stylesheet" href="timer.css">
        <script src="timer.js" defer></script></head><body><main>
        <label>\(copy.timerTopic)<input id="topic" maxlength="120" value="\(copy.timerDefaultTopic)"></label>
        <section><output id="clock" role="timer">05:00</output>
        <label>\(copy.timerMinutes)<input type="number" id="minutes" min="1" max="180" value="5"></label></section>
        <div class="actions"><button id="toggle" data-start="\(copy.timerStart)" data-pause="\(copy.timerPause)">\(copy.timerStart)</button>
        <button id="reset">\(copy.timerReset)</button></div>
        <label>\(copy.timerScore)<select id="score">
        <option>1</option><option>2</option><option selected>3</option><option>4</option><option>5</option></select></label>
        <label>\(copy.timerConclusion)<textarea id="note" maxlength="600" rows="2"></textarea></label>
        <button id="record" disabled>\(copy.timerRecord)</button>
        <small id="status" role="status" data-unbound="\(copy.timerUnbound)" data-sent="\(copy.timerRecorded)"
          data-failed="\(copy.timerRecordFailed)"></small></main></body></html>
        """
      try Data(html.utf8).write(to: folder.appendingPathComponent("index.html"))
    }
  }
}
