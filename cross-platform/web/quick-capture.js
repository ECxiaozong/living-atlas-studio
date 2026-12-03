import { heightOf, widthOf } from './canvas.js';
import { readingOrder } from './board-outline.js';
import { rankedCustomTags } from './board-filter.js';
import { editableStatuses, statusChip } from './board-edits.js';
import { element, field, formMessage } from './dom.js';
import { attachWikiLinkAutocomplete } from './wikilink-autocomplete.js';

// The shared create command reserves this footprint for both note presentations.
const width = 254;
const height = 136;
const clamp = (value, min, max) => Math.min(max, Math.max(min, value));

export function computeCapturePlacement(board, viewportCenter, regionId) {
  const regions = board.regions ?? [];
  const region = regions.find(item => item.id === regionId);
  if (regionId && !region) throw new RangeError('Unknown region');
  const left = region?.x ?? -Infinity;
  const top = region?.y ?? -Infinity;
  const right = region ? left + region.width - width : Infinity;
  const bottom = region ? top + region.height - height : Infinity;
  if (right < left || bottom < top) throw new RangeError('Region is too small');
  const anchorX = region ? Math.min(right, left + 16) : viewportCenter.x - width / 2;
  const anchorY = region ? Math.min(bottom, top + 48) : viewportCenter.y - height / 2;
  const obstacles = [...(board.cards ?? []), ...(board.sketch_annotations ?? []),
    ...regions.filter(item => !region || item.parent_region_id === region.id)]
    .sort((a, b) => a.x - b.x);

  // Free intervals change only at rectangle edges. Search rows nearest the anchor
  // first, then relax the gutter if the only remaining slot is an exact fit.
  for (const gap of [12, 0]) {
    const rows = new Set([anchorY]);
    for (const item of obstacles) {
      rows.add(clamp(item.y - height - gap, top, bottom));
      rows.add(clamp(item.y + heightOf(item) + gap, top, bottom));
    }
    let nearest;
    let distance = Infinity;
    for (const y of [...rows].sort((a, b) => Math.abs(a - anchorY) - Math.abs(b - anchorY))) {
      if ((y - anchorY) ** 2 >= distance) break;
      const consider = (start, end) => {
        if (start > end) return;
        const x = clamp(anchorX, start, end);
        const d = (x - anchorX) ** 2 + (y - anchorY) ** 2;
        if (d < distance) {
          nearest = { x, y, region_id: region?.id ?? null };
          distance = d;
        }
      };
      let start = left;
      for (const item of obstacles) {
        if (item.y >= y + height + gap || item.y + heightOf(item) + gap <= y) continue;
        consider(start, Math.min(right, item.x - width - gap));
        start = Math.max(start, item.x + widthOf(item) + gap);
        if (start > right) break;
      }
      consider(start, right);
    }
    if (nearest) return nearest;
  }
  throw new RangeError('Region is full');
}

const cleanTag = name => name.replace(/^[\s#]+/u, '').trimEnd();

export function parseCaptureTags(value) {
  // Quoting lets an existing board tag containing a comma round-trip through a chip.
  const fields = value.matchAll(/(?:^|[,，])\s*(?:"((?:[^"]|"")*)"\s*(?=[,，]|$)|([^,，]*))/gu);
  return [...new Set(Array.from(fields, match => cleanTag(match[1]?.replaceAll('""', '"') ?? match[2])).filter(Boolean))];
}

function tagField(board, copy, input) {
  const group = element('div', 'capture-tags');
  group.append(field(copy.captureTags, input));
  const names = [...new Set(rankedCustomTags(board).map(cleanTag).filter(Boolean))].slice(0, 8);
  if (!names.length) return group;

  const row = element('div', 'capture-tag-suggestions');
  function refresh() {
    const selected = parseCaptureTags(input.value);
    for (const chip of row.children) chip.setAttribute('aria-pressed', String(selected.includes(chip.textContent)));
  }
  for (const name of names) {
    const chip = element('button', 'pill', name);
    chip.type = 'button';
    chip.addEventListener('click', () => {
      const selected = parseCaptureTags(input.value);
      const next = selected.includes(name) ? selected.filter(item => item !== name) : [...selected, name];
      input.value = next.map(tag => /[,，"]/.test(tag) ? '"' + tag.replaceAll('"', '""') + '"' : tag).join(', ');
      refresh();
    });
    row.append(chip);
  }
  input.addEventListener('input', refresh);
  refresh();
  group.append(row);
  return group;
}

export function buildQuickCapturePayload({ canvasId, title, body, presentation = 'standard', placement, regionId = placement.region_id, status, tags = [] }) {
  // Preserve indentation on the first Markdown line (e.g. an indented code block).
  const markdown = (body ?? '').replace(/^(?:[^\S\r\n]*\r?\n)+/u, '').trimEnd();
  const firstLine = markdown.split(/[\r\n]/u, 1)[0].trim().replace(/^#{1,6}\s+/u, '').trim();
  const chars = Array.from(firstLine);
  const name = (title ?? '').trim() || (chars.length > 64 ? chars.slice(0, 63).join('') + '…' : firstLine);
  if (!name) throw new TypeError('Enter a title or body');
  if (name.includes('\0') || markdown.includes('\0') || Array.from(name).length > 240 ||
      new TextEncoder().encode(markdown).length > 1048576) throw new RangeError('Invalid card content');
  if (![placement.x, placement.y].every(n => Number.isFinite(n) && Math.abs(n) < 1e12)) {
    throw new RangeError('Invalid card coordinates');
  }
  if (!['standard', 'sticky_note'].includes(presentation)) throw new TypeError('Unknown presentation');
  return { ...(canvasId === undefined ? {} : { canvas_id: canvasId }), title: name, body: markdown, presentation,
    region_id: regionId || null, x: placement.x, y: placement.y, ...(status ? { status } : {}), ...(tags.length ? { tags } : {}) };
}

export function openQuickCaptureSheet({ board, viewportCenter, copy, openSheet, onSubmit, onClose, rememberedRegions = new Map() }) {
  const form = element('form', 'sheet-body form quick-capture-form');
  const kinds = element('div', 'capture-kind-switch');
  kinds.setAttribute('role', 'group');
  kinds.setAttribute('aria-label', copy.captureKind);
  let presentation = 'standard';
  for (const [kind, text] of [['standard', copy.card], ['sticky_note', copy.stickyNote]]) {
    const control = element('button', '', text);
    control.type = 'button';
    control.setAttribute('aria-pressed', String(kind === presentation));
    control.addEventListener('click', () => {
      presentation = kind;
      for (const choice of kinds.children) choice.setAttribute('aria-pressed', String(choice === control));
    });
    kinds.append(control);
  }
  const region = element('select');
  const regions = [...(board.regions ?? [])].sort(readingOrder);
  for (const item of [{ id: '', title: copy.freeCanvas }, ...regions]) {
    const option = element('option', '', item.title || copy.untitled);
    option.value = item.id;
    region.append(option);
  }
  const canvasId = board.canvas.id;
  const remembered = rememberedRegions.get(canvasId);
  if (regions.some(item => item.id === remembered)) region.value = remembered;
  else rememberedRegions.delete(canvasId);
  region.addEventListener('change', () => {
    if (region.value) rememberedRegions.set(canvasId, region.value);
    else rememberedRegions.delete(canvasId);
  });
  const statusGroup = element('fieldset', 'capture-status');
  statusGroup.append(element('legend', '', copy.captureStatus));
  const options = element('div', 'capture-status-options');
  statusGroup.append(options);
  let status;
  const [pending, risk, final, cut] = editableStatuses;
  for (const tag of [pending, final, risk, cut]) {
    const chip = statusChip(tag, copy);
    chip.setAttribute('aria-pressed', 'false');
    chip.addEventListener('click', () => {
      status = status === tag.name ? undefined : tag.name;
      for (const choice of options.children) choice.setAttribute('aria-pressed', String(Boolean(status) && choice === chip));
    });
    options.append(chip);
  }
  const title = element('input');
  title.maxLength = 240;
  title.placeholder = copy.captureTitleHint;
  const body = element('textarea');
  body.rows = 4;
  body.maxLength = 262144;
  const tags = element('input');
  tags.type = 'text';
  const save = element('button', 'button primary', copy.saveCard);
  save.type = 'submit';
  form.append(kinds, field(copy.region, region), field(copy.title, title), field(copy.body, body),
    statusGroup, tagField(board, copy, tags), save);
  const message = formMessage(form, '');
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (save.disabled) return;
    if (!title.value.trim() && !body.value.trim()) {
      message.textContent = copy.captureEmpty;
      body.focus();
      return;
    }
    let placement;
    try {
      placement = computeCapturePlacement(board, viewportCenter, region.value);
    } catch {
      message.textContent = copy.captureFull;
      region.focus();
      return;
    }
    save.disabled = true;
    message.textContent = '';
    try {
      await onSubmit(buildQuickCapturePayload({ canvasId, title: title.value, body: body.value,
        presentation, placement, status, tags: parseCaptureTags(tags.value) }));
      if (form.closest('dialog')?.open) onClose();
    } catch {
      message.textContent = copy.saveError;
      save.disabled = false;
    }
  });
  form.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey) {
      event.preventDefault();
      if (!event.repeat) form.requestSubmit(save);
    } else if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    }
  });
  openSheet(copy.quickCapture, form);
  const detach = attachWikiLinkAutocomplete(body, () => board, copy);
  body.focus();
  return detach;
}
