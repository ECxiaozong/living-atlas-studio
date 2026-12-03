import assert from 'node:assert/strict';
import test from 'node:test';
import { words } from '../logic.js';
import { openQuickCaptureSheet, parseCaptureTags } from '../quick-capture.js';
import { countReadableUnits, formatReadingMeta } from '../reader-stats.js';
import { Element, setup } from './editor-dom.mjs';
import { offlineShare } from './offline-share.mjs';

function capture(cards, language) {
  setup();
  const dialog = new Element('dialog');
  const submissions = [];
  openQuickCaptureSheet({
    board: { canvas: { id: 'board' }, cards }, viewportCenter: { x: 0, y: 0 }, copy: words[language],
    openSheet(_, form) { dialog.append(form); }, onClose() {}, onSubmit(payload) { submissions.push(payload); },
  });
  const [form] = dialog.children;
  const [group] = form.descendants('capture-tags');
  const [label, row] = group.children;
  const [input] = label.children;
  const type = value => { input.value = value; input.fire('input'); };
  return { form, label, row, input, type, submissions };
}

test('capture parses optional hashes, mixed commas, duplicates and quoted tag names in first-seen order', () => {
  assert.deepEqual(parseCaptureTags(' , # ,， '), []);
  assert.deepEqual(parseCaptureTags(' # Field notes, 地图，Field notes, # 地图, C#, "<one, two>" '),
    ['Field notes', '地图', 'C#', '<one, two>']);
});

test('capture chips use board frequency, follow typing and toggle the submitted tags', () => {
  const names = ['z', 'i', 'h', 'g', 'f', 'e', 'd', 'c', 'b', 'a'];
  const cards = [names, ['z', 'b'], ['<a,b>', 'z', '<a,b>'], ['<a,b>']].map((names, index) => ({
    id: String(index), x: 600, y: 600, width: 254, height: 136,
    tags: [...names.map(name => ({ name })), { name: '待定' }, { name: 'internal:seed' }],
  }));
  const { form, row, input, type, submissions } = capture(cards, 'en');
  const chips = row.children;
  assert.deepEqual(chips.map(chip => chip.textContent), ['z', '<a,b>', 'b', 'a', 'c', 'd', 'e', 'f']);
  assert.ok(chips.every(chip => chip.type === 'button' && !chip.children.length));
  type('  # z， new , #z');
  assert.equal(chips[0].getAttribute('aria-pressed'), 'true');
  chips[0].fire('click');
  assert.equal(input.value, 'new');
  assert.equal(chips[0].getAttribute('aria-pressed'), 'false');
  chips[1].fire('click');
  chips[2].fire('click');
  assert.equal(chips[1].getAttribute('aria-pressed'), 'true');
  const body = form.children.find(child => child.children[0]?.tag === 'textarea').children[0];
  body.value = 'Capture';
  form.descendants('status-chip')[0].fire('click');
  form.requestSubmit();
  assert.equal(submissions.length, 1);
  assert.deepEqual(submissions[0].tags, ['new', '<a,b>', 'b']);
  assert.equal(submissions[0].status, '待定');
});

test('boards without custom tags show just the optional localized text field', () => {
  for (const [language, labelText] of [['en', 'Tags (comma-separated, optional)'], ['zh', '标签（逗号分隔，可选）']]) {
    for (const cards of [[], [{ tags: [{ name: '风险' }, { name: 'hidden', internal: true }] }]]) {
      const { label, row, input } = capture(cards, language);
      assert.equal(label.tag, 'label');
      assert.equal(label.textContent, labelText);
      assert.equal(input.type, 'text');
      assert.equal(row, undefined);
    }
  }
});

test('offline reading meta follows the rendered body and matches Studio in Chinese and English', () => {
  const title = { matches: () => true, cloneNode: () => 'Long title with tags' };
  const paragraph = value => ({ matches: () => false, cloneNode: () => value });
  const image = { matches: () => false, cloneNode() {
    const img = new Element('img');
    img.alt = 'Descriptive image title';
    return img;
  } };
  for (const lang of ['zh-Hans', 'en-US']) {
    const { nodes, eligible, other } = offlineShare([], lang);
    const meta = nodes['#reader-reading-meta'];
    for (const text of ['山'.repeat(420), 'word', '地图かなカー한글𠮷 Cafe\u0301 12 can’t', 'map '.repeat(221)]) {
      eligible.children = [title, paragraph(text)];
      other.children = [title, image];
      eligible.click();
      assert.equal(meta.hidden, false);
      assert.equal(meta.textContent, formatReadingMeta(countReadableUnits(text), lang));
      nodes['#reader-next'].click();
      assert.equal(meta.hidden, true);
      assert.equal(meta.textContent, '');
      nodes['#reader-prev'].click();
      assert.equal(meta.hidden, false);
      nodes.dialog.close();
      assert.equal(meta.hidden, true);
    }
    eligible.children = [title];
    eligible.click();
    assert.ok(meta.hidden);
    assert.equal(meta.textContent, '');
    nodes.dialog.close();
    eligible.children = [title, { tagName: 'TEMPLATE', matches: () => false, content: paragraph('Observation') }];
    eligible.click();
    assert.equal(meta.textContent, formatReadingMeta(countReadableUnits('Observation'), lang));
  }
});
