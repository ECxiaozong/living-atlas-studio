import { codeSpanEnd, inlineTokens } from './atlas-jump.js';
import { tableWidths } from './logic.js';
import { assetUrl } from './transport.js';

export function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined && text !== null) node.textContent = text;
  return node;
}

function localAsset(target) {
  const value = target.trim().replace(/^<|>$/g, '');
  if (/^assets\//.test(value)) return value;
  const writing = value.match(/^(?:atlas-image|atlas-asset):(?:\/\/)?([0-9a-f]{64})(?:\.[a-z0-9]+)?$/i);
  if (writing) return writing[1];
  if (/^[a-f0-9]{64}(?:\.[a-z0-9]+)?$/i.test(value)) return value;
  return null;
}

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
      if (kind === 'image' && asset) node.append(imageElement(asset, value, fallback));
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

export function markdown(source, fallback, refs = {}) {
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
      index++;
      while (index < lines.length) {
        const candidate = lines[index++].trim();
        if (candidate.startsWith(delimiter) && [...candidate].every(char => char === delimiter[0])) break;
        contents.push(lines[index - 1]);
      }
      const pre = element('pre');
      pre.append(element('code', '', contents.join('\n')));
      node.append(pre);
    } else if (tableStart(index)) {
      const rows = [cells(line)];
      index += 2;
      while (lines[index]?.includes('|') && lines[index].trim()) rows.push(cells(lines[index++]));
      node.append(table(rows, fallback, refs));
    } else if (title) {
      const section = element('h' + Math.min(6, title[1].length + 2));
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
      quote.append(markdown(contents.join('\n'), fallback, refs));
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
