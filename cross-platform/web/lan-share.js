import { element } from './markdown.js';

export const lanShareWords = {
  zh: {
    title: '手机扫码查看', qr: '在手机打开此图谱的二维码', wifi: '让手机和电脑连接同一个 Wi-Fi，再用手机相机扫码。',
    url: '局域网链接', copy: '复制链接', copied: '链接已复制', copyFailed: '请手动复制选中的链接。',
    loading: '正在获取链接…', retry: '重试', failed: '没能获取局域网链接。',
    unavailable: '请用电脑的局域网 IP 作为 --host 重新启动服务。',
    start: '开启局域网分享', stop: '停止分享', access: '同一网络中的设备可以查看和编辑此图谱，无需登录。',
    startFailed: '没能开启分享。请确认电脑已连接局域网。', stopFailed: '没能停止分享。',
  },
  en: {
    title: 'Open on Phone', qr: 'QR code for opening this workspace on a phone',
    wifi: 'Connect your phone and computer to the same Wi-Fi, then scan with your phone’s camera.',
    url: 'LAN link', copy: 'Copy link', copied: 'Link copied', copyFailed: 'Copy the selected link manually.',
    loading: 'Getting the link…', retry: 'Retry', failed: 'Could not get the LAN link.',
    unavailable: 'Restart the server with your computer’s LAN IP as --host.',
    start: 'Start LAN sharing', stop: 'Stop sharing',
    access: 'Devices on this network can view and edit this workspace without signing in.',
    startFailed: 'Could not start sharing. Check that your computer is on the local network.',
    stopFailed: 'Could not stop sharing.',
  },
};

function control(label, action) {
  const button = element('button', 'button', label);
  button.type = 'button';
  button.addEventListener('click', action);
  return button;
}

async function copyLink(input) {
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(input.value);
      return true;
    }
  } catch {
    // Clipboard API may be restricted to secure contexts.
  }
  input.focus();
  input.select();
  try {
    return document.execCommand('copy');
  } catch {
    return false;
  }
}

export function createLanShare({ text, openSheet, load, toggle }) {
  return function openLanShare() {
    const body = element('div', 'sheet-body lan-share');
    const content = element('div', 'lan-share-content');
    const status = element('p', 'lan-share-status');
    status.setAttribute('role', 'status');
    body.append(content, status);
    openSheet(text.title, body);

    function render(info) {
      content.replaceChildren();
      if (info?.url && info?.svg) {
        const image = element('img', 'lan-share-qr');
        image.alt = text.qr;
        // An image document keeps SVG isolated from the application DOM.
        image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(info.svg);
        const link = element('input', 'lan-share-url');
        link.type = 'text';
        link.readOnly = true;
        link.value = info.url;
        const label = element('label', 'lan-share-label', text.url);
        const row = element('div', 'lan-share-link');
        row.append(link, control(text.copy, async () => {
          status.textContent = (await copyLink(link)) ? text.copied : text.copyFailed;
        }));
        label.htmlFor = link.id = 'lan-share-url';
        content.append(image, element('p', 'lan-share-note', text.wifi), label, row);
        if (toggle) content.append(changeButton(false));
      } else if (toggle) {
        content.append(element('p', 'lan-share-note', text.access), changeButton(true));
      } else {
        status.textContent = text.unavailable;
      }
    }

    function changeButton(enabled) {
      const button = control(enabled ? text.start : text.stop, async () => {
        button.disabled = true;
        status.textContent = '';
        try {
          render(await toggle(enabled));
        } catch {
          status.textContent = enabled ? text.startFailed : text.stopFailed;
          button.disabled = false;
        }
      });
      return button;
    }

    async function refresh() {
      content.replaceChildren();
      status.textContent = text.loading;
      try {
        const info = await load();
        status.textContent = '';
        render(info);
      } catch {
        status.textContent = text.failed;
        content.append(control(text.retry, refresh));
      }
    }

    return refresh();
  };
}
