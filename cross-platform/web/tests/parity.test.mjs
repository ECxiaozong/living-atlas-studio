import test from 'node:test';
import assert from 'node:assert/strict';
import { inlineJumps, regionTour, resolveJump, returnStack } from '../atlas-jump.js';
import { freehandPath, simplifyStroke } from '../freehand.js';
import { backLayer, STRINGS } from '../logic.js';

class Node {
  constructor(tag) { this.tag = tag; }
  children = [];
  dataset = {};
  style = { setProperty() {} };
  textContent = '';
  classList = { add() {}, remove() {} };
  handlers = new Map();
  captures = new Set();
  append(...nodes) { this.children.push(...nodes); }
  setAttribute(key, value) { this[key] = value; }
  addEventListener(name, callback) { this.handlers.set(name, callback); }
  fire(type, event) { this.handlers.get(type)?.({ type, ...event }); }
  setPointerCapture(id) { this.captures.add(id); }
  hasPointerCapture(id) { return this.captures.has(id); }
  getBoundingClientRect() { return { left: 10, top: 20 }; }
  closest() { return null; }
  contains(node) { return node === this || this.children.some(c => c instanceof Node && c.contains(node)); }
  remove() {}
  nodes(tag) { return [this, ...this.children.flatMap(c => c instanceof Node ? c.nodes() : [])].filter(n => !tag || n.tag === tag); }
  get text() { return this.textContent + this.children.map(n => typeof n === 'string' ? n : n.text).join(''); }
}

globalThis.window = new Node('window');
globalThis.location = { protocol: 'http:' };
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: 'Studio' }, configurable: true });
globalThis.document = { createElement: tag => new Node(tag), createElementNS: (_, tag) => new Node(tag) };
const { markdown } = await import('../markdown.js');
const { cameraController, sketchLayer } = await import('../canvas.js');

test('Markdown renders safe jump buttons in paragraphs and tables and preserves literal code', () => {
  const md = '[[One]] **[[Two|<notes>]]** [Read](#atlas:Three) and [[unfinished\n\n' +
    '| Stop | Notes |\n| --- | --- |\n| [[Two|Table alias]] | `a|[[skip]]` |\n\n' +
    '``start `\n[[One]]`` then `[Skip](#atlas:Two)`\n\n~~~md\n[[Three]]\n~~~';
  const tree = markdown(md, '');
  assert.deepEqual(tree.nodes('button').map(b => [b.dataset.atlasTarget, b.text, b.type, b.className]), [
    ['One', '↗ One'], ['Two', '↗ <notes>'], ['Three', '↗ Read'], ['Two', '↗ Table alias'],
  ].map(pair => [...pair, 'button', 'atlas-jump-pill']));
  assert.equal(tree.nodes('strong')[0].nodes('button').length, 1);
  assert.equal(tree.nodes('td').length, 2);
  assert.equal(tree.nodes('td')[0].nodes('button').length, 1);
  assert.match(tree.text, /and \[\[unfinished/);
  assert.deepEqual(tree.nodes('code').map(node => node.text), ['a|[[skip]]', 'start `\n[[One]]', '[Skip](#atlas:Two)', '[[Three]]']);
  assert.deepEqual([...inlineJumps('![alt](#atlas:One) [web](https://example.invalid)')], []);
});

test('jump resolution considers all IDs first, then exact titles, then unique substrings', () => {
  const regions = [{ id: 'r', title: '   Blue   Room ' }, { id: 's', title: 'Room Two' }, { id: 'z', title: 'card' }];
  const cards = [{ id: 'card', placement_id: 'p', title: 'Blue Room' }, { id: 'q', title: 'Note' }, { id: 'b', title: 'Other Note' }];
  const scene = { regions, cards };
  for (const [query, item] of [['r',regions[0]], ['card',cards[0]], ['p',cards[0]], ['BLUE  room',regions[0]],
    ['blue',regions[0]], [' Note ',cards[1]], ['ther',cards[2]], ['ot',undefined], ['absent',undefined], ['',undefined]]) {
    assert.equal(resolveJump(scene,query),item,query);
  }
});

test('return poses are snapshots, bounded at 20 and cleared between boards', () => {
  const stack = returnStack(), pose = { x: 0, y: 4, zoom: 0.7 };
  for (let i = 0; i < 24; i++) { pose.x = i; stack.push(pose, String(i)); }
  for (let i = 23; i >= 4; i--) assert.deepEqual(stack.pop(), { x: i, y: 4, zoom: 0.7, label: String(i) });
  assert.equal(stack.peek(), undefined);
  stack.push(pose,'Agenda'); stack.clear();
  assert.equal(stack.pop(), undefined);
});

test('region tour traverses nested members in visual order and follows each linked stop once', () => {
  const regions = [{ id:'r' }, { id:'child', parent_region_id:'r' }, { id:'external' }];
  const cards = [{ id:'b', y:4, x:2 }, { id:'a', y:4, x:2 }, { id:'c', y:4, x:-1 }, { id:'d', y:0, x:0 }]
    .map(c => ({ ...c, parent_region_id: c.id === 'a' ? 'child' : 'r' }));
  cards.push({ id:'outside', parent_region_id:'external' });
  const ids = () => regionTour({ cards, regions },'r').map(stop => stop.id);
  assert.deepEqual(ids(), ['d','c','a','b']);
  cards[3].display_markdown = '```\n[[b]]\n```\n[[outside|Begin]]';
  cards[2].title = '[Region](#atlas:external)';
  cards[0].display_markdown = '[[outside]] [[r]] [[absent]]';
  assert.deepEqual(ids(), ['r','outside','external']);
});

test('pressure outlines are smooth, tapered and more than twice as thick at full pressure', () => {
  const points = Array.from({ length:7 },(_,i) => ({ x:i*8, y:0 }));
  const path = p => freehandPath(points.map(v => ({ ...v, p })),3);
  const radii = d => [...d.matchAll(/Q[-\d.]+,([-\d.]+)/g)].map(m => Number(m[1]));
  const low = radii(path(0.05)), high = radii(path(1));
  assert.equal(high.length,14);
  assert.ok(high[3] > 2*low[3] && high[0] < high[3] && high[6] < high[3]);
  assert.equal(freehandPath(points.map((v,i) => i === 3 ? { ...v, p:1 } : v),3),path(1));
  const legacy = freehandPath(points,3);
  assert.match(legacy,/^M.*Q.*Z$/);
  assert.notEqual(legacy,path(1));
  const [layer] = sketchLayer([{ id:'stroke',kind:'freehand',points,ink:'red',strokeWidth:3 }]);
  const shape = layer.children.at(-1);
  assert.equal(shape.d,legacy);
  assert.equal(shape.fill,'var(--red)');
  const peak = [{x:0,y:0,p:.1},{x:.1,y:0,p:.9},{x:.2,y:0,p:.1}];
  assert.deepEqual(simplifyStroke(peak,2),peak);
});

test('stylus capture commits world samples, touch omits pressure, pinch and cancel discard previews', () => {
  let mode = 'pen';
  const commits = [], erased = [];
  globalThis.requestAnimationFrame = () => 1;
  globalThis.cancelAnimationFrame = () => {};
  const view = new Node('view'), world = new Node('world');
  const controller = cameraController(view,world,() => {},{
    mode: () => mode, ink: () => 'ocean', add: (...args) => commits.push(args), erase: ids => erased.push(ids),
  });
  controller.set({x:5,y:10,zoom:2});
  const event = (id, x, y, pointerType, pressure) => ({
    pointerId:id, clientX:x, clientY:y, pointerType, pressure, target:view, button:0,
  });
  const pen = event(1,25,40,'pen',.2), end = event(1,45,50,'pen',.9);
  view.fire('pointerdown',pen); view.fire('pointermove',end); window.fire('pointerup',{...end,pressure:0});
  assert.deepEqual(commits[0],[[{x:5,y:5,p:.2},{x:15,y:10,p:.9}],'ocean',2.4]);
  const touch = event(2,30,40,'touch',.5);
  view.fire('pointerdown',touch); window.fire('pointerup',touch);
  assert.equal(commits.length,1);
  const touchEnd = {...touch, clientX:34};
  view.fire('pointerdown',touch); window.fire('pointerup',touchEnd);
  assert.deepEqual(commits[1][0],[{x:7.5,y:5},{x:9.5,y:5}]);
  view.fire('pointerdown',touch);
  const second = event(3,60,40,'touch',.5);
  view.fire('pointerdown',second); view.fire('pointermove',{...second,clientX:90});
  assert.ok(controller.get().zoom > 2);
  window.fire('pointerup',second); window.fire('pointerup',touch);
  view.fire('pointerdown',pen); window.fire('pointercancel',end);
  assert.equal(commits.length,2);
  mode = 'eraser';
  const shape = new Node('path'); shape.dataset.sketchId = 'shape'; world.append(shape);
  document.elementsFromPoint = x => x > 30 && x < 40 ? [shape] : [];
  view.fire('pointerdown',pen); view.fire('pointermove',end); window.fire('pointerup',end);
  assert.deepEqual(erased,[['shape']]);
});

test('Android Back dismisses one surface at a time before leaving the board', () => {
  const order = ['lightbox','palette','sheet','drawer','more','sketch','tour'];
  const state = { ...Object.fromEntries(order.map(name => [name,true])), page:'settings' };
  for (const name of order) { assert.equal(backLayer(state),name); state[name] = false; }
  for (const page of ['settings','marks','workbench']) assert.equal(backLayer({page}),'page');
  assert.equal(backLayer({page:'board'}),null);
  assert.deepEqual(Object.keys(STRINGS.zh).sort(),Object.keys(STRINGS.en).sort());
});

test('native pen and eraser route to the registered commands with original JSON', async () => {
  const calls = [];
  window.__TAURI__ = { core: { invoke: async (...args) => { calls.push(args); return { status:200, body:'{}' }; } } };
  const {request} = await import('../transport.js?parity-native');
  const stroke = { canvas_id:'atlas', ink:'ink', strokeWidth:2, points:[{x:2,y:3},{x:4,y:5,p:0.7}] };
  await request('/api/sketches',stroke);
  await request('/api/sketches',{canvas_id:'atlas',id:'s'},'DELETE');
  assert.deepEqual(calls.map(([cmd,args]) => [cmd,JSON.parse(args.body)]),[
    ['atlas_add_sketch',stroke], ['atlas_delete_sketch',{canvas_id:'atlas',id:'s'}],
  ]);
  delete window.__TAURI__;
});
