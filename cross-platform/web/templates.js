import { element } from './markdown.js';

export function templatePicker({ request, button, t, locale, created, isCurrent }) {
  const form = element('form', 'sheet-body form template-form');
  const grid = element('fieldset', 'template-grid');
  const title = element('input');
  const language = element('select');
  const submit = button(t.createBoard, null, 'button primary');
  const feedback = element('p', 'form-message');
  const retry = button(t.retry, load);
  let selected;
  let automaticTitle = '';
  let busy = false;

  grid.append(element('legend', '', t.template));
  title.name = 'title';
  title.required = true;
  title.maxLength = 240;
  language.name = 'language';
  for (const [id, name] of [['zh', '简体中文'], ['en', 'English']]) {
    const option = element('option', '', name);
    option.value = id;
    language.append(option);
  }
  language.value = locale;
  submit.type = 'submit';
  submit.disabled = true;
  retry.hidden = true;
  feedback.hidden = true;
  feedback.setAttribute('role', 'status');
  const field = (name, input) => {
    const label = element('label', '', name);
    label.append(input);
    return label;
  };
  const fields = element('div', 'template-fields');
  fields.append(field(t.boardTitle, title), field(t.templateLanguage, language));
  form.append(grid, fields, feedback, retry, submit);

  function message(value) {
    feedback.textContent = value;
    feedback.hidden = !value;
  }

  function suggestTitle() {
    if (!selected) return;
    const value = selected.title[language.value];
    if (!title.value.trim() || title.value === automaticTitle) title.value = value;
    automaticTitle = value;
  }

  language.addEventListener('change', suggestTitle);
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (busy || !selected || !title.value.trim() || !isCurrent()) return;
    const body = { template: selected.id, title: title.value.trim(), lang: language.value };
    busy = grid.disabled = title.disabled = language.disabled = submit.disabled = true;
    message(t.creatingBoard);
    let result;
    try {
      result = await request('/api/boards/create', body);
    } catch {
      if (!isCurrent()) return;
      busy = grid.disabled = title.disabled = language.disabled = submit.disabled = false;
      message(t.createBoardError);
      return;
    }
    await created(result.canvas_id, form);
  });

  async function load() {
    message(t.loadingTemplates);
    retry.hidden = true;
    try {
      const { templates } = await request('/api/templates');
      if (!isCurrent()) return;
      for (const template of templates) {
        const tile = element('label', 'template-tile');
        const choice = element('input');
        choice.type = 'radio';
        choice.name = 'template';
        choice.value = template.id;
        choice.addEventListener('change', () => {
          if (!choice.checked) return;
          selected = template;
          suggestTitle();
          submit.disabled = false;
        });
        const copy = element('span', 'template-copy');
        copy.append(element('strong', '', template.title[locale]), element('span', '', template.description[locale]));
        tile.append(choice, copy);
        grid.append(tile);
      }
      message('');
    } catch {
      if (!isCurrent()) return;
      message(t.templateError);
      retry.hidden = false;
    }
  }
  void load();
  return form;
}
