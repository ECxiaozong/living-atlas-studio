import Foundation

extension LocalPluginRegistry {
  @discardableResult
  public static func installSampleWidgetPlugin(in directory: URL = defaultDirectory) throws -> LocalPlugin {
    let manifest = LocalPluginManifest(schemaVersion: 2, id: "sample-grid-widget", name: CoreL10n.Plugins.sampleWidgetName,
      version: "1.0.0", description: CoreL10n.Plugins.sampleWidgetDescription, args: nil, icon: "square.grid.3x3",
      keywords: "widget grid thumbnail 网格 缩略图", timeoutSeconds: nil,
      widget: .init(entry: "index.html"))
    return try installBundledSample(manifest, in: directory) { folder in
      for (name, source) in [("index.html", sampleHTML), ("app.js", sampleScript), ("style.css", sampleStyle)] {
        try Data(source.utf8).write(to: folder.appendingPathComponent(name))
      }
    }
  }

  private static var sampleHTML: String {
    """
    <!doctype html>
    <html lang="\(CoreL10n.language)">
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="stylesheet" href="./style.css">
    <script type="module" src="./app.js"></script>
    <title>\(CoreL10n.Plugins.sampleWidgetName)</title>
    <main>
      <h1>\(CoreL10n.Plugins.sampleWidgetName)</h1>
      <div id="grid" data-cell-label="\(CoreL10n.Boards.sampleWidgetCell)"></div>
      <button id="save" type="button" disabled>\(CoreL10n.Boards.sampleWidgetAction)</button>
    </main>
    </html>
    """
  }

  private static let sampleScript = #"""
    const protocol = 'atlas-widget-v1';
    const bridge = window.LivingAtlasWidget;
    const grid = document.querySelector('#grid');
    const save = document.querySelector('#save');
    const side = 6;
    const cells = Array(side * side).fill(false);
    let initialized = false;
    let waiting = false;

    function render() {
      buttons.forEach((button, i) => button.setAttribute('aria-pressed', String(cells[i])));
    }

    const buttons = cells.map((_, i) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.setAttribute('aria-label', grid.dataset.cellLabel + ' ' + (i + 1));
      button.addEventListener('click', () => {
        cells[i] = !cells[i];
        render();
      });
      grid.append(button);
      return button;
    });
    render();

    function decode(value) {
      if (typeof value !== 'string') return value;
      try { return JSON.parse(value); } catch { return null; }
    }

    function receive(message) {
      if (message?.protocol !== protocol) return;
      if (message.type === 'init' && !initialized) {
        initialized = true;
        const state = decode(message.file?.content) ?? decode(message.params?.grid);
        if (Array.isArray(state?.cells)) {
          cells.forEach((_, i) => { cells[i] = state.cells[i] === true; });
          render();
        }
        save.disabled = false;
      } else if (message.type === 'saved' && waiting) {
        waiting = false;
        save.disabled = false;
      }
    }

    bridge.onMessage(receive);
    window.addEventListener('message', event => {
      if (event.source === window) receive(event.data);
    });
    bridge.send({ protocol, type: 'ready' });

    save.addEventListener('click', () => {
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 384;
      const ctx = canvas.getContext('2d');
      ctx.fillStyle = '#f4ebda';
      ctx.fillRect(0, 0, 384, 384);
      cells.forEach((filled, i) => {
        ctx.fillStyle = filled ? '#3e5271' : '#ddd0b7';
        ctx.fillRect(15 + (i % side) * 60, 15 + Math.floor(i / side) * 60, 54, 54);
      });
      const content = JSON.stringify({ cells });
      waiting = save.disabled = true;
      bridge.send({ protocol, type: 'save', content, thumbnailDataUrl: canvas.toDataURL('image/png'), params: { grid: content } });
    });
    """#

  private static let sampleStyle = """
    :root { color-scheme: light; font: 16px system-ui; background: #f4ebda; color: #263249 }
    body { margin: 0; min-height: 100vh; display: grid; place-items: center }
    main { display: grid; gap: 18px; width: min(72vw, 410px); padding: 24px 0 }
    h1 { margin: 0; font-size: 1.4rem; font-weight: 600 }
    #grid { display: grid; grid-template-columns: repeat(6, 1fr); gap: 6px }
    button { cursor: pointer; font: inherit; border-radius: 5px }
    #grid button { aspect-ratio: 1; background: #ddd0b7; border: 1px solid #baa98a }
    #grid button[aria-pressed="true"] { background: #3e5271; border-color: #263249 }
    button:focus-visible { outline: 2px solid #936b29; outline-offset: 2px }
    #save { justify-self: end; border: 0; padding: 10px 16px; background: #3e5271; color: white }
    #save:disabled { opacity: .55; cursor: default }
    """
}
