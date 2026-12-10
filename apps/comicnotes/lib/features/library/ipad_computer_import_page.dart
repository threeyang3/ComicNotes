import 'dart:convert';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get iPadComputerImportPage {
  final locale = AppLocale.current == AppLanguage.ja ? 'ja' : 'zh-CN';
  final s = jsonEncode;
  final title = tr('发送漫画到漫笺');
  final subtitle = tr('发送完成后，到 iPad 上点「检查并导入」。');
  final dropTitle = tr('将漫画文件拖到这里');
  final formats = tr('CBZ、PDF、图片 EPUB、MOBI');
  final pickLabel = tr('选择文件');
  final queueLabel = tr('发送队列');
  final progressLabel = tr('当前文件发送进度');
  final selectMultiple = tr('可以一次选择多个文件。');
  final sendBtn = tr('发送到 iPad');
  final jsStrings = s({
    'sendingBtn': tr('正在发送…'),
    'sendBtn': sendBtn,
    'retryBtn': tr('重试失败文件'),
    'remove': tr('移除'),
    'removeAria': tr('移除 {name}'),
    'waiting': tr('待发送'),
    'pendingCount': tr('{count} 个文件待发送。'),
    'selectMultiple': selectMultiple,
    'skipped': tr('有 {count} 个空文件或格式不支持的文件已跳过。'),
    'incomplete': tr('文件未完成发送。'),
    'disconnected': tr('连接已断开，请检查 iPad 上的接收窗口。'),
    'sendingProgress': tr('正在发送第 {current} 个文件，共 {total} 个。'),
    'sending': tr('发送中'),
    'received': tr('iPad 已接收'),
    'sendFailed': tr('发送失败。{message}'),
    'sentSummary': tr('已发送 {count} 个文件，请在 iPad 上检查并导入。'),
    'failedSummary': tr('有 {count} 个文件发送失败，可以重试。'),
  });
  return '''
<!doctype html>
<html lang="$locale">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<style>
  :root {
    color-scheme: light dark;
    --background: #edf0f8;
    --paper: #ffffff;
    --ink: #202945;
    --muted: #53627e;
    --rule: #c8d0e2;
    --drop: #f5f7ff;
    --drop-active: #e7edff;
    --accent: #3154a4;
    --button-ink: #ffffff;
    --success: #286853;
    --error: #a13d39;
    font: 100%/1.5 "Instrument Sans", -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --background: #151925;
      --paper: #1e2535;
      --ink: #edf1ff;
      --muted: #aebbd8;
      --rule: #46536e;
      --drop: #232f46;
      --drop-active: #2d3e60;
      --accent: #afc6ff;
      --button-ink: #172849;
      --success: #9cd9bd;
      --error: #ffb3ad;
    }
  }
  * { box-sizing: border-box; }
  [hidden] { display: none !important; }
  body { margin: 0; background: var(--background); color: var(--ink); }
  main { max-width: 50rem; margin: 0 auto; padding: clamp(28px, 7vh, 76px) clamp(16px, 4vw, 32px); }
  header { margin: 0 0 22px; }
  h1 { margin: 0; font-size: clamp(1.75rem, 5vw, 2.5rem); font-weight: 700; line-height: 1.18; }
  header p { margin: 10px 0 0; color: var(--muted); }
  form {
    border: 1px solid var(--rule);
    border-radius: 22px;
    background: var(--paper);
    padding: clamp(14px, 3vw, 24px);
  }
  #drop {
    display: grid;
    justify-items: center;
    align-content: center;
    gap: 7px;
    min-height: 174px;
    padding: 18px 14px;
    border: 1px dashed var(--rule);
    border-radius: 13px;
    background: var(--drop);
    text-align: center;
  }
  #drop.active { background: var(--drop-active); border-color: var(--accent); }
  #drop strong { font-size: 1.12rem; }
  button { font: inherit; cursor: pointer; border-radius: 9px; }
  button:focus-visible { outline: 2px solid var(--accent); outline-offset: 3px; }
  button:disabled { cursor: default; opacity: .54; }
  #pick {
    min-height: 44px;
    padding: 8px 18px;
    margin-top: 5px;
    border: 1px solid var(--rule);
    background: var(--paper);
    color: var(--accent);
    font-weight: 650;
  }
  #formats, #status, .file-size { color: var(--muted); }
  #formats { font-size: .9rem; }
  #queue { margin: 10px 0 0; padding: 0; list-style: none; }
  .file {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    gap: 4px 14px;
    align-items: center;
    padding: 11px 0;
    border-bottom: 1px solid var(--rule);
  }
  .file-name { display: block; overflow-wrap: anywhere; font-weight: 600; }
  .file-size, .file-state { display: block; font-size: .86rem; }
  .file-state[data-state="sent"] { color: var(--success); }
  .file-state[data-state="failed"] { color: var(--error); overflow-wrap: anywhere; }
  .file-controls { display: flex; align-items: center; gap: 8px; }
  .remove {
    min-height: 44px;
    padding: 5px 10px;
    color: var(--muted);
    border: 1px solid transparent;
    background: transparent;
    font-size: .9rem;
  }
  .remove:hover:enabled { color: var(--ink); border-color: var(--rule); }
  .actions {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    flex-wrap: wrap;
    margin-top: 16px;
  }
  #status { flex: 1 1 14rem; margin: 0; overflow-wrap: anywhere; font-size: .92rem; }
  #submit {
    min-height: 44px;
    padding: 8px 20px;
    border: 1px solid transparent;
    color: var(--button-ink);
    background: var(--accent);
    font-weight: 650;
  }
  #progress { display: block; width: 100%; height: 9px; margin-top: 14px; accent-color: var(--accent); }
  @media (max-width: 420px) {
    #submit { width: 100%; }
  }
</style>
<main>
  <header>
    <h1>$title</h1>
    <p>$subtitle</p>
  </header>
  <form id="send">
    <div id="drop">
      <strong>$dropTitle</strong>
      <span id="formats">$formats</span>
      <input id="files" type="file" accept=".cbz,.pdf,.epub,.mobi" multiple hidden>
      <button id="pick" type="button" aria-describedby="formats">$pickLabel</button>
    </div>
    <ul id="queue" aria-label="$queueLabel" hidden></ul>
    <progress id="progress" aria-label="$progressLabel" max="100" hidden></progress>
    <div class="actions">
      <p id="status" role="status">$selectMultiple</p>
      <button id="submit" type="submit" disabled>$sendBtn</button>
    </div>
  </form>
</main>
<script>
  const T = $jsStrings;
  function fmt(template, args) {
    return template.replace(/\\{(\\w+)\\}/g, (_, k) => args[k]);
  }
  const files = document.getElementById('files');
  const pick = document.getElementById('pick');
  const drop = document.getElementById('drop');
  const queue = document.getElementById('queue');
  const button = document.getElementById('submit');
  const status = document.getElementById('status');
  const progress = document.getElementById('progress');
  const extensions = new Set(files.accept.split(','));
  const entries = [];
  let sending = false;

  function ready(entry) {
    return entry.phase === 'waiting' || entry.phase === 'failed';
  }

  function updateControls() {
    queue.hidden = entries.length === 0;
    pick.disabled = sending;
    button.disabled = sending || !entries.some(ready);
    button.textContent = sending
      ? T.sendingBtn
      : entries.some((entry) => entry.phase === 'waiting')
        ? T.sendBtn
        : entries.some(ready) ? T.retryBtn : T.sendBtn;
    for (const entry of entries) {
      entry.remove.disabled = sending;
      entry.remove.hidden = entry.phase === 'sent';
    }
  }

  function mark(entry, phase, message) {
    entry.phase = phase;
    entry.state.dataset.state = phase;
    entry.state.textContent = message;
  }

  function formatSize(bytes) {
    const units = ['B', 'KB', 'MB', 'GB'];
    const scale = Math.min(3, Math.floor(Math.log(bytes) / Math.log(1024)));
    return new Intl.NumberFormat('$locale', { maximumFractionDigits: 1 })
      .format(bytes / Math.pow(1024, scale)) + ' ' + units[scale];
  }

  function addFiles(selection) {
    if (sending) return;
    let rejected = 0;
    for (const file of selection) {
      const extension = file.name.match(/\\.[^.]+\$/)?.[0].toLowerCase();
      if (!extensions.has(extension) || !file.size) {
        rejected++;
        continue;
      }
      const row = document.createElement('li');
      row.className = 'file';
      const description = document.createElement('div');
      const name = document.createElement('span');
      name.className = 'file-name';
      name.textContent = file.name;
      const size = document.createElement('span');
      size.className = 'file-size';
      size.textContent = formatSize(file.size);
      const state = document.createElement('span');
      state.className = 'file-state';
      description.append(name, size, state);
      const controls = document.createElement('div');
      controls.className = 'file-controls';
      const remove = document.createElement('button');
      remove.type = 'button';
      remove.className = 'remove';
      remove.textContent = T.remove;
      remove.setAttribute('aria-label', fmt(T.removeAria, {name: file.name}));
      const entry = {file, state, remove};
      remove.addEventListener('click', () => {
        entries.splice(entries.indexOf(entry), 1);
        row.remove();
        pick.focus();
        showSelection();
      });
      mark(entry, 'waiting', T.waiting);
      controls.append(remove);
      row.append(description, controls);
      queue.append(row);
      entries.push(entry);
    }
    showSelection(rejected);
  }

  function showSelection(rejected = 0) {
    const pending = entries.filter(ready).length;
    const message = pending ? fmt(T.pendingCount, {count: pending}) : T.selectMultiple;
    status.textContent = rejected
      ? fmt(T.skipped, {count: rejected}) + (pending ? message : '')
      : message;
    updateControls();
  }

  pick.addEventListener('click', () => files.click());
  files.addEventListener('change', () => {
    addFiles(files.files);
    files.value = '';
  });
  window.addEventListener('dragover', (event) => {
    if (event.dataTransfer.types.includes('Files')) event.preventDefault();
  });
  window.addEventListener('drop', (event) => {
    if (event.dataTransfer.files.length) event.preventDefault();
  });
  drop.addEventListener('dragover', (event) => {
    if (sending || !event.dataTransfer.types.includes('Files')) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = 'copy';
    drop.classList.add('active');
  });
  drop.addEventListener('dragleave', (event) => {
    if (!drop.contains(event.relatedTarget)) drop.classList.remove('active');
  });
  drop.addEventListener('drop', (event) => {
    event.preventDefault();
    drop.classList.remove('active');
    addFiles(event.dataTransfer.files);
  });

  function send(file) {
    const url = new URL('upload', location.href);
    url.searchParams.set('name', file.name);
    return new Promise((resolve, reject) => {
      const request = new XMLHttpRequest();
      request.open('POST', url);
      request.setRequestHeader('Content-Type', 'application/octet-stream');
      request.upload.onprogress = (event) => {
        if (event.lengthComputable) progress.value = 100 * event.loaded / event.total;
      };
      request.onload = () => request.status === 201
        ? resolve()
        : reject(request.responseText || T.incomplete);
      request.onerror = () => reject(T.disconnected);
      request.send(file);
    });
  }

  document.getElementById('send').addEventListener('submit', async (event) => {
    event.preventDefault();
    const pending = entries.filter(ready);
    if (sending || !pending.length) return;
    sending = true;
    updateControls();
    progress.hidden = false;
    let sent = 0;
    for (const [index, entry] of pending.entries()) {
      status.textContent = fmt(T.sendingProgress, {current: index + 1, total: pending.length});
      mark(entry, 'sending', T.sending);
      progress.value = 0;
      try {
        await send(entry.file);
        mark(entry, 'sent', T.received);
        sent++;
      } catch (message) {
        mark(entry, 'failed', fmt(T.sendFailed, {message}));
      }
    }
    progress.hidden = true;
    sending = false;
    updateControls();
    const failed = pending.length - sent;
    status.textContent = (sent ? fmt(T.sentSummary, {count: sent}) : '')
      + (failed ? fmt(T.failedSummary, {count: failed}) : '');
  });
</script>
</html>
''';
}
