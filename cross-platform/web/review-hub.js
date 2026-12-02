import { statuses } from './logic.js';
import { element } from './markdown.js';

const statusLabels = [
  ['核心', 'core', 'ocean'], ['已定稿', 'final', 'sage'], ['待定', 'pending', 'ochre'],
  ['风险', 'risk', 'terracotta'], ['砍项', 'cut', 'plum'], ['无状态', 'noStatus', 'neutral'],
];

const finalTag = statuses.find(tag => tag.name === '已定稿');

export function reviewHub({ t, button, request, locate, openAnchor, hasAnchor = () => true, finalize, refreshBoard }) {
  const root = element('div', 'review-hub');
  const tabs = element('div', 'review-tabs');
  tabs.setAttribute('role', 'group');
  tabs.setAttribute('aria-label', t.reviewHealth);
  const panel = element('div', 'review-panel');
  panel.id = 'review-panel';
  const feedback = element('p', 'form-message');
  feedback.setAttribute('role', 'status');
  feedback.hidden = true;
  root.append(tabs, feedback, panel);

  let active = 'decisions';
  let report;
  let canvas;
  let failed = false;
  let sequence = 0;
  const pending = new Set();
  const controls = new Map();
  for (const key of ['decisions', 'marks', 'health']) {
    const control = button(t[key === 'marks' ? 'reviewTab' : key], () => { active = key; render(); });
    control.setAttribute('aria-controls', panel.id);
    controls.set(key, control);
    tabs.append(control);
  }

  function render() {
    for (const [key, control] of controls) control.setAttribute('aria-pressed', String(active === key));
    panel.replaceChildren();
    if (failed) {
      panel.append(element('p', 'empty', t.doctorError), button(t.retry, () => refresh(canvas)));
    } else if (!report) {
      panel.append(element('p', 'empty', t.loading));
    } else if (active === 'decisions') {
      decisions();
    } else if (active === 'marks') {
      reviews();
    } else {
      health();
    }
  }

  function row(title, detail, action, label) {
    const item = element('article', 'review-row');
    const content = element('div', 'review-detail');
    if (action) content.append(button(title, action, 'button review-locate'));
    else content.append(element('strong', '', title));
    if (detail) content.append(element('p', '', detail));
    if (label) content.append(element('small', '', label));
    item.append(content);
    panel.append(item);
    return item;
  }

  function actionFor(key, label, action) {
    const control = button(label, async () => {
      if (pending.has(key)) return;
      pending.add(key);
      control.disabled = true;
      feedback.hidden = true;
      const current = canvas;
      try {
        await action(current);
      } catch {
        if (current === canvas) {
          feedback.textContent = t.saveError;
          feedback.hidden = false;
        }
      } finally {
        pending.delete(key);
        for (const button of root.querySelectorAll('button')) {
          if (button.dataset.reviewAction === key) button.disabled = false;
        }
      }
    });
    control.dataset.reviewAction = key;
    control.disabled = pending.has(key);
    return control;
  }

  function decisions() {
    const summary = element('div', 'review-summary');
    summary.append(element('strong', '', t.cardTotal.replace('{total}', report.status_counts.total)));
    const stats = element('ul', 'review-stats');
    for (const [status, label, color] of statusLabels) {
      const count = report.status_counts[status] ?? 0;
      const entry = element('li', 'review-stat ' + color);
      entry.append(element('span', '', t[label]), element('strong', '', String(count)));
      const bar = element('span', 'review-stat-bar');
      bar.setAttribute('aria-hidden', 'true');
      bar.style.setProperty('--count', (100 * count / Math.max(1, report.status_counts.total)) + '%');
      entry.append(bar);
      stats.append(entry);
    }
    summary.append(stats);
    panel.append(summary);
    if (!report.pending_and_risk_cards.length) panel.append(element('p', 'empty', t.noDecisions));
    for (const card of report.pending_and_risk_cards) {
      const item = row(card.title || t.untitled, card.region_title, () => locate(card.id, canvas), card.status === '风险' ? t.risk : t.pending);
      item.append(actionFor('final:' + card.id, t.finalizeCard, async current => {
        if (!await finalize(card, finalTag)) throw new Error(t.saveError);
        if (canvas === current) await refresh(current);
      }));
    }
  }

  function reviews() {
    const { unresolved_marks: marks, sketch_annotations: stickers } = report;
    if (!marks.length && !stickers.length) panel.append(element('p', 'empty', t.noOpenReviews));
    for (const mark of marks) {
      const item = row(mark.target_title || t.untitled, mark.note,
        () => locate(mark.target_id, mark.canvas_id || canvas), t[mark.kind]);
      if (mark.anchor && Object.keys(mark.anchor).length && openAnchor && hasAnchor(mark)) {
        item.firstChild.append(button(t.openAnchor, () => openAnchor(mark), 'button review-locate'));
      }
      item.append(actionFor('resolve:' + mark.id, t.resolve, async current => {
        await request('/api/marks/resolve', { id: mark.id });
        if (canvas === current) {
          await refreshBoard(current);
          if (canvas === current) await refresh(current);
        }
      }));
    }
    for (const sticker of stickers) {
      row(sticker.text, sticker.target_card_title || sticker.region_title,
        () => locate(sticker.target_card_id || sticker.region_id || sticker.id, canvas), t.stickers);
    }
  }

  function health() {
    if (!report.findings.length) panel.append(element('p', 'empty', t.boardHealthy));
    for (const issue of report.findings) {
      const label = t[issue.kind] || issue.kind;
      const detail = issue.file || issue.plugin_id || issue.note;
      const item = row(issue.title || label, detail, issue.target_kind ? () => locate(issue.target_id, canvas) : null,
        issue.title ? label : '');
      if (issue.related_card_id) item.firstChild.append(button(issue.related_card_title || t.untitled,
        () => locate(issue.related_card_id, canvas), 'button review-locate'));
    }
  }

  async function refresh(id) {
    const seq = ++sequence;
    if (canvas !== id) {
      report = undefined;
      feedback.hidden = true;
    }
    canvas = id;
    failed = false;
    render();
    try {
      const fresh = await request('/api/doctor' + (id ? '?canvas=' + encodeURIComponent(id) : ''));
      if (seq === sequence) report = fresh;
    } catch {
      if (seq === sequence) failed = true;
    }
    if (seq === sequence) render();
  }

  return { root, refresh };
}
