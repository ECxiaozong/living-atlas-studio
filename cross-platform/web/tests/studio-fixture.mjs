import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as tick } from 'node:timers/promises';
import { Element, makeDocument } from './editor-dom.mjs';
import { words } from '../logic.js';

// Run the Studio entry point with a local board and an in-memory DOM.
export class StudioElement extends Element {
  dataset = {};
  get ownerDocument() { return document; }
  get tagName() { return this.tag.toUpperCase(); }
  style = { setProperty(name, value) { this[name] = value; } };
  classList = {
    contains: name => (this.className ?? '').split(' ').includes(name),
    toggle: (name, on) => {
      const names = new Set((this.className ?? '').split(' ').filter(Boolean));
      if (on) names.add(name);
      else names.delete(name);
      this.className = [...names].join(' ');
    },
    add: (...names) => names.forEach(name => this.classList.toggle(name, true)),
    remove: (...names) => names.forEach(name => this.classList.toggle(name, false)),
  };
  click() { if (!this.disabled) this.fire('click'); }
  select() { this.setSelectionRange(0, this.value.length); }
  closest(selectors) {
    return selectors.split(',').some(selector => this.matches(selector.trim())) ? this : this.parent?.closest(selectors);
  }
  matches(selector) {
    if (selector.startsWith('.')) return this.classList.contains(selector.slice(1));
    const attr = selector.match(/^\[([\w-]+)(?:="([^"]*)")?\]$/);
    if (attr) return attr[2] === undefined ? this.attributes.has(attr[1]) : this.getAttribute(attr[1]) === attr[2];
    return this.tag === selector;
  }
  querySelectorAll(selectors) {
    return this.children.flatMap(child => [
      ...(selectors.split(', ').some(s => child.matches(s)) ? [child] : []), ...child.querySelectorAll(selectors),
    ]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0]; }
  toggleAttribute(name, on) { if (on) this.setAttribute(name, ''); else this.removeAttribute(name); }
  contains(node) { return node === this || this.children.some(child => child.contains(node)); }
  remove() { if (this.parent) super.remove(); }
  before(node) { this.parent.childNodes.splice(this.parent.childNodes.indexOf(this), 0, node); node.parent = this.parent; }
  after(node) { this.parent.childNodes.splice(this.parent.childNodes.indexOf(this) + 1, 0, node); node.parent = this.parent; }
  prepend(node) { this.childNodes.unshift(node); node.parent = this; }
  replaceWith(node) { this.before(node); this.remove(); }
  showModal() { this.open = true; }
  close() { this.open = false; this.fire('close'); }
}

const index = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
let studioInstance = 0;
export async function studio(locale, configure) {
  globalThis.document = makeDocument(StudioElement);
  const nodes = {};
  for (const [, tag, id] of index.matchAll(/<(\w+) id="([^"]+)"/g)) {
    nodes[id] = document.createElement(tag);
    document.body.append(nodes[id]);
  }
  document.documentElement = document.createElement('html');
  document.getElementById = id => nodes[id];
  document.createElementNS = (_, tag) => document.createElement(tag);
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { language: locale, userAgent: 'Studio test' } });
  Object.assign(globalThis, {
    window: new EventTarget(), localStorage: { getItem: key => key === 'atlas-language' ? locale : null },
    location: { protocol: 'http:', hash: '', href: 'http://localhost/' }, history: { replaceState() {} },
    matchMedia: () => Object.assign(new EventTarget(), { matches: false }), CSS: { escape: value => value },
    ResizeObserver: class { observe() {} disconnect() {} }, requestAnimationFrame: () => 1, cancelAnimationFrame() {},
  });
  const canvas = { id: 'board', title: 'Board' };
  const regions = ['Parent', 'East', 'Empty'].map((title, x) => ({ id: title, title, x, y: 0 }));
  regions[1].parent_region_id = 'Parent';
  const cards = ['Map', 'Margin', 'Loose'].map((title, x) => ({
    id: title, title, content_id: title, content_revision: 3, parent_region_id: x < 2 ? 'East' : null,
    reader_state: {}, tags: [], saved_markdown: 'Field notes', display_markdown: 'Field notes', x, y: 0,
  }));
  cards[0].question = 'Where';
  cards[2].saved_markdown = cards[2].display_markdown = '';
  const board = { canvas, canvases: [canvas], regions, cards, marks: [], sketches: [], sketch_annotations: [], edges: [] };
  configure?.(board, nodes);
  const writes = [];
  globalThis.fetch = async (url, options) => {
    if (url === '/api/plugins') return Response.json([]);
    if (url.split('?')[0] === '/api/board') return Response.json(board);
    if (url.split('?')[0] === '/api/links') return Response.json({ links: [] });
    assert.equal(url, '/api/cards/content');
    const payload = JSON.parse(options.body);
    writes.push(payload);
    const card = cards.find(card => card.id === payload.id);
    Object.assign(card, { title: payload.title, saved_markdown: payload.body_markdown, display_markdown: payload.body_markdown });
    card.content_revision++;
    return Response.json(card);
  };
  await import('../app.js?' + ++studioInstance);
  await tick();
  return { nodes, writes, copy: words[locale] };
}
