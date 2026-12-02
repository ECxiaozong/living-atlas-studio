export function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined && text !== null) node.textContent = text;
  return node;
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
