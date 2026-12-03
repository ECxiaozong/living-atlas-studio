import { element } from './markdown.js';
import { assetUrl } from './transport.js';

const MIN_SCALE = 0.25;
const MAX_SCALE = 8;
const centered = (scale, mode) => ({ scale, mode, x: 0, y: 0 });
const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

export function clampZoom(scale) {
  return clamp(scale, MIN_SCALE, MAX_SCALE);
}

export function fitScale(image, viewport) {
  return Math.min(1, Math.max(1, viewport.width) / image.width, Math.max(1, viewport.height) / image.height);
}

export function toggleActualSize(view, image, viewport) {
  return view.mode === 'fit' ? centered(1, 'actual') : centered(fitScale(image, viewport), 'fit');
}

export function clampPan(view, image, viewport) {
  const x = Math.max(0, (image.width * view.scale - viewport.width) / 2);
  const y = Math.max(0, (image.height * view.scale - viewport.height) / 2);
  return { ...view, x: clamp(view.x, -x, x), y: clamp(view.y, -y, y) };
}

// Coordinates are relative to the viewport center. Keep the image point under
// the cursor or the moving midpoint of a pinch until it meets a pan boundary.
export function zoomImage(view, factor, image, viewport, from = { x: 0, y: 0 }, to = from) {
  // Fit can go below the manual zoom range for very large originals.
  const scale = view.scale < MIN_SCALE && factor <= 1 ? view.scale : clampZoom(view.scale * factor);
  const ratio = scale / view.scale;
  return clampPan({
    scale, mode: scale === view.scale ? view.mode : 'custom',
    x: to.x + (view.x - from.x) * ratio,
    y: to.y + (view.y - from.y) * ratio,
  }, image, viewport);
}

export function imageIndex(index, delta, count) {
  return count ? clamp(index + delta, 0, count - 1) : -1;
}

export function bindBoardLightbox(board, viewer, { enabled, fallbackFocus, fallbackTitle }) {
  const imageSelector = '[data-image-asset]';
  function activate(event) {
    if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey ||
        event.isComposing || event.repeat || !enabled()) return;
    const card = event.target.closest('.card');
    if (!card || event.target.closest('button, a, input, select, textarea, [contenteditable]')) return;
    const image = event.target.closest(imageSelector) ||
      (event.type === 'dblclick' && card.dataset.presentation === 'image_card' && card.querySelector(imageSelector));
    if (!image) return;
    const holders = [...board.querySelectorAll(imageSelector)];
    const index = holders.indexOf(image);
    if (index < 0) return;
    const entries = holders.map(holder => ({
      asset: holder.dataset.imageAsset,
      title: holder.dataset.imageTitle.trim() ||
        holder.closest('.card')?.querySelector('.card-title')?.textContent || fallbackTitle,
    }));
    event.preventDefault();
    event.stopPropagation();
    viewer.open(entries, index, image, fallbackFocus);
  }
  board.addEventListener('dblclick', activate);
  board.addEventListener('keydown', event => { if (event.key === 'Enter') activate(event); });
}

export function createLightbox(text) {
  const dialog = element('dialog', 'image-lightbox');
  const heading = element('h2', 'lightbox-title');
  heading.id = 'lightbox-title';
  dialog.setAttribute('aria-labelledby', heading.id);
  const dimensions = element('span', 'lightbox-dimensions');
  const caption = element('div', 'lightbox-caption');
  caption.append(heading, dimensions);
  const header = element('header', 'lightbox-header');
  const stage = element('div', 'lightbox-stage');
  const status = element('p', 'lightbox-status');
  status.setAttribute('role', 'status');
  stage.append(status);
  const footer = element('footer', 'lightbox-footer');
  const pages = element('div', 'lightbox-controls');
  const controls = element('div', 'lightbox-controls');
  const position = element('output', 'lightbox-position');
  const zoom = element('output', 'lightbox-zoom');
  zoom.setAttribute('aria-live', 'off');
  let entries = [];
  let index = -1;
  let returnFocus;
  let photo;
  let image;
  let view;
  let moved = false;
  const pointers = new Map();

  function control(label, name, run) {
    const button = element('button', 'lightbox-button', label);
    button.type = 'button';
    button.title = name;
    button.setAttribute('aria-label', name);
    button.addEventListener('click', () => {
      if (button.getAttribute('aria-disabled') !== 'true') run();
    });
    return button;
  }
  const closeButton = control('×', text.close, close);
  const previous = control('←', text.previousImage, () => step(-1));
  const next = control('→', text.nextImage, () => step(1));
  const smaller = control('−', text.zoomOut, () => adjust(1 / 1.25));
  const larger = control('+', text.zoomIn, () => adjust(1.25));
  const fit = control(text.lightboxFit, text.lightboxFit, () => resetView('fit'));
  const actual = control('1:1', text.actualImageSize, () => resetView('actual'));
  header.append(caption, closeButton);
  pages.append(previous, position, next);
  controls.append(smaller, fit, actual, larger, zoom);
  footer.append(pages, controls);
  dialog.append(header, stage, footer);
  document.body.append(dialog);

  const viewport = () => ({ width: stage.clientWidth, height: stage.clientHeight });
  function resetView(mode) {
    view = centered(mode === 'fit' ? fitScale(image, viewport()) : 1, mode);
    draw();
  }
  function draw() {
    const ready = Boolean(image);
    smaller.setAttribute('aria-disabled', String(!ready || view.scale <= MIN_SCALE));
    larger.setAttribute('aria-disabled', String(!ready || view.scale >= MAX_SCALE));
    fit.setAttribute('aria-disabled', String(!ready));
    actual.setAttribute('aria-disabled', String(!ready));
    fit.setAttribute('aria-pressed', String(ready && view.mode === 'fit'));
    actual.setAttribute('aria-pressed', String(ready && view.mode === 'actual'));
    zoom.textContent = ready ? Math.round(view.scale * 100) + '%' : '';
    if (!ready) return;
    photo.style.transform = `translate(-50%, -50%) translate(${view.x}px, ${view.y}px) scale(${view.scale})`;
    stage.classList.toggle('can-pan', image.width * view.scale > stage.clientWidth ||
      image.height * view.scale > stage.clientHeight);
  }
  function adjust(factor, from, to) {
    if (!image) return;
    view = zoomImage(view, factor, image, viewport(), from, to);
    draw();
  }

  function clearGesture() {
    const ids = [...pointers.keys()];
    pointers.clear();
    for (const id of ids) if (stage.hasPointerCapture(id)) stage.releasePointerCapture(id);
    stage.classList.remove('panning');
    moved = false;
  }
  function select(indexToShow) {
    clearGesture();
    index = indexToShow;
    const entry = entries[index];
    heading.textContent = entry.title;
    dimensions.textContent = '';
    pages.hidden = entries.length < 2;
    position.textContent = `${index + 1} / ${entries.length}`;
    previous.setAttribute('aria-disabled', String(index === 0));
    next.setAttribute('aria-disabled', String(index === entries.length - 1));
    image = null;
    stage.classList.remove('can-pan');
    draw();
    status.textContent = text.loadingImage;

    const original = element('img', 'lightbox-image');
    photo = original;
    original.alt = entry.title;
    original.draggable = false;
    original.hidden = true;
    original.addEventListener('load', () => {
      if (photo !== original) return;
      image = { width: original.naturalWidth, height: original.naturalHeight };
      original.style.width = image.width + 'px';
      original.style.height = image.height + 'px';
      resetView('fit');
      original.hidden = false;
      status.textContent = '';
      dimensions.textContent = `${image.width} × ${image.height} px`;
    });
    original.addEventListener('error', () => {
      if (photo === original) status.textContent = text.imageUnavailable;
    });
    stage.replaceChildren(status, original);
    original.src = assetUrl(entry.asset);
  }
  function step(delta) {
    const nextIndex = imageIndex(index, delta, entries.length);
    if (nextIndex !== index) select(nextIndex);
  }
  function open(gallery, initialIndex, opener, fallbackFocus) {
    if (dialog.open || !gallery[initialIndex]) return;
    entries = gallery;
    returnFocus = () => (opener?.isConnected ? opener : fallbackFocus)?.focus({ preventScroll: true });
    select(initialIndex);
    dialog.showModal();
    closeButton.focus();
  }
  function close() {
    if (!dialog.open) return;
    clearGesture();
    dialog.close();
    photo?.remove();
    photo = image = null;
    entries = [];
    index = -1;
    returnFocus();
    returnFocus = null;
  }

  const zoomKeys = new Map([['0', fit], ['1', actual], ['+', larger], ['=', larger], ['-', smaller]]);
  dialog.addEventListener('cancel', event => { event.preventDefault(); close(); });
  dialog.addEventListener('keydown', event => {
    const { key } = event;
    if (!dialog.open || event.isComposing || event.altKey || event.ctrlKey || event.metaKey) return;
    const zoomControl = zoomKeys.get(key);
    if (zoomControl) {
      if (event.shiftKey && key !== '+') return;
    } else if (!['Escape', ' ', 'ArrowLeft', 'ArrowRight'].includes(key)) return;
    event.preventDefault();
    event.stopPropagation();
    if (zoomControl) zoomControl.click();
    else if (key === 'Escape' || key === ' ') close();
    else step(key === 'ArrowLeft' ? -1 : 1);
  });
  dialog.addEventListener('click', event => {
    if (!moved && [dialog, stage, header, footer].includes(event.target)) close();
  });
  dialog.addEventListener('pointerdown', () => { if (!pointers.size) moved = false; }, true);
  stage.addEventListener('dblclick', event => {
    if (!image || event.target !== photo || moved) return;
    view = toggleActualSize(view, image, viewport());
    draw();
  });
  const point = event => {
    const box = stage.getBoundingClientRect();
    return { x: event.clientX - box.left - box.width / 2, y: event.clientY - box.top - box.height / 2 };
  };
  stage.addEventListener('wheel', event => {
    event.preventDefault();
    const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? stage.clientHeight : 1;
    adjust(Math.exp(-event.deltaY * unit * 0.002), point(event));
  }, { passive: false });

  stage.addEventListener('pointerdown', event => {
    if (!image || event.button !== 0 ||
        (event.target !== photo && event.pointerType !== 'touch') ||
        (pointers.size && (pointers.size >= 2 || event.pointerType !== 'touch' ||
          [...pointers.values()].some(pointer => pointer.type !== 'touch')))) return;
    pointers.set(event.pointerId, { ...point(event), type: event.pointerType });
    if (pointers.size === 2) {
      moved = true;
      for (const id of pointers.keys()) stage.setPointerCapture(id);
    }
  });
  stage.addEventListener('pointermove', event => {
    const before = pointers.get(event.pointerId);
    if (!before) return;
    const after = { ...before, ...point(event) };
    const distance = Math.hypot(after.x - before.x, after.y - before.y);
    if (!moved && distance < 4) return;
    pointers.set(event.pointerId, after);
    moved = true;
    if (!stage.hasPointerCapture(event.pointerId)) stage.setPointerCapture(event.pointerId);
    stage.classList.add('panning');
    const partner = [...pointers].find(([id]) => id !== event.pointerId)?.[1];
    if (partner) {
      const span = Math.hypot(before.x - partner.x, before.y - partner.y);
      const nextSpan = Math.hypot(after.x - partner.x, after.y - partner.y);
      const midpoint = p => ({ x: (p.x + partner.x) / 2, y: (p.y + partner.y) / 2 });
      adjust(span && nextSpan ? nextSpan / span : 1, midpoint(before), midpoint(after));
    } else {
      view = clampPan({ ...view, x: view.x + after.x - before.x, y: view.y + after.y - before.y }, image, viewport());
      draw();
    }
  });
  function release(event) {
    pointers.delete(event.pointerId);
    if (!pointers.size) stage.classList.remove('panning');
  }
  for (const type of ['pointerup', 'pointercancel']) dialog.addEventListener(type, release);
  stage.addEventListener('lostpointercapture', event => { if (event.target === stage) release(event); });
  new ResizeObserver(() => {
    if (!dialog.open || !image) return;
    if (view.mode === 'fit') resetView('fit');
    else { view = clampPan(view, image, viewport()); draw(); }
  }).observe(stage);

  return { open, close, get isOpen() { return dialog.open; } };
}
