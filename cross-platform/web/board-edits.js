import { widthOf } from './canvas.js';
import { element } from './dom.js';
import { isCustomTag, lifecycle, statuses, words } from './logic.js';

export const editableStatuses = [statuses[0], { name: '风险', color: 'terracotta' }, ...statuses.slice(1)];

export function customCardTags(card) {
  return (card?.tags ?? []).filter(isCustomTag);
}

export function statusChip(tag, copy) {
  const key = lifecycle[tag.name] ?? 'risk';
  const chip = element('button', 'status-chip ' + key);
  chip.type = 'button';
  const dot = element('span', 'status-dot');
  dot.setAttribute('aria-hidden', 'true');
  chip.append(dot, copy[key]);
  return chip;
}

function activeStatus(card, name) {
  return card.tags.find(tag => tag.name === name ||
    (Object.hasOwn(lifecycle, name) && lifecycle[tag.name] === lifecycle[name]));
}

export function readerStatusAction(card, name) {
  const active = activeStatus(card, name);
  return active ? { remove_status: active.name } : { status: name };
}

export function renderReaderStatusStrip({ locale, getCard, isPending, save, reload, closeReader, spotlightTag }) {
  const copy = words[locale];
  const root = element('div', 'reader-status-strip');
  root.setAttribute('role', 'group');
  root.setAttribute('aria-label', copy.status);
  const message = element('span', 'reader-status-message');
  message.setAttribute('role', 'status');
  let timer;
  let saving = false;
  let tagRow;
  const chips = editableStatuses.map(tag => {
    const chip = statusChip(tag, copy);
    chip.addEventListener('click', async () => {
      const card = getCard();
      if (!card || saving || isPending(card.id)) return;
      saving = true;
      clearTimeout(timer);
      message.textContent = '';
      refresh();
      try {
        await save(card, readerStatusAction(card, tag.name));
      } catch (error) {
        const conflict = error?.status === 409;
        message.textContent = conflict ? copy.readerStatusConflict : copy.saveError;
        timer = setTimeout(() => { message.textContent = ''; }, 4200);
        if (conflict) await reload();
      } finally {
        saving = false;
        refresh();
      }
    });
    return chip;
  });
  function refresh() {
    const card = getCard();
    const disabled = !card || saving || isPending(card.id);
    chips.forEach((chip, index) => {
      chip.setAttribute('aria-pressed', String(Boolean(card && activeStatus(card, editableStatuses[index].name))));
      chip.setAttribute('aria-disabled', String(disabled));
    });
    const tags = customCardTags(card);
    if (tags.length) {
      if (!tagRow) {
        tagRow = element('div', 'reader-custom-tags');
        root.append(tagRow);
      }
      tagRow.replaceChildren(...tags.map(({ name }) => {
        const pill = element('button', 'reader-tag-pill', name);
        pill.type = 'button';
        pill.title = copy.spotlightTag.replace('{tag}', () => name);
        pill.setAttribute('aria-label', pill.title);
        pill.addEventListener('click', () => {
          if (!customCardTags(getCard()).some(tag => tag.name === name)) return;
          closeReader();
          spotlightTag(name);
        });
        return pill;
      }));
    } else if (tagRow) {
      tagRow.remove();
      tagRow = undefined;
    }
  }
  root.append(...chips, message);
  refresh();
  return { root, refresh };
}

export function toggleCardSelection(selection, id) {
  const next = new Set(selection);
  if (!next.delete(id)) next.add(id);
  return next;
}

export function cardBatchUpdates(cards, action) {
  const update = (card, fields) => ({ id: card.id, layout_revision: card.layout_revision, ...fields });
  if (action.status) return cards.map(card => update(card, { status: action.status }));
  if (action.remove_status) return cards.map(card => update(card, { remove_status: action.remove_status }));
  if (cards.length < 2) return [];
  if (action.layout === 'left' || action.layout === 'top') {
    const axis = action.layout === 'left' ? 'x' : 'y';
    const edge = cards.reduce((min, card) => Math.min(min, card[axis]), Infinity);
    return cards.map(card => update(card, { [axis]: edge }));
  }
  if (action.layout !== 'distribute' || cards.length < 3) return [];
  const sorted = [...cards].sort((a, b) => a.x - b.x || a.y - b.y || (a.id < b.id ? -1 : Number(a.id > b.id)));
  const first = sorted[0];
  const last = sorted.at(-1);
  const totalWidth = sorted.reduce((sum, card) => sum + widthOf(card), 0);
  const gap = Math.max(0, (last.x + widthOf(last) - first.x - totalWidth) / (sorted.length - 1));
  let x = first.x;
  return sorted.map(card => {
    const entry = update(card, { x });
    x += widthOf(card) + gap;
    return entry;
  });
}

export function submitCardBatch(request, cards, action) {
  const updates = cardBatchUpdates(cards, action);
  if (updates.length) return request('/api/cards/batch-update', { updates });
}

export function screenToWorld(point, camera) {
  return { x: (point.x - camera.x) / camera.zoom, y: (point.y - camera.y) / camera.zoom };
}

export function addTextSticker(request, canvas_id, text, point) {
  const value = text.trim();
  if (value) return request('/api/sketches/sticker', { canvas_id, text: value, x: point.x, y: point.y });
}

export function deleteTextSticker(request, canvas_id, id) {
  return request('/api/sketches/sticker', { canvas_id, id }, 'DELETE');
}
