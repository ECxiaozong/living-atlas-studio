import { cardsByRegion } from './atlas-jump.js';
import { copyText, element, highlightQueryText } from './dom.js';
import { matchesFilter, publicTagName, words } from './logic.js';

export function readingOrder(a, b) {
  return a.y - b.y || a.x - b.x || (a.id < b.id ? -1 : Number(a.id > b.id));
}

export function buildBoardOutline(board) {
  const regions = [...(board?.regions ?? [])].sort(readingOrder);
  const cards = [...(board?.cards ?? [])].sort(readingOrder);
  const open = new Map();
  for (const mark of board?.marks ?? []) {
    if (!mark.resolved) open.set(mark.target_id, (open.get(mark.target_id) ?? 0) + 1);
  }
  // An outline row has one home. A region tour can also visit nested regions' cards.
  const tourMembers = cardsByRegion({ regions, cards });
  const groups = regions.map(region => ({
    region, cards: [], cardCount: 0, openReviewCount: open.get(region.id) ?? 0,
    regionReviewCount: open.get(region.id) ?? 0,
    hasTour: tourMembers.has(region.id),
  }));
  const byId = new Map(groups.map(group => [group.region.id, group]));
  const loose = { region: null, cards: [], cardCount: 0, openReviewCount: 0 };
  for (const card of cards) {
    const group = byId.get(card.parent_region_id) ?? loose;
    const openReviewCount = open.get(card.id) ?? 0;
    group.cards.push({ ...card, openReviewCount });
    group.cardCount++;
    group.openReviewCount += openReviewCount;
  }
  return { groups, loose };
}

export function filterBoardOutline({ groups, loose }, { query = '', onlyOpenReviews = false, copy = words.en } = {}) {
  const key = query.trim().toLowerCase();
  const sections = loose.cardCount ? [...groups, loose] : groups;
  return sections.flatMap(group => {
    if (onlyOpenReviews && !group.openReviewCount) return [];
    const title = group.region ? group.region.title || copy.untitled : copy.ungrouped;
    const groupMatches = title.toLowerCase().includes(key);
    const cards = group.cards.filter(card =>
      (!onlyOpenReviews || card.openReviewCount > 0) &&
      (groupMatches || (card.title || copy.untitled).toLowerCase().includes(key)));
    return groupMatches || cards.length ? [{ ...group, title, cards }] : [];
  });
}

function action(label, className, run) {
  const button = element('button', className, label);
  button.type = 'button';
  button.addEventListener('click', run);
  return button;
}

const countLabel = (n, one, many) => (n === 1 ? one : many).replace('{n}', n);
const line = value => (value ?? '').replace(/\s+/gu, ' ').trim();

export function formatOutlineMarkdown(outline, { boardTitle, query = '', onlyOpenReviews = false, t }) {
  const groups = filterBoardOutline(outline, { query, onlyOpenReviews, copy: t });
  const reviewLabel = n => countLabel(n, t.outlineReview, t.outlineReviews);
  let regions = 0, cards = 0, reviews = 0;
  const sections = groups.map(group => {
    if (group.region) regions++;
    cards += group.cards.length;
    const open = group.cards.reduce((n, card) => n + card.openReviewCount, group.regionReviewCount ?? 0);
    reviews += open;
    const heading = '## ' + (line(group.title) || t.untitled) + (open ? ' · ' + reviewLabel(open) : '');
    const bullets = group.cards.map(card => {
      const tags = (card.tags ?? []).map(tag => line(tag.name)).filter(Boolean);
      const parts = [line(card.title) || t.untitled, tags.join(', ') || t.noStatus];
      if (card.openReviewCount) parts.push(reviewLabel(card.openReviewCount));
      return '- ' + parts.join(' · ');
    });
    return bullets.length ? heading + '\n\n' + bullets.join('\n') : heading;
  });
  const caption = [countLabel(regions, t.outlineRegion, t.outlineRegions),
    countLabel(cards, t.outlineCard, t.outlineCards), reviewLabel(reviews)];
  if (line(query)) caption.push(t.outlineQuery.replace('{query}', () => line(query)));
  if (onlyOpenReviews) caption.push(t.outlineOnlyOpen);
  return ['# ' + (line(boardTitle) || t.untitled), caption.join(' · '), ...sections].join('\n\n') + '\n';
}

export function formatRegionMarkdown(board, regionId, t = words.en) {
  const region = board?.regions?.find(item => item.id === regionId);
  if (!region) return '';
  const cards = (board.cards ?? []).filter(card => card.parent_region_id === regionId).sort(readingOrder);
  if (!cards.length) return '';

  const plain = value => line(value).replace(/[\\`*_~\[\]<>#&]/g, '\\$&');
  const blocks = ['# ' + (plain(region.title) || t.untitled)];
  for (const card of cards) {
    blocks.push('## ' + (plain(card.title) || t.untitled));
    const tags = (card.tags ?? []).map(tag => plain(publicTagName(tag))).filter(Boolean);
    if (tags.length) blocks.push(`**${t.regionMarkdownTags}:** ${tags.join(', ')}`);
    const body = (card.markdown ?? card.saved_markdown ?? card.display_markdown ?? '')
      .replace(/\r\n?/g, '\n').replace(/^(?:[ \t]*\n)+|\n[ \t\n]*$/g, '');
    if (body.trim()) blocks.push(body);
  }
  return blocks.join('\n\n') + '\n';
}

const statusColors = { risk: 'terracotta', final: 'sage', pending: 'brass', cut: 'muted', core: 'brass' };

const collapsedByBoard = new Map();
export function clearOutlineCollapseState() { collapsedByBoard.clear(); }

export function renderBoardOutline(board, { copy = words.en, activeId, onJumpRegion, onJumpCard, onStartRegionTour,
  onSpotlightRegion, onCopyRegion, initialFilter = '', onlyOpenReviews = false }) {
  const outline = buildBoardOutline(board);
  const boardId = board?.canvas?.id;
  const collapsed = collapsedByBoard.get(boardId) ?? new Set();
  if (boardId) collapsedByBoard.set(boardId, collapsed);
  const total = outline.groups.reduce((sum, group) => sum + group.openReviewCount, outline.loose.openReviewCount);
  const root = element('div', 'board-outline');
  const caption = [
    countLabel(outline.groups.length, copy.outlineRegion, copy.outlineRegions),
    countLabel(board?.cards?.length ?? 0, copy.outlineCard, copy.outlineCards),
  ];
  if (total > 0) caption.push(countLabel(total, copy.outlineReview, copy.outlineReviews));
  const totals = element('p', 'outline-totals', caption.join(' · '));
  const controls = element('div', 'outline-controls');
  const input = element('input', 'outline-filter');
  input.type = 'search';
  input.value = initialFilter;
  input.placeholder = copy.filterOutline;
  input.setAttribute('aria-label', copy.filterOutline);
  const list = element('div', 'outline-list');
  list.id = 'outline-results';
  list.setAttribute('role', 'group');
  list.setAttribute('aria-label', copy.outline);
  input.setAttribute('aria-controls', list.id);
  controls.append(input);
  if (total > 0) {
    const toggle = action(copy.openReviews, 'outline-review-toggle', () => {
      onlyOpenReviews = !onlyOpenReviews;
      toggle.setAttribute('aria-pressed', String(onlyOpenReviews));
      render();
    });
    toggle.setAttribute('aria-pressed', String(onlyOpenReviews));
    toggle.append(element('span', 'outline-review-total', total));
    controls.append(toggle);
  } else {
    onlyOpenReviews = false;
  }
  const copyButton = action(copy.copyOutline, 'outline-copy', copyOutline);
  const allCollapsed = () => outline.groups.every(({ region }) => collapsed.has(region.id));
  const bulk = action('', 'outline-bulk', () => {
    if (allCollapsed()) collapsed.clear();
    else for (const { region } of outline.groups) collapsed.add(region.id);
    render();
  });
  if (outline.groups.length >= 2) controls.append(bulk);
  controls.append(copyButton);
  root.append(totals, controls, list, element('p', 'outline-hints', copy.outlineHints));
  const rows = [];
  let selected;
  let visible;
  let manualCopy;
  let confirmationTimer;

  async function copyOutline() {
    if (copyButton.disabled) return;
    const current = visible;
    copyButton.disabled = true;
    clearTimeout(confirmationTimer);
    copyButton.textContent = copy.copyOutline;
    manualCopy?.remove();
    manualCopy = undefined;
    const markdown = formatOutlineMarkdown(outline, {
      boardTitle: board?.canvas?.title, query: input.value, onlyOpenReviews, t: copy,
    });
    const copied = await copyText(markdown, () => {
      if (current !== visible || !root.isConnected || root.closest('[hidden]')) return;
      manualCopy = element('label', 'review-copy-manual', copy.copyOutlineManually);
      const source = element('textarea', 'note-copy-source');
      source.readOnly = true;
      source.value = markdown;
      manualCopy.append(source);
      list.prepend(manualCopy);
      return source;
    });
    if (current !== visible) return;
    copyButton.disabled = false;
    if (copied) {
      if (manualCopy) {
        manualCopy.remove();
        manualCopy = undefined;
        copyButton.focus({ preventScroll: true });
      }
      copyButton.textContent = copy.summaryCopied;
      confirmationTimer = setTimeout(() => { copyButton.textContent = copy.copyOutline; }, 1600);
    }
  }

  function outlineTitle(title) {
    const span = element('span', 'outline-title');
    span.append(highlightQueryText(title, input.value));
    return span;
  }

  function select(row) {
    selected?.button.removeAttribute('data-selected');
    selected = row;
    if (row) {
      row.button.setAttribute('data-selected', 'true');
      input.setAttribute('aria-activedescendant', row.button.id);
    } else input.removeAttribute('aria-activedescendant');
  }

  function register(button, group, members, parent) {
    const row = { button, group, members, parent };
    button.id = 'outline-row-' + rows.length;
    rows.push(row);
    button.addEventListener('focus', () => select(row));
    return row;
  }

  function moveSelection(row, target) {
    if (target === input) select(row);
    else row.button.focus({ preventScroll: true });
    row.button.scrollIntoView({ block: 'nearest' });
  }

  function moveInTree(event) {
    const { target } = event;
    if (target === input ? input.value !== '' : target !== list && target !== selected.button) return;
    const left = event.key === 'ArrowLeft';
    const { branch, parent } = selected;
    const expand = !left;
    let next;
    if (branch?.setExpanded && branch.members.hidden === expand) {
      branch.setExpanded(expand);
      next = selected;
    } else if (left) {
      next = parent;
    } else if (branch && !branch.members.hidden) {
      next = rows.find(row => row.parent === selected);
    }
    if (!next) return;
    event.preventDefault();
    moveSelection(next, target);
  }

  root.addEventListener('keydown', event => {
    if (!selected || event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
        event.altKey || event.shiftKey || event.target.closest('textarea')) return;
    const mod = event.metaKey || event.ctrlKey;
    if (!mod && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) {
      event.preventDefault();
      const shown = rows.filter(row => !row.members?.hidden);
      const step = event.key === 'ArrowDown' ? 1 : -1;
      const next = shown[(shown.indexOf(selected) + step + shown.length) % shown.length];
      moveSelection(next, event.target);
    } else if (!mod && (event.key === 'ArrowLeft' || event.key === 'ArrowRight')) {
      moveInTree(event);
    } else if (event.key === 'Enter') {
      // Keep native Enter on disclosure, review, copy and other toolbar buttons.
      if (!mod && event.target !== input && event.target !== selected.button && event.target !== root) return;
      event.preventDefault();
      if (event.repeat) return;
      if (!mod) selected.button.click();
      else if (selected.group.hasTour) onStartRegionTour(selected.group.region.id);
    }
  });

  function render() {
    clearTimeout(confirmationTimer);
    manualCopy = undefined;
    list.replaceChildren();
    rows.length = 0;
    visible = filterBoardOutline(outline, { query: input.value, onlyOpenReviews, copy });
    const filtering = Boolean(input.value.trim()) || onlyOpenReviews;
    bulk.hidden = filtering;
    bulk.textContent = allCollapsed() ? copy.expandAll : copy.collapseAll;
    copyButton.disabled = visible.length === 0;
    copyButton.textContent = copy.copyOutline;
    for (const group of visible) {
      const { region, title, cards, cardCount, openReviewCount } = group;
      const section = element('section', 'outline-group');
      const header = element('div', 'outline-head');
      const members = element('div', 'outline-members');
      let branch;
      if (region) {
        members.id = 'outline-members-' + encodeURIComponent(region.id);
        const disclosure = action('', 'outline-disclosure', () => {
          setExpanded(members.hidden);
          select(rows[0]);
        });
        function setExpanded(expanded) {
          if (expanded) collapsed.delete(region.id);
          else collapsed.add(region.id);
          syncDisclosure();
          bulk.textContent = allCollapsed() ? copy.expandAll : copy.collapseAll;
        }
        function syncDisclosure() {
          members.hidden = !filtering && collapsed.has(region.id);
          disclosure.textContent = members.hidden ? '▸' : '▾';
          disclosure.setAttribute('aria-expanded', String(!members.hidden));
          disclosure.setAttribute('aria-label', (members.hidden ? copy.expandRegion : copy.collapseRegion) + ' · ' + title);
        }
        disclosure.setAttribute('aria-controls', members.id);
        disclosure.disabled = filtering;
        syncDisclosure();
        branch = { members, setExpanded: filtering ? undefined : setExpanded };
        header.append(disclosure);
      }
      const heading = element('h3');
      const label = region ? action('', 'outline-region', () => onJumpRegion(region.id)) : element('span', 'outline-region');
      const regionRow = region ? register(label, group) : undefined;
      if (regionRow) regionRow.branch = branch;
      label.append(outlineTitle(title));
      if (region && activeId === region.id) label.setAttribute('aria-current', 'location');
      const count = element('span', 'outline-count', cardCount);
      count.setAttribute('aria-label', copy.cardTotal.replace('{total}', cardCount));
      label.append(count);
      if (openReviewCount) {
        const reviews = element('span', 'outline-review-count');
        reviews.setAttribute('role', 'img');
        reviews.title = countLabel(openReviewCount, copy.outlineReview, copy.outlineReviews);
        reviews.setAttribute('aria-label', reviews.title);
        reviews.append(element('span', 'outline-dot terracotta'), String(openReviewCount));
        label.append(reviews);
      }
      heading.append(label);
      header.append(heading);
      if (region) {
        const tour = action('▶', 'outline-tour', () => onStartRegionTour(region.id));
        tour.setAttribute('aria-label', copy.regionTour + ' · ' + title);
        tour.title = copy.regionTour;
        tour.disabled = !group.hasTour;
        header.append(tour);
        if (cardCount > 0) {
          const spotlight = action('◎', 'outline-spotlight', () => onSpotlightRegion(region.id));
          spotlight.title = copy.spotlightRegion;
          spotlight.setAttribute('aria-label', copy.spotlightRegion);
          header.append(spotlight);
          let copying = false;
          const copyRegion = action('⧉', 'outline-region-copy', async () => {
            if (copying) return;
            copying = true;
            try {
              const markdown = formatRegionMarkdown(board, region.id, copy);
              if (markdown) await onCopyRegion(markdown, copyRegion);
            } finally {
              copying = false;
            }
          });
          copyRegion.title = copy.copyRegionMarkdown;
          copyRegion.setAttribute('aria-label', copy.copyRegionMarkdown);
          header.append(copyRegion);
        }
      }
      section.append(header);
      for (const card of cards) {
        const row = action('', 'outline-card', () => onJumpCard(card.id));
        register(row, group, members, regionRow);
        const status = Object.keys(statusColors).find(key => matchesFilter(card, key, [], []));
        const dot = element('span', 'outline-dot ' + (statusColors[status] ?? 'muted'));
        dot.setAttribute('role', 'img');
        dot.setAttribute('aria-label', copy[status ?? 'noStatus']);
        dot.title = copy[status ?? 'noStatus'];
        row.append(dot, outlineTitle(card.title || copy.untitled));
        if (card.id === activeId) row.setAttribute('aria-current', 'location');
        members.append(row);
      }
      section.append(members);
      list.append(section);
    }
    if (!list.children.length) list.append(element('p', 'empty', input.value.trim() ? copy.noOutlineMatches : copy.noCards));
    select(rows[0]);
  }
  input.addEventListener('input', render);
  render();
  return root;
}
