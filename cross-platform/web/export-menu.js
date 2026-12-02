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
