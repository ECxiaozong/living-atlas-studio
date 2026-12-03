import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { makeDocument } from './editor-dom.mjs';
import { offlineShare, shareScript } from './offline-share.mjs';
import { StudioElement } from './studio-fixture.mjs';
import { words } from '../logic.js';

// The share script clones exported HTML before it enhances the current page.
class ShareElement extends StudioElement {
  get parentElement() { return this.parent; }
  matches(selector) {
    if (selector === 'pre > code') return this.tag === 'code' && this.parentElement?.tag === 'pre';
    return super.matches(selector);
  }
  cloneNode(deep) {
    const copy = new ShareElement(this.tag);
    copy.dataset = { ...this.dataset };
    copy.className = this.className;
    if (deep) copy.append(...this.childNodes.map(child => child.cloneNode?.(true) ?? child.textContent));
    return copy;
  }
}

const raw = '\n\t<div>&amp; 🪶  \n  return 0;\n';

function shareReader(language) {
  const body = new ShareElement('div');
  const share = offlineShare([], language, body);
  globalThis.document = share.document;
  document.createElement = tag => new ShareElement(tag);
  function block(text, lang, className = '') {
    const pre = new ShareElement('pre');
    const code = new ShareElement('code');
    if (lang) code.dataset.lang = lang;
    code.className = className;
    code.textContent = text;
    pre.append(code);
    return pre;
  }
  const quote = new ShareElement('blockquote');
  quote.append(block('second', undefined, 'highlight language-js'));
  const inline = new ShareElement('code');
  inline.textContent = 'inline';
  share.eligible.children = [block(raw, '<tag>'), quote, inline];
  share.other.children = [block('next page')];
  share.eligible.click();
  return { ...share, body };
}

test('offline reader wraps only cloned fences and confirms the exact block that was copied', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { body, eligible, other, nodes, navigator } = shareReader('en-GB');
  const copies = [];
  navigator.clipboard = { writeText: async value => copies.push(value) };
  const blocks = body.querySelectorAll('.code-block-wrap');
  assert.deepEqual(blocks.map(b => b.querySelector('span').textContent), ['<tag>', 'js']);
  assert.deepEqual(blocks.map(b => b.querySelector('pre > code').textContent), [raw, 'second']);
  assert.deepEqual(blocks.map(b => b.children.map(c => c.tag)), [['div', 'pre'], ['div', 'pre']]);
  const buttons = blocks.map(b => b.querySelector('.code-block-header').querySelector('.code-copy-btn'));
  assert.ok(buttons.every(b => b.tag === 'button' && b.type === 'button' && b.textContent === 'Copy code'));
  assert.equal(body.querySelectorAll('code').length, 3);
  await buttons[0].onclick();
  assert.deepEqual(copies, [raw]);
  assert.equal(buttons[0].textContent, 'Copied');
  assert.equal(buttons[1].textContent, 'Copy code');
  t.mock.timers.tick(1000);
  await buttons[0].onclick();
  t.mock.timers.tick(500);
  assert.equal(buttons[0].textContent, 'Copied');
  t.mock.timers.tick(1000);
  assert.equal(buttons[0].textContent, 'Copy code');

  nodes['#reader-next'].click();
  const header = body.querySelector('.code-block-header');
  assert.deepEqual(header.children.map(c => c.tag), ['button']);
  await header.children[0].onclick();
  assert.deepEqual(copies, [raw, raw, 'next page']);
  nodes['#reader-prev'].click();
  assert.equal(body.querySelectorAll('.code-block-wrap').length, 2);
  for (const card of [eligible, other]) {
    assert.ok(card.children.every(child => !child.querySelector('.code-copy-btn')));
    assert.equal(card.children[0].tag, 'pre');
  }
  assert.doesNotMatch(shareScript, /innerHTML/);
});

test('plain HTTP and denied clipboard writes use the selected textarea in the current dialog', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { body, document, navigator } = shareReader('zh-CN');
  const button = body.querySelector('.code-copy-btn');
  let allowed = true;
  const copies = [];
  document.execCommand = command => {
    const input = document.activeElement;
    assert.equal(command, 'copy');
    assert.equal(input.tag, 'textarea');
    assert.ok(input.readOnly && body.contains(input));
    copies.push(input.value.slice(input.selectionStart, input.selectionEnd));
    return allowed;
  };
  assert.equal(button.textContent, '复制代码');
  await button.onclick();
  assert.equal(body.querySelector('textarea'), undefined);
  assert.equal(document.activeElement, button);
  assert.equal(button.textContent, '已复制');
  t.mock.timers.tick(1500);
  assert.equal(button.textContent, '复制代码');

  navigator.clipboard = { writeText: async () => { throw new Error('denied'); } };
  allowed = false;
  await button.onclick();
  assert.equal(body.querySelector('textarea'), document.activeElement);
  assert.equal(button.textContent, '复制代码');
  allowed = true;
  await button.onclick();
  assert.equal(button.textContent, '已复制');
  assert.equal(body.querySelector('textarea'), undefined);
  assert.deepEqual(copies, [raw, raw, raw]);
});

test('paging during a clipboard request cannot focus a stale fallback', async () => {
  const { nodes, document, body, navigator } = shareReader('en');
  let reject;
  navigator.clipboard = { writeText: () => new Promise((_, fail) => { reject = fail; }) };
  let fallbackCalls = 0;
  document.execCommand = () => { fallbackCalls++; return true; };
  const pending = body.querySelector('.code-copy-btn').onclick();
  nodes['#reader-next'].click();
  reject(new Error('denied'));
  await pending;
  assert.equal(fallbackCalls, 0);
  assert.equal(body.querySelector('textarea'), undefined);
  assert.equal(body.querySelector('.code-copy-btn').textContent, 'Copy code');
});

test('copy headers are screen-only and touch controls keep their size in both readers and the lightbox', () => {
  const share = readFileSync(new URL('../../crates/atlas-core/src/board_share/style.css', import.meta.url), 'utf8');
  const studio = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  for (const css of [share, studio]) {
    assert.match(css.split('@media print')[1], /\.code-block-header\s*,\s*\.code-copy-btn[^{}]*\{\s*display:\s*none/);
    assert.match(css, /\.code-copy-btn\s*\{[^}]*min-inline-size:\s*6\.5em/);
    const touch = css.match(/@media\s*\(pointer:\s*coarse\),\s*\(max-width:[^)]*\)\s*\{((?:[^{}]|\{[^{}]*\})*)\}/g);
    assert.ok(touch.some(rule => /\.code-copy-btn\s*\{[^}]*min-height:\s*44px/.test(rule)));
  }
  assert.match(studio, /\.lightbox-position[^{}]*\{[^}]*font-variant-numeric:\s*tabular-nums/);
  assert.match(studio, /@media \(pointer: coarse\), \(max-width: 839px\)\s*\{\s*\.lightbox-button\s*\{[^}]*min-width: 44px;[^}]*min-height: 44px/);
});

test('lightbox zoom keys recenter fit and actual, step and clamp, and leave modified shortcuts alone', async () => {
  globalThis.document = makeDocument(StudioElement);
  globalThis.window = {};
  globalThis.location = { protocol: 'http:' };
  globalThis.ResizeObserver = class { observe() {} };
  const { createLightbox } = await import('../lightbox.js');
  const viewer = createLightbox(words.en);
  const dialog = document.body.querySelector('dialog');
  const stage = dialog.querySelector('.lightbox-stage');
  Object.assign(stage, { clientWidth: 800, clientHeight: 600,
    getBoundingClientRect: () => ({ width: 800, height: 600, left: 0, top: 0 }) });
  const key = (key, fields) => dialog.fire('keydown', { key, ...fields }).defaultPrevented;
  const zoom = dialog.querySelector('.lightbox-zoom');
  assert.equal(key('1'), false);
  viewer.open([{ title: 'Image', asset: 'a'.repeat(64) }], 0, document.body);
  const photo = stage.querySelector('img');
  Object.assign(photo, { naturalWidth: 1600, naturalHeight: 1200 });
  key('1'); // Still loading.
  assert.equal(zoom.textContent, '');
  photo.fire('load');
  assert.equal(zoom.textContent, '50%');
  assert.ok(key('1'));
  assert.equal(zoom.textContent, '100%');
  const offCenterZoom = () => stage.fire('wheel', { deltaMode: 0, deltaY: -100, clientX: 700, clientY: 500 });
  for (const [shortcut, scale] of [['1', 1], ['0', 0.5]]) {
    offCenterZoom();
    assert.doesNotMatch(photo.style.transform, /translate\(0px, 0px\)/);
    assert.ok(key(shortcut));
    assert.equal(photo.style.transform, 'translate(-50%, -50%) translate(0px, 0px) scale(' + scale + ')');
  }
  for (const shortcut of ['0', '1', '+', '=', '-']) {
    for (const modifier of ['ctrlKey', 'metaKey', 'altKey', 'isComposing']) {
      assert.equal(key(shortcut, { [modifier]: true }), false);
      assert.equal(zoom.textContent, '50%');
    }
  }
  assert.ok(key('='));
  assert.equal(zoom.textContent, '63%');
  assert.ok(key('+', { shiftKey: true }));
  assert.equal(zoom.textContent, '78%');
  assert.ok(key('-'));
  assert.equal(zoom.textContent, '63%');
  for (let i = 0; i < 30; i++) key('+');
  assert.equal(zoom.textContent, '800%');
  for (let i = 0; i < 30; i++) key('-');
  assert.equal(zoom.textContent, '25%');
  viewer.close();
  assert.equal(key('0'), false);
});
