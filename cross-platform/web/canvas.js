import { element } from './dom.js';
import { freehandPath, simplifyStroke } from './freehand.js';
import { zoomAt } from './logic.js';

const SVG = 'http://www.w3.org/2000/svg';
const INK = { ink: 'var(--drawing-ink)', ocean: 'var(--drawing-ocean)', brass: 'var(--drawing-brass)', red: 'var(--red)' };
const svg = (tag, fields = {}) => {
  const node = document.createElementNS(SVG, tag);
  for (const [key, value] of Object.entries(fields)) node.setAttribute(key, value);
  return node;
};
export const widthOf = card => card.display_width ?? card.width;
export const heightOf = card => card.display_height ?? card.height;

export function setBounds(node, item) {
  node.style.left = item.x + 'px';
  node.style.top = item.y + 'px';
  node.style.width = widthOf(item) + 'px';
  node.style.height = heightOf(item) + 'px';
}

function plane() { return svg('svg', { class: 'plane', width: 1, height: 1, 'aria-hidden': 'true' }); }

function arrow(id, ink) {
  const marker = svg('marker', { id, viewBox: '0 0 10 10', refX: 9, refY: 5, markerWidth: 6, markerHeight: 6, orient: 'auto-start-reverse' });
  marker.append(svg('path', { d: 'M 0 0 L 10 5 L 0 10 L 2 5 Z', fill: ink }));
  return marker;
}

export function edgeLayer(cards, edges, prominent) {
  const layer = plane();
  const defs = svg('defs');
  Object.entries(INK).forEach(([name, color]) => defs.append(arrow('edge-arrow-' + name, color)));
  layer.append(defs);
  const byId = new Map(cards.map(card => [card.id, card]));
  edges.forEach(edge => {
    const a = byId.get(edge.from);
    const b = byId.get(edge.to);
    if (!a || !b) return;
    const isForward = a.x + widthOf(a) / 2 <= b.x + widthOf(b) / 2;
    const x1 = a.x + (isForward ? widthOf(a) : 0);
    const x2 = b.x + (isForward ? 0 : widthOf(b));
    const y1 = a.y + heightOf(a) / 2;
    const y2 = b.y + heightOf(b) / 2;
    const offset = Math.max(28, Math.abs(x2 - x1) / 2) * (isForward ? 1 : -1);
    const color = Object.hasOwn(INK, edge.style?.ink) ? edge.style.ink : edge.kind === 'parent' ? 'brass' : 'ocean';
    const direction = edge.style?.direction ?? (edge.direction === 'directed' ? 'forward' : 'none');
    const path = svg('path', {
      d: `M ${x1} ${y1} C ${x1 + offset} ${y1}, ${x2 - offset} ${y2}, ${x2} ${y2}`,
      fill: 'none', stroke: INK[color], 'stroke-width': edge.kind === 'parent' ? 1.5 : 2,
      opacity: prominent.has(a.id) && prominent.has(b.id) ? 0.7 : 0.13,
      'stroke-dasharray': edge.style?.dashed || ['parent', 'citation'].includes(edge.kind) ? '5 5' : 'none',
    });
    if (direction !== 'none') path.setAttribute('marker-end', `url(#edge-arrow-${color})`);
    if (direction === 'both') path.setAttribute('marker-start', `url(#edge-arrow-${color})`);
    if (edge.label || edge.explanation) {
      const title = svg('title');
      title.textContent = [edge.label, edge.explanation].filter(Boolean).join(' · ');
      path.append(title);
    }
    layer.append(path);
  });
  return layer;
}

export function sketchLayer(sketches, focusId, onSticker, erasing = false) {
  const layer = plane();
  const defs = svg('defs');
  for (const [name, color] of Object.entries(INK)) {
    defs.append(arrow('sketch-arrow-' + name, color));
    const pattern = svg('pattern', { id: 'hatch-' + name, width: 9, height: 9, patternUnits: 'userSpaceOnUse', patternTransform: 'rotate(30)' });
    pattern.append(svg('path', { d: 'M0 0 V9', stroke: color, 'stroke-width': 1.5, opacity: 0.4 }));
    defs.append(pattern);
  }
  layer.append(defs);
  const textLayer = element('div', 'sticker-layer');
  for (const sketch of sketches) {
    const [first, ...rest] = sketch.points || [];
    if (!first) continue;
    const name = Object.hasOwn(INK, sketch.ink) ? sketch.ink : 'ink';
    const ink = INK[name];
    if (sketch.kind === 'text') {
      const label = element(onSticker ? 'button' : 'span', 'sketch-text' + (sketch.id === focusId ? ' focused' : ''), sketch.text);
      if (onSticker) {
        label.type = 'button';
        label.setAttribute('aria-haspopup', 'dialog');
        label.addEventListener('click', () => onSticker(sketch));
        label.addEventListener('contextmenu', event => {
          event.preventDefault();
          onSticker(sketch);
        });
      }
      label.style.left = first.x + 'px';
      label.style.top = first.y + 'px';
      label.style.color = ink;
      label.style.fontSize = (sketch.fontSize ?? 17) + 'px';
      textLayer.append(label);
      continue;
    }
    const last = rest.at(-1) || first;
    const x = Math.min(first.x, last.x);
    const y = Math.min(first.y, last.y);
    const w = Math.abs(first.x - last.x);
    const h = Math.abs(first.y - last.y);
    const fill = sketch.fillStyle ?? (sketch.filled ? 'solid' : 'none');
    const style = {
      stroke: ink, 'stroke-width': sketch.strokeWidth || 2.4, 'stroke-linecap': 'round', 'stroke-linejoin': 'round',
      fill: fill === 'hachure' ? `url(#hatch-${name})` : fill === 'solid' ? ink : 'none', 'fill-opacity': fill === 'solid' ? 0.17 : 1,
    };
    let shape;
    if (sketch.kind === 'ellipse') shape = svg('ellipse', { cx: x + w / 2, cy: y + h / 2, rx: w / 2, ry: h / 2, ...style });
    else if (sketch.kind === 'rectangle') shape = svg('rect', { x, y, width: w, height: h, ...style });
    else if (sketch.kind === 'arrow') {
      shape = svg('path', { d: `M${first.x} ${first.y} L${last.x} ${last.y}`, ...style, 'marker-end': `url(#sketch-arrow-${name})` });
    } else if (sketch.kind === 'freehand') {
      shape = svg('path', { d: freehandPath(sketch.points, sketch.strokeWidth || 2.4), fill: ink });
    }
    if (shape) {
      shape.dataset.sketchId = sketch.id;
      layer.append(shape);
      if (erasing) {
        // A screen-space hit area keeps narrow strokes reachable when zoomed out.
        const hit = shape.cloneNode(false);
        hit.setAttribute('class', 'eraser-hit');
        hit.removeAttribute('marker-end');
        layer.append(hit);
      }
    }
  }
  return [layer, textLayer];
}

export function tourStops(scene) {
  const regions = scene?.regions ?? [];
  const cards = scene?.cards ?? [];
  const byId = new Map([...regions, ...cards].map(item => [item.id, item]));
  const entries = scene?.tour?.stops ?? scene?.tour;
  const custom = new Map();
  if (Array.isArray(entries)) {
    for (const entry of entries) {
      const id = typeof entry === 'string' ? entry : entry?.regionID ?? entry?.id;
      const item = byId.get(id);
      if (!item || custom.has(id)) continue;
      const title = typeof entry?.title === 'string' ? entry.title.trim() : '';
      custom.set(id, title ? { ...item, title } : item);
    }
  }
  if (custom.size) return [...custom.values()];
  const top = regions.filter(region => !region.parent_region_id);
  const roots = top.length ? top : cards.filter(card => !card.reader_state?.board_parent);
  return roots.sort((a, b) => a.y - b.y || a.x - b.x || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

export function tourIndex(index, change, count) {
  return count ? Math.max(0, Math.min(count - 1, index + change)) : -1;
}

export function enableCardDrag(handle, box, card, camera, commit, canMove, preview = () => {}) {
  let drag = null;
  let moved = false;
  handle.addEventListener('pointerdown', event => {
    if (event.button !== 0 || event.shiftKey || !event.isPrimary || !canMove()) return;
    event.stopPropagation();
    moved = false;
    drag = { pointer: event.pointerId, x: event.clientX, y: event.clientY, zoom: camera.get().zoom };
    handle.setPointerCapture(event.pointerId);
  });
  const position = event => ({
    x: card.x + (event.clientX - drag.x) / drag.zoom,
    y: card.y + (event.clientY - drag.y) / drag.zoom,
  });
  handle.addEventListener('pointermove', event => {
    if (event.pointerId !== drag?.pointer) return;
    if (!moved && Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 4) return;
    moved = true;
    box.classList.add('moving');
    const next = { ...card, ...position(event) };
    setBounds(box, next);
    preview(next);
  });
  const finish = event => {
    if (event.pointerId !== drag?.pointer) return;
    const next = position(event);
    drag = null;
    box.classList.remove('moving');
    setBounds(box, card);
    if (moved) preview(card);
    if (moved && event.type === 'pointerup' && canMove()) commit(next);
  };
  for (const name of ['pointerup', 'pointercancel', 'lostpointercapture']) handle.addEventListener(name, finish);
  handle.addEventListener('keydown', event => {
    const direction = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key];
    if (!direction || !canMove()) return;
    event.preventDefault();
    const distance = event.shiftKey ? 10 : 1;
    commit({ x: card.x + direction[0] * distance, y: card.y + direction[1] * distance });
  });
}

export function pinchCamera(camera, beforeA, beforeB, afterA, afterB) {
  const before = Math.hypot(beforeA.x - beforeB.x, beforeA.y - beforeB.y);
  const after = Math.hypot(afterA.x - afterB.x, afterA.y - afterB.y);
  const x = (beforeA.x + beforeB.x) / 2;
  const y = (beforeA.y + beforeB.y) / 2;
  const zoomed = zoomAt(camera, before > 0 && after > 0 ? after / before : 1, x, y);
  return {
    ...zoomed,
    x: zoomed.x + (afterA.x + afterB.x) / 2 - x,
    y: zoomed.y + (afterA.y + afterB.y) / 2 - y,
  };
}

export function regionTourButton(label, start) {
  const control = element('button', 'button icon region-tour', '▶');
  control.type = 'button';
  control.title = label;
  control.setAttribute('aria-label', label);
  control.addEventListener('click', start);
  return control;
}

export function cameraController(view, world, onZoom, sketch = {}, gestures = {}) {
  let camera = { x: 24, y: 28, zoom: 0.85 };
  let frame = 0;
  let glide = 0;
  let dragged = false;
  const pointers = new Map();

  let fitted = false;
  let contact;
  let lastTap;
  function clearContact() {
    clearTimeout(contact?.timer);
    contact = null;
  }
  function cancelTouch() {
    clearContact();
    lastTap = null;
  }
  // A second finger may land on a drag handle that stops event propagation.
  window.addEventListener('pointerdown', event => {
    if (contact && event.pointerId !== contact.id) cancelTouch();
  }, true);
  window.addEventListener('blur', cancelTouch);

  let stroke;
  let previewFrame = 0;
  function cancelStroke() {
    cancelAnimationFrame(previewFrame);
    previewFrame = 0;
    stroke?.plane?.remove();
    stroke = null;
  }
  function sample(event) {
    const { x, y } = point(event);
    const sample = { x: (x - camera.x) / camera.zoom, y: (y - camera.y) / camera.zoom };
    if (event.pointerType === 'pen' && event.pressure > 0) sample.p = event.pressure;
    return sample;
  }
  function collect(event) {
    if (stroke.mode === 'eraser') {
      const x = event.clientX, y = event.clientY;
      const last = stroke.last || { x, y };
      const steps = Math.max(1, Math.ceil(Math.hypot(x-last.x, y-last.y) / 2));
      for (let step = 1; step <= steps; step++) {
        for (const node of document.elementsFromPoint(last.x+(x-last.x)*step/steps, last.y+(y-last.y)*step/steps)) {
          if (node.dataset.sketchId && world.contains(node)) stroke.ids.add(node.dataset.sketchId);
        }
      }
      stroke.last = { x, y };
      return;
    }
    const p = sample(event);
    const last = stroke.points.at(-1);
    if (last?.x === p.x && last?.y === p.y && (last.p === p.p || p.p === undefined)) return;
    stroke.points.push(p);
    if (!previewFrame) previewFrame = requestAnimationFrame(() => {
      previewFrame = 0;
      if (stroke?.path) stroke.path.setAttribute('d', freehandPath(stroke.points, stroke.width));
    });
  }

  function draw() {
    frame = 0;
    world.style.transform = `translate3d(${camera.x}px,${camera.y}px,0) scale(${camera.zoom})`;
    const grid = Math.max(12, 30 * camera.zoom);
    view.style.setProperty('--grid', grid + 'px');
    view.style.backgroundPosition = `${camera.x % grid}px ${camera.y % grid}px`;
    onZoom(camera.zoom);
  }
  function set(next) {
    fitted = false;
    cancelAnimationFrame(glide);
    glide = 0;
    camera = next;
    if (!frame) frame = requestAnimationFrame(draw);
  }
  const point = event => {
    const bounds = view.getBoundingClientRect();
    return { x: event.clientX - bounds.left, y: event.clientY - bounds.top };
  };
  function zoom(factor, x = view.clientWidth / 2, y = view.clientHeight / 2) { set(zoomAt(camera, factor, x, y)); }
  function actualSize(card) {
    const x = view.clientWidth / 2;
    const y = view.clientHeight / 2;
    const centerX = card ? card.x + widthOf(card) / 2 : (x - camera.x) / camera.zoom;
    const centerY = card ? card.y + heightOf(card) / 2 : (y - camera.y) / camera.zoom;
    moveTo({ x: x - centerX, y: y - centerY, zoom: 1 }, true);
  }
  function frameItems(items, animate = false, sketches = []) {
    const bounds = items.reduce((box, item) => ({
      left: Math.min(box.left, item.x), top: Math.min(box.top, item.y),
      right: Math.max(box.right, item.x + widthOf(item)), bottom: Math.max(box.bottom, item.y + heightOf(item)),
    }), { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity });
    for (const sketch of sketches) {
      for (const p of sketch.points ?? []) {
        bounds.left = Math.min(bounds.left, p.x);
        bounds.right = Math.max(bounds.right, p.x + 1);
        bounds.top = Math.min(bounds.top, p.y);
        bounds.bottom = Math.max(bounds.bottom, p.y + 1);
      }
    }
    if (!Number.isFinite(bounds.left)) {
      moveTo({ x: 24, y: 28, zoom: 0.85 }, animate);
      return;
    }
    const width = bounds.right - bounds.left;
    const height = bounds.bottom - bounds.top;
    const zoom = Math.max(0.02, Math.min(1, (view.clientWidth - 70) / width, (view.clientHeight - 90) / height));
    moveTo({ x: (view.clientWidth - width * zoom) / 2 - bounds.left * zoom,
      y: Math.max(26, (view.clientHeight - height * zoom) / 2) - bounds.top * zoom, zoom }, animate);
  }
  function fit(items, animate, sketches) {
    frameItems(items, animate, sketches);
    fitted = true;
  }
  function focus(item, animate = false) {
    const scale = Math.max(animate ? 0.02 : 0.18, Math.min(1.15, Math.min(view.clientWidth / (widthOf(item) + 78),
      view.clientHeight / (heightOf(item) + 84))));
    const next = { x: view.clientWidth / 2 - (item.x + widthOf(item) / 2) * scale,
      y: view.clientHeight / 2 - (item.y + heightOf(item) / 2) * scale, zoom: scale };
    moveTo(next, animate);
  }
  function moveTo(next, animate) {
    fitted = false;
    if (!animate || matchMedia('(prefers-reduced-motion: reduce)').matches) { set(next); return; }
    cancelAnimationFrame(glide);
    cancelAnimationFrame(frame);
    frame = 0;
    const start = camera;
    const time = performance.now();
    const step = now => {
      const progress = Math.max(0, Math.min(1, (now - time) / 440));
      const eased = 1 - (1 - progress) ** 3;
      camera = { x: start.x + (next.x - start.x) * eased, y: start.y + (next.y - start.y) * eased,
        zoom: start.zoom + (next.zoom - start.zoom) * eased };
      draw();
      glide = progress < 1 ? requestAnimationFrame(step) : 0;
    };
    glide = requestAnimationFrame(step);
  }
  view.addEventListener('wheel', event => {
    if (event.target.closest('.card-copy-manual')) return;
    if (event.target.closest('.table-scroll') && !event.ctrlKey && Math.abs(event.deltaX) > Math.abs(event.deltaY)) return;
    event.preventDefault();
    if (event.ctrlKey || event.metaKey) {
      const { x, y } = point(event);
      zoom(Math.exp(-event.deltaY * 0.005), x, y);
    } else {
      const unit = event.deltaMode === 1 ? 18 : event.deltaMode === 2 ? view.clientHeight : 1;
      set({ ...camera, x: camera.x - unit * event.deltaX, y: camera.y - unit * event.deltaY });
    }
  }, { passive: false });
  view.addEventListener('pointerdown', event => {
    if (!pointers.size) dragged = false;
    const mode = sketch.mode?.();
    const emptyTouch = event.pointerType === 'touch' && event.isPrimary !== false && !mode &&
      !pointers.size && gestures.enabled?.() && !event.target.closest(
        '.region, .card, .sketch-text, .batch-bar, button, a, audio, input, select, textarea, iframe');
    if (!emptyTouch) cancelTouch();
    if (event.target.closest('#jump-return-pill, .batch-bar, .card-copy-manual')) return;
    if (event.button !== 0 || (!mode && event.target.closest('.card-move, .card-copy-btn, iframe, .media-card button, .media-card a, audio')) ||
        (!mode && event.pointerType === 'mouse' && event.target.closest('button, a, input, select, textarea'))) return;
    if (pointers.size && (event.pointerType !== 'touch' ||
        [...pointers.values()].some(pointer => pointer.type !== 'touch') || pointers.size >= 2)) return;
    const p = point(event);
    pointers.set(event.pointerId, { ...p, initialX: p.x, initialY: p.y, type: event.pointerType });
    if (emptyTouch) {
      cancelAnimationFrame(glide);
      const location = { x: (p.x - camera.x) / camera.zoom, y: (p.y - camera.y) / camera.zoom };
      contact = { id: event.pointerId, p, location, time: event.timeStamp,
        timer: setTimeout(() => {
          cancelTouch();
          if (!gestures.enabled() || sketch.mode?.()) return;
          dragged = true;
          pointers.delete(event.pointerId);
          const ring = element('span', 'sticky-pulse');
          ring.style.left = p.x + 'px';
          ring.style.top = p.y + 'px';
          view.append(ring);
          setTimeout(() => ring.remove(), 500);
          gestures.sticky(location);
        }, 520),
      };
    }
    if (pointers.size === 1 && mode) {
      cancelAnimationFrame(glide);
      dragged = true;
      stroke = { pointer: event.pointerId, mode, points: [], ids: new Set(), width: 2.4, ink: sketch.ink() };
      if (mode === 'pen') {
        stroke.plane = plane();
        stroke.path = svg('path', { fill: INK[stroke.ink] });
        stroke.plane.append(stroke.path);
        world.append(stroke.plane);
      }
      view.setPointerCapture(event.pointerId);
      collect(event);
    }
    if (pointers.size === 2) {
      cancelStroke();
      dragged = true;
      for (const id of pointers.keys()) view.setPointerCapture(id);
      view.classList.add('dragging');
    }
  });
  view.addEventListener('pointermove', event => {
    const old = pointers.get(event.pointerId);
    if (!old) return;
    const next = { ...old, ...point(event) };
    if (contact?.id === event.pointerId) {
      if (Math.hypot(next.x - contact.p.x, next.y - contact.p.y) < 10) return;
      cancelTouch();
    }
    if (stroke?.pointer === event.pointerId) {
      for (const e of event.getCoalescedEvents?.() || []) collect(e);
      collect(event);
      pointers.set(event.pointerId, next);
      return;
    }
    if (!dragged && Math.hypot(next.x - old.initialX, next.y - old.initialY) < 4) return;
    dragged = true;
    if (!view.hasPointerCapture(event.pointerId)) view.setPointerCapture(event.pointerId);
    view.classList.add('dragging');
    const partner = [...pointers].find(([id]) => id !== event.pointerId)?.[1];
    if (partner) {
      set(pinchCamera(camera, old, partner, next, partner));
    } else {
      set({ ...camera, x: camera.x + next.x - old.x, y: camera.y + next.y - old.y });
    }
    pointers.set(event.pointerId, next);
  });
  function release(event) {
    if (contact && contact.id === event.pointerId) {
      const { p, time, location } = contact;
      clearContact();
      const end = point(event);
      if (event.type !== 'pointerup' || !gestures.enabled() || sketch.mode?.() ||
          event.timeStamp - time > 320 || Math.hypot(end.x - p.x, end.y - p.y) >= 10) lastTap = null;
      else if (lastTap && event.timeStamp - lastTap.time <= 320 &&
          Math.hypot(p.x - lastTap.x, p.y - lastTap.y) <= 24) {
        lastTap = null;
        dragged = true;
        if (fitted) moveTo({ zoom: 1, x: view.clientWidth / 2 - location.x, y: view.clientHeight / 2 - location.y }, true);
        else gestures.fit();
      } else lastTap = { ...p, time: event.timeStamp };
    }
    if (stroke?.pointer === event.pointerId) {
      if (event.type === 'pointerup' && sketch.mode?.() === stroke.mode) {
        collect(event);
        if (stroke.mode === 'pen' && stroke.points.length >= 2) {
          const points = simplifyStroke(stroke.points, 0.7 / camera.zoom);
          const committedPreview = stroke.plane;
          stroke.plane = null;
          stroke.path.setAttribute('d', freehandPath(points, stroke.width));
          Promise.resolve(sketch.add(points, stroke.ink, stroke.width)).finally(() => committedPreview.remove());
        } else if (stroke.ids.size) sketch.erase([...stroke.ids]);
      }
      cancelStroke();
    }
    pointers.delete(event.pointerId);
    if (!pointers.size) view.classList.remove('dragging');
  }
  for (const type of ['pointerup', 'pointercancel']) window.addEventListener(type, release);
  view.addEventListener('lostpointercapture', event => {
    if (event.target === view) release(event);
  });
  view.addEventListener('click', event => {
    if (dragged && event.detail && !event.target.closest('#jump-return-pill, .batch-bar, .card-copy-btn, .card-copy-manual')) { event.stopPropagation(); event.preventDefault(); }
  }, true);
  view.addEventListener('keydown', event => {
    if (event.target !== view) return;
    const offsets = { ArrowLeft: [55, 0], ArrowRight: [-55, 0], ArrowUp: [0, 55], ArrowDown: [0, -55] };
    if (offsets[event.key]) {
      const [x, y] = offsets[event.key];
      event.preventDefault();
      set({ ...camera, x: camera.x + x, y: camera.y + y });
    }
  });
  draw();
  function restorePreview() {
    if (stroke?.plane && !stroke.plane.isConnected) world.append(stroke.plane);
  }
  return { fit, frameItems, focus, actualSize, zoom, set, moveTo, cancelStroke, cancelTouch, restorePreview, get: () => camera };
}
