import { lifecycleStatusKeys, matchesFilter, statuses } from './logic.js';
import { copyText, element } from './dom.js';
import { cardReadingParts, countReadableUnits, formatReadingMeta, readingTotals } from './reader-stats.js';

const statusLabels = [
  ['核心', 'core', 'ocean'], ['已定稿', 'final', 'sage'], ['待定', 'pending', 'ochre'],
  ['风险', 'risk', 'terracotta'], ['砍项', 'cut', 'plum'], ['无状态', 'noStatus', 'neutral'],
];

const finalTag = statuses.find(tag => tag.name === '已定稿');
const briefPath = '/api/export?action_items_only=1';
const doctorPath = canvas => '/api/doctor' + (canvas ? '?canvas=' + encodeURIComponent(canvas) : '');
const line = value => (value ?? '').replace(/\s+/gu, ' ').trim();
const markdownLiteral = value => line(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
  .replace(/[\\\[\]*_~`]/g, '\\$&');
const decisionCards = report => report?.pending_and_risk_cards ?? [];
const decisionStatus = card => card.status === '风险' ? 'risk' : 'pending';

function reviewChecklistMarkdown(marks, boardTitle, t) {
  const heading = t.openReviewsHeading.replace('{n}', marks.length);
  const rows = marks.map(mark => '- [ ] [' + (markdownLiteral(mark.target_title) || t.untitled) + '] ' + markdownLiteral(mark.note));
  return ['# ' + markdownLiteral(boardTitle || t.untitled) + ' — ' + heading, '', ...rows, ''].join('\n');
}

export function formatHealthChecklistMarkdown(boardTitle, report, copy) {
  if (!report?.findings?.length) return '';
  const title = markdownLiteral(boardTitle) || markdownLiteral(report.title) || copy.untitled;
  const heading = copy.healthChecklistHeading.replace('{n}', report.findings.length);
  const rows = report.findings.map(issue => {
    const label = copy[issue.kind];
    const category = markdownLiteral(typeof label === 'string' ? label : issue.kind) || copy.health;
    const detail = [issue.detail, issue.file, issue.plugin_id, issue.note, issue.related_card_title]
      .map(markdownLiteral).find(Boolean);
    const description = [markdownLiteral(issue.title), detail].filter(Boolean).join(' · ');
    return '- [ ] [' + category + '] ' + (description || copy.untitled);
  });
  return ['# ' + title + ' — ' + heading, '', ...rows, ''].join('\n');
}

export function formatDecisionsMarkdown(boardTitle, report, copy) {
  const cards = decisionCards(report);
  if (!cards.length) return '';
  const title = markdownLiteral(boardTitle) || markdownLiteral(report.title) || copy.untitled;
  const heading = copy.decisionsHeading.replace('{n}', cards.length);
  const lines = ['# ' + title + ' — ' + heading, ''];
  for (const status of ['pending', 'risk']) {
    const group = cards.filter(card => decisionStatus(card) === status);
    if (!group.length) continue;
    lines.push('## ' + copy[status], '');
    for (const card of group) {
      const label = markdownLiteral(card.title)
        .replace(/^[#+-]/, '\\$&').replace(/^(\d{1,9})([.)])(?= |$)/, '$1\\$2');
      lines.push('- ' + (label || copy.untitled));
    }
    lines.push('');
  }
  return lines.join('\n');
}

export function formatReviewSummaryMarkdown(report, { boardTitle, t }) {
  const bullet = (...parts) => '- ' + parts.map(line).filter(Boolean).join(' · ');
  const section = (heading, bullets, empty) => '## ' + heading + '\n\n' + (bullets.join('\n') || empty);
  const counts = report.status_counts;
  const tally = [t.cardTotal.replace('{total}', counts.total ?? 0)];
  for (const [key, label] of statusLabels) {
    if (label !== 'core' && label !== 'noStatus') tally.push(t[label] + ' ' + (counts[key] ?? 0));
  }
  const decisions = decisionCards(report).map(card =>
    bullet(line(card.title) || t.untitled, card.region_title, t[decisionStatus(card)]));
  const reviews = [
    ...report.unresolved_marks.map(mark => bullet(mark.note, mark.target_title, t[mark.kind] || mark.kind)),
    ...report.sketch_annotations.map(note => bullet(note.text, note.target_card_title || note.region_title)),
  ];
  const findings = report.findings.map(issue => bullet(issue.title, t[issue.kind] || issue.kind,
    issue.detail || issue.file || issue.plugin_id || issue.note || issue.related_card_title));
  return [
    '# ' + (line(boardTitle) || line(report.title) || t.untitled),
    tally.join(' · '),
    section(t.decisions, decisions, t.noDecisions),
    section(t.reviews, reviews, t.noOpenReviews),
    section(t.health, findings, t.boardHealthy),
  ].join('\n\n') + '\n';
}

export async function copyPaletteReview({ brief, canvas, boardTitle, t, request, isCurrent, openReviews, hint }) {
  if (!isCurrent()) return;
  try {
    const markdown = brief ? await request(briefPath) :
      formatReviewSummaryMarkdown(await request(doctorPath(canvas)), { boardTitle, t });
    if (!isCurrent()) return;
    let hub;
    const copied = await copyText(markdown, () => {
      if (!isCurrent()) return;
      hub = openReviews();
      return hub.manualCopySource(markdown, brief ? t.copyBriefManually : t.copySummaryManually);
    });
    if (copied && isCurrent()) {
      hub?.clearManualCopy();
      hint(t.summaryCopied);
    }
  } catch {
    if (isCurrent()) hint(brief ? t.briefCopyError : t.summaryCopyError);
  }
}

export function reviewHub({ t, locale, button, request, boardTitle, onSpotlightStatus, isCurrentCanvas = () => true, locate, openAnchor, hasAnchor = () => true, finalize, refreshBoard }) {
  const root = element('div', 'review-hub');
  const strip = element('section', 'review-stats-strip');
  strip.setAttribute('aria-label', t.boardAtAGlance);
  strip.hidden = true;
  const totals = element('p', 'review-stats-totals');
  const statusRow = element('div', 'review-status-pills');
  strip.append(totals, statusRow);
  const toolbar = element('div', 'review-toolbar');
  const tabs = element('div', 'review-tabs');
  tabs.setAttribute('role', 'group');
  tabs.setAttribute('aria-label', t.reviewHealth);
  const panel = element('div', 'review-panel');
  const reportContent = element('div');
  panel.append(reportContent);
  panel.id = 'review-panel';
  const feedback = element('p', 'form-message');
  feedback.setAttribute('role', 'status');
  feedback.hidden = true;
  const copyButton = button(t.copySummary, () => copy(copyButton,
    () => formatReviewSummaryMarkdown(report, { boardTitle: currentBoardTitle(), t }),
    t.copySummaryManually, t.summaryCopyError), 'button review-copy');
  const briefButton = button(t.copyActionBrief, () => copy(briefButton,
    () => request(briefPath), t.copyBriefManually, t.briefCopyError), 'button review-brief-copy');
  const openButton = button(t.copyOpenReviews, () => copy(openButton,
    () => reviewChecklistMarkdown(openMarks(), line(currentBoardTitle()) || line(board?.canvas?.title) || line(report?.title), t),
    t.copyMarkdownManually, t.openReviewsCopyError), 'button review-copy-open');
  const healthButton = button(t.copyHealthChecklist, () => copy(healthButton,
    () => formatHealthChecklistMarkdown(line(currentBoardTitle()) || board?.canvas?.title, report, t),
    t.copyMarkdownManually, t.healthChecklistCopyError), 'button review-copy-health');
  const decisionsButton = button(t.copyDecisions, () => copy(decisionsButton,
    () => formatDecisionsMarkdown(line(currentBoardTitle()) || board?.canvas?.title, report, t),
    t.copyMarkdownManually, t.decisionsCopyError), 'button review-copy-decisions');
  for (const control of [copyButton, briefButton, openButton, healthButton, decisionsButton]) control.setAttribute('aria-live', 'polite');
  copyButton.disabled = openButton.hidden = healthButton.hidden = decisionsButton.hidden = true;
  const copyActions = element('div', 'review-copy-actions');
  copyActions.append(copyButton, briefButton, decisionsButton, openButton, healthButton);
  toolbar.append(tabs, copyActions);
  root.append(strip, toolbar, feedback, panel);

  let active = 'decisions';
  let board;
  let markState = 'all';
  let report;
  let canvas;
  let failed = false;
  let sequence = 0;
  let copying;
  let confirmationTimer;
  let manualCopy;
  const pending = new Set();
  const controls = new Map();
  const tabShortcuts = new Map();
  for (const [shortcut, key] of [['1', 'decisions'], ['2', 'marks'], ['3', 'health']]) {
    const control = button(t[key === 'marks' ? 'reviewTab' : key], () => { active = key; clearManualCopy(); render(); });
    control.setAttribute('aria-controls', panel.id);
    control.setAttribute('aria-keyshortcuts', shortcut);
    controls.set(key, control);
    tabShortcuts.set(shortcut, control);
    tabs.append(control);
  }

  function handleTabShortcut(event) {
    const control = tabShortcuts.get(event.key);
    if (!control || event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
        event.ctrlKey || event.metaKey || event.altKey || event.shiftKey || event.target.isContentEditable ||
        event.target.closest?.('input, textarea, select, [contenteditable]')) return false;
    event.preventDefault();
    event.stopPropagation();
    if (!event.repeat) {
      control.click();
      control.focus({ preventScroll: true });
    }
    return true;
  }

  function currentBoardTitle() {
    return typeof boardTitle === 'function' ? boardTitle() : boardTitle;
  }

  function reviewMarks() {
    return (board?.canvas?.id === canvas ? board?.marks : null) ?? report?.unresolved_marks ?? [];
  }

  function openMarks() {
    return reviewMarks().filter(mark => mark.resolved !== true);
  }

  function updateCopyButtons() {
    copyButton.disabled = !report || failed || copying === sequence;
    openButton.hidden = openMarks().length === 0;
    healthButton.hidden = active !== 'health' || failed || !report?.findings?.length;
    decisionsButton.hidden = active !== 'decisions' || failed || decisionCards(report).length === 0;
    openButton.disabled = briefButton.disabled = healthButton.disabled = decisionsButton.disabled = copying === sequence;
  }

  function resetConfirmation() {
    clearTimeout(confirmationTimer);
    copyButton.textContent = t.copySummary;
    briefButton.textContent = t.copyActionBrief;
    openButton.textContent = t.copyOpenReviews;
    healthButton.textContent = t.copyHealthChecklist;
    decisionsButton.textContent = t.copyDecisions;
  }

  function clearManualCopy() {
    manualCopy?.remove();
    manualCopy = undefined;
  }

  function manualCopySource(markdown, label) {
    clearManualCopy();
    manualCopy = element('label', 'review-copy-manual', label);
    const input = element('textarea', 'note-copy-source');
    input.readOnly = true;
    input.value = markdown;
    manualCopy.append(input);
    panel.prepend(manualCopy);
    return input;
  }

  async function copy(control, read, manualLabel, errorMessage) {
    const seq = sequence;
    const current = () => seq === sequence && !control.hidden && isCurrentCanvas(canvas) && root.isConnected && !root.closest('[hidden]');
    if (control.disabled || !current()) return;
    copying = seq;
    updateCopyButtons();
    resetConfirmation();
    feedback.hidden = true;
    clearManualCopy();
    try {
      const markdown = await read();
      if (!current()) return;
      const copied = await copyText(markdown, () => current() ? manualCopySource(markdown, manualLabel) : undefined);
      if (!copied || !current()) return;
      if (manualCopy) {
        clearManualCopy();
        control.disabled = false;
        control.focus();
      }
      control.textContent = t.summaryCopied;
      confirmationTimer = setTimeout(resetConfirmation, 1600);
    } catch {
      if (current()) {
        feedback.textContent = errorMessage;
        feedback.hidden = false;
      }
    } finally {
      if (seq === sequence) {
        copying = undefined;
        updateCopyButtons();
      }
    }
  }

  function render() {
    updateCopyButtons();
    for (const [key, control] of controls) control.setAttribute('aria-pressed', String(active === key));
    reportContent.replaceChildren();
    if (failed) {
      reportContent.append(element('p', 'empty', t.doctorError), button(t.retry, () => refresh(canvas)));
    } else if (!report) {
      reportContent.append(element('p', 'empty', t.loading));
    } else if (active === 'decisions') {
      decisions();
    } else if (active === 'marks') {
      reviews();
    } else {
      health();
    }
  }

  function row(title, detail, action, label, parent = reportContent) {
    const item = element('article', 'review-row');
    const content = element('div', 'review-detail');
    if (action) content.append(button(title, action, 'button review-locate'));
    else content.append(element('strong', '', title));
    if (detail) content.append(element('p', '', detail));
    if (label) content.append(element('small', '', label));
    item.append(content);
    parent.append(item);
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
    reportContent.append(summary);
    const cards = decisionCards(report);
    if (!cards.length) reportContent.append(element('p', 'empty', t.noDecisions));
    for (const card of cards) {
      const item = row(card.title || t.untitled, card.region_title, () => locate(card.id, canvas), t[decisionStatus(card)]);
      item.append(actionFor('final:' + card.id, t.finalizeCard, async current => {
        if (!await finalize(card, finalTag)) throw new Error(t.saveError);
        if (canvas === current) await refresh(current);
      }));
    }
  }

  function reviews() {
    const marks = reviewMarks();
    const stickers = report.sketch_annotations;
    const resolvedCount = marks.filter(mark => mark.resolved === true).length;
    const openCount = marks.length - resolvedCount;
    const list = element('div');
    const filter = element('div', 'review-state-filter');
    function showMarks() {
      list.replaceChildren();
      for (const control of filter.children) control.setAttribute('aria-pressed', String(markState === control.dataset.state));
      for (const mark of marks) {
        const state = mark.resolved === true ? 'resolved' : 'open';
        if (markState === 'all' || markState === state) markRow(mark, list);
      }
    }
    if (openCount && resolvedCount) {
      filter.setAttribute('role', 'group');
      filter.setAttribute('aria-label', t.reviews);
      for (const [state, label, count] of [['all', t.all, marks.length], ['open', t.reviewOpen, openCount], ['resolved', t.resolved, resolvedCount]]) {
        const control = button(label + ' ' + count, () => { markState = state; showMarks(); }, 'pill');
        control.dataset.state = state;
        filter.append(control);
      }
      reportContent.append(filter);
    } else {
      markState = 'all';
    }
    if (marks.length) reportContent.append(list);
    else if (!stickers.length) reportContent.append(element('p', 'empty', t.noMarks));
    showMarks();
    for (const sticker of stickers) {
      row(sticker.text, sticker.target_card_title || sticker.region_title,
        () => locate(sticker.target_card_id || sticker.region_id || sticker.id, canvas), t.stickers);
    }
  }

  function markRow(mark, list) {
    const kind = t[mark.kind];
    const resolved = mark.resolved === true;
    const label = resolved ? [kind, t.resolved].filter(Boolean).join(' · ') : kind;
    const item = row(mark.target_title || t.untitled, mark.note,
      () => locate(mark.target_id, mark.canvas_id || canvas), label, list);
    if (mark.anchor && Object.keys(mark.anchor).length && openAnchor && hasAnchor(mark)) {
      item.firstChild.append(button(t.openAnchor, () => openAnchor(mark), 'button review-locate'));
    }
    if (!resolved) item.append(actionFor('resolve:' + mark.id, t.resolve, async current => {
      await request('/api/marks/resolve', { id: mark.id });
      if (canvas === current) {
        await refreshBoard(current);
        if (canvas === current) await refresh(current);
      }
    }));
  }

  function health() {
    if (!report.findings.length) reportContent.append(element('p', 'empty', t.boardHealthy));
    for (const issue of report.findings) {
      const label = t[issue.kind] || issue.kind;
      const detail = issue.file || issue.plugin_id || issue.note;
      const item = row(issue.title || label, detail, issue.target_kind ? () => locate(issue.target_id, canvas) : null,
        issue.title ? label : '');
      if (issue.related_card_id) item.firstChild.append(button(issue.related_card_title || t.untitled,
        () => locate(issue.related_card_id, canvas), 'button review-locate'));
    }
  }

  function updateStatuses(cards) {
    statusRow.replaceChildren();
    for (const key of lifecycleStatusKeys) {
      const count = cards.filter(card => matchesFilter(card, key, [], [])).length;
      if (count) statusRow.append(button(t[key] + ' · ' + count, () => onSpotlightStatus(key), 'pill'));
    }
    statusRow.hidden = !statusRow.children.length;
  }

  function setBoard(nextBoard) {
    board = nextBoard;
    strip.hidden = !board?.canvas;
    updateCopyButtons();
    if (strip.hidden) return;
    const { cards, regions } = board;
    let cjkCount = 0, latinWordCount = 0;
    for (const card of cards) {
      const units = countReadableUnits(cardReadingParts(card).join('\n\n'));
      cjkCount += units.cjkCount;
      latinWordCount += units.latinWordCount;
    }
    totals.textContent = [
      (cards.length === 1 ? t.outlineCard : t.outlineCards).replace('{n}', cards.length),
      (regions.length === 1 ? t.outlineRegion : t.outlineRegions).replace('{n}', regions.length),
      formatReadingMeta(readingTotals(cjkCount, latinWordCount), locale),
    ].filter(Boolean).join(' · ');
    updateStatuses(cards);
  }

  async function refresh(id) {
    const seq = ++sequence;
    resetConfirmation();
    clearManualCopy();
    if (canvas !== id) markState = 'all';
    if (canvas !== id || failed) {
      report = undefined;
      feedback.hidden = true;
    }
    canvas = id;
    failed = false;
    render();
    try {
      const fresh = await request(doctorPath(id));
      if (seq === sequence) report = fresh;
    } catch {
      if (seq === sequence) failed = true;
    }
    if (seq === sequence) render();
  }

  return { root, setBoard, updateStatuses, refresh, manualCopySource, clearManualCopy, handleTabShortcut };
}
