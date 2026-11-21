// Optional rendering test: node test/epub_browser_test.cjs
// Requires Playwright and a Chromium executable (CHROMIUM_PATH or /usr/bin/chromium).
// Uses generated in-memory publications and an ephemeral browser profile only.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const http = require('node:http');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { Script } = require('node:vm');

const assets = path.resolve(__dirname, '../assets/epub');
const session = '0123456789abcdef0123456789abcdef';
const origin = `manjian-epub://${session}`;
const fixture = new Map([
  ['OPS/package.opf', `<?xml version="1.0" encoding="UTF-8"?>
    <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">epub-render-test</dc:identifier><dc:title>测试阅读</dc:title>
        <dc:language>zh-CN</dc:language><meta property="rendition:layout">reflowable</meta>
      </metadata>
      <manifest>
        <item id="one" href="chapter%20one.xhtml" media-type="application/xhtml+xml"/>
        <item id="two" href="second%23%3F.xhtml" media-type="application/xhtml+xml"/>
      </manifest><spine><itemref idref="one"/><itemref idref="two"/></spine>
    </package>`],
  ['OPS/chapter one.xhtml', `<?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head><body>
      <h1>第一章</h1>
      <script>parent.BOOK_SCRIPT_RAN = true;</script>
      ${Array.from({length:160}, (_,i) => `<p id="paragraph-${i}">段落 ${i}。文字阅读应该在更改字号、行距和窗口尺寸之后保留阅读位置。The reader keeps a semantic text anchor across layout changes. ${'这是一段用于分页验证的正文。'.repeat(6)}</p>`).join('')}
      <a href="second%23%3F.xhtml#note">下一章注释</a>
    </body></html>`],
  ['OPS/second#?.xhtml', `<?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>第二章</title></head><body>
      <h1>第二章</h1><p id="note">这里的文件名包含转义字符。位置必须可以再次打开。</p>
    </body></html>`]
]);

async function main() {
  // This mode validates the pinned distribution and host syntax without a
  // browser or Playwright installation; it does not claim rendering coverage.
  const vendor = await fs.readFile(path.join(assets, 'epub-0.3.93.min.js'));
  assert.equal(createHash('sha256').update(vendor).digest('hex'),
    '06eae15745107b4aa508c95538275251f69bfb9f1175621fc458d9f42ed082d4');
  new Script(vendor.toString(), {filename:'epub-0.3.93.min.js'});
  new Script(await fs.readFile(path.join(assets, 'reader.js'), 'utf8'), {filename:'reader.js'});
  new Script(await fs.readFile(path.join(assets, 'reader_interactions.js'), 'utf8'), {filename:'reader_interactions.js'});
  assert((await fs.readFile(path.join(assets, 'EPUBJS-LICENSE.txt'))).length > 1000);
  assert((await fs.readFile(path.join(assets, 'THIRD-PARTY-NOTICES.txt'))).length > 1000);
  if (process.argv.includes('--preflight')) {
    console.log('EPUB vendor integrity, license assets and host syntax passed; rendering was not exercised.');
    return;
  }
  const { chromium } = require('playwright');
  const server = http.createServer(async (request, response) => {
    try {
      const name = request.url === '/' ? 'index.html' : request.url.slice(1);
      assert(['index.html', 'epub-0.3.93.min.js', 'reader.js', 'reader_interactions.js'].includes(name));
      response.setHeader('Content-Type', name.endsWith('.html') ? 'text/html' : 'text/javascript');
      response.end(await fs.readFile(path.join(assets, name)));
    } catch (_) { response.writeHead(404); response.end(); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  let browser;
  const reads = [];
  const events = [];
  const errors = [];
  let config = {origin, packagePath:'OPS/package.opf', settings:{fontSize:20, margin:24},
    initialLocation:{href:'OPS/chapter%20one.xhtml'}};
  try {
    browser = await chromium.launch({executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', headless:true, args:['--no-sandbox']});
    const page = await browser.newPage({viewport:{width:800,height:620}});
    page.on('pageerror', error => errors.push(error.message));
    await page.exposeFunction('nativePost', async message => {
      events.push(message);
      if (message.kind === 'boot') {
        await page.evaluate(config => window.ManjianEpub.open(config), config);
      } else if (message.kind === 'resource') {
        const url = new URL(message.url);
        assert.equal(url.host, session);
        const name = url.pathname.slice('/book/'.length).split('/').map(decodeURIComponent).join('/');
        reads.push(name);
        const text = fixture.get(name);
        const payload = text === undefined ? {error:'Fixture absent'} : {text, mimeType:name.endsWith('.opf')?'application/oebps-package+xml':'application/xhtml+xml'};
        await page.evaluate(({id,payload}) => window.ManjianEpub.resourceResponse(id,payload), {id:message.id,payload});
      }
    });
    await page.addInitScript(() => {
      window.webkit = {messageHandlers:{epubReader:{postMessage:message => void window.nativePost(message)}}};
    });
    const url = `http://127.0.0.1:${server.address().port}/`;
    await page.goto(url);
    await page.waitForFunction(() => window.ManjianEpub !== undefined);
    await page.waitForFunction(() => document.querySelector('iframe')?.contentDocument?.body?.innerText.includes('段落 0'));
    await page.waitForFunction(() => window.ManjianEpub.command('location').then(location => location && location.pageCount > 1));
    const initial = await page.evaluate(() => window.ManjianEpub.command('location'));
    assert(initial.pageCount > 5, JSON.stringify(initial));
    assert.equal(initial.href, 'OPS/chapter%20one.xhtml');
    assert(!reads.includes('OPS/second#?.xhtml'), 'Opening must not read later chapters');
    assert.equal(await page.evaluate(() => window.BOOK_SCRIPT_RAN), undefined, 'Book scripts must remain sandboxed');

    for (let i=0; i<3; i++) await page.evaluate(() => window.ManjianEpub.command('next'));
    const before = await page.evaluate(() => window.ManjianEpub.command('location'));
    assert(before.page > initial.page, 'Next must turn an actual rendered page');
    assert.notEqual(before.cfi, initial.cfi);
    await page.evaluate(() => window.ManjianEpub.command('settings', {fontSize:30,lineHeight:2,margin:40,theme:'dark',fontFamily:'serif'}));
    const after = await page.evaluate(() => window.ManjianEpub.command('location'));
    assert(after.pageCount > before.pageCount, 'Larger text must create more pages');
    const visibleAnchor = await page.evaluate(cfi => {
      const iframe = document.querySelector('iframe');
      const range = new ePub.CFI(cfi).toRange(iframe.contentDocument);
      if (range.startContainer.nodeType === Node.TEXT_NODE && range.startOffset < range.startContainer.length) {
        range.setEnd(range.startContainer, range.startOffset+1);
      }
      const rect = range.getBoundingClientRect();
      const frameRect = iframe.getBoundingClientRect();
      return {left:rect.left+frameRect.left,top:rect.top+frameRect.top,right:rect.right+frameRect.left,bottom:rect.bottom+frameRect.top};
    }, before.cfi);
    assert(visibleAnchor.right >= 30 && visibleAnchor.left < 770 && visibleAnchor.bottom >= 30 && visibleAnchor.top < 590,
      'CFI must remain visible after reflow: '+JSON.stringify(visibleAnchor));

    await page.setViewportSize({width:600,height:620});
    await page.waitForFunction(previousPages => window.ManjianEpub.command('location')
      .then(value => value?.pageCount > previousPages), after.pageCount);
    assert((await page.evaluate(() => window.ManjianEpub.command('location'))).cfi,
      'Window resize must keep a semantic location after a settings change');

    await page.evaluate(() => window.ManjianEpub.command('settings', {flow:'scrolled',fontSize:22}));
    assert((await page.evaluate(() => window.ManjianEpub.command('location'))).cfi);
    await page.evaluate(() => window.ManjianEpub.command('display', {target:'OPS/second%23%3F.xhtml#note'}));
    const second = await page.evaluate(() => window.ManjianEpub.command('location'));
    assert.equal(second.href, 'OPS/second%23%3F.xhtml');
    assert.equal(second.spineIndex, 1);
    config = {...config, initialLocation:{cfi:before.cfi,href:before.href}};
    await page.reload();
    await page.waitForFunction(() => window.ManjianEpub.command('location').then(value => value?.cfi));
    const resumed = await page.evaluate(() => window.ManjianEpub.command('location'));
    assert.equal(resumed.href,before.href);
    assert(resumed.page > 1, 'Reopen should restore the previous text position');
    assert.deepEqual(errors,[]);
    assert(!events.some(event => event.kind === 'error'));
    console.log(JSON.stringify({passed:true,initialPages:initial.pageCount,reflowedPages:after.pageCount,resumedPage:resumed.page,readResources:[...new Set(reads)]}));
  } finally {
    if (browser) await browser.close();
    await new Promise(resolve => server.close(resolve));
  }
}
main().catch(error => { console.error(error); process.exitCode=1; });
