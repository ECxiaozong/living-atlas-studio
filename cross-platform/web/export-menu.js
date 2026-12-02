import { copyText, element } from './dom.js';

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
      const note = await request('/api/cards/obsidian?id=' + encodeURIComponent(cardId));
      if (!readerOpen()) return;
      let input;
      const copied = await copyText(note, () => {
        if (!readerOpen()) return;
        input = element('textarea', 'note-copy-source');
        input.setAttribute('aria-label', copy.obsidianNote);
        input.readOnly = true;
        input.value = note;
        feedback.append(input);
        return input;
      });
      if (copied && input) {
        input.remove();
        button.disabled = false;
        button.focus();
      }
      status.textContent = copied ? copy.copiedObsidian : copy.copyNoteManually;
    } catch {
      status.textContent = copy.noteExportError;
    } finally {
      button.disabled = false;
    }
  });
}
