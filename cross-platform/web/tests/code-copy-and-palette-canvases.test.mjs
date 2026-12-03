import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import { studio } from './studio-fixture.mjs';

const raw = '\n\t<sample>& [[literal]]  \n  代码 🧪\n';
const fenced = ['~~~js', raw, '~~~'].join('\n');

test('only the Reader wraps fences, preserves literal code and briefly confirms each copied block', async t => {
  const { nodes } = await studio('en', ({ cards }) => {
    const create = document.createElement;
    document.createElement = tag => {
      const node = create(tag);
      Object.defineProperty(node, 'innerHTML', { set() { assert.fail('Unsafe HTML assignment'); } });
      return node;
    };
    Object.assign(cards[0], {
      question: '~~~\nquestion\n~~~',
      display_markdown: [fenced, '> ~~~<script>\n> nested\n> ~~~', 'Inline `code`'].join('\n\n'),
      ocr: '~~~\nocr\n~~~',
    });
  });
  const { world, sheet } = nodes;
  assert.equal(world.querySelectorAll('pre')[0].querySelector('code').textContent, raw);
  assert.equal(world.descendants('code-block-wrap').length, 0);
  assert.equal(world.descendants('code-copy-btn').length, 0);

  world.descendants('card-title')[0].click();
  const blocks = sheet.descendants('code-block-wrap');
  assert.deepEqual(blocks.map(block => block.querySelector('pre').querySelector('code').textContent),
    ['question', raw, 'nested', 'ocr']);
  assert.equal(sheet.querySelectorAll('script').length, 0);
  assert.equal(sheet.descendants('code-copy-btn').length, blocks.length);
  const buttons = blocks.map(block => block.querySelector('.code-copy-btn'));
  assert.ok(buttons.every(b => b.tag === 'button' && b.type === 'button' && b.textContent === 'Copy code'));

  const copies = [];
  navigator.clipboard = { writeText: async value => copies.push(value) };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  buttons[1].click();
  await settle();
  assert.equal(buttons[1].textContent, 'Copied');
  assert.equal(buttons[2].textContent, 'Copy code');
  t.mock.timers.tick(1000);
  buttons[1].click();
  buttons[2].click();
  await settle();
  assert.deepEqual(copies, [raw, raw, 'nested']);
  t.mock.timers.tick(500);
  assert.equal(buttons[1].textContent, 'Copied');
  t.mock.timers.tick(2000);
  assert.ok(buttons.every(b => b.textContent === 'Copy code'));
});

test('plain HTTP copies from inside the Reader and leaves a manual selection if clipboard access fails', async t => {
  const { nodes } = await studio('zh', ({ cards }) => { cards[0].display_markdown = fenced; });
  assert.equal(location.protocol, 'http:');
  assert.equal(navigator.clipboard, undefined);
  nodes.world.descendants('card-title')[0].click();
  const wrap = nodes.sheet.querySelector('.code-block-wrap');
  const button = wrap.querySelector('.code-copy-btn');
  let allowed = true;
  const copies = [];
  document.execCommand = command => {
    const source = document.activeElement;
    assert.equal(command, 'copy');
    assert.ok(source.readOnly && wrap.contains(source));
    copies.push(source.value.slice(source.selectionStart, source.selectionEnd));
    return allowed;
  };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  button.click();
  await settle();
  assert.equal(button.textContent, '已复制');
  assert.equal(wrap.querySelectorAll('textarea').length, 0);
  allowed = false;
  button.click();
  await settle();
  assert.equal(button.textContent, '复制代码');
  assert.equal(wrap.querySelector('textarea'), document.activeElement);

  allowed = true;
  navigator.clipboard = { writeText: async () => { throw new Error('Clipboard denied'); } };
  button.click();
  await settle();
  assert.deepEqual(copies, [raw, raw, raw]);
  assert.equal(button.textContent, '已复制');
  assert.equal(wrap.querySelectorAll('textarea').length, 0);
  assert.equal(document.activeElement, button);
  t.mock.timers.tick(2500);
  assert.equal(button.textContent, '复制代码');
});

function paletteUI(nodes) {
  const dialog = nodes['command-palette'];
  const input = dialog.querySelector('input');
  return {
    dialog,
    open(modifier) {
      document.fire('keydown', { key: 'k', [modifier]: true });
      assert.ok(dialog.open);
    },
    rows(query) {
      input.value = query;
      input.fire('input');
      return dialog.descendants('palette-result');
    },
  };
}

const aliases = ['switch', 'board', '切换', '画板'];
test('a single canvas never appears as a palette destination', async () => {
  const { nodes } = await studio('en-GB', ({ canvas }) => { canvas.title = 'Field notes'; });
  const palette = paletteUI(nodes);
  palette.open('ctrlKey');
  for (const query of ['', 'Field notes', ...aliases]) {
    const rows = palette.rows(query);
    assert.ok(rows.every(row => row.children[0].textContent !== 'Field notes'));
    assert.ok(rows.every(row => row.children[1].textContent !== 'Switch board'));
  }
  document.fire('keydown', { key: 'Escape' });
});

for (const [locale, action, modifier] of [['zh-CN', '切换画板', 'ctrlKey'], ['en-US', 'Switch board', 'metaKey']]) {
  test('palette shows and switches only to other canvases in ' + locale, async () => {
    let board;
    const { nodes } = await studio(locale, initial => {
      board = initial;
      board.canvas.title = 'Journal';
      board.canvases.push({ id: 'a/b', title: 'Reading notes' }, { id: 'c', title: 'Archive' });
    });
    const loads = [];
    const palette = paletteUI(nodes);
    globalThis.fetch = async path => {
      if (path.startsWith('/api/search?')) return Response.json([]);
      assert.equal(palette.dialog.open, false);
      loads.push(path);
      const id = new URL(path, location.href).searchParams.get('canvas');
      return Response.json({ ...board, canvas: board.canvases.find(canvas => canvas.id === id) });
    };
    palette.open(modifier);
    const destinations = () => palette.rows('').filter(row => row.children[1].textContent === action)
      .map(row => row.children[0].textContent);
    assert.deepEqual(destinations(), ['Reading notes', 'Archive']);
    assert.equal(palette.rows('Journal').length, 0);
    for (const query of aliases) {
      const rows = palette.rows(query).filter(row => ['Reading notes', 'Archive'].includes(row.children[0].textContent));
      assert.equal(rows.length, 2);
      for (const row of rows) {
        assert.ok(row.children[1].descendants('search-hit').some(mark => mark.textContent.toLowerCase() === query));
      }
    }
    const [row] = palette.rows('rEaDiNg');
    assert.deepEqual(row.children[0].descendants('search-hit').map(mark => mark.textContent), ['Reading']);
    row.click();
    await settle();
    assert.equal(palette.dialog.open, false);
    assert.deepEqual(loads, ['/api/board?canvas=a%2Fb']);
    assert.equal(nodes.boards.querySelector('[aria-selected="true"]').textContent, 'Reading notes');
    palette.open(modifier);
    assert.deepEqual(destinations(), ['Journal', 'Archive']);
    document.fire('keydown', { key: 'Escape' });
  });
}
