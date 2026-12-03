import { element, highlightQueryText } from './dom.js';
import { dispatchPalette, paletteResults, searchPath } from './palette.js';

export function createPalette({
  dialog, text, labels, entries, recentCards = () => [], request, actions, enabled = () => true, delay = 130,
}) {
  const input = element('input');
  input.type = 'search';
  input.maxLength = 256;
  input.autocomplete = 'off';
  input.spellcheck = false;
  input.placeholder = text.scope;
  input.setAttribute('aria-label', text.scope);
  input.setAttribute('role', 'combobox');
  input.setAttribute('aria-expanded', 'true');
  input.setAttribute('aria-autocomplete', 'list');
  const list = element('div', 'palette-results');
  list.id = 'palette-results';
  list.setAttribute('role', 'listbox');
  list.setAttribute('aria-label', text.search);
  input.setAttribute('aria-controls', list.id);
  const status = element('p', 'palette-status');
  status.setAttribute('role', 'status');
  status.hidden = true;
  const close = element('button', 'button icon', '×');
  close.type = 'button';
  close.setAttribute('aria-label', labels.close);
  close.addEventListener('click', dismiss);
  const header = element('div', 'palette-header');
  header.append(input, close);
  dialog.setAttribute('aria-label', text.search);
  dialog.append(header, list, status);

  let current = [];
  let rows = [];
  let index = 0;
  let sequence = 0;
  let timer;
  let opener;

  function select(next, scroll = false) {
    index = next;
    rows.forEach((row, i) => row.setAttribute('aria-selected', String(i === index)));
    if (rows[index]) {
      input.setAttribute('aria-activedescendant', rows[index].id);
      if (scroll) rows[index].scrollIntoView({ block: 'nearest' });
    } else input.removeAttribute('aria-activedescendant');
  }

  function execute(entry) {
    if (!entry) return;
    dismiss();
    return dispatchPalette(entry, actions);
  }

  function show(hits = [], message = '', preserve = false) {
    const previous = preserve ? current[index]?.key : '';
    const recent = input.value.trim() ? [] : recentCards();
    current = [...recent, ...paletteResults(entries(), hits, input.value, labels)];
    rows = current.map((entry, i) => {
      const row = element('button', 'palette-result');
      row.type = 'button';
      row.id = 'palette-option-' + i;
      row.tabIndex = -1;
      row.setAttribute('role', 'option');
      const title = element('strong');
      const query = entry.type === 'tag' ? input.value.trim().replace(/^#(?=.)/u, '') : input.value;
      title.append(highlightQueryText(entry.title, query));
      const label = element('small');
      let detail = entry.label ?? '';
      if (entry.type === 'canvas' && entry.aliases?.length) {
        // Show the matching action in the other language only when it explains the result.
        const [alias] = entry.aliases;
        const terms = query.toLowerCase().match(/\S+/gu) ?? [];
        if (terms.some(term => alias.toLowerCase().includes(term) && !detail.toLowerCase().includes(term))) detail = alias;
      }
      label.append(highlightQueryText(detail, input.value));
      row.append(title, label);
      if (entry.hit?.snippet) {
        const snippet = element('span', 'search-snippet');
        snippet.append(highlightQueryText(entry.hit.snippet, input.value));
        row.append(snippet);
      }
      row.addEventListener('click', () => execute(entry));
      return row;
    });
    if (recent.length) {
      const group = element('div', 'palette-group');
      const heading = element('div', 'palette-group-heading', labels.recentlyOpened);
      heading.id = 'palette-recent-label';
      heading.setAttribute('aria-hidden', 'true');
      group.setAttribute('role', 'group');
      group.setAttribute('aria-labelledby', heading.id);
      group.append(heading, ...rows.slice(0, recent.length));
      list.replaceChildren(group, ...rows.slice(recent.length));
    } else list.replaceChildren(...rows);
    select(Math.max(0, current.findIndex(entry => entry.key === previous)));
    status.textContent = message || (current.length ? '' : text.noResults);
    status.hidden = !status.textContent;
  }

  function refresh(preserve = false) {
    clearTimeout(timer);
    const version = ++sequence;
    const query = input.value.trim();
    const hits = preserve ? current.flatMap(entry => entry.hit ? [entry.hit] : []) : [];
    show(hits, query ? text.loading : '', preserve);
    if (!query) return;
    timer = setTimeout(async () => {
      try {
        const hits = await request(searchPath(query));
        if (dialog.open && sequence === version) show(hits, '', true);
      } catch {
        if (dialog.open && sequence === version) show([], text.failed, true);
      }
    }, delay);
  }

  function open() {
    if (dialog.open || !enabled()) return;
    opener = document.activeElement;
    input.value = '';
    dialog.showModal();
    refresh();
    input.focus();
  }

  function dismiss() {
    if (!dialog.open) return;
    clearTimeout(timer);
    ++sequence;
    dialog.close();
    opener?.focus({ preventScroll: true });
  }

  input.addEventListener('input', event => { if (!event.isComposing) refresh(); });
  input.addEventListener('compositionend', () => refresh());
  dialog.addEventListener('cancel', event => { event.preventDefault(); dismiss(); });
  document.addEventListener('keydown', event => {
    if (event.isComposing || event.keyCode === 229) return;
    if ((event.metaKey || event.ctrlKey) && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'k') {
      if (!enabled()) return;
      event.preventDefault();
      event.stopPropagation();
      if (!event.repeat) {
        if (dialog.open) dismiss();
        else open();
      }
      return;
    }
    if (!dialog.open) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      dismiss();
    } else if (event.target === input) {
      if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
        event.preventDefault();
        const delta = event.key === 'ArrowUp' ? -1 : 1;
        if (current.length) select((index + delta + current.length) % current.length, true);
      } else if (event.key === 'Enter') {
        event.preventDefault();
        return execute(current[index]);
      }
    }
  }, true);
  function refreshBoard() {
    if (dialog.open) refresh(true);
  }

  return { open, dismiss, refreshBoard, get isOpen() { return dialog.open; } };
}
