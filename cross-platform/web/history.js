import { STRINGS, tagLabel } from './logic.js';
import { element } from './markdown.js';

export function historyDrawer({ request, button, locale, t, locate, refreshBoard, isCurrent }) {
  const root = element('div', 'history');
  let batches = [];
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
      const actionLabel = ['addedStroke', 'erasedSketch', 'editCard'].find(key => STRINGS.zh[key] === batch.summary);
      control.append(element('strong', '', actionLabel ? t[actionLabel] : batch.summary || t.untitled),
        element('span', 'history-meta', [time, batch.status === 'rolled_back' ? t.rolledBack : ''].filter(Boolean).join(' · ')));
      control.disabled = busy;
      control.setAttribute('aria-expanded', String(selected?.batch.id === batch.id));
      row.append(control);
      if (selected?.batch.id === batch.id) {
        const detail = element('div', 'history-detail');
        if (selected.error) detail.append(status(selected.error));
        if (selected.diff) {
          detail.append(renderBoardDiff(selected.diff, { button, locale, t, locate }));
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
            detail.append(action);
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

  void load();
  return root;
}

export function renderBoardDiff(diff, { button, locale, t, locate }) {
  const root = element('div', 'board-diff');
  const text = (parent, value, className = '') => parent.append(element('p', className, value));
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

  function cardRow(card, change) {
    const row = element('li', 'diff-row');
    if (card.canLocate) row.append(button(card.title, () => locate(card.id, card.canvasID), 'diff-locate'));
    else text(row, card.title);
    if (change) {
      for (const line of [pair(t.title, change.title), pair(t.statusTags, change.statusTags, tags),
        pair(t.position, change.movement, coords), pair(t.group, change.region, region)]) {
        if (line) text(row, line, 'history-meta');
      }
      if (change.body) {
        const body = element('details', 'diff-body');
        const count = t.bodyLineCounts.replace('{added}', change.body.addedCount).replace('{removed}', change.body.removedCount);
        body.append(element('summary', '', count));
        for (const line of change.body.lines) {
          const label = (line.kind === 'added' ? '+' : '−') + line.number + ' ';
          body.append(element('div', 'diff-line ' + line.kind, label + line.text + (line.truncated ? '…' : '')));
        }
        row.append(body);
      }
    }
    return row;
  }
  const regionRow = item => element('li', 'diff-row', item.title.after ? item.title.before + ' → ' + item.title.after : item.title);
  const edgeRow = edge => {
    const row = element('li', 'diff-row', [edge.fromTitle, edge.label, edge.toTitle].join(' · '));
    if (edge.explanation) text(row, edge.explanation, 'history-meta');
    return row;
  };
  const sections = [
    [t.addedCards, diff.addedCards, card => cardRow(card)],
    [t.modifiedCards, diff.modifiedCards, item => cardRow(item.card, item)],
    [t.removedCards, diff.removedCards, card => cardRow(card)],
    [t.addedRegions, diff.addedRegions, regionRow],
    [t.renamedRegions, diff.renamedRegions, regionRow],
    [t.removedRegions, diff.removedRegions, regionRow],
    [t.addedEdges, diff.addedEdges, edgeRow],
    [t.removedEdges, diff.removedEdges, edgeRow],
  ];
  for (const [label, entries, row] of sections) {
    if (!entries.length) continue;
    const list = element('ul', 'diff-list');
    list.append(...entries.map(row));
    root.append(element('h3', '', label + ' · ' + entries.length), list);
  }
  if (!root.children.length) text(root, t.noDiff, 'history-status');
  return root;
}
