import { element } from './dom.js';
import { filters, matchesFilter, tagLabel, words } from './logic.js';

// A mark on a region applies to its direct members, just like the Annotated preset.
// Stickers and resolved marks count only for Annotated.
export function spotlightCards(board, { status = 'all', tag, needsReview = false } = {}) {
  const reviewCounts = new Map();
  const marks = board.marks ?? [];
  for (const mark of marks) {
    if (!mark.resolved) reviewCounts.set(mark.target_id, (reviewCounts.get(mark.target_id) ?? 0) + 1);
  }
  const cards = board.cards ?? [];
  const matching = new Set();
  for (const card of cards) {
    if (needsReview && !reviewCounts.has(card.id) && !reviewCounts.has(card.parent_region_id)) continue;
    if (tag && !card.tags?.some(item => item.name === tag)) continue;
    if (matchesFilter(card, status, marks, board.sketch_annotations ?? [])) matching.add(card.id);
  }
  return { active: Boolean(status !== 'all' || tag || needsReview), matching,
    matched: matching.size, total: cards.length, reviewCounts };
}

export function applyCardSpotlight(box, spotlight) {
  const match = spotlight.matching.has(box.dataset.cardId);
  box.classList.toggle('spotlight-match', spotlight.active && match);
  box.classList.toggle('dim', spotlight.active && !match);
}

export function renderSpotlightControls(strip, filter, spotlight, locale, change, showPresets = true) {
  const copy = words[locale];
  strip.replaceChildren();
  function pill(key, label, selected, next) {
    const node = element('button', 'pill', label);
    node.type = 'button';
    node.setAttribute('data-preset', key);
    node.setAttribute('aria-pressed', String(selected));
    node.addEventListener('click', () => change(next, key));
    strip.append(node);
  }

  if (showPresets) {
    for (const key of filters) {
      if (key === 'all') pill(key, copy.all, !spotlight.active, {});
      else pill(key, copy[key], key === filter.status, { ...filter, status: key });
    }
    if (filter.tag) pill('tag', tagLabel({ name: filter.tag }, locale), true, { ...filter, tag: undefined });
    if (spotlight.reviewCounts.size) {
      pill('needsReview', copy.needsReview, Boolean(filter.needsReview), { ...filter, needsReview: !filter.needsReview });
    }
  }
  if (!spotlight.active) return;
  const badge = element('span', 'filter-match-count');
  const count = element('span', '', spotlight.matched + ' / ' + spotlight.total);
  count.setAttribute('role', 'status');
  count.setAttribute('aria-label', copy.filterMatches.replace('{matched}', spotlight.matched).replace('{total}', spotlight.total));
  const clear = element('button', 'filter-clear', '×');
  clear.type = 'button';
  clear.title = copy.clearFilters;
  clear.setAttribute('aria-label', copy.clearFilters);
  clear.addEventListener('click', () => change({}, 'all'));
  badge.append(count, clear);
  strip.append(badge);
}
