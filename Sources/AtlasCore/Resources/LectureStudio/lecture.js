const element = id => document.getElementById(id);
const clock = element('clock'), minutes = element('minutes'), toggle = element('toggle');
const record = element('record'), statusLine = element('status');
const segment = element('segment'), note = element('note');
const bridge = window.LivingAtlasWidget;
let remaining = 300000, deadline = 0, cardId = '', pending = false;

function render() {
  if (deadline) {
    remaining = Math.max(0, deadline - Date.now());
    if (!remaining) deadline = 0;
  }
  const seconds = Math.ceil(remaining / 1000);
  clock.value = [Math.floor(seconds / 60), seconds % 60].map(n => String(n).padStart(2, '0')).join(':');
  toggle.textContent = deadline ? toggle.dataset.pause : toggle.dataset.start;
  minutes.disabled = Boolean(deadline);
}

function reset() {
  deadline = 0;
  minutes.value = Math.max(1, Math.min(180, Math.round(Number(minutes.value) || 5)));
  remaining = Number(minutes.value) * 60000;
  render();
}

toggle.onclick = () => {
  if (deadline) { render(); deadline = 0; }
  else {
    if (!remaining) reset();
    deadline = Date.now() + remaining;
  }
  render();
};
minutes.onchange = reset;
element('reset').onclick = reset;
segment.onchange = reset;
reset();
setInterval(render, 250);

bridge.onMessage(message => {
  if (message.protocol !== 'atlas-widget-v1') return;
  if (message.type === 'init' || message.type === 'contextChanged') {
    const theme = message.hostTheme || {};
    document.documentElement.style.colorScheme = theme.appearance === 'dark' ? 'dark' : 'light';
    for (const key of ['canvasBg', 'surfaceBg', 'ink', 'accent', 'brass', 'fontFamily']) {
      if (theme[key]) document.documentElement.style.setProperty('--' + key, theme[key]);
    }
    if (message.cardId !== cardId) {
      cardId = message.cardId || '';
      statusLine.textContent = '';
      pending = false;
      note.value = '';
      segment.selectedIndex = 0;
      document.querySelectorAll('fieldset input').forEach(box => box.checked = false);
      reset();
    }
    if (!cardId) statusLine.textContent = statusLine.dataset.unbound;
  } else if (message.type === 'markCreated' && pending) {
    if (message.ok && note.value === pending.text) note.value = '';
    pending = false;
    statusLine.textContent = message.ok ? statusLine.dataset.sent : message.message || statusLine.dataset.failed;
  } else if (message.type === 'focusTarget' && message.match?.segment) {
    segment.focus();
  }
  record.disabled = !cardId || Boolean(pending);
});

record.onclick = () => {
  pending = { text: note.value };
  record.disabled = true;
  const done = document.querySelectorAll('fieldset input:checked').length;
  bridge.send({ protocol: 'atlas-widget-v1', type: 'createMark', kind: 'question',
    text: [segment.value, clock.value, done + '/' + segment.length, note.value.trim()].filter(Boolean).join(' · '),
    anchor: { segment: segment.value, remaining: clock.value } });
};

bridge.send({ protocol: 'atlas-widget-v1', type: 'ready' });
