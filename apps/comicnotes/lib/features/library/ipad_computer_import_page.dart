const iPadComputerImportPage = r'''
<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>发送漫画到漫笺</title>
<style>
  :root { color-scheme: light dark; font: 100%/1.55 system-ui, sans-serif; }
  body { margin: clamp(28px, 8vw, 96px) auto; padding: 0 24px; max-width: 32rem; }
  h1 { font-size: 1.75rem; line-height: 1.2; margin: 0 0 14px; }
  form { display: grid; justify-items: start; gap: 16px; margin-top: 24px; }
  input, button { font: inherit; max-width: 100%; }
  button { padding: 8px 18px; min-height: 44px; }
  progress { width: 100%; margin-top: 20px; }
  #status { overflow-wrap: anywhere; }
</style>
<main>
  <h1>发送漫画到漫笺</h1>
  <p>选择 CBZ、图片 EPUB 或 MOBI 文件。发送后，在 iPad 上确认导入。</p>
  <form id="send">
    <input id="files" aria-label="漫画文件" type="file" accept=".cbz,.epub,.mobi" multiple required>
    <button id="submit" type="submit">发送到 iPad</button>
  </form>
  <progress id="progress" aria-label="当前文件发送进度" max="100" hidden></progress>
  <p id="status" role="status"></p>
  <ul id="failures"></ul>
</main>
<script>
  const files = document.getElementById('files');
  const button = document.getElementById('submit');
  const status = document.getElementById('status');
  const progress = document.getElementById('progress');
  const failures = document.getElementById('failures');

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
        : reject(request.responseText || '文件未完成发送。');
      request.onerror = () => reject('连接已断开。请检查 iPad 的接收窗口。');
      request.send(file);
    });
  }

  document.getElementById('send').addEventListener('submit', async (event) => {
    event.preventDefault();
    const selected = Array.from(files.files);
    files.disabled = button.disabled = true;
    progress.hidden = false;
    failures.replaceChildren();
    let sent = 0;
    for (const file of selected) {
      status.textContent = '正在发送 ' + file.name;
      progress.value = 0;
      try {
        await send(file);
        sent++;
      } catch (message) {
        const item = document.createElement('li');
        item.textContent = file.name + '：' + message;
        failures.append(item);
      }
    }
    progress.hidden = true;
    status.textContent = '已发送 ' + sent + ' 个文件。' + (sent ? '请在 iPad 上检查并导入。' : '');
    files.disabled = button.disabled = false;
    files.value = '';
  });
</script>
</html>
''';
