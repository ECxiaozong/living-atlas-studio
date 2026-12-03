import { STRINGS, tagLabel } from './logic.js';
import { copyText, element } from './dom.js';

function batchTitle(batch, t) {
  const key = ['addedStroke', 'erasedSketch', 'editCard'].find(key => STRINGS.zh[key] === batch?.summary);
  return key ? t[key] : batch?.summary?.trim() || t.untitled;
}

export function historyDrawer({ request, button, locale, t, locate, refreshBoard, isCurrent }) {
  const root = element('div', 'history');
  let batches = [];
  let board;
  let selected;
  let busy = false;
  let sequence = 0;
  const status = message => {
    const node = element('p', 'history-status', message);
    node.setAttribute('role', 'status');
    return node;
  };
  const date = new Intl.DateTimeFormat(locale, { dateStyle: 'medium', timeStyle: 'short' });

  function render(focus = document.activeElement?.dataset.historyFocus) {
    const rows = batches.map(batch => {
      const row = element('article', 'history-batch');
      const control = button('', () => select(batch), 'history-toggle');
      control.setAttribute('data-history-focus', batch.id);
      const timestamp = new Date(batch.applied_at);
      const time = Number.isNaN(timestamp.valueOf()) ? batch.applied_at : date.format(timestamp);
      control.append(element('strong', '', batchTitle(batch, t)),
        element('span', 'history-meta', [time, batch.status === 'rolled_back' ? t.rolledBack : ''].filter(Boolean).join(' · ')));
      control.disabled = busy;
      control.setAttribute('aria-expanded', String(selected?.batch.id === batch.id));
      row.append(control);
      if (selected?.batch.id === batch.id) {
        const detail = element('div', 'history-detail');
        if (selected.error) detail.append(status(selected.error));
        if (selected.diff) {
          selected.view ??= renderBoardDiff(selected.diff, { button, locale, t, locate, board });
          detail.append(selected.view);
          const actions = element('div', 'history-actions');
          actions.append(copyAction(selected, detail));
          detail.append(actions);
          if (batch.can_rollback && selected.confirm) {
            const confirm = element('div', 'history-confirm');
            const cancel = button(t.cancel, () => { selected.confirm = false; render('rollback'); });
            const action = button(t.rollback, rollback, 'button primary');
            cancel.setAttribute('data-history-focus', 'cancel-rollback');
            cancel.disabled = action.disabled = busy;
            confirm.setAttribute('aria-busy', String(busy));
            confirm.append(element('strong', '', t.confirmRollback), element('p', '', t.rollbackImpact), cancel, action);
            detail.append(confirm);
          } else if (batch.can_rollback) {
            const action = button(t.rollback, () => { selected.confirm = true; render('cancel-rollback'); });
            action.setAttribute('data-history-focus', 'rollback');
            actions.append(action);
          }
        } else if (selected.error) {
          detail.append(button(t.retry, () => select(batch, true)));
        } else detail.append(status(t.loadingDiff));
        row.append(detail);
      }
      return row;
    });
    root.replaceChildren(...rows);
    if (!rows.length) root.append(status(t.noHistory));
    if (focus) {
      Array.from(root.querySelectorAll('[data-history-focus]'))
        .find(control => control.dataset.historyFocus === focus)?.focus({ preventScroll: true });
    }
  }

  function copyAction(entry, detail) {
    const control = button(t.copyChangeSummary, copy, 'button history-copy');
    control.setAttribute('aria-live', 'polite');
    control.disabled = busy;
    let manual;
    let timer;
    const current = () => selected === entry && isCurrent() && control.isConnected && !control.closest('[hidden]');
    async function copy() {
      if (control.disabled || !current()) return;
      clearTimeout(timer);
      control.disabled = true;
      control.textContent = t.copyChangeSummary;
      manual?.remove();
      manual = undefined;
      const markdown = formatBoardDiffMarkdown(entry.diff, { batch: entry.batch, locale, t });
      const copied = await copyText(markdown, () => {
        if (!current()) return;
        manual = element('label', 'history-copy-manual', t.copyChangeSummaryManually);
        const input = element('textarea', 'note-copy-source');
        input.readOnly = true;
        input.value = markdown;
        manual.append(input);
        detail.append(manual);
        return input;
      });
      if (!current()) return;
      control.disabled = false;
      if (copied) {
        if (manual) {
          manual.remove();
          manual = undefined;
          control.focus({ preventScroll: true });
        }
        control.textContent = t.summaryCopied;
        timer = setTimeout(() => { if (current()) control.textContent = t.copyChangeSummary; }, 1600);
      }
    }
    return control;
  }

  async function load() {
    root.replaceChildren(status(t.loadingHistory));
    try {
      const payload = await request('/api/batches');
      if (!isCurrent()) return;
      batches = payload.batches;
      render();
    } catch {
      if (isCurrent()) root.replaceChildren(status(t.historyError), button(t.retry, load));
    }
  }

  async function select(batch, retry = false) {
    if (busy) return;
    const serial = ++sequence;
    selected = !retry && selected?.batch.id === batch.id ? undefined : { batch };
    render();
    if (!selected) return;
    try {
      const diff = await request('/api/diff?batch=' + encodeURIComponent(batch.id));
      if (serial !== sequence || !isCurrent()) return;
      selected.diff = diff;
    } catch {
      if (serial !== sequence || !isCurrent()) return;
      selected.error = t.diffError;
    }
    render();
  }

  async function rollback() {
    if (!selected?.confirm || busy || !isCurrent()) return;
    busy = true;
    selected.error = '';
    render();
    try {
      await request('/api/batches/rollback', { batch_id: selected.batch.id });
    } catch (error) {
      busy = false;
      if (!isCurrent()) return;
      selected.confirm = false;
      selected.error = error.status === 409 ? t.rollbackConflict : t.rollbackError;
      render('rollback');
      return;
    }
    if (!isCurrent()) return;
    selected = undefined;
    busy = false;
    await Promise.all([refreshBoard(), load()]);
  }

  function setBoard(next) {
    if (board === next) return;
    board = next;
    if (selected?.diff) {
      selected.view = undefined;
      render();
    }
  }

  void load();
  return { root, setBoard };
}

// Both presentations use the same order and localized descriptions for journal changes.
function diffSections(diff, { locale, t }) {
  const pair = (label, change, format = value => value) => change &&
    label + ' · ' + format(change.before) + ' → ' + format(change.after);
  const coords = ({ x, y }) => '(' + x.toFixed(1) + ', ' + y.toFixed(1) + ')';
  const tags = values => values.map(tag => tagLabel(tag, locale)).join(', ') || t.noStatusTags;
  const regionTitles = new Map([
    ...diff.addedRegions.map(item => [item.id, item.title]),
    ...diff.removedRegions.map(item => [item.id, item.title]),
    ...diff.renamedRegions.map(item => [item.id, item.title.after]),
  ]);
  const region = id => id ? regionTitles.get(id) ?? t.group : t.ungrouped;
  const cardRow = card => ({ ...card, title: card.title || t.untitled });
  const modified = change => ({
    ...cardRow(change.card),
    details: [pair(t.title, change.title), pair(t.statusTags, change.statusTags, tags),
      pair(t.position, change.movement, coords), pair(t.group, change.region, region)].filter(Boolean),
    body: change.body,
    bodySummary: change.body && t.bodyLineCounts.replace('{added}', change.body.addedCount).replace('{removed}', change.body.removedCount),
  });
  const edge = item => ({
    title: [item.fromTitle, item.label, item.toTitle].join(' · '),
    details: item.explanation ? [item.explanation] : [],
  });
  return [
    [t.addedCards, diff.addedCards.map(cardRow), 'added', 'cards'],
    [t.modifiedCards, diff.modifiedCards.map(modified), 'edited', 'cards'],
    [t.removedCards, diff.removedCards.map(cardRow), 'removed'],
    [t.addedRegions, diff.addedRegions, 'added', 'regions'],
    [t.renamedRegions, diff.renamedRegions.map(region => ({
      ...region, title: region.title.before + ' → ' + region.title.after,
    })), 'edited', 'regions'],
    [t.removedRegions, diff.removedRegions, 'removed'],
    [t.addedEdges, diff.addedEdges.map(edge), 'added'],
    [t.removedEdges, diff.removedEdges.map(edge), 'removed'],
  ];
}

export function formatBoardDiffMarkdown(diff, { batch = diff.batch, locale, t }) {
  const line = value => value.replace(/[\s\u0085]+/gu, ' ').trim();
  const counts = [
    [t.addedCards, diff.addedCards.length], [t.modifiedCards, diff.modifiedCards.length],
    [t.removedCards, diff.removedCards.length],
    [t.regionChanges, diff.addedRegions.length + diff.renamedRegions.length + diff.removedRegions.length],
    [t.connectionChanges, diff.addedEdges.length + diff.removedEdges.length],
  ];
  const blocks = ['# ' + line(batchTitle(batch, t)), counts.map(([label, count]) => label + ' ' + count).join(' · ')];
  for (const [heading, rows] of diffSections(diff, { locale, t })) {
    if (!rows.length) continue;
    const bullets = rows.map(row => '- ' + [row.title, ...(row.details ?? []), row.bodySummary]
      .filter(Boolean).map(line).filter(Boolean).join(' · '));
    blocks.push('## ' + heading, bullets.join('\n'));
  }
  if (blocks.length === 2) blocks.push(t.noDiff);
  return blocks.join('\n\n') + '\n';
}

export function renderBoardDiff(diff, { button, locale, t, locate, board }) {
  const root = element('div', 'board-diff');
  const counts = { added: 0, edited: 0, removed: 0 };
  const sections = [];
  const canvas = board?.canvas?.id;
  const live = {
    cards: new Set(board?.cards?.map(card => card.id)),
    regions: new Set(board?.regions?.map(region => region.id)),
  };
  let total = 0;
  for (const [label, rows, kind, collection] of diffSections(diff, { locale, t })) {
    if (!rows.length) continue;
    total += rows.length;
    counts[kind] += rows.length;
    const list = element('ul', 'diff-list');
    for (const { title, id, canvasID, canLocate, details = [], body, bodySummary } of rows) {
      const row = element('li', 'diff-row');
      if (canvas && (!canvasID || canvasID === canvas) && canLocate !== false && live[collection]?.has(id)) {
        row.append(button(title || t.untitled, () => locate(id, canvas), 'history-jump'));
      } else row.append(element('p', '', title));
      for (const text of details) row.append(element('p', 'history-meta', text));
      if (body) {
        const preview = element('details', 'diff-body');
        preview.append(element('summary', '', bodySummary));
        for (const line of body.lines) {
          const label = (line.kind === 'added' ? '+' : '−') + line.number + ' ';
          preview.append(element('div', 'diff-line ' + line.kind, label + line.text + (line.truncated ? '…' : '')));
        }
        row.append(preview);
      }
      list.append(row);
    }
    const section = element('section');
    section.append(element('h3', '', label + ' · ' + rows.length), list);
    sections.push({ kind, section });
  }
  const kinds = Object.entries(counts).filter(([, count]) => count > 0);
  if (kinds.length >= 2) {
    const filter = element('div', 'history-diff-filter');
    filter.setAttribute('role', 'group');
    filter.setAttribute('aria-label', t.changeKind);
    const controls = new Map();
    for (const [kind, count] of [['all', total], ...kinds]) {
      const control = button(t[kind] + ' ' + count, () => {
        for (const [key, pill] of controls) pill.setAttribute('aria-pressed', String(kind === key));
        for (const item of sections) item.section.hidden = kind !== 'all' && kind !== item.kind;
      }, 'pill');
      control.setAttribute('aria-pressed', String(kind === 'all'));
      controls.set(kind, control);
      filter.append(control);
    }
    root.append(filter);
  }
  for (const { section } of sections) root.append(section);
  if (!sections.length) root.append(element('p', 'history-status', t.noDiff));
  return root;
}
