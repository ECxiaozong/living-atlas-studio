import test from 'node:test';
import assert from 'node:assert/strict';

globalThis.window = {};
globalThis.location = { protocol: 'http:' };
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio test' }, configurable: true });

const { createLanShare, lanShareWords } = await import('../lan-share.js');
const { createPalette, paletteEntries, paletteWords } = await import('../palette.js');

class Element {
  children = [];
  attributes = new Map();
  listeners = new Map();
  open = false;
  value = '';
  textContent = '';

  constructor(tag) { this.tag = tag; }
  append(...children) { this.children.push(...children); }
  replaceChildren(...children) { this.children = children; }
  setAttribute(name, value) { this.attributes.set(name, value); }
  removeAttribute(name) { this.attributes.delete(name); }
  addEventListener(name, handler) { this.listeners.set(name, handler); }
  fire(name, options = {}) {
    return this.listeners.get(name)?.({
      target: this, preventDefault() {}, stopPropagation() {}, ...options,
    });
  }
  focus() { document.activeElement = this; }
  select() { this.selected = true; }
  showModal() { this.open = true; }
  close() { this.open = false; }
  all(tag) {
    return this.children.flatMap(child => [
      ...(child.tag === tag ? [child] : []), ...child.all(tag),
    ]);
  }
}

const share = {
  listen_address: '0.0.0.0:7788',
  url: 'http://192.168.1.20:7788/',
  svg: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 29 29"><path d="M4 4h7v1h-7z"/></svg>',
};

function setup(text, options = {}) {
  globalThis.document = new Element('document');
  document.createElement = tag => new Element(tag);
  Object.defineProperty(globalThis, 'navigator', { value: options.navigator ?? {}, configurable: true });
  const dialog = new Element('dialog');
  const open = createLanShare({
    text,
    openSheet: (title, body) => {
      const heading = new Element('h2');
      heading.textContent = title;
      dialog.replaceChildren(heading, body);
      dialog.showModal();
    },
    load: options.load ?? (async () => share),
    toggle: options.toggle,
  });
  const status = () => dialog.all('p').find(p => p.attributes.get('role') === 'status');
  return { dialog, open, status };
}

test('opens the phone dialog, renders the provided SVG in an image, and copies the URL', async () => {
  const text = lanShareWords.en;
  const copied = [];
  const { dialog, open, status } = setup(text, {
    navigator: { clipboard: { async writeText(url) { copied.push(url); } } },
  });
  await open();
  assert.equal(dialog.open, true);
  assert.equal(dialog.all('h2')[0].textContent, 'Open on Phone');
  const [qr] = dialog.all('img');
  assert.equal(qr.alt, text.qr);
  assert.match(qr.src, /^data:image\/svg\+xml;charset=utf-8,/);
  assert.equal(decodeURIComponent(qr.src.split(',')[1]), share.svg);
  assert.ok(dialog.all('p').some(node => node.textContent.includes('same Wi-Fi')));
  const [url] = dialog.all('input');
  assert.equal(url.value, share.url);
  assert.equal(url.readOnly, true);
  const [copy] = dialog.all('button');
  await copy.fire('click');
  assert.deepEqual(copied, [share.url]);
  assert.equal(copy.textContent, text.copy);
  assert.equal(status().textContent, text.copied);
});

test('plain HTTP uses selected text for clipboard fallback and keeps it selected on failure', async () => {
  const text = lanShareWords.zh;
  const { dialog, open, status } = setup(text);
  await open();
  const [url] = dialog.all('input');
  const [copy] = dialog.all('button');
  document.execCommand = command => {
    assert.equal(command, 'copy');
    assert.equal(document.activeElement, url);
    assert.equal(url.selected, true);
    return true;
  };
  await copy.fire('click');
  assert.equal(status().textContent, text.copied);
  document.execCommand = () => false;
  await copy.fire('click');
  assert.equal(status().textContent, text.copyFailed);
  assert.equal(url.selected, true);
});

test('desktop sharing starts only on request and can be stopped from the dialog', async () => {
  const text = lanShareWords.en;
  const toggles = [];
  const { dialog, open } = setup(text, {
    load: async () => null,
    toggle: async enabled => { toggles.push(enabled); return enabled ? share : null; },
  });
  await open();
  assert.deepEqual(toggles, []);
  assert.equal(dialog.all('img').length, 0);
  assert.ok(dialog.all('p').some(node => node.textContent === text.access));
  const [start] = dialog.all('button');
  assert.equal(start.textContent, text.start);
  await start.fire('click');
  assert.equal(dialog.all('img').length, 1);
  const stop = dialog.all('button').find(button => button.textContent === text.stop);
  await stop.fire('click');
  assert.deepEqual(toggles, [true, false]);
  assert.equal(dialog.all('img').length, 0);
});

for (const [lang, query, modifier] of [['zh', '扫码', 'metaKey'], ['en', 'phone', 'ctrlKey']]) {
  test(`the ${lang} keyboard palette finds the phone command and opens the QR dialog`, async () => {
    const text = lanShareWords[lang];
    const { dialog, open } = setup(text);
    const paletteDialog = new Element('dialog');
    const labels = paletteWords[lang];
    const palette = createPalette({
      dialog: paletteDialog, text: labels, labels,
      entries: () => paletteEntries({ titles: labels, commands: [
        { id: 'lan-share', title: text.title }, { id: 'theme', title: 'Warm Parchment' },
      ] }),
      request: async () => [],
      actions: { command: id => { assert.equal(id, 'lan-share'); return open(); } },
    });
    document.fire('keydown', { key: 'k', [modifier]: true });
    assert.equal(palette.isOpen, true);
    const [input] = paletteDialog.all('input');
    input.value = query;
    input.fire('input');
    assert.equal(paletteDialog.all('strong')[0].textContent, text.title);
    await document.fire('keydown', { key: 'Enter', target: input });
    assert.equal(palette.isOpen, false);
    assert.equal(dialog.open, true);
    assert.ok(dialog.all('img')[0].src.startsWith('data:image/svg+xml'));
  });
}

test('a failed LAN lookup offers retry and a loopback-only server shows the setup hint', async () => {
  const text = lanShareWords.en;
  let attempts = 0;
  const { dialog, open, status } = setup(text, {
    load: async () => {
      if (attempts++ === 0) throw new Error('offline');
      return { listen_address: '127.0.0.1:7788', url: null, svg: null };
    },
  });
  await open();
  assert.equal(status().textContent, text.failed);
  const [retry] = dialog.all('button');
  assert.equal(retry.textContent, text.retry);
  await retry.fire('click');
  assert.equal(status().textContent, text.unavailable);
  assert.equal(dialog.all('img').length, 0);
  assert.equal(dialog.all('button').length, 0);
});
