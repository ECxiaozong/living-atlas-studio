import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { studio } from './studio-fixture.mjs';

const css = readFileSync(new URL('../studio.css', import.meta.url), 'utf8');

for (const locale of ['en', 'zh']) {
  test('Outline spotlights only direct members, and the Reader edits Markdown in ' + locale, async t => {
    const { nodes, writes, copy } = await studio(locale);
    const { drawer, filters, world, sheet } = nodes;
    await t.test('region action closes Outline, replaces prior filters, and clears in one click', () => {
      filters.querySelector('[data-preset="risk"]').fire('click');
      document.body.querySelector('.outline-toggle').fire('click');
      assert.equal(drawer.hidden, false);
      const groups = drawer.descendants('outline-head');
      assert.deepEqual(groups.map(head => head.descendants('outline-spotlight').length), [0, 1, 0, 0]);
      assert.equal(groups[0].querySelector('.outline-tour').disabled, false); // Nested tour members only.
      const head = groups[1];
      const spotlight = head.querySelector('.outline-spotlight');
      assert.equal(head.children.indexOf(spotlight), head.children.indexOf(head.querySelector('.outline-tour')) + 1);
      assert.equal(spotlight.type, 'button');
      assert.equal(spotlight.title, locale === 'en' ? 'Spotlight this region' : '聚光灯筛选此大区');
      assert.equal(spotlight.getAttribute('aria-label'), spotlight.title);
      spotlight.fire('click');
      assert.equal(drawer.hidden, true);
      assert.equal(filters.querySelector('.spotlight-region').value, 'East');
      assert.equal(document.activeElement, filters.querySelector('.spotlight-region'));
      assert.equal(filters.querySelector('.filter-match-count').children[0].textContent, '2 / 3');
      assert.deepEqual(world.descendants('spotlight-match').map(card => card.dataset.cardId), ['Map', 'Margin']);
      assert.deepEqual(world.descendants('dim').map(card => card.dataset.cardId), ['Loose']);
      filters.querySelector('.filter-clear').fire('click');
      assert.equal(filters.querySelector('.filter-match-count'), undefined);
      assert.equal(world.descendants('dim').length, 0);
    });

    const caption = () => sheet.querySelector('.reader-reading-meta');
    const edit = () => {
      sheet.querySelectorAll('button').find(node => node.textContent === copy.editCard).fire('click');
      return sheet.querySelector('textarea');
    };
    const units = (n, mins) => locale === 'zh' ? n + ' 字 · 约 ' + mins + ' 分钟' : n + ' words · ~' + mins + ' min';
    await t.test('input updates one reserved caption and cancel restores the full saved reading stats', () => {
      world.querySelector('.card-title').fire('click');
      assert.equal(caption().textContent, units(3, 1)); // Includes the question in reading mode.
      for (const dismiss of ['button', 'escape', 'back']) {
        const textarea = edit();
        const meta = caption();
        assert.equal(meta.textContent, units(2, 1));
        for (const [value, expected] of [['', ''], ['地'.repeat(301) + ' **field notes**', units(303, 2)], ['---', '']]) {
          textarea.value = value;
          textarea.fire('input');
          assert.equal(caption(), meta);
          assert.equal(meta.textContent, expected);
        }
        if (dismiss === 'button') sheet.querySelector('.sheet-head').querySelector('button').fire('click');
        else if (dismiss === 'escape') assert.ok(sheet.fire('cancel').defaultPrevented);
        else window.dispatchEvent(new Event('atlas-system-back', { cancelable: true }));
        assert.equal(sheet.open, true);
        assert.equal(sheet.classList.contains('card-reader-sheet'), true);
        assert.equal(caption().textContent, units(3, 1));
      }
      assert.deepEqual(writes, []);
      sheet.querySelector('.sheet-head').querySelector('button').fire('click');
    });

    await t.test('an initially empty card gains a live caption and cancel leaves the saved Reader empty', () => {
      world.descendants('card-title').find(node => node.textContent === 'Loose').fire('click');
      assert.equal(caption(), undefined);
      const textarea = edit();
      assert.equal(document.activeElement, textarea);
      assert.equal(caption().textContent, '');
      textarea.value = 'Field notes';
      textarea.fire('input');
      assert.equal(caption().textContent, units(2, 1));
      sheet.fire('cancel');
      assert.equal(caption(), undefined);
      assert.equal(sheet.classList.contains('card-reader-sheet'), true);
      assert.deepEqual(writes, []);
      sheet.querySelector('.sheet-head').querySelector('button').fire('click');
    });

    await t.test('only Mod+Enter submits the current revision and saves the editor text once', async () => {
      world.querySelector('.card-title').fire('click');
      for (const [i, mod] of ['ctrlKey', 'metaKey'].entries()) {
        const textarea = edit();
        textarea.value = 'New revision ' + i;
        textarea.fire('input');
        const enter = flags => textarea.fire('keydown', { key: 'Enter', ...flags }).defaultPrevented;
        for (const flags of [{}, { [mod]: true, isComposing: true }, { [mod]: true, keyCode: 229 },
          { [mod]: true, shiftKey: true }, { [mod]: true, altKey: true }]) assert.equal(enter(flags), false);
        assert.ok(enter({ [mod]: true, repeat: true }));
        assert.equal(writes.length, i);
        assert.ok(enter({ [mod]: true }));
        assert.ok(enter({ [mod]: true }));
        await tick();
        assert.equal(writes.length, i + 1);
        assert.deepEqual(writes[i], { id: 'Map', title: 'Map', body_markdown: textarea.value, expected_revision: 3 + i });
        assert.equal(sheet.classList.contains('card-reader-sheet'), true);
        assert.equal(caption().textContent, units(4, 1));
      }
    });
  });
}

test('empty editor captions reserve their line and counts use tabular digits', () => {
  assert.match(css, /\.reader-reading-meta:empty\s*\{[^}]*visibility:\s*hidden/);
  const rule = css.match(/\.reader-reading-meta\s*\{([^}]*)\}/)[1];
  assert.match(rule, /font-variant-numeric:\s*tabular-nums/);
  assert.match(rule, /line-height:\s*1\.4;\s*min-height:\s*1\.4em/);
});
