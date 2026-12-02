export function collectReaderHeadings(bodyEl) {
  const headings = [];
  const existingIds = new Set(Array.from(bodyEl.querySelectorAll('[id]'), node => node.id));
  let sequence = 1;
  for (const element of bodyEl.querySelectorAll('h1, h2, h3')) {
    const text = element.textContent.trim();
    if (!text) continue;
    if (!element.id) {
      let id;
      do {
        id = 'reader-heading-' + sequence++;
      } while (existingIds.has(id) || bodyEl.ownerDocument.getElementById(id));
      element.id = id;
    }
    headings.push({ id: element.id, level: Number(element.tagName.slice(1)), text, element });
  }
  return headings;
}

export function clearReaderToc(nav) {
  nav.hidden = true;
  nav.replaceChildren();
}

export function renderReaderToc(nav, bodyEl, label) {
  clearReaderToc(nav);
  nav.setAttribute('aria-label', label);
  const headings = collectReaderHeadings(bodyEl);
  nav.hidden = headings.length < 3;
  if (nav.hidden) return;

  let current;
  for (const { id, level, text, element } of headings) {
    const pill = document.createElement('button');
    pill.type = 'button';
    pill.className = 'reader-toc-pill';
    pill.dataset.level = String(level);
    pill.textContent = text;
    pill.setAttribute('aria-controls', id);
    pill.addEventListener('click', () => {
      current?.removeAttribute('aria-current');
      pill.setAttribute('aria-current', 'location');
      current = pill;
      const reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)')?.matches;
      element.scrollIntoView?.({ behavior: reducedMotion ? 'auto' : 'smooth', block: 'start' });
    });
    nav.append(pill);
  }
}
