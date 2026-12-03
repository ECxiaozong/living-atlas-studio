import { codeSpanEnd, inlineTokens } from './atlas-jump.js';
import { tableWidths, words } from './logic.js';
import { assetUrl } from './transport.js';
import { element } from './dom.js';
import { inlineMedia, localAsset, parseMediaBlock, renderMediaCard } from './media-cards.js';
export { element } from './dom.js';

export function inline(node, text, fallback, refs = {}) {
  for (const { kind, value, target } of inlineTokens(text)) {
    if (kind === 'text') node.append(value);
    else if (kind === 'jump') {
      const pill = element('button', 'atlas-jump-pill', '↗ ' + value);
      pill.type = 'button';
      pill.dataset.atlasTarget = target;
      node.append(pill);
    } else if (kind === 'image' || kind === 'link') {
      const asset = Object.hasOwn(refs, target.trim()) ? refs[target.trim()] : localAsset(target);
      const media = kind === 'image' && inlineMedia(target, value, refs);
      if (media) node.append(renderMediaCard(media));
      else if (kind === 'image' && asset) node.append(imageElement(asset, value, fallback));
      else if (kind === 'link' && (asset || /^https?:\/\//i.test(target))) {
        const link = element('a', '', value);
        link.href = asset ? assetUrl(asset) : target;
        link.target = '_blank';
        link.rel = 'noreferrer noopener';
        node.append(link);
      } else node.append(value);
    } else if (kind === 'code' || kind === 'br') node.append(element(kind, '', value));
    else {
      const child = element(kind);
      inline(child, value, fallback, refs);
      node.append(child);
    }
  }
}

export function imageElement(asset, title, fallback) {
  const holder = element('span', 'image-holder');
  holder.dataset.imageAsset = asset;
  holder.dataset.imageTitle = title ?? '';
  const img = element('img', 'local-image');
  img.loading = 'lazy';
  img.alt = title ?? '';
  img.addEventListener('error', () => holder.replaceChildren(element('span', 'asset-unavailable', fallback)), { once: true });
  img.src = assetUrl(asset);
  holder.append(img);
  return holder;
}

function cells(line) {
  const row = line.trim().replace(/^\||(?<!\\)\|$/g, '');
  const values = [''];
  const tokens = /\[\[[^\[\]]+\]\]|`+|\\\||\||[^|`\\\[]+|./g;
  let match;
  while ((match = tokens.exec(row))) {
    let token = match[0];
    if (token.startsWith('`')) {
      tokens.lastIndex = codeSpanEnd(row, tokens.lastIndex, token) ?? tokens.lastIndex;
      token = row.slice(match.index, tokens.lastIndex);
    }
    if (token === '|') values.push('');
    else values[values.length - 1] += token.replaceAll('\\|', '|');
  }
  return values.map(value => value.trim());
}

function table(rows, fallback, refs) {
  const wrapper = element('div', 'table-scroll');
  const table = element('table');
  const widths = tableWidths(rows, 640);
  const sum = widths.reduce((a, b) => a + b, 0);
  const group = element('colgroup');
  for (const width of widths) {
    const col = element('col');
    col.style.width = (100 * width / sum) + '%';
    group.append(col);
  }
  table.append(group);
  const head = element('thead');
  const body = element('tbody');
  rows.forEach((values, index) => {
    const row = element('tr');
    widths.forEach((_, column) => {
      const cell = element(index ? 'td' : 'th');
      if (!index) cell.scope = 'col';
      inline(cell, values[column] ?? '', fallback, refs);
      row.append(cell);
    });
    (index ? body : head).append(row);
  });
  table.append(head, body);
  wrapper.append(table);
  return wrapper;
}

function fencedBlock(text, language, { copyCode, labels = words.en } = {}) {
  const pre = element('pre');
  const code = element('code', '', text);
  pre.append(code);
  if (!copyCode) return pre;

  const wrap = element('div', 'code-block-wrap');
  const header = element('div', 'code-block-header');
  const button = element('button', 'code-copy-btn', labels.copyCode);
  button.type = 'button';
  button.setAttribute('aria-live', 'polite');
  if (language) header.append(element('span', '', language));
  header.append(button);
  wrap.append(header, pre);

  let timer;
  let manual;
  let pending = false;
  button.addEventListener('click', async () => {
    if (pending) return;
    pending = true;
    clearTimeout(timer);
    button.textContent = labels.copyCode;
    manual?.remove();
    manual = undefined;
    const raw = code.textContent;
    try {
      const copied = await copyCode(raw, () => {
        if (!document.body.contains(wrap)) return;
        manual = element('textarea', 'note-copy-source');
        manual.setAttribute('aria-label', labels.copyCode);
        manual.readOnly = true;
        manual.value = raw;
        pre.before(manual);
        return manual;
      });
      if (copied === false) return; // The selected fallback remains available for manual copying.
      if (manual) {
        const restoreFocus = document.activeElement === manual;
        manual.remove();
        manual = undefined;
        if (restoreFocus) button.focus({ preventScroll: true });
      }
      button.textContent = labels.copiedCode;
      timer = setTimeout(() => { button.textContent = labels.copyCode; }, 1500);
    } finally {
      pending = false;
    }
  });
  return wrap;
}

export function markdown(source, fallback, refs = {}, headingOffset = 2, options) {
  const node = element('div', 'markdown');
  const lines = (source ?? '').split(/\r?\n/);
  let index = 0;
  const heading = /^\s{0,3}(#{1,6})\s+(.+)$/;
  const fence = /^\s{0,3}(`{3,}|~{3,})/;
  const list = /^\s*(?:([-+*])|(\d+)[.)])\s+(.+)$/;
  const tableStart = i => lines[i]?.includes('|') && lines[i + 1]?.includes('-') &&
    cells(lines[i + 1]).every(value => /^:?-{3,}:?$/.test(value));

  while (index < lines.length) {
    const line = lines[index];
    if (!line.trim()) { index++; continue; }
    const code = line.match(fence);
    const title = line.match(heading);
    const item = line.match(list);
    if (code) {
      const delimiter = code[1];
      const contents = [];
      let closed = false;
      index++;
      while (index < lines.length) {
        const candidate = lines[index++].trim();
        if (candidate.startsWith(delimiter) && [...candidate].every(char => char === delimiter[0])) { closed = true; break; }
        contents.push(lines[index - 1]);
      }
      const info = line.slice(code[0].length).trim();
      if (closed && info === 'atlas-media') {
        node.append(renderMediaCard(parseMediaBlock(contents, refs)));
        continue;
      }
      node.append(fencedBlock(contents.join('\n'), info.split(/\s+/, 1)[0], options));
    } else if (tableStart(index)) {
      const rows = [cells(line)];
      index += 2;
      while (lines[index]?.includes('|') && lines[index].trim()) rows.push(cells(lines[index++]));
      node.append(table(rows, fallback, refs));
    } else if (title) {
      const section = element('h' + Math.min(6, title[1].length + headingOffset));
      inline(section, title[2], fallback, refs);
      node.append(section);
      index++;
    } else if (/^\s{0,3}(?:-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
      node.append(element('hr'));
      index++;
    } else if (item) {
      const ordered = Boolean(item[2]);
      const entries = element(ordered ? 'ol' : 'ul');
      if (ordered) entries.start = Number(item[2]);
      let entry;
      while ((entry = lines[index]?.match(list)) && Boolean(entry[2]) === ordered) {
        const li = element('li');
        const task = entry[3].match(/^\[([xX ])\]\s+(.*)$/);
        if (task) {
          const checkbox = element('input');
          checkbox.type = 'checkbox';
          checkbox.checked = task[1] !== ' ';
          checkbox.disabled = true;
          li.append(checkbox, ' ');
        }
        inline(li, task?.[2] ?? entry[3], fallback, refs);
        entries.append(li);
        index++;
      }
      node.append(entries);
    } else if (/^\s*>/.test(line)) {
      const quote = element('blockquote');
      const contents = [];
      while (/^\s*>/.test(lines[index] || '')) contents.push(lines[index++].replace(/^\s*> ?/, ''));
      quote.append(markdown(contents.join('\n'), fallback, refs, headingOffset, options));
      node.append(quote);
    } else {
      const p = element('p');
      const start = index++;
      while (lines[index]?.trim() && !heading.test(lines[index]) && !fence.test(lines[index]) &&
             !list.test(lines[index]) && !/^\s*>/.test(lines[index]) && !tableStart(index)) {
        index++;
      }
      inline(p, lines.slice(start, index).join('\n'), fallback, refs);
      node.append(p);
    }
  }
  return node;
}
