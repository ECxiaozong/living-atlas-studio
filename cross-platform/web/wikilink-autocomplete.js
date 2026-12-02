import { element } from './dom.js';
import { words } from './logic.js';

export function findWikiLinkQuery(text, caret) {
  if (!Number.isInteger(caret) || caret < 2 || caret > text.length) return null;
  const start = text.lastIndexOf('[[', caret - 2);
  if (start < 0) return null;
  const query = text.slice(start + 2, caret);
  if (/[\[\]\r\n]/.test(query)) return null;
  let i = start;
  while (i > 0 && text[i - 1] === '\\') i--;
  return (start - i) % 2 ? null : { start, query };
}

export function rankWikiLinkCandidates(board, query, copy = words.en) {
  const key = query.trim().toLowerCase();
  const buckets = [[], [], []];
  for (const [kind, items] of [['region', board?.regions], ['card', board?.cards]]) {
    for (const { id, title } of items ?? []) {
      if (!title?.trim()) continue;
      const name = title.trim().toLowerCase();
      if (!name.includes(key)) continue;
      const bucket = buckets[name === key ? 0 : name.startsWith(key) ? 1 : 2];
      if (bucket.length < 8) bucket.push({ id, title, kind, subtitle: copy[kind] });
    }
  }
  return buckets.flat().slice(0, 8);
}

export function applyWikiLinkInsertion(text, caret, candidate) {
  const match = findWikiLinkQuery(text, caret);
  if (!match) return { text, caret };
  const link = '[[' + candidate.title + ']]';
  const end = caret + (text.startsWith(']]', caret) ? 2 : 0);
  return { text: text.slice(0, match.start) + link + text.slice(end), caret: match.start + link.length };
}

let nextListId = 0;

export function attachWikiLinkAutocomplete(textarea, getBoard, copy = words.en) {
  const listeners = new AbortController();
  const options = { signal: listeners.signal };
  const popover = element('div', 'wikilink-popover');
  const list = element('div', 'wikilink-options');
  list.id = 'wikilink-options-' + ++nextListId;
  list.setAttribute('role', 'listbox');
  list.setAttribute('aria-label', copy.wikiSuggestions);
  popover.append(list, element('div', 'wikilink-hint', '↑↓ · ↵ · Esc'));
  popover.hidden = true;
  (textarea.closest('dialog') ?? document.body).append(popover);
  textarea.setAttribute('aria-autocomplete', 'list');
  textarea.setAttribute('aria-controls', list.id);

  let candidates = [];
  let selected = 0;
  let composing = false;
  let lastText;
  let lastCaret;

  function close() {
    popover.hidden = true;
    textarea.removeAttribute('aria-activedescendant');
  }

  function position() {
    if (popover.hidden) return;
    const rect = textarea.getBoundingClientRect();
    const viewport = window.visualViewport;
    const left = viewport?.offsetLeft ?? 0;
    const top = viewport?.offsetTop ?? 0;
    const width = viewport?.width ?? window.innerWidth;
    const height = viewport?.height ?? window.innerHeight;
    popover.style.maxWidth = Math.max(0, width - 28) + 'px';
    popover.style.maxHeight = Math.max(0, height - 16) + 'px';
    const x = Math.min(rect.left, left + width - popover.offsetWidth - 14);
    const bottom = top + height - 8;
    const h = popover.offsetHeight;
    const y = rect.bottom + 4 + h <= bottom ? rect.bottom + 4
      : rect.top - 4 - h >= top + 8 ? rect.top - 4 - h : bottom - h;
    popover.style.left = Math.max(left + 14, x) + 'px';
    popover.style.top = Math.max(top + 8, y) + 'px';
  }

  function highlight() {
    Array.from(list.children).forEach((row, index) => row.setAttribute('aria-selected', String(index === selected)));
    const row = list.children[selected];
    textarea.setAttribute('aria-activedescendant', row.id);
    if (row.offsetTop < list.scrollTop) list.scrollTop = row.offsetTop;
    else if (row.offsetTop + row.offsetHeight > list.scrollTop + list.clientHeight) {
      list.scrollTop = row.offsetTop + row.offsetHeight - list.clientHeight;
    }
  }

  function insert(candidate) {
    if (popover.hidden || textarea.readOnly || textarea.disabled) return;
    const { text, caret } = applyWikiLinkInsertion(textarea.value, textarea.selectionStart, candidate);
    textarea.value = text;
    textarea.setSelectionRange(caret, caret);
    textarea.focus({ preventScroll: true });
    close();
    textarea.dispatchEvent(new Event('input', { bubbles: true }));
  }

  function refresh(event) {
    const { value, selectionStart: caret, selectionEnd } = textarea;
    if (composing || event?.isComposing || document.activeElement !== textarea || textarea.readOnly ||
        textarea.disabled || selectionEnd !== caret) {
      lastText = undefined;
      close();
      return;
    }
    if (lastText === value && lastCaret === caret) return;
    lastText = value;
    lastCaret = caret;
    const match = findWikiLinkQuery(value, caret);
    candidates = match ? rankWikiLinkCandidates(getBoard(), match.query, copy) : [];
    if (!candidates.length) { close(); return; }
    selected = 0;
    list.replaceChildren(...candidates.map((candidate, index) => {
      const row = element('button', 'wikilink-row');
      row.type = 'button';
      row.tabIndex = -1;
      row.id = list.id + '-' + index;
      row.setAttribute('role', 'option');
      const glyph = element('span', 'wikilink-' + candidate.kind, candidate.kind === 'region' ? '□' : '≡');
      glyph.setAttribute('aria-hidden', 'true');
      row.append(glyph, element('span', 'wikilink-title', candidate.title), element('small', '', candidate.subtitle));
      row.addEventListener('pointerdown', event => event.preventDefault());
      row.addEventListener('click', () => insert(candidate));
      return row;
    }));
    popover.hidden = false;
    list.scrollTop = 0;
    position();
    highlight();
  }

  for (const type of ['input', 'click', 'focus', 'selectionchange']) textarea.addEventListener(type, refresh, options);
  textarea.addEventListener('keyup', event => {
    if (['ArrowLeft', 'ArrowRight', 'Home', 'End', 'ArrowUp', 'ArrowDown'].includes(event.key)) refresh();
  }, options);
  textarea.addEventListener('blur', () => { lastText = undefined; close(); }, options);
  textarea.addEventListener('compositionstart', () => { composing = true; lastText = undefined; close(); }, options);
  textarea.addEventListener('compositionend', () => { composing = false; refresh(); }, options);
  textarea.addEventListener('keydown', event => {
    if (composing || event.isComposing || event.keyCode === 229 || popover.hidden || event.shiftKey ||
        event.metaKey || event.ctrlKey || event.altKey) return;
    if (!['ArrowDown', 'ArrowUp', 'Enter', 'Tab', 'Escape'].includes(event.key)) return;
    event.preventDefault();
    event.stopPropagation();
    if (event.key === 'Escape') close();
    else if (event.key === 'Enter' || event.key === 'Tab') insert(candidates[selected]);
    else {
      const step = event.key === 'ArrowDown' ? 1 : -1;
      selected = (selected + step + candidates.length) % candidates.length;
      highlight();
    }
  }, options);
  window.addEventListener('resize', position, options);
  window.addEventListener('scroll', position, { ...options, capture: true });
  window.visualViewport?.addEventListener('resize', position, options);
  window.visualViewport?.addEventListener('scroll', position, options);
  refresh();
  return () => {
    listeners.abort();
    close();
    textarea.removeAttribute('aria-controls');
    textarea.removeAttribute('aria-autocomplete');
    popover.remove();
  };
}
