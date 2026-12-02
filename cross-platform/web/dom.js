export function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined && text !== null) node.textContent = text;
  return node;
}

export function highlightQueryText(text, query) {
  const terms = [...new Set(query.match(/\S+/gu) ?? [])]
    .filter(term => term.length <= text.length)
    .sort((a, b) => b.length - a.length);
  if (!terms.length) return document.createTextNode(text);

  // Only literal alternatives enter the pattern. Match the original string to keep Unicode offsets intact.
  const literals = terms.map(term => term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  const pattern = new RegExp(literals.join('|'), 'giu');
  let match = pattern.exec(text);
  if (!match) return document.createTextNode(text);

  const fragment = document.createDocumentFragment();
  let end = 0;
  do {
    if (end < match.index) fragment.append(text.slice(end, match.index));
    fragment.append(element('mark', 'search-hit', match[0]));
    end = pattern.lastIndex;
    match = pattern.exec(text);
  } while (match);
  if (end < text.length) fragment.append(text.slice(end));
  return fragment;
}

export function field(label, input) {
  const wrapper = element('label', '', label);
  wrapper.append(input);
  return wrapper;
}

export function formMessage(parent, text) {
  const p = element('p', 'form-message', text);
  p.setAttribute('role', 'status');
  parent.append(p);
  return p;
}

export async function copyText(text, fallbackInput) {
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Some webviews expose the clipboard API but deny writes.
  }
  const input = fallbackInput();
  if (!input) return false;
  input.focus();
  input.select();
  try {
    return document.execCommand('copy');
  } catch {
    return false;
  }
}
