import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');

// Keep the enclosing media query with each declaration. Selectors can contain
// hex-like IDs, so only inspect declaration values for colors.
function declarations(css) {
  const result = [];
  const blocks = [];
  const source = css.replace(/\/\*[\s\S]*?\*\//g, '');
  let start = 0;
  for (const token of source.matchAll(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[{};]/g)) {
    const delimiter = token[0];
    if (delimiter.startsWith('"') || delimiter.startsWith("'")) continue;
    const chunk = source.slice(start, token.index).trim();
    start = token.index + 1;
    if (delimiter === '{') {
      blocks.push(chunk);
      continue;
    }
    if (chunk) {
      const colon = chunk.indexOf(':');
      assert.ok(colon > 0, chunk);
      result.push({
        selector: blocks.at(-1), context: blocks.slice(0, -1),
        property: chunk.slice(0, colon).trim(), value: chunk.slice(colon + 1).trim(),
      });
    }
    if (delimiter === '}') assert.ok(blocks.pop(), 'Unexpected closing brace');
  }
  assert.equal(blocks.length, 0, 'Unclosed CSS block');
  return result;
}

const rules = declarations(css);
const rawColor = /#(?:[\da-f]{3,4}|[\da-f]{6}|[\da-f]{8})\b|\brgba?\s*\(/i;
const theme = new Set([':root', ':root[data-theme="dark"]', '[data-theme="dark"]']);
const cinema = new Set(['.media-theater', '.media-theater::backdrop',
  '.media-theater .theater-close', '.media-theater .theater-close:hover']);

test('studio colors come from theme tokens except for the QR plaque and cinema controls', () => {
  const leaks = rules.filter(({ selector, property, value }) => {
    if (!rawColor.test(value)) return false;
    if (theme.has(selector) && property.startsWith('--')) return false;
    if (selector === '.lan-share-qr' && property === 'background' && value === '#fff') return false;
    return !cinema.has(selector);
  });
  assert.deepEqual(leaks, []);
});

function valuesFor(selector, property, context) {
  return rules.filter(rule => rule.selector.split(/,\s*/).includes(selector)
    && rule.property === property && rule.context.join(' ') === context).map(rule => rule.value);
}

test('bottom drawers, sheets (including widgets), and the capture dock clear the gesture inset', () => {
  const mobile = '@media (max-width: 839px)';
  const safeBottom = /max\(\s*\d+px,\s*env\(safe-area-inset-bottom\)\s*\)/;
  for (const selector of ['.drawer', '.sheet', '.sheet.widget']) {
    assert.match(valuesFor(selector, 'padding-bottom', mobile).at(-1) ?? '', safeBottom, selector);
  }
  // At the narrower breakpoint a four-sided shorthand replaces drawer padding.
  const narrow = valuesFor('.drawer', 'padding', '@media (max-width: 680px)').at(-1);
  assert.match(narrow, /env\(safe-area-inset-right\)\)\s+max\(\d+px,\s*env\(safe-area-inset-bottom\)\)/);
  assert.match(valuesFor('.capture-dock', 'bottom', '').at(-1) ?? '', safeBottom);
});

test('reduced motion disables drawer, sheet, and capture button movement', () => {
  const reduced = '@media (prefers-reduced-motion: reduce)';
  for (const selector of ['.drawer', '.sheet', '.quick-capture-fab']) {
    for (const property of ['animation', 'transition']) {
      assert.equal(valuesFor(selector, property, reduced).at(-1), 'none', selector);
    }
  }
  assert.equal(valuesFor('.quick-capture-fab:hover', 'transform', reduced).at(-1), 'none');
});

test('reader and tour counters use tabular digits and their controls fit touch screens', () => {
  const compact = '@media (pointer: coarse), (max-width: 839px)';
  for (const selector of ['.reader-position', '.tour-position']) {
    assert.equal(valuesFor(selector, 'font-variant-numeric', '').at(-1), 'tabular-nums');
  }
  for (const selector of ['.reader-pager .button', '.reader-toc-pill', '.tour-controls .button', '.filter-frame', '.history-jump']) {
    assert.equal(valuesFor(selector, 'min-height', compact).at(-1), '44px');
    assert.equal(valuesFor(selector, 'min-width', compact).at(-1), '44px');
  }
  assert.match(valuesFor('.tour-controls', 'bottom', '').at(-1), /env\(safe-area-inset-bottom\)/);
});
