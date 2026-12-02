import test from 'node:test';
import assert from 'node:assert/strict';
import { applyTag, envelope, languageFor, matchesFilter, statuses, tagLabel, tableWidths, widgetMessage, words, zoomAt } from '../logic.js';

test('lifecycle statuses replace every alias and preserve additive tags in order', () => {
  const [pending, final, cut] = statuses;
  const core = { name: '核心', color: 'slate' };
  const risk = { name: '风险', color: 'terracotta' };
  const original = [core, { ...pending, name: '未定稿' }, risk, { ...final, name: '已确认' }];
  const next = applyTag(original, final);
  assert.deepEqual(next, [core, final, risk]);
  assert.deepEqual(applyTag(next, cut), [core, cut, risk]);
  assert.deepEqual(applyTag([core, cut, risk], pending), [core, pending, risk]);
  assert.deepEqual(applyTag(next, core), next);
  assert.equal(original.length, 4);
});

test('spotlight groups aliases and locates review and sketch targets', () => {
  const pending = { id: 'c1', parent_region_id: 'r', tags: [{ name: '未定稿', color: 'ochre' }, { name: '风险', color: 'terracotta' }] };
  const final = { id: 'c2', tags: [{ name: '已确认', color: 'sage' }, { name: '核心机制', color: 'slate' }] };
  const cut = { id: 'c3', tags: [{ name: '砍项', color: 'plum' }] };
  const free = { id: 'c4' };
  const marks = [{ target_id: 'r' }];
  const stickers = [{ target_card_id: 'c3' }];
  const cards = [pending, final, cut, free];
  for (const [filter, ids] of Object.entries({
    all: ['c1', 'c2', 'c3', 'c4'], pending: ['c1'], risk: ['c1'], final: ['c2'], core: ['c2'], cut: ['c3'], annotated: ['c1', 'c3'],
  })) {
    assert.deepEqual(cards.filter(card => matchesFilter(card, filter, marks, stickers)).map(card => card.id), ids);
  }
});

test('locale dictionaries are aligned and status labels retain data-language identifiers', () => {
  assert.deepEqual(Object.keys(words.zh).sort(), Object.keys(words.en).sort());
  assert.equal(languageFor('zh-Hans-CN'), 'zh');
  assert.equal(languageFor('zh-TW'), 'zh');
  assert.equal(languageFor('en-GB'), 'en');
  assert.equal(languageFor('ja-JP'), 'en');
  for (const language of Object.values(words)) assert.ok(Object.values(language).every(word => word.trim().length));
  assert.equal(tagLabel({ name: '已确认', color: 'sage' }, 'en'), 'Final');
  assert.equal(tagLabel({ name: '已确认', color: 'sage' }, 'zh'), '已确认');
});

test('content controls table distribution and zoom preserves the point under the cursor', () => {
  const widths = tableWidths([['ID', '状态', '详细内容'], ['1', '待定', '反复校对表格内容'.repeat(15)]], 630);
  assert.ok(widths[2] > widths[0] * 2);
  assert.ok(Math.abs(widths.reduce((sum, w) => sum + w, 0) - 630) < 1e-9);
  const camera = { x: 8, y: -20, zoom: 0.5 };
  const next = zoomAt(camera, 2, 78, 90);
  assert.equal((78 - camera.x) / camera.zoom, (78 - next.x) / next.zoom);
  assert.equal((90 - camera.y) / camera.zoom, (90 - next.y) / next.zoom);
});

test('widget routing accepts only the registered embedded frame and v1 messages', () => {
  const frame = {};
  for (const type of ['ready', 'save', 'createMark', 'resolveMark', 'focusTarget', 'roomChanged', 'notify']) {
    const data = { atlasWidget: envelope(type) };
    assert.equal(widgetMessage({ source: frame, origin: 'null', data }, frame), data.atlasWidget);
    assert.equal(widgetMessage({ source: {}, origin: 'null', data }, frame), null);
    assert.equal(widgetMessage({ source: frame, origin: 'https://external.invalid', data }, frame), null);
  }
  assert.equal(widgetMessage({ source: frame, origin: 'null', data: { atlasWidget: envelope('init') } }, frame), null);
  assert.equal(widgetMessage({ source: frame, origin: 'null', data: { atlasWidget: { protocol: 'future', type: 'ready' } } }, frame), null);
});
