import { heightOf, widthOf } from './canvas.js';
import { lifecycle } from './logic.js';
import { element } from './markdown.js';
import { screenToWorld } from './board-edits.js';

const size = { width: 220, height: 138 };
const svg = (tag, attributes) => {
  const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
  return node;
};

export function minimapTransform(bounds, size, padding = 8) {
  const sx = (size.width - 2 * padding) / Math.max(1, bounds.width);
  const sy = (size.height - 2 * padding) / Math.max(1, bounds.height);
  const scale = Math.min(sx, sy);
  return {
    scale,
    x: (size.width - bounds.width * scale) / 2 - bounds.x * scale,
    y: (size.height - bounds.height * scale) / 2 - bounds.y * scale,
  };
}

export function worldToMinimap(point, transform) {
  return { x: point.x * transform.scale + transform.x, y: point.y * transform.scale + transform.y };
}

export function minimapToWorld(point, transform) {
  return { x: (point.x - transform.x) / transform.scale, y: (point.y - transform.y) / transform.scale };
}

export function minimapViewport(camera, viewport, transform) {
  return {
    ...worldToMinimap(screenToWorld({ x: 0, y: 0 }, camera), transform),
    width: viewport.width / camera.zoom * transform.scale,
    height: viewport.height / camera.zoom * transform.scale,
  };
}

export function cameraFromMinimap(point, offset, transform, viewport, zoom) {
  const center = minimapToWorld({ x: point.x - offset.x, y: point.y - offset.y }, transform);
  return { x: viewport.width / 2 - center.x * zoom, y: viewport.height / 2 - center.y * zoom, zoom };
}

function contentBounds(items) {
  let x = Infinity, y = Infinity, right = -Infinity, bottom = -Infinity;
  for (const item of items) {
    x = Math.min(x, item.x);
    y = Math.min(y, item.y);
    right = Math.max(right, item.x + widthOf(item));
    bottom = Math.max(bottom, item.y + heightOf(item));
  }
  return { x, y, right, bottom };
}

function boundsOf(content, camera, viewport) {
  const start = screenToWorld({ x: 0, y: 0 }, camera);
  const end = screenToWorld({ x: viewport.width, y: viewport.height }, camera);
  const x = Math.min(start.x, content.x);
  const y = Math.min(start.y, content.y);
  return { x, y, width: Math.max(end.x, content.right) - x, height: Math.max(end.y, content.bottom) - y };
}

function cardColor(card) {
  const tags = card.tags || [];
  if (tags.some(tag => tag.name === '砍项')) return 'cut';
  if (tags.some(tag => tag.name === '风险')) return 'risk';
  return lifecycle[tags.find(tag => Object.hasOwn(lifecycle, tag.name))?.name] || 'neutral';
}

export function createMinimap({ view, camera, text }) {
  const root = element('aside', 'minimap');
  const toggle = element('button', 'button minimap-toggle', text);
  const map = svg('svg', { id: 'board-minimap', viewBox: `0 0 ${size.width} ${size.height}`, tabindex: '0', role: 'group', 'aria-label': text });
  const items = svg('g', { 'aria-hidden': 'true' });
  const outline = svg('rect', { class: 'minimap-viewport', rx: 2, 'aria-hidden': 'true' });
  map.append(items, outline);
  toggle.type = 'button';
  toggle.setAttribute('aria-controls', 'board-minimap');
  toggle.setAttribute('aria-keyshortcuts', 'M');
  root.append(map, toggle);

  const narrow = matchMedia('(max-width: 680px)');
  let open = !narrow.matches;
  let canvasId;
  let content = contentBounds([]);
  let previewBounds;
  const cardShapes = new Map();
  let rect;
  let transform;
  let drag;
  let transformKey;
  const viewport = () => ({ width: view.clientWidth, height: view.clientHeight });
  const localPoint = event => {
    const bounds = map.getBoundingClientRect();
    return { x: (event.clientX - bounds.left) * size.width / bounds.width,
      y: (event.clientY - bounds.top) * size.height / bounds.height };
  };
  function paint() {
    if (root.hidden || !open) return;
    const pose = camera.get();
    const screen = viewport();
    transform = drag?.transform ?? minimapTransform(boundsOf(previewBounds ?? content, pose, screen), size);
    const key = [transform.x, transform.y, transform.scale].join('/');
    if (key !== transformKey) {
      items.setAttribute('transform', `translate(${transform.x} ${transform.y}) scale(${transform.scale})`);
      transformKey = key;
    }
    rect = minimapViewport(pose, screen, transform);
    for (const [key, value] of Object.entries(rect)) outline.setAttribute(key, value);
  }
  function show(expanded) {
    if (!expanded && drag) endDrag();
    if (!expanded && document.activeElement === map) toggle.focus({ preventScroll: true });
    open = expanded;
    map.toggleAttribute('hidden', !open);
    toggle.setAttribute('aria-expanded', String(open));
    paint();
  }
  function endDrag() {
    if (!drag) return;
    const id = drag.id;
    drag = undefined;
    if (map.hasPointerCapture(id)) map.releasePointerCapture(id);
  }
  function setScene(next) {
    if (canvasId !== next?.canvas?.id) endDrag();
    canvasId = next?.canvas?.id;
    root.hidden = !canvasId;
    const regions = next?.regions ?? [];
    const cards = next?.cards ?? [];
    previewBounds = undefined;
    cardShapes.clear();
    content = contentBounds([...regions, ...cards, ...(next?.sketch_annotations ?? [])]);
    const rectangle = (item, attributes) => svg('rect', {
      x: item.x, y: item.y, width: widthOf(item), height: heightOf(item), ...attributes,
    });
    items.replaceChildren(
      ...regions.map((region, index) => rectangle(region, { class: 'minimap-region', 'data-tone': index % 3 })),
      ...cards.map(card => {
        const shape = rectangle(card, { class: 'minimap-card', 'data-status': cardColor(card) });
        cardShapes.set(card.id, shape);
        return shape;
      }),
    );
    paint();
  }
  function previewCard(card) {
    const shape = cardShapes.get(card.id);
    if (!shape) return;
    shape.setAttribute('x', card.x);
    shape.setAttribute('y', card.y);
    previewBounds = {
      x: Math.min(content.x, card.x), y: Math.min(content.y, card.y),
      right: Math.max(content.right, card.x + widthOf(card)), bottom: Math.max(content.bottom, card.y + heightOf(card)),
    };
    paint();
  }
  function centerAt(point, offset, mapping, animate) {
    camera.moveTo(cameraFromMinimap(point, offset, mapping, viewport(), camera.get().zoom), animate);
  }
  map.addEventListener('pointerdown', event => {
    if (event.button !== 0 || drag || !rect) return;
    event.preventDefault();
    map.focus({ preventScroll: true });
    const point = localPoint(event);
    const inside = point.x >= rect.x && point.y >= rect.y && point.x <= rect.x + rect.width && point.y <= rect.y + rect.height;
    drag = {
      id: event.pointerId, start: point, transform, moved: false,
      offset: inside ? { x: point.x - (rect.x + rect.width / 2), y: point.y - (rect.y + rect.height / 2) } : { x: 0, y: 0 },
    };
    map.setPointerCapture(event.pointerId);
  });
  map.addEventListener('pointermove', event => {
    if (drag?.id !== event.pointerId) return;
    const point = localPoint(event);
    if (!drag.moved && Math.hypot(point.x - drag.start.x, point.y - drag.start.y) < 2) return;
    drag.moved = true;
    centerAt(point, drag.offset, drag.transform, false);
  });
  for (const type of ['pointerup', 'pointercancel', 'lostpointercapture']) {
    map.addEventListener(type, event => {
      if (drag?.id !== event.pointerId) return;
      const { moved, offset, transform } = drag;
      endDrag();
      if (type === 'pointerup') {
        const point = localPoint(event);
        if (moved) centerAt(point, offset, transform, false);
        else centerAt(point, { x: 0, y: 0 }, transform, true);
      }
      paint();
    });
  }
  map.addEventListener('keydown', event => {
    const direction = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key];
    if (!direction || !rect) return;
    event.preventDefault();
    const [dx, dy] = direction;
    centerAt({ x: rect.x + rect.width / 2 + dx * 12, y: rect.y + rect.height / 2 + dy * 12 },
      { x: 0, y: 0 }, transform, false);
  });
  const toggleOpen = () => { if (!root.hidden) show(!open); };
  toggle.addEventListener('click', toggleOpen);
  narrow.addEventListener('change', event => show(!event.matches));
  new ResizeObserver(paint).observe(view);
  root.hidden = true;
  show(open);
  return { root, setScene, paint, previewCard, toggle: toggleOpen };
}
