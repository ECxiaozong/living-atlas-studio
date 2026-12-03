import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { cardLinks, linkWords } from '../card-links.js';
import { element } from '../dom.js';
import { words } from '../logic.js';
import { reviewHub } from '../review-hub.js';
import { makeDocument } from './editor-dom.mjs';
import { studio } from './studio-fixture.mjs';

const tags = (...names) => names.map(name => ({ name }));

for (const locale of ['en', 'zh']) {
  test('review totals and status shortcuts use the current canvas in ' + locale, async () => {
    const { nodes, copy } = await studio(locale, ({ cards }) => {
      cards[0].question = 'Why';
      cards[0].display_markdown = 'field '.repeat(109) + '[map](https://example.org/notes)';
      cards[0].tags = tags(' Risk ', '风险', '待确认');
      cards[1].question = cards[1].display_markdown = '图'.repeat(150);
      cards[1].ocr = '图';
      cards[1].tags = tags('risk');
      cards[2].display_markdown = 'margin';
      cards[2].tags = tags('core');
    });
    globalThis.fetch = async path => {
      assert.equal(path, '/api/doctor?canvas=board');
      return Response.json({ status_counts: { total: 3 }, pending_and_risk_cards: [], unresolved_marks: [],
        sketch_annotations: [], findings: [] });
    };
    const { filters, drawer, world } = nodes;
    filters.querySelector('[data-preset="final"]').click();
    const region = filters.querySelector('.spotlight-region');
    region.value = 'Empty';
    region.fire('change');
    nodes['header-actions'].querySelectorAll('button').find(node => node.textContent === copy.reviewHealth).click();
    const strip = drawer.querySelector('.review-stats-strip');
    const expected = locale === 'en' ? '3 cards · 3 regions · 263 words · ~2 min' : '3 张卡片 · 3 个区域 · 263 字 · 约 2 分钟';
    assert.equal(strip.querySelector('p').textContent, expected);
    await tick();
    drawer.querySelectorAll('button').find(node => node.textContent === copy.health).click();
    const row = strip.querySelector('.review-status-pills');
    assert.equal(row.hidden, false);
    assert.deepEqual(row.children.map(node => node.textContent), [copy.pending + ' · 1', copy.risk + ' · 2']);
    row.children[1].click();
    assert.equal(drawer.hidden, true);
    const preset = filters.querySelector('[data-preset="risk"]');
    assert.equal(preset.getAttribute('aria-pressed'), 'true');
    assert.equal(document.activeElement, preset);
    assert.equal(filters.querySelector('.spotlight-region').value, '');
    assert.deepEqual(world.descendants('spotlight-match').map(card => card.dataset.cardId), ['Map', 'Margin']);
    assert.deepEqual(world.descendants('dim').map(card => card.dataset.cardId), ['Loose']);
  });
}

test('board changes replace counts, omit zero reading time, and hide an empty lifecycle row', () => {
  globalThis.document = makeDocument();
  const hub = reviewHub({ t: words.en, locale: 'en', button: label => element('button', '', label) });
  const [strip] = hub.root.descendants('review-stats-strip');
  const [totals, row] = strip.children;
  const board = (cards, regions = []) => hub.setBoard({ canvas: { id: 'board' }, cards, regions });
  board([{ saved_markdown: 'Note', tags: tags('已确认', '已砍项') }], [{}]);
  assert.equal(totals.textContent, '1 card · 1 region · 1 word · ~1 min');
  assert.deepEqual(row.children.map(node => node.textContent), [words.en.final + ' · 1', words.en.cut + ' · 1']);
  for (const cards of [[{ title: 'Title only', tags: tags('Custom', '核心') }, { display_markdown: '---' }], []]) {
    board(cards);
    assert.equal(strip.hidden, false);
    assert.equal(totals.textContent, cards.length + ' cards · 0 regions');
    assert.equal(row.hidden, true);
    assert.equal(row.children.length, 0);
  }
  hub.setBoard(null);
  assert.equal(strip.hidden, true);
});

const card = id => ({ id, title: id });
function relations(outgoing, incoming) {
  return [
    ...Array.from({ length: outgoing }, (_, i) => ({ id: 'out' + i, from: card('a'), to: card('out' + i) })),
    ...Array.from({ length: incoming }, (_, i) => ({ id: 'in' + i, from: card('in' + i), to: card('a') })),
  ];
}

function linksPanel(locale, request) {
  globalThis.document = makeDocument();
  const panel = cardLinks({ cardId: 'a', request, text: linkWords[locale], labels: words[locale],
    onChange() {}, isCurrent: () => true, delay: 0 });
  const [filter] = panel.root.descendants('links-direction-filter');
  const sections = () => panel.root.descendants('link-group');
  const visible = () => sections().filter(node => !node.hidden).map(node => node.getAttribute('data-direction'));
  return { ...panel, filter, sections, visible };
}

for (const locale of ['en', 'zh']) {
  test('link direction controls respect both thresholds and preserve selection on refresh in ' + locale, async () => {
    let links;
    const { filter, load, visible } = linksPanel(locale, async () => links);
    assert.equal(filter.hidden, true);
    for (const [outgoing, incoming] of [[0, 0], [2, 1], [4, 0], [0, 5]]) {
      links = relations(outgoing, incoming);
      await load();
      assert.equal(filter.hidden, true);
      assert.deepEqual(visible(), ['outgoing', 'incoming']);
    }
    links = relations(2, 2);
    await load();
    assert.equal(filter.hidden, false);
    assert.equal(filter.getAttribute('role'), 'group');
    const labels = locale === 'en' ? ['All 4', 'Links to 2', 'Referenced by 2'] : ['全部 4', '引用 2', '被引用 2'];
    assert.deepEqual(filter.children.map(node => node.textContent), labels);
    const check = key => {
      assert.deepEqual(filter.children.map(node => node.getAttribute('aria-pressed')),
        ['all', 'outgoing', 'incoming'].map(direction => String(direction === key)));
      assert.deepEqual(visible(), key === 'all' ? ['outgoing', 'incoming'] : [key]);
    };
    check('all');
    for (const [index, key] of [[2, 'incoming'], [0, 'all'], [1, 'outgoing']]) {
      filter.children[index].fire('click');
      check(key);
    }
    links = relations(4, 2);
    await load();
    check('outgoing');
    assert.deepEqual(filter.children.map(node => node.textContent.match(/\d+$/)[0]), ['6', '4', '2']);
  });
}

test('search and add work while filtered, and deleting the only backlink restores both groups', async ctx => {
  let links = relations(3, 1);
  const { root, load, filter, sections, visible } = linksPanel('en', async (path, body, method) => {
    if (path.startsWith('/api/links?')) return links;
    if (path.startsWith('/api/search?')) return [{ target_id: 'peer', title: 'New peer' }];
    assert.equal(path, '/api/links');
    if (method === 'DELETE') links = links.filter(link => link.id !== body.id);
    else links.push({ id: 'new', from: card(body.from_id), to: card(body.to_id) });
    return { changed: true };
  });
  await load();
  filter.children[2].fire('click');
  root.children.find(node => node.textContent === linkWords.en.add).fire('click');
  const form = root.children.find(node => node.tag === 'form');
  const input = form.children[0].children[0];
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  input.value = 'peer';
  input.fire('input');
  ctx.mock.timers.tick(1);
  await tick();
  root.descendants('link-pick')[0].fire('click');
  form.fire('submit');
  await tick();
  assert.equal(form.hidden, true);
  assert.deepEqual(visible(), ['incoming']);
  assert.equal(filter.children[1].textContent, 'Links to 4');
  sections()[1].descendants('link-row')[0].children[1].fire('click');
  await tick();
  assert.equal(filter.hidden, true);
  assert.deepEqual(visible(), ['outgoing', 'incoming']);
  assert.equal(sections()[0].descendants('link-row').length, 4);
  assert.equal(sections()[1].descendants('link-row').length, 0);
});

test('board and direction counts use tabular figures and larger touch controls', () => {
  const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');
  assert.match(css, /\.review-stats-strip\s*\{[^}]*font-variant-numeric:\s*tabular-nums/);
  for (const selector of ['.review-status-pills .pill', '.links-direction-filter .pill']) {
    const rules = [...css.matchAll(/([^{}]+)\{([^{}]+)\}/g)].filter(([, selectors]) => selectors.includes(selector));
    assert.ok(rules.some(([, , rule]) => rule.includes('min-height: 36px') && rule.includes('tabular-nums')));
    assert.ok(rules.some(([, , rule]) => rule.includes('min-height: 44px')));
  }
});
