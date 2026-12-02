import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

class Node extends EventTarget {
  constructor(tag) {
    super();
    this.tag = tag;
    this.children = [];
    this.style = { setProperty() {} };
    this.classList = { add() {}, remove() {} };
    this.paused = true;
    this.clientWidth = 400;
    this.clientHeight = 300;
  }
  append(...children) {
    for (const child of children) {
      if (child instanceof Node) child.parent = this;
      this.children.push(child);
    }
  }
  remove() { if (this.parent) this.parent.children = this.parent.children.filter(x => x !== this); }
  getBoundingClientRect() { return { left: 10, top: 20 }; }
  querySelector(tag) {
    for (const child of this.children.filter(value => value instanceof Node)) {
      if (child.tag === tag) return child;
      const match = child.querySelector(tag);
      if (match) return match;
    }
  }
  closest(selector) { return selector.split(', ').includes(this.tag) ? this : this.parent?.closest(selector); }
  setAttribute(name, value) { this[name] = value; }
  removeAttribute(name) { delete this[name]; }
  hasPointerCapture() { return false; }
  setPointerCapture() {}
  showModal() { this.open = true; }
  close() { this.open = false; this.dispatchEvent(new Event('close')); }
  load() { this.loaded = true; }
  async play() { this.paused = false; this.dispatchEvent(new Event('play')); }
  pause() { this.paused = true; this.dispatchEvent(new Event('pause')); }
}

globalThis.window = new Node('window');
globalThis.location = { protocol: 'http:' };
globalThis.document = { documentElement: { lang: 'en' }, body: new Node('body'), createElement: tag => new Node(tag) };
globalThis.matchMedia = () => ({ matches: true });
globalThis.cancelAnimationFrame = () => {};
globalThis.requestAnimationFrame = () => 1;

const { parseMediaBlock, closeTheater, theaterOpen } = await import('../media-cards.js');
const { markdown } = await import('../markdown.js');
const { cameraController } = await import('../canvas.js');
const { backLayer } = await import('../logic.js');
const block = (kind, fields) => markdown(['```atlas-media', 'kind: ' + kind, ...fields, '```'].join('\n'), 'Unavailable');

test('media blocks resolve native and Studio fields, aliases, desktop files and escaped text', () => {
  const sha = 'a'.repeat(64);
  const parsed = parseMediaBlock(['kind: video', 'file: assets/clip.mp4', 'poster: ' + sha,
    'duration: 65.0', 'title: A: B', 'caption: <i>Clip</i>']);
  assert.equal(parsed.src, '/api/assets/assets%2Fclip.mp4');
  assert.equal(parsed.poster, '/api/assets/' + sha);
  assert.equal(parsed.title, 'A: B');
  const video = block('video', ['src: assets/clip.mp4', 'poster: assets/cover.png', 'duration: 65']);
  assert.equal(video.querySelector('img').src, '/api/assets/assets%2Fcover.png');
  assert.equal(video.querySelector('button').children.at(-1).textContent, '1:05');
  const bookmark = block('web', ['url: https://example.org/a?q=x:y', 'caption: <script>text</script>']);
  assert.equal(bookmark.children[0].children[1].textContent, 'WEB');
  const link = bookmark.querySelector('a');
  assert.equal(link.href, 'https://example.org/a?q=x:y');
  assert.equal(link.rel, 'noreferrer noopener');
  assert.equal(link.target, '_blank');
  assert.equal(bookmark.children[0].children.at(-1).textContent, '<script>text</script>');
  assert.equal(bookmark.querySelector('script'), undefined);
  const file = block('file', ['src: assets/guide.pdf']);
  assert.equal(file.querySelector('a').download, 'guide.pdf');
  assert.equal(file.children[0].children[1].textContent, '.PDF');
  const desktop = block('file', ['file: /desktop/guide.pdf']);
  assert.equal(desktop.querySelector('a'), undefined);
  assert.equal(desktop.children[0].children.at(-1).textContent, 'Desktop file');
  assert.equal(markdown('![Music](other/song.mp3)', '', { 'other/song.mp3': sha }).querySelector('audio').src,
    '/api/assets/' + sha);
  assert.equal(markdown('![Film](assets/clip.mp4)', '').querySelector('button')['aria-haspopup'], 'dialog');
  assert.equal(markdown('![Film](https://example.org/clip.mp4)', '').querySelector('button'), undefined);
  assert.equal(markdown('```text\nkind: audio\n```', '').querySelector('code').textContent, 'kind: audio');
});

test('invalid media sources stay inert and rejected posters never reach an image', () => {
  for (const kind of ['video', 'audio', 'web', 'file']) {
    for (const src of ['javascript:alert(1)', 'data:text/html,hello', '//example.org/video', 'assets/../escape', 'java\tscript:test']) {
      assert.equal(parseMediaBlock(['kind: ' + kind, 'src: ' + src]), null);
      const rendered = block(kind, ['src: ' + src]);
      assert.equal(rendered.children[0].textContent, 'Media source unavailable');
    }
  }
  assert.equal(parseMediaBlock(['kind: web', 'file: a', 'src: https://example.org']), null);
  assert.equal(parseMediaBlock(['kind: file', 'src: http://example.org/a.pdf']), null);
  assert.equal(block('video', ['src: clip.mp4', 'poster: data:image/svg+xml,bad']).querySelector('img'), undefined);
});

test('native audio controls and card buttons share a single active player', async () => {
  const first = block('audio', ['src: a.mp3', 'title: Field recording', 'duration: 17']);
  assert.equal(first.children[0].children[1].textContent, 'AUDIO');
  assert.equal(first.children[0].children.at(-1).textContent, 'a.mp3 · 0:17');
  const second = block('audio', ['src: assets/b.mp3']);
  const a = first.querySelector('audio'), b = second.querySelector('audio');
  assert.equal(a.preload, 'none');
  assert.equal(a.controls, true);
  first.querySelector('button').dispatchEvent(new Event('click'));
  assert.equal(a.paused, false);
  await b.play();
  assert.equal(a.paused, true);
  assert.equal(first.querySelector('button').textContent, 'Play');
  second.querySelector('button').dispatchEvent(new Event('click'));
  assert.equal(b.paused, true);
});

test('theater takes Android Back before the reader and releases the decoder on every exit', () => {
  const play = block('video', ['src: assets/clip.mp4']).querySelector('button');
  for (const exit of ['back', 'cancel', 'button', 'native']) {
    play.dispatchEvent(new Event('click'));
    assert.ok(theaterOpen());
    const dialog = document.body.querySelector('dialog'), video = dialog.querySelector('video');
    assert.equal(dialog.querySelector('button')['aria-label'], 'Close');
    assert.ok(video.controls && video.playsInline);
    assert.equal(video.preload, 'metadata');
    if (exit === 'back') {
      const layer = backLayer({ theater: theaterOpen(), sheet: true, page: 'board' });
      assert.equal(layer, 'theater');
      closeTheater();
    } else if (exit === 'native') dialog.close();
    else if (exit === 'cancel') dialog.dispatchEvent(new Event('cancel', { cancelable: true }));
    else dialog.querySelector('button').dispatchEvent(new Event('click'));
    assert.equal(theaterOpen(), false);
    assert.equal(video.src, undefined);
    assert.ok(video.loaded && video.paused);
    assert.equal(document.body.querySelector('dialog'), undefined);
  }
});

function canvas() {
  globalThis.window = new Node('window');
  const view = new Node('div');
  const world = new Node('div');
  let mode = '';
  const stickies = [];
  const camera = cameraController(view, world, () => {}, { mode: () => mode, ink: () => 'ink' }, {
    enabled: () => true, sticky: point => stickies.push(point),
    fit: () => camera.fit([{ x: -100, y: 60, width: 1000, height: 600 }], true),
  });
  const pointer = (type, time, x = 100, y = 110, id = 1) => {
    const event = new Event(type);
    Object.defineProperty(event, 'timeStamp', { value: time });
    Object.assign(event, { pointerType: 'touch', pointerId: id, clientX: x, clientY: y, button: 0 });
    (type === 'pointerup' || type === 'pointercancel' ? window : view).dispatchEvent(event);
  };
  const tap = (time, x, y) => { pointer('pointerdown', time, x, y); pointer('pointerup', time + 20, x, y); };
  return { camera, view, pointer, tap, stickies, setMode: value => { mode = value; } };
}

test('empty canvas double-tap fits the board, centers actual size on the tap, then fits again', () => {
  const { camera, tap } = canvas();
  tap(0); tap(400);
  tap(500, 160, 110);
  assert.equal(camera.get().zoom, .85);
  tap(610, 161, 111);
  const fit = camera.get();
  assert.equal(fit.zoom, .33);
  tap(1000); tap(1160);
  assert.deepEqual(camera.get(), { zoom: 1, x: 200 - (90 - fit.x) / fit.zoom, y: 150 - (90 - fit.y) / fit.zoom });
  tap(1500); tap(1640);
  assert.deepEqual(camera.get(), fit);
});

test('a stationary single touch places a sticky at the original world point and motion or pinch cancels', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { camera, view, pointer, stickies, setMode } = canvas();
  camera.set({ x: -20, y: 30, zoom: 2 });
  pointer('pointerdown', 0);
  pointer('pointermove', 50, 105, 111);
  t.mock.timers.tick(519);
  assert.deepEqual(stickies, []);
  t.mock.timers.tick(1);
  assert.deepEqual(stickies, [{ x: 55, y: 30 }]);
  assert.equal(view.children.at(-1).className, 'sticky-pulse');
  pointer('pointerup', 600);
  pointer('pointerdown', 700); pointer('pointermove', 720, 110, 110);
  t.mock.timers.tick(600); pointer('pointerup', 1300);
  pointer('pointerdown', 1400); pointer('pointerdown', 1410, 140, 120, 2);
  t.mock.timers.tick(600); pointer('pointerup', 2100, 140, 120, 2); pointer('pointerup', 2110);
  pointer('pointerdown', 2200); pointer('pointercancel', 2300);
  pointer('pointerdown', 2400); setMode('pen');
  t.mock.timers.tick(600); pointer('pointerup', 3000);
  assert.equal(stickies.length, 1);
});

test('packaging stages every runtime module and preserves font and license bytes', async () => {
  const web = new URL('../', import.meta.url);
  execFileSync(process.execPath, [fileURLToPath(new URL('../scripts/stage-web.mjs', web))]);
  const modules = (await readdir(web)).filter(name => name.endsWith('.js'));
  assert.ok(modules.includes('reader-toc.js'));
  const files = ['index.html', 'studio.css', ...modules,
    'fonts/Excalifont-Regular.ttf', 'fonts/Excalifont-OFL.txt', 'fonts/FiraCode-Regular.ttf', 'fonts/FiraCode-OFL.txt'];
  for (const name of files) assert.deepEqual(await readFile(new URL('dist/' + name, web)), await readFile(new URL(name, web)));
  const config = JSON.parse(await readFile(new URL('../src-tauri/tauri.conf.json', web), 'utf8'));
  assert.match(config.app.security.csp, /font-src 'self';/);
});

test('camera hover follows the active ink in both appearances', async () => {
  const css = await readFile(new URL('../studio.css', import.meta.url), 'utf8');
  assert.doesNotMatch(css, /#eee5d3\b/i);
  assert.match(css, /\.camera-controls \.button:hover\s*\{\s*background:\s*color-mix\(in srgb, var\(--ink\) 7%, transparent\)/);
});

test('the native edit command receives the open editor revision and unmodified Markdown', async () => {
  const calls = [];
  window.__TAURI__ = { core: { invoke: async (command, args) => {
    calls.push([command, JSON.parse(args.body)]);
    return { status: 200, body: '{}' };
  } } };
  try {
    const { request } = await import('../transport.js?native-content');
    const body = { id: 'note', title: 'Draft', body_markdown: '**One**\n\nTwo', expected_revision: 4 };
    await request('/api/cards/content', body);
    assert.deepEqual(calls, [['atlas_update_card_content', body]]);
  } finally { delete window.__TAURI__; }
});
