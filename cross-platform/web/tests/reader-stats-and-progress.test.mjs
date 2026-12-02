import assert from 'node:assert/strict';
import { getEventListeners } from 'node:events';
import test from 'node:test';
import { countReadableUnits, createReaderProgressTracker, createReadingMeta, formatReadingMeta } from '../reader-stats.js';
import { makeDocument } from './editor-dom.mjs';

test('empty, whitespace and markup-only cards omit the reading meta', () => {
  for (const source of ['', '  \n\t', '---\n# \n```js\n```']) {
    const stats = countReadableUnits(source);
    assert.deepEqual(stats, { totalUnits: 0, cjkCount: 0, latinWordCount: 0, minutes: 0 });
    for (const lang of ['zh', 'en']) {
      assert.equal(formatReadingMeta(stats, lang), '');
      assert.equal(createReadingMeta(source, lang), null);
    }
  }
});

test('counts ideographs, kana, hangul and Latin or digit tokens at their respective reading rates', () => {
  globalThis.document = makeDocument();
  const examples = [
    ['山'.repeat(420), 420, 0, 2],
    ['Hello!', 0, 1, 1],
    ['reader '.repeat(220), 0, 220, 1],
    ['reader '.repeat(221), 0, 221, 2],
    ['地图かなカナ한글𠮷 Café 2026', 9, 2, 1],
    ['山'.repeat(150) + ' map'.repeat(111), 150, 111, 2],
  ];
  for (const [source, cjkCount, latinWordCount, minutes] of examples) {
    const totalUnits = cjkCount + latinWordCount;
    const stats = countReadableUnits(source);
    assert.deepEqual(stats, { totalUnits, cjkCount, latinWordCount, minutes });
    assert.equal(formatReadingMeta(stats, 'zh'), `${totalUnits} 字 · 约 ${minutes} 分钟`);
    const english = `${totalUnits} ${totalUnits === 1 ? 'word' : 'words'} · ~${minutes} min`;
    assert.equal(formatReadingMeta(stats, 'en'), english);
    const meta = createReadingMeta(source, 'en');
    assert.equal(meta.tag, 'span');
    assert.equal(meta.className, 'reader-reading-meta');
    assert.equal(meta.textContent, english);
  }
});

test('counts Markdown labels and literal fenced code while omitting destinations, markers and fence info', () => {
  const source = ['# 地图', '> 1. **First** [map](https://example.org/long/path)', '- [x] [[card-id|读]]',
    '~~~rust', 'let n = 42;', '~~~'].join('\n');
  assert.deepEqual(countReadableUnits(source), { totalUnits: 8, cjkCount: 3, latinWordCount: 5, minutes: 1 });
});

test('progress tracks scroll position, hides within the fit tolerance or while editing, and detaches', () => {
  const scroll = Object.assign(new EventTarget(), { clientHeight: 200, scrollHeight: 200, scrollTop: 0 });
  const values = new Map();
  const bar = { style: { setProperty: (name, value) => values.set(name, value) } };
  const tracker = createReaderProgressTracker(scroll, bar);
  assert.equal(bar.hidden, true);
  scroll.scrollHeight = 224;
  tracker.update();
  assert.equal(bar.hidden, true);
  scroll.scrollHeight = 225;
  tracker.update();
  assert.equal(bar.hidden, false);
  scroll.scrollHeight = 600;
  for (const [top, ratio] of [[-10, 0], [0, 0], [200, .5], [400, 1], [401, 1]]) {
    scroll.scrollTop = top;
    scroll.dispatchEvent(new Event('scroll'));
    assert.equal(bar.hidden, false);
    assert.equal(values.get('--progress'), String(ratio));
  }
  tracker.setEditing(true);
  scroll.scrollTop = 100;
  scroll.dispatchEvent(new Event('scroll'));
  assert.equal(bar.hidden, true);
  tracker.setEditing(false);
  assert.equal(bar.hidden, false);
  assert.equal(values.get('--progress'), '0.25');
  tracker.destroy();
  assert.equal(getEventListeners(scroll, 'scroll').length, 0);
  scroll.scrollTop = 400;
  scroll.dispatchEvent(new Event('scroll'));
  assert.equal(bar.hidden, true);
  assert.equal(values.get('--progress'), '0.25');
});
