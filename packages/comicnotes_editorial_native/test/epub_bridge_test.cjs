// Browser-free protocol regression test using the actual pinned EPUB.js Book,
// Spine and XML parser. The rendition is a test double: this does not test layout.
// Run: node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const vm = require('node:vm');

async function main(platform) {
  const session = '0123456789abcdef0123456789abcdef';
  const usesHttps = platform !== 'Apple custom-scheme';
  const origin = usesHttps ? `https://${session}.manjian-epub.invalid` : `manjian-epub://${session}`;
  const packagePath = 'OPS/package.opf';
  const resources = new Map([
    [packagePath, `<?xml version="1.0"?>
      <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">bridge-test</dc:identifier><dc:title>Bridge test</dc:title>
        <dc:language>ja-JP</dc:language><meta property="rendition:layout">reflowable</meta>
      </metadata><manifest>
        <item id="first" href="Text/chapter%20one.xhtml" media-type="application/xhtml+xml"/>
        <item id="unicode" href="第二章.xhtml" media-type="application/xhtml+xml"/>
        <item id="escaped" href="../Notes/note%23%3f%25.xhtml" media-type="application/xhtml+xml"/>
      </manifest><spine><itemref idref="first"/><itemref idref="unicode"/><itemref idref="escaped"/></spine>
      </package>`],
  ]);
  for (const name of ['OPS/Text/chapter one.xhtml', 'OPS/第二章.xhtml', 'Notes/note#?%.xhtml']) {
    resources.set(name, '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter</title></head><body><p id="note">Text.</p></body></html>');
  }
  const requests = [];
  const displayed = [];
  const events = [];
  const sizes = [];
  const host = {style:{}, setAttribute(name, value) { this[name] = value; }};
  const status = {textContent:''};
  const context = {
    URL, console, setTimeout, clearTimeout, Blob, TextDecoder, TextEncoder,
    requestAnimationFrame: callback => queueMicrotask(callback),
    addEventListener() {},
    removeEventListener() {},
    location: {href:origin+'/reader/index.html'},
    document: {documentElement:{style:{}}, body:{style:{}},
      getElementById:id => id === 'selection-status' ? status : host},
  };
  context.window = context;
  context.self = context;
  vm.createContext(context);
  const assets = path.resolve(__dirname, '../assets/epub');
  vm.runInContext(await fs.readFile(path.join(assets, 'epub-0.3.93.min.js'), 'utf8'), context);
  const epub = context.ePub;
  context.DOMParser = class {
    parseFromString(text, mime) { return epub.utils.parse(text, mime, true); }
  };
  let publication;
  let currentLocation;
  let attach;
  context.ePub = options => {
    publication = epub(options);
    publication.locations.generate = () => { throw new Error('Full-book indexing is forbidden'); };
    publication.renderTo = () => ({
      themes: {default() {}, override() {}, font() {}, removeOverride() {}},
      hooks: {render:{register() {}}, content:{register(callback) { attach = callback; }}},
      on() {},
      flow() {},
      resize(...values) { sizes.push(values); },
      async display(target) {
        displayed.push(target);
        const section = publication.spine.get(target);
        assert(section, 'Real EPUB.js spine could not resolve: '+target);
        await section.load(publication.request);
        currentLocation = {
          start: {cfi:`epubcfi(${section.cfiBase}!/4/2/1:0)`, href:section.href,
            index:section.index, displayed:{page:1,total:1}},
          atStart:section.index===0, atEnd:section.index===2,
        };
      },
      currentLocation: () => currentLocation,
      reportLocation() {},
      destroy() {},
    });
    return publication;
  };
  context.ePub.CFI = epub.CFI;
  function readResource(value) {
    const url = new URL(value);
    assert.equal(url.protocol, new URL(origin).protocol);
    assert.equal(url.host, new URL(origin).host);
    const name = decodeURIComponent(url.pathname.slice('/book/'.length));
    requests.push(name);
    return resources.get(name);
  }
  if (usesHttps) {
    if (platform === 'Windows WebView2') {
      context.chrome = {webview:{postMessage: value => events.push(value)}};
    } else {
      context.ManjianAndroidEpub = {postMessage: value => events.push(JSON.parse(value))};
    }
    context.fetch = async (url, options) => {
      assert.equal(options.credentials, 'omit');
      assert.equal(options.redirect, 'error');
      const text = readResource(url);
      return {
        ok: text !== undefined,
        arrayBuffer: async () => new TextEncoder().encode(text).buffer,
        headers: {get: () => 'application/xml'},
      };
    };
  } else {
    context.webkit = {messageHandlers:{epubReader:{postMessage(message) {
      events.push(message);
      if (message.kind !== 'resource') return;
      const text = readResource(message.url);
      context.ManjianEpub.resourceResponse(message.id, text === undefined
        ? {error:'Missing fixture: '+message.url} : {text,mimeType:'application/xml'});
    }}}};
  }
  vm.runInContext(await fs.readFile(path.join(assets, 'reader_interactions.js'), 'utf8'), context);
  vm.runInContext(await fs.readFile(path.join(assets, 'reader.js'), 'utf8'), context);
  try {
    // A fresh reader always starts with an archive-root href, before any CFI
    // exists. Both the OPF URL and manifest-relative display must succeed.
    await context.ManjianEpub.open({origin, packagePath, settings:{uiLanguage:'ja'},
      initialLocation:{href:'OPS/Text/chapter%20one.xhtml'}});
    assert.equal(context.document.documentElement.lang, 'ja');
    assert.equal(host['aria-label'], '本文');
    assert.equal(context.document.title, '漫箋 EPUB リーダー');
    assert.equal(requests[0], packagePath);
    assert.equal(displayed[0], 'Text/chapter%20one.xhtml');
    assert.equal(publication.url.origin, origin);
    assert.equal((await context.ManjianEpub.command('location')).href,
      'OPS/Text/chapter%20one.xhtml');
    assert.equal(requests.length, 2, 'Opening must load only the OPF and chosen chapter');

    // Supply a minimal iframe and a native text selection. The host must keep
    // the publication language separate from the reader's UI language.
    const listeners = {};
    const style = {
      getPropertyValue:() => '', getPropertyPriority:() => '',
      setProperty(name, value) { this[name] = value; }, removeProperty(name) { delete this[name]; },
    };
    const body = {
      style, contains:() => true, getAttribute:name => body[name], hasAttribute:name => name in body,
      setAttribute(name, value) { body[name] = value; }, removeAttribute(name) { delete body[name]; },
    };
    const document = {
      body, head:{appendChild() {}}, documentElement:{style, getAttribute:() => null, setAttribute() {}},
      createElement:() => ({remove() {}}), querySelectorAll:() => [],
      addEventListener(name, handler) { listeners[name] = handler; }, removeEventListener() {},
    };
    const node = {nodeType:3, parentNode:body, data:'あ'.repeat(8192) + 'い'};
    const range = {commonAncestorContainer:node, startContainer:node, startOffset:0,
      endContainer:node, endOffset:8192};
    const selection = {rangeCount:1, isCollapsed:false, getRangeAt:() => range, removeAllRanges() {}};
    attach({document, sectionIndex:0, window:{getSelection:() => selection},
      cfiFromRange:() => 'epubcfi(/6/2[first]!/4/2,/1:0,/1:8192)'});
    assert.equal(body.lang, 'ja');
    assert.match(style['font-family'], /Hiragino Sans/);
    const selected = async () => {
      listeners.selectionchange();
      await new Promise(resolve => setTimeout(resolve, 145));
      return events.filter(event => event.kind === 'selection').at(-1).value;
    };
    await context.ManjianEpub.command('display', {target:'OPS/%e7%ac%ac%e4%ba%8c%e7%ab%a0.xhtml'});
    assert.equal(displayed.at(-1), '第二章.xhtml');
    assert.equal((await context.ManjianEpub.command('location')).href,
      'OPS/%E7%AC%AC%E4%BA%8C%E7%AB%A0.xhtml');
    await context.ManjianEpub.command('display', {target:'Notes/note%23%3F%25.xhtml#note'});
    assert.equal(displayed.at(-1), '../Notes/note%23%3f%25.xhtml#note');
    const saved = await context.ManjianEpub.command('location');
    assert.equal(decodeURIComponent(saved.href), 'Notes/note#?%.xhtml');
    assert.equal(saved.spineIndex, 2);

    // This is how EPUB.js converts iframe-relative links before display.
    const link = publication.path.relative('/book/OPS/Text/chapter%20one.xhtml#note');
    assert.equal(publication.spine.get(link).index, 0);

    assert.equal((await selected()).text.length, 8192);
    assert.equal(status.textContent, '');
    range.endOffset++;
    assert.equal(await selected(), null);
    assert.match(status.textContent, /8,192.*範囲/);
    const displayCount = displayed.length;
    await context.ManjianEpub.command('settings', {uiLanguage:'zh'});
    assert.equal(displayed.length, displayCount, 'Changing UI language must not reload the chapter');
    assert.equal(sizes.length, 0);
    assert.match(status.textContent, /8,192.*选区/);
    await context.ManjianEpub.command('settings', {fontSize:28,flow:'scrolled'});
    assert.equal(context.document.documentElement.lang, 'zh-CN');
    assert.equal(host['aria-label'], '书籍正文');
    assert.equal(body.lang, 'ja');
    assert.match(style['font-family'], /Hiragino Sans/);
    assert.match(status.textContent, /8,192.*选区/);
    await context.ManjianEpub.command('clearSelection');
    assert.equal(status.textContent, '');
    assert.equal(displayed.at(-1), saved.cfi);
    assert.equal(sizes.at(-1)[0], '100%');
    assert.equal(sizes.at(-1)[1], '100%');
    assert.equal(sizes.at(-1)[2], saved.cfi);
    const count = requests.length;
    for (const target of ['https://example.com/outside.xhtml',
      'manjian-epub://ffffffffffffffffffffffffffffffff/book/OPS/Text/chapter%20one.xhtml',
      'file:///book/OPS/Text/chapter%20one.xhtml', 'OPS/not-in-spine.xhtml']) {
      await assert.rejects(context.ManjianEpub.command('display', {target}));
    }
    assert.equal(requests.length, count, 'Rejected targets must not request resources');
    assert(!events.some(event => event.kind === 'error'));
    assert(events.some(event => event.kind === 'ready'));
    console.log(`${platform}: EPUB.js OPF/spine loading, archive href mapping, Unicode/escaped links, settings CFI and origin isolation passed. Rendering was not exercised.`);
  } finally {
    context.ManjianEpub.destroy();
  }
}

main('Apple custom-scheme')
  .then(() => main('Android HTTPS'))
  .then(() => main('Windows WebView2'))
  .catch(error => { console.error(error); process.exitCode = 1; });
