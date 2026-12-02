import assert from 'node:assert/strict';
import test from 'node:test';
import { buildBoardOutline, formatOutlineMarkdown, renderBoardOutline } from '../board-outline.js';
import { cardLinks, linkWords } from '../card-links.js';
import { words } from '../logic.js';
import { Element, makeDocument } from './editor-dom.mjs';

const board = {
  canvas: { title: 'Field\n atlas' },
  regions: [{ id: 'ridge', title: 'North\r\n ridge', x: 0, y: 0 }],
  cards: [
    { id: 'sample', parent_region_id: 'ridge', title: 'Rock\n sample', tags: [{ name: '风险' }, { name: 'Field\n notes' }] },
    { id: 'water', parent_region_id: 'ridge', title: 'Water' },
    { id: 'loose', title: 'Rock layers' },
    { id: 'closed', title: 'Rock pool' },
  ],
  marks: ['ridge', 'sample', 'sample', 'water', 'loose'].map(target_id => ({ target_id })),
};
const options = { boardTitle: board.canvas.title, query: ' Rock ', onlyOpenReviews: true, t: words.en };
const expected = `# Field atlas

1 region · 2 cards · 4 open reviews · Filter “Rock” · Open reviews only

## North ridge · 3 open reviews

- Rock sample · 风险, Field notes · 2 open reviews

## Ungrouped · 1 open review

- Rock layers · No status · 1 open review
`;

test('Markdown describes the visible placements and their open reviews in reading order', () => {
  const outline = buildBoardOutline(board);
  const original = structuredClone(outline);
  assert.equal(formatOutlineMarkdown(outline, options), expected);
  assert.deepEqual(outline, original);
  assert.equal(formatOutlineMarkdown(outline, { ...options, t: words.zh, boardTitle: ' ', query: '$&' }),
    '# 未命名内容\n\n0 个区域 · 0 张卡片 · 0 条待审阅 · 筛选「$&」 · 仅含待审阅项\n');
});

class OutlineElement extends Element {
  get isConnected() { return Boolean(this.closest('document')); }
  prepend(node) { node.parent = this; this.childNodes.unshift(node); }
  select() { this.setSelectionRange(0, this.value.length); }
}

function mount(ctx, clipboard) {
  globalThis.document = makeDocument(OutlineElement);
  const original = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
  Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { clipboard } });
  ctx.after(() => {
    if (original) Object.defineProperty(globalThis, 'navigator', original);
    else delete globalThis.navigator;
  });
  const root = renderBoardOutline(board, { initialFilter: 'Rock', onlyOpenReviews: true });
  document.append(root);
  const [button] = root.descendants('outline-copy');
  const [input] = root.descendants('outline-filter');
  function filter(query) {
    input.value = query;
    input.fire('input');
  }
  async function click() {
    button.fire('click');
    await new Promise(resolve => setImmediate(resolve));
  }
  return { root, button, filter, click };
}

test('Copy Outline writes the filtered Markdown, briefly confirms, and disables for empty results', async ctx => {
  const writes = [];
  const ui = mount(ctx, { writeText: value => writes.push(value) });
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  await ui.click();
  assert.deepEqual(writes, [expected]);
  assert.equal(ui.button.textContent, 'Copied');
  ctx.mock.timers.tick(2000);
  assert.equal(ui.button.textContent, 'Copy Outline');
  ui.filter('absent');
  assert.equal(ui.button.disabled, true);
  await ui.click();
  assert.deepEqual(writes, [expected]);
  ui.filter('North');
  assert.equal(ui.button.disabled, false);
  assert.equal(renderBoardOutline({}, {}).descendants('outline-copy')[0].disabled, true);
  assert.equal(renderBoardOutline({ regions: board.regions }, {}).descendants('outline-copy')[0].disabled, false);
});

for (const [scenario, clipboard] of [
  ['plain HTTP', undefined],
  ['denied clipboard', { writeText: async () => { throw Error('Denied'); } }],
]) {
  test(scenario + ' selects a read-only manual copy and retries through the legacy clipboard', async ctx => {
    const ui = mount(ctx, clipboard);
    let allowed = false;
    const commands = [];
    document.execCommand = command => { commands.push(command); return allowed; };
    await ui.click();
    const [source] = ui.root.descendants('note-copy-source');
    assert.equal(source.tag, 'textarea');
    assert.equal(source.readOnly, true);
    assert.equal(source.value, expected);
    assert.equal(source.parent.textContent, words.en.copyOutlineManually);
    assert.equal(document.activeElement, source);
    assert.deepEqual([source.selectionStart, source.selectionEnd], [0, expected.length]);
    assert.equal(ui.button.textContent, 'Copy Outline');
    allowed = true;
    await ui.click();
    assert.deepEqual(commands, ['copy', 'copy']);
    assert.equal(ui.root.descendants('note-copy-source').length, 0);
    assert.equal(document.activeElement, ui.button);
    assert.equal(ui.button.textContent, 'Copied');
  });
}

test('a delayed clipboard denial after filtering cannot reveal stale Markdown', async ctx => {
  let deny;
  const ui = mount(ctx, { writeText: () => new Promise((_, reject) => { deny = reject; }) });
  const pending = ui.click();
  ui.filter('absent');
  deny(Error('Denied'));
  await pending;
  assert.equal(ui.button.disabled, true);
  assert.equal(ui.root.descendants('note-copy-source').length, 0);
});

test('card link search marks literal terms in titles and updates accessible connection counts', async ctx => {
  globalThis.document = makeDocument();
  const title = '<script>Rock & roll</script> ROCK';
  const hit = { target_id: 'b', title, canvas_title: 'Field atlas' };
  let links = [{ from: { id: 'a' }, to: { id: 'b' } }, { from: { id: 'a' }, to: { id: 'c' } }];
  const panel = cardLinks({
    cardId: 'a', text: linkWords.en, labels: words.en, isCurrent: () => true, delay: 0,
    request: async path => path.startsWith('/api/links') ? links : [hit],
  });
  await panel.load();
  const headings = () => panel.root.descendants('link-group').map(group => group.children[0].textContent);
  assert.deepEqual(headings(), ['Outgoing · 2', 'Backlinks · 0']);
  links = [{ from: { id: 'b' }, to: { id: 'a' } }];
  await panel.load();
  assert.deepEqual(headings(), ['Outgoing · 0', 'Backlinks · 1']);
  ctx.mock.timers.enable({ apis: ['setTimeout'] });
  const [form] = panel.root.descendants('link-form');
  const input = form.children[0].children[0];
  input.value = 'rock roll';
  input.fire('input');
  ctx.mock.timers.tick(0);
  await new Promise(resolve => setImmediate(resolve));
  const [pick] = panel.root.descendants('link-pick');
  assert.equal(pick.tag, 'button');
  assert.equal(pick.type, 'button');
  assert.equal(pick.getAttribute('aria-pressed'), 'false');
  const [label] = pick.children;
  assert.equal(label.textContent, title);
  assert.deepEqual(label.children.map(node => [node.tag, node.className, node.textContent]), [
    ['mark', 'search-hit', 'Rock'], ['mark', 'search-hit', 'roll'], ['mark', 'search-hit', 'ROCK'],
  ]);
  pick.fire('click');
  assert.equal(pick.getAttribute('aria-pressed'), 'true');
  assert.equal(panel.root.descendants('link-options')[0].hidden, false);
});
