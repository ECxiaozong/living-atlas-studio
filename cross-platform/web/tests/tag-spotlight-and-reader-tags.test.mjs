import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { renderReaderStatusStrip } from '../board-edits.js';
import { renderSpotlightControls, spotlightCards } from '../board-filter.js';
import { Element, setup } from './editor-dom.mjs';

const tags = (...names) => names.map(name => ({ name }));
const reserved = ['待定', '待确认', '未定稿', '已定稿', '已确认', '风险', '砍项',
  'pending', 'final', 'risk', 'cut', ' Pending ', '', '  ', '__private', 'internal:layout'];
const literal = '<notes title="$&">';

function controls(board, locale = 'en') {
  const strip = new Element('div');
  let filter;
  let result;
  function render(next) {
    filter = next;
    result = spotlightCards(board, filter);
    renderSpotlightControls(strip, filter, result, locale, render);
  }
  render({});
  return {
    strip, render,
    preset: key => strip.children.find(node => node.getAttribute('data-preset') === key),
    names: () => strip.descendants('spotlight-tag').map(pill => pill.textContent),
    count: () => strip.descendants('filter-match-count')[0]?.children[0].textContent,
    ids: () => [...result.matching],
    spotlightTag: tag => render({ ...filter, tag }),
  };
}

test('empty, untagged, and status-only boards render no custom tag controls', () => {
  setup();
  for (const cards of [[], [{ id: 'a' }], [{ id: 'a', tags: [...tags(...reserved), { name: 'hidden', internal: true }] }]]) {
    const ui = controls({ cards });
    assert.deepEqual(ui.names(), []);
    assert.equal(ui.count(), undefined);
    assert.deepEqual(ui.strip.children.map(node => node.getAttribute('data-preset')),
      ['all', 'pending', 'risk', 'final', 'core', 'cut', 'annotated']);
  }
});

test('tag chips count each card once, break ties by name, and toggle the exact stored tag', () => {
  setup();
  const cards = [
    { id: 'a', tags: tags('Zebra', 'Zebra', 'Quartz', literal, ...reserved) },
    { id: 'b', tags: [...tags('Alpha', 'Quartz'), { name: literal, internal: true }] },
  ];
  for (const order of [cards, [...cards].reverse()]) {
    const ui = controls({ cards: order });
    assert.deepEqual(ui.names(), ['#Quartz', '#' + literal, '#Alpha', '#Zebra']);
    const pill = () => ui.preset('tag:' + literal);
    assert.equal(pill().children.length, 0);
    assert.equal(pill().type, 'button');
    pill().fire('click');
    assert.equal(pill().getAttribute('aria-pressed'), 'true');
    assert.equal(ui.count(), '1 / 2');
    assert.deepEqual(ui.ids(), ['a']);
    pill().fire('click');
    assert.equal(pill().getAttribute('aria-pressed'), 'false');
    assert.equal(ui.count(), undefined);
    assert.deepEqual(ui.ids(), order.map(card => card.id));
  }
});

test('tag, direct region, aliased status, and open reviews intersect and clear together', () => {
  setup();
  const board = {
    regions: [{ id: 'r', title: 'North' }, { id: 's', title: 'South' }],
    cards: [
      { id: 'a', parent_region_id: 'r', tags: tags('Quartz', '待确认') },
      { id: 'b', parent_region_id: 's', tags: tags('Quartz', 'pending') },
      { id: 'c', parent_region_id: 'r', tags: tags('Quartz', 'final') },
      { id: 'd', parent_region_id: 'r', tags: tags('Other', 'pending') },
      { id: 'e', parent_region_id: 'r', tags: tags('Quartz', 'pending') },
    ],
    marks: ['a', 's', 'c', 'd'].map(target_id => ({ target_id, resolved: false })),
  };
  const ui = controls(board);
  ui.preset('tag:Quartz').fire('click');
  ui.preset('pending').fire('click');
  assert.deepEqual(ui.ids(), ['a', 'b', 'e']);
  ui.preset('needsReview').fire('click');
  assert.deepEqual(ui.ids(), ['a', 'b']);
  const region = ui.preset('region');
  assert.deepEqual(region.children.map(option => option.textContent), ['All regions', 'North', 'South']);
  region.value = 'r';
  region.fire('change');
  assert.equal(ui.count(), '1 / 5');
  assert.deepEqual(ui.ids(), ['a']);
  ui.preset('tag:Quartz').fire('click');
  assert.deepEqual(ui.ids(), ['a', 'd']);
  ui.preset('tag:Other').fire('click');
  assert.deepEqual(ui.ids(), ['d']);
  const clear = ui.strip.descendants('filter-clear');
  assert.equal(clear.length, 1);
  clear[0].fire('click');
  assert.equal(ui.count(), undefined);
  assert.deepEqual(ui.ids(), ['a', 'b', 'c', 'd', 'e']);
  assert.equal(ui.preset('region').value, '');
  assert.equal(ui.preset('all').getAttribute('aria-pressed'), 'true');
  assert.ok(ui.strip.children.filter(node => node.tag === 'button' && node !== ui.preset('all'))
    .every(node => node.getAttribute('aria-pressed') === 'false'));
});

for (const [locale, label] of [['en', 'Spotlight cards tagged #'], ['zh', '在画板上筛选标签 #']]) {
  test(`reader tag click closes the reader and spotlights literal text in ${locale}`, () => {
    setup();
    const card = { id: 'a', tags: tags(literal, 'pending') };
    const ui = controls({ cards: [card, { id: 'b', tags: tags(literal, 'final') }] }, locale);
    ui.preset('pending').fire('click');
    const reader = new Element('dialog');
    const { root } = renderReaderStatusStrip({
      locale, getCard: () => card, isPending: () => false,
      closeReader: () => { reader.open = false; },
      spotlightTag: tag => {
        assert.equal(reader.open, false);
        ui.spotlightTag(tag);
      },
    });
    reader.append(root);
    const [pill] = reader.descendants('reader-tag-pill');
    assert.equal(pill.tag, 'button');
    assert.equal(pill.type, 'button');
    assert.equal(pill.children.length, 0);
    assert.equal(pill.textContent, literal);
    assert.equal(pill.title, label + literal);
    assert.equal(pill.getAttribute('aria-label'), pill.title);
    for (let visit = 0; visit < 2; visit++) {
      reader.open = true;
      pill.fire('click');
      assert.equal(reader.open, false);
      assert.equal(ui.preset('tag:' + literal).getAttribute('aria-pressed'), 'true');
      assert.deepEqual(ui.ids(), ['a']);
    }
  });
}

test('board and reader tag rendering use text-only DOM APIs', () => {
  for (const file of ['app.js', 'board-filter.js', 'board-edits.js', 'dom.js']) {
    const source = readFileSync(new URL('../' + file, import.meta.url), 'utf8');
    assert.doesNotMatch(source, /\.innerHTML\b/);
  }
});
