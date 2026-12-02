import { copyText, element } from './dom.js';
import { resolveJump, wikiLinkTitle } from './atlas-jump.js';

export function formatCardWikiLink(card, fallbackTitle) {
  const target = wikiLinkTitle(card?.title) || wikiLinkTitle(fallbackTitle) || wikiLinkTitle(card?.id) || 'Untitled';
  return '[[' + target + ']]';
}

export function exportChoices(copy, canvas) {
  const html = '/api/export?format=html' + (canvas ? '&canvas=' + encodeURIComponent(canvas) : '');
  return [
    { label: copy.exportHtml, path: html, mime: 'text/html;charset=utf-8', filename: 'living-atlas.html' },
    { label: copy.export, path: '/api/export', mime: 'text/markdown', filename: 'living-atlas.md' },
    { label: copy.exportObsidian, path: '/api/export/obsidian', mime: 'application/zip', filename: 'living-atlas-obsidian-vault.zip' },
    { label: copy.actionBrief, path: '/api/export?action_items_only=1', mime: 'text/markdown', filename: 'meeting-action-brief.md' },
  ];
}

export function bindExport(choice, { request, save, publishVault, close, fail }) {
  return async () => {
    close();
    try {
      if (publishVault && choice.path === '/api/export/obsidian') await publishVault();
      else await save(await request(choice.path), choice.mime, choice.filename);
    }
    catch { fail(); }
  };
}

export function bindCardNoteCopy(button, feedback, cardId, copy, request) {
  bindReaderCopy(button, feedback, {
    read: () => request('/api/cards/obsidian?id=' + encodeURIComponent(cardId)),
    inputTag: 'textarea', label: copy.obsidianNote, success: copy.copiedObsidian,
    manual: copy.copyNoteManually, error: copy.noteExportError,
  });
}

export function cardWikiLinkButton(card, board, feedback, copy) {
  const button = element('button', 'button card-wikilink-copy', copy.copyWikiLink);
  button.type = 'button';
  // A region or another card may already own this title on the board.
  const titleOwner = resolveJump(board, wikiLinkTitle(card.title));
  const link = formatCardWikiLink(titleOwner?.id === card.id ? card : { id: card.id });
  bindReaderCopy(button, feedback, {
    read: () => link, inputTag: 'input', label: copy.copyWikiLink, success: copy.copiedWikiLink,
    manual: copy.copyLinkManually, error: copy.copyLinkManually,
  });
  return button;
}

function bindReaderCopy(button, feedback, { read, inputTag, label, success, manual, error }) {
  const readerOpen = () => button.isConnected && button.closest('dialog')?.open;
  const status = element('span');
  status.setAttribute('role', 'status');
  feedback.append(status);
  button.addEventListener('click', async () => {
    if (button.disabled) return;
    button.disabled = true;
    feedback.replaceChildren(status);
    status.textContent = '';
    try {
      const text = await read();
      if (!readerOpen()) return;
      let input;
      const copied = await copyText(text, () => {
        if (!readerOpen()) return;
        input = element(inputTag, 'note-copy-source');
        input.setAttribute('aria-label', label);
        input.readOnly = true;
        input.value = text;
        feedback.append(input);
        return input;
      });
      if (copied && input) {
        input.remove();
        button.disabled = false;
        button.focus({ preventScroll: true });
      }
      status.textContent = copied ? success : manual;
    } catch {
      status.textContent = error;
    } finally {
      button.disabled = false;
    }
  });
}
