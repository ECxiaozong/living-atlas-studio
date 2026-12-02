import test from 'node:test';
import assert from 'node:assert/strict';
import { highlightQueryText } from '../dom.js';
import { setup } from './editor-dom.mjs';

function checkHits(text, query, expected) {
  setup();
  const fragment = highlightQueryText(text, query);
  assert.equal(fragment.nodeType, 11);
  assert.equal(fragment.textContent, text);
  assert.deepEqual(fragment.children.map(mark => {
    assert.equal(mark.tag, 'mark');
    assert.equal(mark.className, 'search-hit');
    assert.deepEqual(mark.childNodes.map(node => node.nodeType), [3]);
    return mark.textContent;
  }), expected);
}

test('markup and ampersands in content and queries stay literal text', () => {
  checkHits('<script>R&D</script> &amp;', '<script> &', ['<script>', '&', '&']);
});

test('regular expression operators and backslashes are ordinary search characters', () => {
  const text = '.* [a-z] (a+)+$ {2}|^ \\?';
  checkHits(text, text, ['.*', '[a-z]', '(a+)+$', '{2}|^', '\\?']);
});

test('CJK, accented Latin and astral characters retain their original case and offsets', () => {
  checkHits('İ🌄山峰 Café 山峰 CAFÉ', 'café\t山峰', ['山峰', 'Café', '山峰', 'CAFÉ']);
});

test('at each position the longest matching term wins and later hits cannot overlap it', () => {
  checkHits('AtlasAT AS at', 'at\nATLAS   las\tat\u3000as', ['Atlas', 'AT', 'AS', 'at']);
  checkHits('ababa', 'ba aba', ['aba', 'ba']);
});

test('empty, whitespace-only and unmatched queries return one plain text node', () => {
  setup();
  for (const [text, query] of [['', 'a'], ['<script>&', ''], ['山🌄', ' \t\n'], ['Text', '.*']]) {
    const node = highlightQueryText(text, query);
    assert.equal(node.nodeType, 3);
    assert.equal(node.textContent, text);
  }
});
