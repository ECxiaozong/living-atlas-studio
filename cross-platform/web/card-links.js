import { copyText, element, highlightQueryText } from './dom.js';
import { formatCardWikiLink } from './export-menu.js';
import { words } from './logic.js';
import { highlighted, searchPath } from './palette.js';

export const linkWords = {
  zh: {
    title: '语义连线', outgoing: '出向', incoming: '入向反链', add: '添加连线', remove: '移除连线',
    direction: '连线方向', directions: { all: '全部', outgoing: '引用', incoming: '被引用' },
    find: '搜索要连接的卡片', kind: '连线类型', reason: '说明（选填）', connect: '建立连线',
    loading: '正在读取连线…', loadError: '没能读取连线。', missing: '没有匹配的卡片。',
    addError: '没能建立连线，请重试。', removeError: '没能移除连线，请重试。', exists: '这条连线已存在。',
    types: { related_to: '相关', supports: '支持', critiques: '批判', depends_on: '依赖', reinterprets: '重释',
      compares: '比较', analogous_to: '类比' },
  },
  en: {
    title: 'Semantic links', outgoing: 'Outgoing', incoming: 'Backlinks', add: 'Add link', remove: 'Remove link',
    direction: 'Link direction', directions: { all: 'All', outgoing: 'Links to', incoming: 'Referenced by' },
    find: 'Search for a card to connect', kind: 'Link type', reason: 'Explanation (optional)', connect: 'Connect cards',
    loading: 'Loading links…', loadError: 'Could not load links.', missing: 'No matching cards.',
    addError: 'Could not connect the cards. Try again.', removeError: 'Could not remove the link. Try again.', exists: 'This link already exists.',
    types: { related_to: 'Related to', supports: 'Supports', critiques: 'Critiques', depends_on: 'Depends on', reinterprets: 'Reinterprets',
      compares: 'Compares', analogous_to: 'Analogous to' },
  },
};

export function groupCardLinks(links, cardId) {
  return {
    outgoing: links.filter(link => link.from.id === cardId),
    incoming: links.filter(link => link.to.id === cardId),
  };
}

const markdownText = value => (value ?? '').replace(/\s+/gu, ' ').trim().replace(/[\\`*_~\[\]<>#&]/g, '\\$&');

// Use the groups from groupCardLinks and preserve the order within each group.
export function formatCardLinksMarkdown(cardTitle, { outgoing, incoming }, copy = words.en) {
  if (!outgoing.length && !incoming.length) return '';
  const title = markdownText(cardTitle) || copy.untitled;
  const sections = [`### ${title} — ${copy.cardLinksMarkdown}`];
  for (const [heading, links, endpoint] of [[copy.linksTo, outgoing, 'to'], [copy.referencedBy, incoming, 'from']]) {
    if (!links.length) continue;
    const bullets = links.map(link => {
      const wikiLink = formatCardWikiLink(link[endpoint], copy.untitled);
      const label = markdownText(link.label);
      return `- ${wikiLink}${label ? ' — ' + label : ''}`;
    });
    sections.push('#### ' + heading, bullets.join('\n'));
  }
  return sections.join('\n\n') + '\n';
}

export function cardLinks({ cardId, cardTitle, request, text, labels, locate, onChange, onEditingChange, isCurrent, delay = 130 }) {
  const root = element('aside', 'card-links');
  const header = element('div', 'card-links-header');
  const heading = element('h3', '', text.title);
  heading.id = 'card-links-title';
  root.setAttribute('aria-labelledby', heading.id);
  root.tabIndex = -1;
  const copyButton = control(labels.copyCardLinks, copyLinks, 'card-links-copy');
  copyButton.hidden = true;
  const copyFeedback = element('div', 'card-links-copy-manual');
  header.append(heading, copyButton);
  const filter = element('div', 'links-direction-filter');
  filter.setAttribute('role', 'group');
  filter.setAttribute('aria-label', text.direction);
  filter.hidden = true;
  const groups = element('div', 'link-groups');
  const status = element('p', 'form-message');
  status.setAttribute('role', 'status');
  const add = control(text.add, () => {
    setEditing(form.hidden);
    if (!form.hidden) input.focus();
  });
  const form = element('form', 'link-form');
  form.id = 'card-link-form';
  add.setAttribute('aria-controls', form.id);
  add.setAttribute('aria-expanded', 'false');
  form.hidden = true;
  const input = element('input');
  input.type = 'search';
  input.maxLength = 256;
  input.autocomplete = 'off';
  const results = element('div', 'link-results');
  const searchStatus = element('p', 'form-message');
  searchStatus.setAttribute('role', 'status');
  const options = element('div', 'link-options');
  options.hidden = true;
  const kind = element('select');
  for (const [id, label] of Object.entries(text.types)) {
    const option = element('option', '', label);
    option.value = id;
    kind.append(option);
  }
  kind.value = 'related_to';
  const reason = element('input');
  reason.maxLength = 2000;
  const submit = element('button', 'button primary', text.connect);
  submit.type = 'submit';
  options.append(field(text.kind, kind), field(text.reason, reason), submit);
  form.append(field(text.find, input), results, searchStatus, options);
  root.append(header, copyFeedback, filter, groups, status, add, form);

  let direction = 'all';
  let sequence = 0;
  let timer;
  let selected;
  let writing = false;
  let revision = 0;
  let linksMarkdown = '';
  let copying = false;
  let confirmationTimer;

  function resetCopyFeedback() {
    clearTimeout(confirmationTimer);
    copyButton.textContent = labels.copyCardLinks;
    copyFeedback.replaceChildren();
  }

  function setCopyMarkdown(markdown) {
    linksMarkdown = markdown;
    resetCopyFeedback();
    copyButton.hidden = !markdown;
    copyButton.disabled = false;
  }

  async function copyLinks() {
    if (!linksMarkdown || copyButton.disabled || copying || !isCurrent()) return;
    copying = true;
    const version = revision;
    const markdown = linksMarkdown;
    const current = () => isCurrent() && version === revision;
    resetCopyFeedback();
    let source;
    try {
      const copied = await copyText(markdown, () => {
        if (!current()) return;
        source = element('textarea', 'note-copy-source');
        source.readOnly = true;
        source.value = markdown;
        copyFeedback.append(field(labels.copyMarkdownManually, source));
        return source;
      });
      if (!current() || !copied) return;
      if (source) {
        copyFeedback.replaceChildren();
        copyButton.focus({ preventScroll: true });
      }
      copyButton.textContent = labels.summaryCopied;
      confirmationTimer = setTimeout(resetCopyFeedback, 1600);
    } finally {
      copying = false;
    }
  }

  function setEditing(editing) {
    form.hidden = !editing;
    add.setAttribute('aria-expanded', String(editing));
    onEditingChange?.(editing);
  }

  function control(label, action, className = 'button') {
    const button = element('button', className, label);
    button.type = 'button';
    button.addEventListener('click', action);
    return button;
  }

  function field(label, input) {
    const wrapper = element('label', '', label);
    wrapper.append(input);
    return wrapper;
  }

  function selectDirection(key) {
    direction = key;
    for (const button of filter.children) {
      button.setAttribute('aria-pressed', String(button.getAttribute('data-direction') === key));
    }
    for (const section of groups.children) {
      section.hidden = key !== 'all' && section.getAttribute('data-direction') !== key;
    }
  }

  async function refresh() {
    const version = ++revision;
    copyButton.disabled = true;
    try {
      const links = await request('/api/links?' + new URLSearchParams({ card_id: cardId }));
      if (!isCurrent() || version !== revision) return;
      const grouped = groupCardLinks(links, cardId);
      groups.replaceChildren(...Object.entries(grouped).map(([key, links]) => {
        const group = element('section', 'link-group');
        group.setAttribute('data-direction', key);
        const heading = element('h4', '', text[key]);
        heading.append(element('span', 'link-count', ' · ' + links.length));
        group.append(heading);
        if (!links.length) group.append(element('span', 'link-empty', '—'));
        for (const link of links) {
          const peer = key === 'outgoing' ? link.to : link.from;
          const row = element('div', 'link-row');
          const jump = control(peer.title || labels.untitled, () => locate(peer.id, peer.canvas_id), 'link-jump');
          jump.append(element('small', '', [peer.canvas_title, link.label || text.types[link.kind]].filter(Boolean).join(' · ')));
          if (link.explanation) jump.append(element('small', 'link-explanation', link.explanation));
          const remove = control(text.remove, () => removeLink(link.id, remove));
          remove.setAttribute('aria-label', text.remove + ' · ' + (peer.title || labels.untitled));
          row.append(jump, remove);
          group.append(row);
        }
        return group;
      }));
      const outgoing = grouped.outgoing.length, incoming = grouped.incoming.length;
      const all = outgoing + incoming;
      filter.hidden = all < 4 || !outgoing || !incoming;
      filter.replaceChildren();
      if (!filter.hidden) {
        for (const [key, count] of Object.entries({ all, outgoing, incoming })) {
          const pill = control(text.directions[key] + ' ' + count, () => selectDirection(key), 'pill');
          pill.setAttribute('data-direction', key);
          filter.append(pill);
        }
      }
      selectDirection(filter.hidden ? 'all' : direction);
      setCopyMarkdown(formatCardLinksMarkdown(cardTitle, grouped, labels));
      return true;
    } catch {
      if (!isCurrent() || version !== revision) return;
      filter.hidden = true;
      setCopyMarkdown('');
      groups.replaceChildren(element('p', 'form-message', text.loadError), control(labels.retry, refresh));
      return false;
    }
  }

  async function removeLink(id, button) {
    if (writing) return;
    writing = true;
    button.disabled = true;
    status.textContent = '';
    try {
      await request('/api/links', { id }, 'DELETE');
      if (isCurrent()) await refresh();
      await onChange();
      if (isCurrent()) add.focus({ preventScroll: true });
    } catch {
      if (isCurrent()) status.textContent = text.removeError;
    } finally {
      writing = false;
      button.disabled = false;
    }
  }

  function search() {
    clearTimeout(timer);
    const version = ++sequence;
    results.replaceChildren();
    selected = undefined;
    options.hidden = true;
    searchStatus.textContent = '';
    const terms = input.value.trim();
    if (!terms) return;
    searchStatus.textContent = labels.searchLoading;
    timer = setTimeout(async () => {
      if (!isCurrent() || version !== sequence) return;
      try {
        const hits = (await request(searchPath(terms, true))).filter(hit => hit.target_id !== cardId);
        if (!isCurrent() || version !== sequence) return;
        searchStatus.textContent = hits.length ? '' : text.missing;
        results.replaceChildren(...hits.map(hit => {
          const pick = control('', () => {
            selected = hit;
            for (const candidate of results.children) candidate.setAttribute('aria-pressed', String(candidate === pick));
            options.hidden = false;
            kind.focus({ preventScroll: true });
          }, 'link-jump link-pick');
          pick.setAttribute('aria-pressed', 'false');
          const title = element('span');
          title.append(highlightQueryText(hit.title || labels.untitled, terms));
          pick.append(title, element('small', '', hit.canvas_title));
          if (hit.snippet) pick.append(highlighted(hit.snippet, hit.highlights));
          return pick;
        }));
      } catch {
        if (isCurrent() && version === sequence) searchStatus.textContent = labels.searchFailed;
      }
    }, delay);
  }

  input.addEventListener('input', event => { if (!event.isComposing) search(); });
  input.addEventListener('compositionend', search);
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (!selected || writing || event.isComposing) return;
    writing = true;
    submit.disabled = true;
    searchStatus.textContent = '';
    try {
      const reply = await request('/api/links', {
        from_id: cardId, to_id: selected.target_id, kind: kind.value, explanation: reason.value,
      });
      if (isCurrent()) {
        if (reply.changed) {
          await refresh();
          if (isCurrent()) {
            input.value = '';
            reason.value = '';
            search();
            setEditing(false);
            add.focus({ preventScroll: true });
          }
        } else searchStatus.textContent = text.exists;
      }
      if (reply.changed) await onChange();
    } catch (error) {
      if (isCurrent()) searchStatus.textContent = error.status === 400 ? labels.invalidLink : text.addError;
    } finally {
      writing = false;
      submit.disabled = false;
    }
  });

  async function load() {
    status.textContent = text.loading;
    await refresh();
    if (isCurrent()) status.textContent = '';
  }
  return { root, load };
}
