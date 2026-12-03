import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { inlineJumps } from '../atlas-jump.js';
import { clearOutlineCollapseState, renderBoardOutline } from '../board-outline.js';
import { cardLinks, formatCardLinksMarkdown, groupCardLinks, linkWords } from '../card-links.js';
import { words } from '../logic.js';
import { Element, makeDocument } from './editor-dom.mjs';

class FixtureElement extends Element {
  click() { this.fire('click'); }
  scrollIntoView(options) { this.scrolled = options; }
  select() { this.setSelectionRange(0, this.value.length); }
}

const board = {
  canvas: { id: 'atlas' },
  regions: [{ id: 'east', title: 'East', x: 0, y: 0 }, { id: 'west', title: 'West', x: 0, y: 100 }],
  cards: [
    { id: 'trail', title: 'Trail map', parent_region_id: 'west', x: 0, y: 125 },
    { id: 'guide', title: 'Guide', parent_region_id: 'west', x: 0, y: 110 },
    { id: 'site', title: 'Site', parent_region_id: 'east', x: 0, y: 10 },
    { id: 'loose', title: 'Loose note', x: 0, y: 160 },
  ],
  marks: [{ target_id: 'trail' }],
};

function outline() {
  globalThis.document = makeDocument(FixtureElement);
  const root = renderBoardOutline(board, {
    onJumpRegion: assert.fail, onJumpCard: assert.fail, onStartRegionTour: assert.fail,
  });
  const find = name => root.descendants('outline-' + name);
  const [input] = find('filter');
  const west = find('region')[1];
  function press(key, flags = {}) {
    const event = Object.assign(new Event('keydown', { cancelable: true }), { key, ...flags });
    Object.defineProperty(event, 'target', { value: document.activeElement });
    root.dispatchEvent(event);
    return event.defaultPrevented;
  }
  function selected(row, focus = row) {
    assert.deepEqual([...find('region'), ...find('card')].filter(node => node.getAttribute('data-selected') === 'true'), [row]);
    assert.equal(input.getAttribute('aria-activedescendant'), row.id);
    assert.equal(document.activeElement, focus);
  }
  function query(value) {
    input.value = value;
    input.fire('input');
    input.focus();
  }
  return { west, find, input, press, selected, query };
}

test('left and right fold the active region in place and move between its row and first child', () => {
  clearOutlineCollapseState();
  const { west, find, press, selected } = outline();
  const [eastToggle, westToggle] = find('disclosure');
  const westMembers = find('members')[1];
  const [guide, trail] = westMembers.children;
  west.focus();
  assert.ok(press('ArrowLeft'));
  selected(west);
  assert.equal(westMembers.hidden, true);
  assert.equal(westToggle.getAttribute('aria-expanded'), 'false');
  assert.equal(westToggle.getAttribute('aria-label'), 'Expand region · West');
  assert.equal(eastToggle.getAttribute('aria-expanded'), 'true');
  assert.equal(press('ArrowLeft'), false);
  assert.ok(press('ArrowRight'));
  selected(west);
  assert.equal(westMembers.hidden, false);
  assert.equal(westToggle.getAttribute('aria-expanded'), 'true');
  assert.ok(press('ArrowRight'));
  selected(guide);
  assert.equal(guide.descendants('outline-title')[0].textContent, 'Guide');
  assert.deepEqual(guide.scrolled, { block: 'nearest' });
  assert.equal(press('ArrowRight'), false);
  assert.ok(press('ArrowLeft'));
  selected(west);
  trail.focus();
  assert.ok(press('ArrowLeft'));
  selected(west);
  find('card').at(-1).focus();
  assert.equal(press('ArrowLeft'), false);
});

test('the empty filter supports tree navigation and preserves text and IME arrow keys', () => {
  clearOutlineCollapseState();
  const { find, input, press, selected, query } = outline();
  query('');
  const east = find('region')[0];
  for (const guard of [{ isComposing: true }, { keyCode: 229 }, { altKey: true }, { shiftKey: true },
    { metaKey: true }, { ctrlKey: true }]) {
    assert.equal(press('ArrowLeft', guard), false);
    assert.equal(press('ArrowRight', guard), false);
  }
  selected(east, input);
  assert.ok(press('ArrowLeft'));
  selected(east, input);
  assert.equal(find('disclosure')[0].getAttribute('aria-expanded'), 'false');
  assert.ok(press('ArrowRight'));
  assert.ok(press('ArrowRight'));
  selected(find('card')[0], input);
  assert.ok(press('ArrowLeft'));
  selected(east, input);
  for (const text of ['Trail', ' ']) {
    query(text);
    const region = find('region')[0];
    assert.equal(press('ArrowLeft'), false);
    assert.equal(press('ArrowRight'), false);
    selected(region, input);
  }
  find('bulk')[0].focus();
  assert.equal(press('ArrowLeft'), false);
});

test('forced-expanded regions keep their saved fold state and expose only visible children to the arrows', () => {
  clearOutlineCollapseState();
  const { west, find, press, selected, query } = outline();
  west.focus();
  press('ArrowLeft');
  for (const filter of [() => query('Trail'), () => find('review-toggle')[0].click()]) {
    filter();
    const [region] = find('region');
    const [disclosure] = find('disclosure');
    region.focus();
    assert.equal(disclosure.disabled, true);
    assert.equal(disclosure.getAttribute('aria-expanded'), 'true');
    assert.equal(press('ArrowLeft'), false);
    assert.ok(press('ArrowRight'));
    const [trail] = find('card');
    selected(trail);
    assert.equal(trail.descendants('outline-title')[0].textContent, 'Trail map');
    assert.ok(press('ArrowLeft'));
    selected(region);
    query('');
  }
  find('review-toggle')[0].click();
  assert.equal(find('disclosure')[1].getAttribute('aria-expanded'), 'false');
});

const card = (id, title) => ({ id, title });
const currentCard = card('source', 'Field Notes');
const link = (from, to, label) => ({ id: from.id + '-' + to.id, from, to, label });
const links = [
  link(card('survey', 'Survey'), currentCard, 'References'),
  link(currentCard, card('map', 'Map'), '  Compare\r\n these\t areas '),
  link(currentCard, card('log', 'Log'), ' \n '),
  link(card('guide', 'Guide'), currentCard),
];
const english = `### Field Notes — Links

#### Links to

- [[Map]] — Compare these areas
- [[Log]]

#### Referenced by

- [[Survey]] — References
- [[Guide]]
`;

test('Markdown groups links by direction, flattens text, and omits empty sections and labels', () => {
  const grouped = groupCardLinks(links, currentCard.id);
  const original = structuredClone(grouped);
  assert.equal(formatCardLinksMarkdown(' Field\n Notes ', grouped, words.en), english);
  assert.deepEqual(grouped, original);
  assert.equal(formatCardLinksMarkdown('Field Notes', { outgoing: [], incoming: [] }, words.zh), '');
  assert.equal(formatCardLinksMarkdown('田野笔记', { outgoing: [], incoming: grouped.incoming }, words.zh),
    '### 田野笔记 — 关联卡片\n\n#### 被引用\n\n- [[Survey]] — References\n- [[Guide]]\n');
  const unsafe = groupCardLinks([link(currentCard, card('syntax', '[[Map]]\n|#2'), 'Read\n# heading <b> & [note]')], currentCard.id);
  const markdown = formatCardLinksMarkdown('', unsafe, words.zh);
  assert.equal(markdown, '### 未命名内容 — 关联卡片\n\n#### 指向\n\n- [[［［Map］］ ｜＃2]] — Read \\# heading \\<b\\> \\& \\[note\\]\n');
  assert.deepEqual([...inlineJumps(markdown)].map(jump => jump.target), ['［［Map］］ ｜＃2']);
});

function linksPanel(ctx, { clipboard, locale = 'en', initial = links } = {}) {
  globalThis.document = makeDocument(FixtureElement);
  const navigatorDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { clipboard } });
  ctx.after(() => Object.defineProperty(globalThis, 'navigator', navigatorDescriptor));
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  let live = initial;
  const panel = cardLinks({
    cardId: currentCard.id, cardTitle: currentCard.title, text: linkWords[locale], labels: words[locale],
    request: async path => { assert.equal(path, '/api/links?card_id=source'); return live; },
    isCurrent: () => true,
  });
  const [button] = panel.root.descendants('card-links-copy');
  return { ...panel, button, setLinks: value => { live = value; }, click: async () => { button.click(); await tick(); } };
}

test('the header action appears for live links and copies every direction while the list is filtered', async ctx => {
  const writes = [];
  const ui = linksPanel(ctx, { initial: [], clipboard: { writeText: value => writes.push(value) } });
  assert.equal(ui.button.tag, 'button');
  assert.equal(ui.button.parent.className, 'card-links-header');
  assert.equal(ui.button.hidden, true);
  await ui.load();
  assert.equal(ui.button.hidden, true);
  await ui.click();
  assert.deepEqual(writes, []);
  for (const live of [links.slice(0, 1), links]) {
    ui.setLinks(live);
    await ui.load();
    assert.equal(ui.button.hidden, false);
    assert.equal(ui.button.textContent, 'Copy links');
  }
  const [filter] = ui.root.descendants('links-direction-filter');
  assert.equal(filter.hidden, false);
  filter.children[1].click();
  assert.deepEqual(ui.root.descendants('link-group').map(group => group.hidden), [false, true]);
  await ui.click();
  assert.deepEqual(writes, [english]);
  assert.equal(ui.button.textContent, 'Copied');
  ctx.mock.timers.tick(1599);
  assert.equal(ui.button.textContent, 'Copied');
  ctx.mock.timers.tick(1);
  assert.equal(ui.button.textContent, 'Copy links');
  ui.setLinks([]);
  await ui.load();
  assert.equal(ui.button.hidden, true);
});

test('on plain HTTP, manual copy selects the full Markdown and confirms only after a successful write', async ctx => {
  const ui = linksPanel(ctx, { locale: 'zh' });
  await ui.load();
  const expected = english.replace(' — Links', ' — 关联卡片').replace('#### Links to', '#### 指向')
    .replace('#### Referenced by', '#### 被引用');
  let allowed = false;
  document.execCommand = command => {
    assert.equal(command, 'copy');
    const [source] = ui.root.descendants('note-copy-source');
    assert.equal(document.activeElement, source);
    assert.equal(source.readOnly, true);
    assert.equal(source.value, expected);
    assert.equal(source.value.slice(source.selectionStart, source.selectionEnd), expected);
    return allowed;
  };
  await ui.click();
  const [source] = ui.root.descendants('note-copy-source');
  assert.equal(source.parent.textContent, words.zh.copyMarkdownManually);
  assert.equal(document.activeElement, source);
  assert.equal(ui.button.textContent, '复制关联清单');
  allowed = true;
  await ui.click();
  assert.equal(ui.root.descendants('note-copy-source').length, 0);
  assert.equal(document.activeElement, ui.button);
  assert.equal(ui.button.textContent, '已复制');
  ctx.mock.timers.tick(1600);
  assert.equal(ui.button.textContent, '复制关联清单');
});

test('clipboard denial after the link list refreshes cannot expose the previous Markdown', async ctx => {
  let deny;
  const ui = linksPanel(ctx, { clipboard: { writeText: () => new Promise((_, reject) => { deny = reject; }) } });
  await ui.load();
  const pending = ui.click();
  ui.setLinks([]);
  await ui.load();
  deny(Error('Denied'));
  await pending;
  assert.equal(ui.button.hidden, true);
  assert.equal(ui.root.descendants('note-copy-source').length, 0);
});

test('the copy action has a stable width, a touch target, and is hidden in print', () => {
  const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  assert.match(css, /\.card-links-copy\s*\{[^}]*inline-size:\s*8em;\s*min-inline-size:\s*8em;/);
  assert.match(css, /@media \(pointer: coarse\), \(max-width: 839px\)\s*\{[^@]*\.card-links :is\([^)]*\bbutton\b[^)]*\)\s*\{[^}]*min-height:\s*44px/);
  const print = css.slice(css.indexOf('@media print'), css.indexOf('.sheet.palette'));
  assert.match(print, /\.card-links-copy, \.card-links-copy-manual\s*\{\s*display:\s*none;/);
});
