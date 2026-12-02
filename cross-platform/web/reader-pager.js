import { readingOrder } from './board-outline.js';
import { element } from './dom.js';

export function bindReaderFocus(sheet, button, copy, onChange) {
  let active = false;
  button.textContent = copy.readerFocus;
  function sync() {
    sheet.classList.toggle('focus-mode', active);
    button.setAttribute('aria-pressed', String(active));
    button.title = active ? copy.exitReaderFocus : copy.readerFocus;
  }
  function toggle() {
    active = !active;
    sync();
    onChange();
  }
  button.addEventListener('click', toggle);
  sheet.addEventListener('keydown', event => {
    if (!sheet.open || !sheet.classList.contains('card-reader-sheet') || event.key.toLowerCase() !== 'f' ||
        event.defaultPrevented || event.repeat || event.isComposing || event.keyCode === 229 ||
        event.ctrlKey || event.metaKey || event.altKey || event.target.isContentEditable ||
        event.target.closest?.('input, textarea, select, [contenteditable]')) return;
    event.preventDefault();
    if (event.target.closest?.('.card-links')) button.focus({ preventScroll: true });
    toggle();
  });
  return sync;
}

export function readerReadingSequence(scene, cardId) {
  const cards = scene?.cards ?? [];
  const current = cards.find(card => card.id === cardId);
  if (!current) return null;
  const regions = new Map((scene.regions ?? []).map(region => [region.id, region]));
  const home = regions.get(current.parent_region_id);
  const items = cards.filter(card => regions.get(card.parent_region_id) === home).sort(readingOrder);
  if (items.length <= 1) return null;
  const index = items.indexOf(current);
  return { items, index, prev: items[index - 1] ?? null, next: items[index + 1] ?? null, scopeTitle: home?.title ?? '' };
}

export function renderReaderPager(sequence, { copy, onNavigate }) {
  if (!sequence) return null;
  const { items, index, prev, next, scopeTitle } = sequence;
  const root = element('footer', 'reader-pager');
  function control(label, key, card) {
    const button = element('button', 'button', label);
    button.type = 'button';
    button.setAttribute('aria-keyshortcuts', key);
    button.addEventListener('click', () => { if (card && !button.disabled) onNavigate(card); });
    return button;
  }
  const previous = control(copy.readerPrevious, '[', prev);
  const following = control(copy.readerNext, ']', next);
  const caption = [`${index + 1} / ${items.length}`, scopeTitle].filter(Boolean).join(' · ');
  const position = element('span', 'reader-position', caption);
  position.title = caption;
  root.append(previous, position, following);
  function setEditing(editing) {
    previous.disabled = editing || !prev;
    following.disabled = editing || !next;
  }
  setEditing(false);
  function handleKey(event) {
    const button = event.key === '[' ? previous : event.key === ']' ? following : null;
    if (!button || button.disabled || event.defaultPrevented || event.repeat || event.isComposing ||
        event.keyCode === 229 || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey ||
        event.target.isContentEditable || event.target.closest?.('input, textarea, select, [contenteditable]') ||
        window.getSelection()?.isCollapsed === false) return;
    event.preventDefault();
    button.click();
  }
  function turnPage(direction) {
    const button = direction === 'next' ? following : previous;
    if (!button.disabled) button.click();
  }
  return { root, setEditing, handleKey, turnPage };
}

export function createReaderSwipeController(root, { isEditing, onNavigate }) {
  const controller = new AbortController();
  const options = { passive: true, capture: true, signal: controller.signal };
  // Listen across the dialog so a second finger landing outside the reader also cancels.
  const doc = root.ownerDocument;
  let start;
  const cancel = () => { start = null; };
  const blocked = () => isEditing() || Boolean(window.getSelection()?.toString().trim());

  doc.addEventListener('touchstart', event => {
    cancel();
    if (event.touches.length !== 1 || !root.contains(event.target) || blocked()) return;
    if (event.target.closest('input, textarea, select, button, a, audio, video, [contenteditable]')) return;
    for (let el = event.target; el; el = el.parentElement) {
      if (el.scrollWidth > el.clientWidth + 4) return;
      if (el === root) break;
    }
    const { identifier, clientX, clientY } = event.touches[0];
    start = { identifier, clientX, clientY };
  }, options);
  doc.addEventListener('touchmove', event => {
    if (event.touches.length !== 1) cancel();
  }, options);
  doc.addEventListener('touchcancel', cancel, options);
  doc.addEventListener('touchend', event => {
    const origin = start;
    cancel();
    if (!origin || event.touches.length || event.changedTouches.length !== 1 || blocked()) return;
    const { identifier, clientX, clientY } = event.changedTouches[0];
    if (identifier !== origin.identifier) return;
    const dx = clientX - origin.clientX;
    const dy = clientY - origin.clientY;
    if (Math.abs(dx) >= 64 && Math.abs(dx) >= Math.abs(dy) * 1.5) {
      onNavigate(dx < 0 ? 'next' : 'prev');
    }
  }, options);
  return () => controller.abort();
}

export function readerLocation(hash) {
  if (!hash.startsWith('#reader=')) return null;
  const params = new URLSearchParams(hash.slice(1));
  return { cardId: params.get('reader'), canvasId: params.get('canvas') };
}
