import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { offlineShare, shareScript } from './offline-share.mjs';
import { studio } from './studio-fixture.mjs';

const storageKey = 'living-atlas:reader-scale';
const scaleProperty = '--reader-font-scale';
const source = path => readFileSync(new URL(path, import.meta.url), 'utf8');
const studioCss = source('../studio.css');
const exportTemplate = source('../../crates/atlas-core/src/export_html.rs');
const exportCss = source('../../crates/atlas-core/src/board_share/style.css');

function mediaRules(css, query) {
  return [...css.matchAll(/@media\s+([^{]+)\{((?:[^{}]|\{[^{}]*\})*)\}/g)]
    .filter(([, condition]) => condition.trim() === query)
    .map(([, , rules]) => rules).join('\n');
}

function openReader(nodes, title = 'Map') {
  nodes.world.descendants('card-title').find(card => card.textContent === title).click();
  const header = nodes.sheet.querySelector('.sheet-head');
  return {
    header, body: nodes.sheet.querySelector('.reader-content'),
    smaller: header.querySelector('.reader-font-dec'), larger: header.querySelector('.reader-font-inc'),
  };
}

function assertScale({ body, smaller, larger }, scale) {
  assert.equal(body.style[scaleProperty], scale);
  assert.equal(smaller.disabled, scale === '0.92');
  assert.equal(larger.disabled, scale === '1.12');
}

test('reader header applies and persists all three sizes with native disabled bounds', async () => {
  const saved = new Map();
  const writes = [];
  const installStorage = () => {
    localStorage.getItem = key => saved.get(key) ?? null;
    localStorage.setItem = (key, value) => { saved.set(key, value); writes.push([key, value]); };
  };
  const { nodes } = await studio('en', installStorage);
  const reader = openReader(nodes);
  assert.ok(reader.header.querySelector('.reader-header-actions').contains(reader.smaller));
  assert.ok(reader.header.querySelector('.reader-header-actions').contains(reader.larger));
  for (const [control, text, label] of [
    [reader.smaller, 'A−', 'Smaller text'], [reader.larger, 'A+', 'Larger text'],
  ]) {
    assert.equal(control.tag, 'button');
    assert.equal(control.type, 'button');
    assert.equal(control.textContent, text);
    assert.equal(control.getAttribute('aria-label'), label);
    assert.equal(control.title, label);
  }
  assertScale(reader, '1');
  reader.smaller.focus();
  reader.smaller.click();
  assertScale(reader, '0.92');
  assert.equal(document.activeElement, reader.larger);
  reader.smaller.click();
  reader.larger.click();
  assertScale(reader, '1');
  reader.larger.click();
  assertScale(reader, '1.12');
  assert.equal(document.activeElement, reader.smaller);
  reader.larger.click();
  assert.deepEqual(writes, ['0.92', '1', '1.12'].map(scale => [storageKey, scale]));

  nodes.sheet.close();
  assertScale(openReader(nodes, 'Margin'), '1.12');
  const reloaded = await studio('zh', installStorage);
  const localized = openReader(reloaded.nodes, 'Loose');
  assertScale(localized, '1.12');
  for (const [control, label] of [[localized.smaller, '减小字号'], [localized.larger, '增大字号']]) {
    assert.equal(control.getAttribute('aria-label'), label);
    assert.equal(control.title, label);
  }
});

test('reader accepts the stored scale steps and defaults for missing or invalid values', async () => {
  for (const [value, expected] of [
    ['0.92', '0.92'], ['1.0', '1'], ['1.12', '1.12'],
    [null, '1'], ['', '1'], ['large', '1'], ['1.2', '1'], ['0', '1'], ['Infinity', '1'],
  ]) {
    const writes = [];
    const { nodes } = await studio('en', () => {
      localStorage.getItem = key => key === storageKey ? value : null;
      localStorage.setItem = (...args) => writes.push(args);
    });
    assertScale(openReader(nodes), expected);
    assert.deepEqual(writes, []);
  }
});

test('reader stays usable in memory when access to storage or writes are denied', async () => {
  for (const denied of ['access', 'read', 'write']) {
    let storage;
    try {
      const { nodes } = await studio('en', () => {
        storage = localStorage;
        const deny = () => { throw new DOMException('Storage denied', 'SecurityError'); };
        if (denied === 'access') {
          Object.defineProperty(globalThis, 'localStorage', { configurable: true, get: deny });
        } else {
          storage.getItem = denied === 'read' ? deny : () => '0.92';
          storage.setItem = deny;
        }
      });
      const reader = openReader(nodes);
      assertScale(reader, denied === 'write' ? '0.92' : '1');
      reader.larger.click();
      const expected = denied === 'write' ? '1' : '1.12';
      assertScale(reader, expected);
      nodes.sheet.close();
      assertScale(openReader(nodes, 'Margin'), expected);
    } finally {
      Object.defineProperty(globalThis, 'localStorage', { configurable: true, writable: true, value: storage });
    }
  }
});

test('Studio scales Markdown reading typography with unitless leading and hides the size buttons when printing', () => {
  assert.match(studioCss, /\.card-reader \.reader-content \.markdown\s*\{[^}]*font-size:\s*calc\(\.92rem \* var\(--reader-font-scale,\s*1\)\)[^}]*line-height:\s*1\.75/);
  const touch = mediaRules(studioCss, '(pointer: coarse), (max-width: 839px)');
  assert.match(touch, /\.reader-font-dec, \.reader-font-inc,[^{}]+\{ min-height: 44px; min-width: 44px;/);
  const print = mediaRules(studioCss, 'print');
  assert.match(print, /\.reader-font-dec,\s*\.reader-font-inc\s*\{\s*display:\s*none/);
});

function press(document, key, target, flags = {}) {
  let prevented = false;
  document.listeners.keydown({ key, target, preventDefault() { prevented = true; }, ...flags });
  return prevented;
}

test('offline help opens from its button or Shift+?, and closes by toggle, Escape, close button or backdrop', () => {
  const { nodes, document } = offlineShare();
  const { '#shortcuts-help': help, '#shortcuts-btn': button, '#shortcuts-close': close } = nodes;
  assert.equal(help.open, false);
  button.click();
  assert.equal(help.open, true);
  assert.ok(press(document, '?', close, { shiftKey: true }));
  assert.equal(help.open, false);
  assert.ok(press(document, '?', button, { shiftKey: true }));
  assert.equal(help.open, true);
  assert.ok(press(document, 'Escape', close));
  assert.equal(help.open, false);
  button.click();
  close.click();
  assert.equal(help.open, false);
  button.click();
  help.onclick({ target: close, clientX: 30, clientY: 30 });
  help.onclick({ target: help, clientX: 150, clientY: 100 });
  assert.equal(help.open, true);
  help.onclick({ target: help, clientX: 150, clientY: 20 });
  assert.equal(help.open, false);
});

test('offline ? preserves editable contexts, combinations, IME and key repeat', () => {
  const { nodes, document } = offlineShare();
  const { '#shortcuts-btn': button, '#shortcuts-help': help } = nodes;
  const guarded = [
    ...['ctrlKey', 'metaKey', 'altKey', 'isComposing', 'repeat', 'defaultPrevented'].map(flag => ({ [flag]: true })),
    { keyCode: 229 },
  ];
  for (const open of [false, true]) {
    if (open) button.click();
    for (const flags of guarded) assert.equal(press(document, '?', button, flags), false);
    for (const selector of ['input', 'textarea', 'select', '[contenteditable]']) {
      const target = { closest: selectors => selectors.split(', ').includes(selector) ? {} : null };
      assert.equal(press(document, '?', target), false, selector);
    }
    assert.equal(press(document, '?', { isContentEditable: true, closest: () => null }), false);
    assert.equal(press(document, '?', nodes['#card-search']), false);
    assert.equal(help.open, open);
  }
});

test('offline help pauses board and reader shortcuts while the reader stays on its current card', () => {
  const { nodes, document, eligible } = offlineShare();
  const { dialog, '#shortcuts-help': help, '#shortcuts-close': close, '#reader-pos': position } = nodes;
  eligible.click();
  assert.equal(position.textContent, '1 / 2');
  assert.ok(press(document, '?', dialog));
  assert.ok(help.open && dialog.open);
  dialog.scrollTop = 600;
  const transform = nodes['#world'].style.transform;
  for (const key of ['/', '0', '1', '+', '-', '[', ']', 'G', 'T']) {
    assert.equal(press(document, key, close), false, key);
  }
  assert.equal(nodes['#world'].style.transform, transform);
  assert.equal(position.textContent, '1 / 2');
  assert.equal(dialog.scrollTop, 600);
  assert.ok(press(document, 'Escape', close));
  assert.equal(help.open, false);
  assert.equal(dialog.open, true);
  assert.ok(press(document, ']', dialog));
  assert.equal(position.textContent, '2 / 2');
});

test('offline export declares the bilingual reference, keys, touch sizing and print suppression', () => {
  assert.match(exportTemplate, /<button id="theme-toggle"[^>]*>[^]*?<\/button>\s*<button id="shortcuts-btn" type="button" aria-keyshortcuts="\?" aria-label="快捷键 \/ Shortcuts" title="快捷键 \/ Shortcuts">\?<\/button>/);
  const help = exportTemplate.match(/<dialog id="shortcuts-help" aria-labelledby="shortcuts-title">([^]*?)<\/dialog>/)?.[1];
  assert.ok(help);
  assert.match(help, /<h2 id="shortcuts-title">/);
  assert.match(help, /<button id="shortcuts-close"[^>]*aria-keyshortcuts="Escape"[^>]*autofocus>[^]*?<kbd[^>]*>Esc<\/kbd><\/button>/);
  const rows = [...help.matchAll(/<dt>(.*?)<\/dt><dd>(.*?)<\/dd>/g)].map(([, keys, copy]) => [
    [...keys.matchAll(/<kbd>([^<]+)<\/kbd>/g)].map(([, key]) => key),
    copy.replace(/<\/?span[^>]*>/g, ''),
  ]);
  assert.deepEqual(rows, [
    [['/'], '搜索卡片 / Find cards'],
    [['F'], '居中匹配 / Frame matches'],
    [['R'], '清除筛选 / Clear filters'],
    [['0'], '全图 / Fit board'],
    [['1'], '实际大小 (100%) / Actual size (100%)'],
    [['+', '-'], '放大 / 缩小 / Zoom in / out'],
    [['[', ']'], '上一张 / 下一张 / Previous / next card'],
    [['G'], '在画板上定位 / Locate on board'],
    [['T'], '回到阅读顶部 / Back to top'],
    [['?'], '快捷键 / Shortcuts'],
  ]);
  assert.match(exportCss, /\.bar :is\(#theme-toggle,#shortcuts-btn\)\s*\{[^}]*border:1px solid var\(--line\);border-radius:50%/);
  const touch = mediaRules(exportCss, '(pointer:coarse),(max-width:760px)');
  assert.match(touch, /#theme-toggle,#shortcuts-btn,#shortcuts-close\s*\{min-height:44px;min-width:44px/);
  const print = mediaRules(exportCss, 'print');
  assert.match(print, /\.bar button,\.bar-tools,[^{}]*\bdialog,dialog::backdrop,[^{}]*\{display:none\}/);
  assert.doesNotMatch(exportTemplate + shareScript, /\binnerHTML\b/);
});
