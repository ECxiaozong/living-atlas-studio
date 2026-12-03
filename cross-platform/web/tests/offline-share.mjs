import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { Element, makeDocument } from './editor-dom.mjs';

export const shareScript = readFileSync(new URL('../../crates/atlas-core/src/board_share/view.js', import.meta.url), 'utf8');

export function offlineShare(extraCards = [], language = 'en', readerBody, { storage } = {}) {
  const node = (fields = {}) => ({
    listeners: {}, attributes: {}, dataset: {}, style: {}, hidden: false,
    classList: {
      toggle(key, value) { this[key] = value; },
      add(key) { this[key] = true; },
      remove(key) { delete this[key]; },
    },
    setAttribute(key, value) { this.attributes[key] = value; },
    removeAttribute(key) { delete this.attributes[key]; },
    addEventListener(type, fn) { this.listeners[type] = fn; },
    click() { if (!this.disabled) this.onclick({ target: this }); },
    focus() { document.activeElement = this; },
    blur() { document.activeElement = null; },
    closest() { return null; },
    ...fields,
  });
  const card = (status, title, body, id, x, y) => node({
    id, dataset: { status }, querySelector: () => ({ textContent: title }),
    children: [{ matches: () => false, innerText: body, cloneNode: () => body }],
    matches(selectors) { return selectors.split(', ').some(s => this.classList[s.slice(1)]); },
    style: { left: x + 'px', top: y + 'px' },
    offsetLeft: x, offsetTop: y, offsetWidth: 300, offsetHeight: 150,
  });
  const eligible = card('pending core', '<b>C++ Atlas</b>', '纸面设计', 'atlas-card-1', 200, 350);
  const other = card('risk', 'Notes', 'ATLAS references', 'atlas-card-2', 20, 400);
  const cards = [eligible, other, ...extraCards.map(args => card(...args))];
  const region = node({ querySelector: () => ({ textContent: 'Field <notes>' }) });
  const all = node({ dataset: { filter: 'all', matchLabel: '2 张卡片' } });
  const pending = node({ dataset: { filter: 'pending', matchLabel: '1 张卡片' } });
  const cut = node({ dataset: { filter: 'cut', matchLabel: '0 张卡片' } });
  const nodes = Object.fromEntries(['aside', 'output', '#fit', '#menu', '#status-count', '#annotations',
    '#show-resolved', '#close', '#shortcuts-btn', '#shortcuts-close', '#card-search', '#search-results', 'nav',
    '#reader-prev', '#reader-next', '#reader-pos', '#reader-pager', '#reader-locate',
    '#reader-font-dec', '#reader-font-inc'].map(key => [key, node()]));
  Object.assign(nodes, {
    '#card-search': node({ closest: selectors => selectors.split(', ').includes('input') ? nodes['#card-search'] : null }),
    '#frame-matches': node({ hidden: true }),
    '#reader-top': node({ hidden: true }),
    dialog: node({
      style: { setProperty(key, value) { this[key] = value; } },
      getBoundingClientRect: () => ({ top: 50, bottom: 550 }),
      showModal() { assert.ok(!this.open); this.open = true; },
      close() { this.open = false; this.listeners.close(); },
    }),
    '#shortcuts-help': node({
      open: false,
      showModal() { assert.ok(!this.open); this.open = true; },
      close() { assert.ok(this.open); this.open = false; },
      getBoundingClientRect: () => ({ left: 100, right: 560, top: 50, bottom: 400 }),
    }),
    '#reader-header': new Element('div'),
    '#reader-reading-meta': new Element('div'),
    '#reader-body': readerBody ?? Object.assign(new Element('div'), {
      querySelectorAll(selectors) {
        return this.children.filter(child => selectors.split(', ').includes(child.tag));
      },
    }),
    '#reader-toc': new Element('nav'),
    '#viewport': node({ clientWidth: 800, clientHeight: 600 }),
    '#world': node({ offsetWidth: 1000, offsetHeight: 1000, querySelectorAll: () => cards,
      querySelector: () => cards.find(c => 'data-located' in c.attributes) }),
    '#theme-toggle': node({ dataset: { darkLabel: '切换到暖夜深色', lightLabel: '切换到暖羊皮纸' } }),
    '#status-filters': node({ querySelectorAll: () => [all, pending, cut] }),
    '#search-count': node({ dataset: { one: '1 match', many: '{n} matches', empty: 'No matching cards' } }),
    '#search-list': new Element('div'),
  });
  nodes['#card-reader'] = nodes.dialog;
  Object.defineProperty(nodes['#reader-body'], 'innerText', {
    get() {
      assert.ok(nodes.dialog.open, 'measure the visible dialog');
      return this.childNodes.map(child => child.textContent).join('\n');
    },
  });
  Object.defineProperties(nodes['#search-list'], {
    childElementCount: { get() { return this.children.length; } },
    firstElementChild: { get() { return this.children[0]; } },
  });
  const root = node();
  const document = node({ ...makeDocument(), createElement: tag => Object.assign(new Element(tag), { dataset: {}, click() { this.onclick(); } }),
    querySelector: key => key === 'article.active' ? cards.find(c => c.classList.active) : nodes[key], querySelectorAll: () => [],
    documentElement: root, hidden: false,
    getElementById: id => id === 'atlas-region-field' ? region : cards.find(c => c.id === id) });
  const motion = { matches: true };
  const frames = [];
  const context = {
    document, navigator: { language }, setTimeout, clearTimeout, localStorage: storage,
    location: { protocol: 'http:', hash: '' },
    window: node({ getSelection: () => ({ isCollapsed: true }) }), performance: { now: () => 0 }, cancelAnimationFrame: () => {},
    matchMedia: () => motion, requestAnimationFrame: fn => {
      assert.equal(motion.matches, false, 'reduced motion should skip animation');
      return frames.push(fn);
    },
  };
  runInNewContext(shareScript, context);
  return { nodes, document, navigator: context.navigator, window: context.window, cards, region, eligible, other, all, pending, cut, root, motion, frames };
}
