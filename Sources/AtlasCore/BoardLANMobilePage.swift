import Foundation

extension BoardLANBridge {
  /// The exported board has its own scripts and CSP. An opaque-origin frame keeps those
  /// scripts interactive without granting board content access to the pairing credential.
  public static func renderMobilePage(htmlBoard: String, token: String, title: String) -> String {
    func escape(_ value: String) -> String {
      value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    typealias L = CoreL10n.LAN
    let options = QuickNoteInput.tags.map { "<option value=\"\(escape($0.name))\">\(escape($0.displayName))</option>" }.joined()
    return """
    <!doctype html><html lang="\(CoreL10n.language)"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src 'self' about:; connect-src 'self'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'self'; form-action 'none'">
    <base href="/"><title>\(escape(title))</title>
    <style>
    :root {
      color-scheme: light;
      --paper: #F7F3E8; --obsidian: #252C31; --brass: #B5966A;
      --surface: var(--paper); --ink: var(--obsidian); --well: #fffdf8; --line: #beaa90;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        color-scheme: dark;
        --surface: var(--obsidian); --ink: var(--paper); --well: #30383d; --line: #786e60;
      }
    }
    * { box-sizing: border-box }
    body { margin: 0; color: var(--ink); background: var(--surface); font: 16px system-ui, sans-serif }
    iframe { display: block; width: 100%; height: 100vh; height: 100dvh; border: 0 }
    #tools {
      position: fixed; right: max(12px, env(safe-area-inset-right));
      bottom: calc(12px + env(safe-area-inset-bottom)); display: flex; gap: 8px;
    }
    button, input, textarea, select {
      font: inherit; color: var(--ink); background: var(--well); border: 1px solid var(--line);
      border-radius: 8px; padding: 9px 12px;
    }
    button { min-height: 44px; cursor: pointer }
    button.primary { background: var(--ink); color: var(--surface); border-color: var(--brass) }
    #tools button { border-radius: 24px; box-shadow: 0 3px 10px #252c3129 }
    :is(button, input, textarea, select):focus-visible {
      outline: 2px solid var(--ink); outline-offset: 2px; box-shadow: 0 0 0 2px var(--brass);
    }
    dialog {
      position: fixed; inset: auto 0 0; margin: 0 auto; width: min(100%, 28rem);
      max-width: 100%; max-height: 90vh; max-height: 90dvh; overflow: auto;
      color: var(--ink); background: var(--surface); border: 1px solid var(--brass);
      border-bottom: 0; border-radius: 16px 16px 0 0;
      padding: 18px max(18px, env(safe-area-inset-right)) calc(16px + env(safe-area-inset-bottom)) max(18px, env(safe-area-inset-left));
    }
    dialog::backdrop { background: #252c3170 }
    @media (prefers-reduced-motion: no-preference) {
      dialog[open] { animation: rise 180ms ease-out }
      @keyframes rise { from { transform: translateY(100%) } to { transform: translateY(0) } }
    }
    form, label { display: grid; gap: 5px }
    form { gap: 12px }
    #heading { font: 600 1.2rem Georgia, serif }
    label { font-size: .875rem }
    input, textarea, select { min-width: 0; font-size: 1rem }
    textarea { resize: vertical }
    form footer { display: flex; justify-content: end; gap: 8px }
    #feedback:empty, #error:empty { display: none }
    #feedback {
      position: fixed; bottom: calc(68px + env(safe-area-inset-bottom)); right: max(12px, env(safe-area-inset-right));
      max-width: 90vw; background: var(--ink); color: var(--surface); border-radius: 8px; padding: 7px 12px;
    }
    </style></head><body>
    <iframe id="board" title="\(escape(title))" sandbox="allow-scripts" referrerpolicy="no-referrer" srcdoc="\(escape(htmlBoard))"></iframe>
    <div id="tools"><button id="refresh">\(escape(L.refresh))</button><button class="primary" id="capture">\(escape(L.capture))</button></div>
    <div id="feedback" role="status"></div>
    <dialog id="drawer" aria-labelledby="heading"><form id="note">
    <strong id="heading">\(escape(L.capture))</strong>
    <label>\(escape(L.title))<input name="title" maxlength="200"></label>
    <label>\(escape(L.body))<textarea name="body" rows="4" maxlength="8000"></textarea></label>
    <label>\(escape(L.review))<select name="tag"><option value="">\(escape(L.none))</option>\(options)</select></label>
    <span role="status" id="error"></span><footer><button type="button" id="cancel">\(escape(L.cancel))</button>
    <button class="primary" id="save" type="submit">\(escape(L.save))</button></footer></form></dialog>
    <script id="bridge" data-token="\(escape(token))" data-empty="\(escape(L.empty))" data-saved="\(escape(L.saved))"
      data-refresh-error="\(escape(L.refreshFailed))" data-save-error="\(escape(L.saveFailed))">
    (() => {
      const byId = id => document.getElementById(id);
      const config = document.currentScript.dataset, drawer = byId('drawer'), form = byId('note');
      const headers = {'X-Atlas-Token': config.token};
      const feedback = byId('feedback'), error = byId('error');
      async function refresh() {
        byId('refresh').disabled = true;
        try {
          const response = await fetch('/api/snapshot', {headers});
          if (!response.ok) throw Error();
          byId('board').srcdoc = (await response.json()).html;
        } catch { feedback.textContent = config.refreshError; }
        finally { byId('refresh').disabled = false; }
      }
      byId('refresh').onclick = () => { feedback.textContent = ''; refresh(); };
      byId('capture').onclick = () => { feedback.textContent = ''; error.textContent = ''; drawer.showModal(); };
      byId('cancel').onclick = () => drawer.close();
      form.onsubmit = async event => {
        event.preventDefault();
        const note = Object.fromEntries(new FormData(form));
        if (!note.title.trim() && !note.body.trim()) { error.textContent = config.empty; return; }
        if (byId('save').disabled) return;
        byId('save').disabled = true;
        try {
          const response = await fetch('/api/quick-note', {method:'POST', headers:{...headers,'Content-Type':'application/json'}, body:JSON.stringify(note)});
          if (!response.ok) throw Error();
          form.reset(); drawer.close(); feedback.textContent = config.saved; await refresh();
        } catch { error.textContent = config.saveError; }
        finally { byId('save').disabled = false; }
      };
    })();
    </script></body></html>
    """
  }
}
