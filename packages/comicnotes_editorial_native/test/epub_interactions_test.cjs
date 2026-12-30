// Actual DOM events, Selection/Range and the pinned EPUB.js CFI implementation.
// jsdom supplies DOM behavior, not layout or WebKit; highlight drawing is spied.
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const {JSDOM} = require(require.resolve('jsdom', {paths:[process.env.EPUB_DOM_MODULES || __dirname]}));

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

async function main() {
  const assets = path.resolve(__dirname, '../assets/epub');
  const origin = 'manjian-epub://0123456789abcdef0123456789abcdef';
  const shell = new JSDOM(await fs.readFile(path.join(assets, 'index.html'), 'utf8'),
    {url:origin+'/reader/index.html', runScripts:'outside-only', pretendToBeVisual:true});
  const host = shell.window;
  host.eval(await fs.readFile(path.join(assets, 'epub-0.3.93.min.js'), 'utf8'));
  host.eval(await fs.readFile(path.join(assets, 'reader_interactions.js'), 'utf8'));
  const source = `<!doctype html><html xmlns:epub="http://www.idpf.org/2007/ops"><head>
    <style>.title{font-family:publisher-title}.illus1{font-family:publisher-illustration}</style>
    </head><body style="font-family:publisher-body !important">
    <p id="quote">前文 <strong>可被摘录的文字</strong> 后文。</p>
    <p class="title">标题字体</p><p class="illus1">插图字体</p>
    <a id="ref" class="duokan-footnote" epub:type="noteref" href="#note1"><sup><img class="footnote" src="../Images/note.png" alt="note"/></sup></a>
    <span id="note1">同名无关元素</span>
    <aside epub:type="footnote" id="note1"><a href="#ref"></a><ol class="duokan-footnote-content">
      <li id="note1" class="duokan-footnote-item">注：合成的说明内容。<em>保留语义。</em></li></ol></aside>
    <a id="cross" role="doc-noteref" href="../Notes/notes.xhtml#remote">跨章注释</a>
    <a id="external" epub:type="noteref" href="https://example.com/note#bad">外部注释</a>
    <a id="foreign" epub:type="doc-noteref" href="manjian-epub://ffffffffffffffffffffffffffffffff/book/OPS/Notes/notes.xhtml#remote">其他会话</a>
    <div class="illus duokan-image-single"><img id="portrait" src="../Images/portrait.jpg" alt="纵图"/></div>
    <div class="illus duokan-image-single"><img id="landscape" src="../Images/landscape.jpg" alt="横图"/></div>
    <section id="ruby-fixture"><p><ruby>昨日<rp>（</rp><rt>きのう</rt><rp>）</rp></ruby>、</p><p id="ruby-quote">彼女は<ruby id="ruby-school"><rb>学校</rb><rp>（</rp><rt><span>がっこう</span></rt><rp>）</rp></ruby>へ<strong>行く</strong>。<a epub:type="noteref" href="#note1">※</a><img src="../Images/local.png" alt="画像"/></p><p><ruby>明日<rt>あした</rt></ruby>も会う。</p></section>
    </body></html>`;
  const chapter = new JSDOM(source, {url:origin+'/book/OPS/Text/chapter.xhtml',
    runScripts:'outside-only', pretendToBeVisual:true});
  const doc = chapter.window.document;
  const notes = new JSDOM(`<html><body><aside role="doc-footnote" id="remote">
    <p onclick="hostile()" style="background:url(https://example.com/a)" id="reader">跨文档注释。
    <a href="javascript:hostile()">安全文字</a><script>hostile()</script><iframe src="https://example.com/b"></iframe>
    <img src="https://example.com/c"/><img src="../Images/local.png" alt="本地图片"/>
    <svg onload="hostile()"></svg></p></aside></body></html>`,
    {url:origin+'/book/OPS/Notes/notes.xhtml', runScripts:'outside-only'});
  const sections = [{index:0,url:origin+'/book/OPS/Text/chapter.xhtml'}];
  const book = {spine:{get:index => sections[Number(index)]}};
  const contents = {document:doc, window:chapter.window, content:doc.body, sectionIndex:0,
    cfiFromRange:range => new host.ePub.CFI(range, '/6/2[chapter]').toString(),
    range:cfi => new host.ePub.CFI(cfi).toRange(doc)};
  const events = [], reads = [];
  let settings = {flow:'paginated',imageZoom:true,fontFamily:'system'};
  let pendingNote = null;
  let views = [];
  let escapes = 0;
  function internalUrl(value, base = sections[0].url) {
    const url = new URL(value, base);
    assert.equal(url.protocol, 'manjian-epub:');
    assert.equal(url.host, new URL(origin).host);
    assert(url.pathname.startsWith('/book/'));
    assert(!url.search && !url.username && !url.password && !url.port);
    return url;
  }
  const interactions = host.ManjianEpubInteractions.create({window:host, getBook:() => book,
    getRendition:() => ({views:() => ({all:() => views})}), getSettings:() => settings,
    getFontFamily:language => settings.fontFamily === 'publisher' ? null : language === 'ja' ? 'Japanese' : 'system-ui',
    getColors:() => ({background:'#f5f0e5',foreground:'#302d29',link:'#496b85'}), internalUrl,
    archiveHref:value => internalUrl(value).pathname.slice('/book/'.length),
    emit:(kind,value) => events.push({kind,value}),
    onEscape:() => escapes++,
    requestResource:async url => { reads.push(url); return pendingNote ? await pendingNote : notes.window.document; }});
  const hostReader = host.document.getElementById('reader');
  Object.defineProperty(hostReader, 'clientHeight', {configurable:true,value:620});
  for (const [id,width,height] of [['portrait',1081,1600],['landscape',2163,1600]]) {
    Object.defineProperty(doc.getElementById(id), 'naturalWidth', {value:width});
    Object.defineProperty(doc.getElementById(id), 'naturalHeight', {value:height});
  }
  const click = element => element.dispatchEvent(new element.ownerDocument.defaultView.MouseEvent('click', {bubbles:true,cancelable:true}));
  const popup = () => host.document.querySelector('.mj-overlay');
  const body = () => host.document.querySelector('.mj-dialog-body');
  let checks = 0;
  try {
    interactions.attach(contents);
    const ref = doc.getElementById('ref');
    assert.equal(click(ref.querySelector('img')), false, 'Noteref stops EPUB.js navigation');
    assert.equal(host.document.querySelector('[role=dialog]').getAttribute('aria-label'), '注释');
    doc.documentElement.setAttribute('xml:lang', 'ja-JP');
    interactions.refresh();
    assert.equal(doc.body.style.fontFamily, 'Japanese', 'Chapter language wins over the host language');
    doc.documentElement.removeAttribute('xml:lang');
    settings = {...settings,uiLanguage:'ja'}; interactions.refresh();
    assert.equal(host.document.documentElement.lang, 'ja');
    assert.equal(doc.body.style.fontFamily, 'system-ui');
    assert.equal(host.document.querySelector('[role=dialog]').getAttribute('aria-label'), '注釈');
    assert.equal(host.document.querySelector('button[aria-label="注釈を閉じる"]').textContent, '閉じる');
    settings = {...settings,uiLanguage:'zh'}; interactions.refresh();
    assert(body().textContent.includes('合成的说明内容'));
    assert(!body().textContent.includes('同名无关元素'));
    assert.equal(body().querySelectorAll('li').length, 1);
    assert(!body().querySelector('[id], a[href]'), 'Copied notes have no duplicate IDs or active backlinks');
    assert.equal(reads.length, 0, 'Same-document notes reuse the rendered chapter');
    assert(!ref.querySelector('img').hasAttribute('data-manjian-illustration'), 'Note icons are not illustrations');
    click(body());
    assert(popup(), 'Clicks inside the note leave it open');
    click(host.document.querySelector('button[aria-label="关闭注释"]'));
    assert.equal(popup(), null);
    assert.equal(doc.activeElement, ref);
    checks++;

    click(ref);
    host.document.dispatchEvent(new host.KeyboardEvent('keydown', {key:'Escape',bubbles:true,cancelable:true}));
    assert.equal(popup(), null);
    assert.equal(escapes, 0, 'Escape closes the book overlay before leaving the reader');
    const escape = extra => doc.dispatchEvent(new chapter.window.KeyboardEvent('keydown',
      {key:'Escape',bubbles:true,cancelable:true,...extra}));
    assert.equal(escape({repeat:true}), true);
    assert.equal(escape({ctrlKey:true}), true);
    assert.equal(escapes, 0, 'Held and modified keys do not leave the reader');
    assert.equal(escape({}), false);
    assert.equal(escapes, 1, 'Escape in chapter text reaches the native host');
    click(ref); click(popup()); assert.equal(popup(), null);
    checks++;

    click(doc.getElementById('cross')); await wait(0);
    assert.equal(reads.at(-1), origin+'/book/OPS/Notes/notes.xhtml#remote');
    assert(body().textContent.includes('跨文档注释'));
    assert(body().textContent.includes('安全文字'));
    assert(!body().querySelector('script, iframe, svg, [onclick], [style], [id], a[href]'));
    assert.equal(body().querySelectorAll('img').length, 1);
    assert.equal(body().querySelector('img').src, origin+'/book/OPS/Images/local.png');
    interactions.closeOverlay();
    const readCount = reads.length;
    for (const id of ['external','foreign']) {
      click(doc.getElementById(id)); await wait(0);
      assert(body().textContent.includes('无法读取'));
      interactions.closeOverlay();
    }
    assert.equal(reads.length, readCount, 'External notes never reach the resource callback');
    checks++;

    let finish;
    pendingNote = new Promise(resolve => { finish = resolve; });
    click(doc.getElementById('cross'));
    assert(body().textContent.includes('正在加载'));
    interactions.closeOverlay();
    finish(notes.window.document); await wait(0);
    assert.equal(popup(), null, 'Late resource completion cannot resurrect a closed popup');
    pendingNote = null;
    assert(!events.some(event => event.kind === 'location'), 'Opening/closing notes does not write progress');
    checks++;

    for (const id of ['portrait','landscape']) {
      const image = doc.getElementById(id);
      assert(image.hasAttribute('data-manjian-illustration'));
      assert(image.parentElement.hasAttribute('data-manjian-illustration-page'));
      assert.equal(chapter.window.getComputedStyle(image).objectFit, 'contain');
      assert.equal(click(image), false);
      assert.equal(host.document.querySelector('[role=dialog]').getAttribute('aria-label'), '插图');
      assert(host.document.querySelector('.mj-zoom-image').src.endsWith('/'+id+'.jpg'));
      const zoom = Array.from(host.document.querySelectorAll('button')).find(button => button.textContent === '放大');
      click(zoom); assert.equal(zoom.textContent, '适应');
      assert(host.document.querySelector('.mj-image-expanded'));
      settings = {...settings,uiLanguage:'ja'}; interactions.refresh();
      assert.equal(host.document.querySelector('[role=dialog]').getAttribute('aria-label'), '挿絵');
      assert.equal(host.document.querySelector('button[aria-pressed=true]').textContent, '画面に合わせる');
      settings = {...settings,uiLanguage:'zh'}; interactions.refresh();
      click(zoom); assert.equal(zoom.textContent, '放大');
      interactions.closeOverlay();
    }
    assert.equal(doc.documentElement.style.getPropertyValue('--mj-illustration-height'), '596px');
    Object.defineProperty(hostReader, 'clientHeight', {configurable:true,value:460});
    interactions.refresh();
    assert.equal(doc.documentElement.style.getPropertyValue('--mj-illustration-height'), '436px');
    settings = {...settings,imageZoom:false,flow:'scrolled'}; interactions.refresh();
    click(doc.getElementById('portrait')); assert.equal(popup(), null);
    assert.equal(doc.documentElement.getAttribute('data-manjian-flow'), 'scrolled');
    checks++;

    const selectedText = doc.querySelector('#quote strong').firstChild;
    const range = doc.createRange(); range.setStart(selectedText,0); range.setEnd(selectedText,selectedText.length);
    const selection = chapter.window.getSelection(); selection.removeAllRanges(); selection.addRange(range);
    doc.dispatchEvent(new chapter.window.Event('selectionchange')); await wait(150);
    const selected = events.filter(event => event.kind === 'selection').at(-1).value;
    assert.equal(selected.text, '可被摘录的文字');
    assert.equal(selected.href, 'OPS/Text/chapter.xhtml');
    assert(selected.prefix.endsWith('前文 '));
    assert(selected.suffix.startsWith(' 后文。'));
    assert.equal(contents.range(selected.cfi).toString(), selected.text, 'CFI round-trips to the actual selected DOM range');
    interactions.command('clearSelection');
    assert(selection.isCollapsed);
    assert.equal(events.filter(event => event.kind === 'selection').at(-1).value, null);
    checks++;

    async function selectRange(value) {
      selection.removeAllRanges(); selection.addRange(value);
      doc.dispatchEvent(new chapter.window.Event('selectionchange')); await wait(150);
      return events.filter(event => event.kind === 'selection').at(-1).value;
    }
    const rubyQuote = doc.getElementById('ruby-quote');
    const rubyMarkup = rubyQuote.innerHTML;
    const rubyRange = doc.createRange(); rubyRange.selectNodeContents(rubyQuote);
    assert.equal(rubyRange.toString(), '彼女は学校（がっこう）へ行く。※',
      'Raw DOM Range text includes furigana and its fallback parentheses');
    const rubySelected = await selectRange(rubyRange);
    assert.equal(rubySelected.text, '彼女は学校へ行く。※',
      'Reading aids receive base text while retaining meaningful noteref text');
    assert.equal(contents.range(rubySelected.cfi).toString(), rubyRange.toString(),
      'CFI still identifies the original ruby-containing DOM range');
    assert.equal(rubyRange.startContainer, rubyQuote);
    assert.equal(rubyRange.startOffset, 0);
    assert.equal(rubyRange.endContainer, rubyQuote);
    assert.equal(rubyRange.endOffset, rubyQuote.childNodes.length,
      'Canonical text endpoints do not mutate the native element-boundary selection');
    assert.equal(rubyQuote.innerHTML, rubyMarkup, 'Selection extraction never rewrites publication DOM');
    assert.equal(rubyQuote.querySelector('img').getAttribute('alt'), '画像');
    checks++;

    const rubyBase = doc.querySelector('#ruby-school rb').firstChild;
    const rubyReading = doc.querySelector('#ruby-school rt span').firstChild;
    const rubyVerb = rubyQuote.querySelector('strong').firstChild;
    const partialRuby = doc.createRange(); partialRuby.setStart(rubyBase, 1); partialRuby.setEnd(rubyVerb, 1);
    const partialSelected = await selectRange(partialRuby);
    assert.equal(partialSelected.text, '校へ行');
    assert(partialSelected.prefix.endsWith('昨日、彼女は学'), 'Prefix uses preceding ruby base text');
    assert(partialSelected.suffix.startsWith('く。※明日も会う。'), 'Suffix uses following ruby base text');
    assert(!/きのう|がっこう|あした|[（）]/.test(partialSelected.prefix + partialSelected.suffix));
    assert(partialSelected.prefix.length <= 128 && partialSelected.suffix.length <= 128);
    const restoredPartial = contents.range(partialSelected.cfi);
    assert.equal(restoredPartial.startContainer, rubyBase);
    assert.equal(restoredPartial.startOffset, 1);
    assert.equal(restoredPartial.endContainer, rubyVerb);
    assert.equal(restoredPartial.endOffset, 1);
    assert.equal(partialSelected.cfi, contents.cfiFromRange(partialRuby),
      'Already textual selection endpoints preserve the exact original CFI');
    checks++;

    const annotationOnly = doc.createRange(); annotationOnly.selectNodeContents(doc.querySelector('#ruby-school rt'));
    assert.equal(await selectRange(annotationOnly), null, 'Annotation-only ranges contain no base text to submit');
    const annotationBoundary = doc.createRange(); annotationBoundary.setStart(rubyReading, 2); annotationBoundary.setEnd(rubyVerb, 1);
    const boundarySelected = await selectRange(annotationBoundary);
    assert.equal(boundarySelected.text, 'へ行');
    assert(boundarySelected.prefix.endsWith('昨日、彼女は学校'), 'Context starts outside an annotation boundary');
    assert(boundarySelected.suffix.startsWith('く。※明日も会う。'));
    assert.equal(contents.range(boundarySelected.cfi).toString(), annotationBoundary.toString());
    checks++;

    const bounded = doc.createElement('p');
    bounded.innerHTML = '<ruby><rb></rb><rt>よみ</rt></ruby>';
    bounded.querySelector('rb').textContent = 'あ'.repeat(8192);
    doc.body.appendChild(bounded);
    const boundedRange = doc.createRange(); boundedRange.selectNodeContents(bounded);
    const atLimit = await selectRange(boundedRange);
    assert.equal(atLimit.text.length, 8192, 'Base text at the limit is retained in full');
    assert.equal(atLimit.text, 'あ'.repeat(8192));
    assert.equal(contents.range(atLimit.cfi).toString(), boundedRange.toString(),
      'Paragraph selection ending with ruby retains the complete source range');
    bounded.appendChild(doc.createTextNode('い'));
    boundedRange.selectNodeContents(bounded);
    assert.equal(await selectRange(boundedRange), null, 'An oversized multi-node paragraph is rejected, not truncated');
    const status = host.document.getElementById('selection-status');
    assert.match(status.textContent, /8,192/);
    settings = {...settings,uiLanguage:'ja'}; interactions.refresh();
    assert.match(status.textContent, /範囲を狭めてください/);
    bounded.textContent = 'う'.repeat(8193);
    boundedRange.selectNodeContents(bounded.firstChild);
    assert.equal(await selectRange(boundedRange), null, 'An oversized single text node is also rejected');
    assert.match(status.textContent, /8,192/);
    bounded.remove();
    interactions.command('clearSelection');
    assert.equal(status.textContent, '');
    settings = {...settings,uiLanguage:'zh'}; interactions.refresh();
    checks++;

    const unicodeContext = doc.createElement('p');
    const unicodeSelected = doc.createElement('strong'); unicodeSelected.textContent = '語';
    unicodeContext.append(doc.createTextNode('😀'.repeat(64) + 'A'), unicodeSelected,
      doc.createTextNode('B' + '😀'.repeat(64)));
    doc.body.appendChild(unicodeContext);
    const unicodeRange = doc.createRange();
    unicodeRange.setStart(unicodeSelected.firstChild, 0); unicodeRange.setEnd(unicodeSelected.firstChild, 1);
    const unicodeResult = await selectRange(unicodeRange);
    assert.equal(unicodeResult.prefix, '😀'.repeat(63) + 'A');
    assert.equal(unicodeResult.suffix, 'B' + '😀'.repeat(63));
    assert(unicodeResult.prefix.length <= 128 && unicodeResult.suffix.length <= 128);
    unicodeContext.remove();
    interactions.command('clearSelection');
    checks++;

    function view() {
      return {index:0, contents, marks:new Map(),
        highlight(cfi,data,_callback,_className,styles) { assert(!this.marks.has(cfi)); this.marks.set(cfi,{data,styles}); },
        unhighlight(cfi) { this.marks.delete(cfi); }};
    }
    views = [view()];
    interactions.command('highlight',{id:'one',cfi:selected.cfi,color:'yellow'});
    interactions.command('highlight',{id:'two',cfi:selected.cfi,color:'blue'});
    assert.equal(views[0].marks.size,1,'Two notes on one CFI share a single visual mark');
    assert.equal(views[0].marks.get(selected.cfi).data.id,'two');
    interactions.command('removeHighlight',{id:'two'});
    assert.equal(views[0].marks.size,1,'Deleting one note preserves the other highlight');
    assert.equal(views[0].marks.get(selected.cfi).data.id,'one');
    views = [view()]; interactions.refresh();
    assert.equal(views[0].marks.size,1,'Highlights reappear on a newly rendered chapter');
    interactions.command('clearHighlights'); assert.equal(views[0].marks.size,0);
    assert.throws(() => interactions.command('highlight',{id:'bad',cfi:'epubcfi(/6/2!/4/2:0)',color:'yellow'}));
    assert.throws(() => interactions.command('highlight',{id:'bad',cfi:selected.cfi,color:'url(https://example.com)'}));
    const stale = {...view(),contents:{range() { throw new Error('Stale edition anchor'); }}};
    views = [stale];
    assert.doesNotThrow(() => interactions.command('highlight',{id:'old-edition',cfi:selected.cfi,color:'pink'}));
    assert.equal(stale.marks.size,0);
    interactions.command('clearHighlights');
    views = [];
    for (let index=0; index<2000; index++) {
      interactions.command('highlight',{id:'bounded-'+index,cfi:selected.cfi,color:'yellow'});
    }
    assert.throws(() => interactions.command('highlight',{id:'over-limit',cfi:selected.cfi,color:'yellow'}));
    interactions.command('clearHighlights');
    checks++;

    // The default changes inherited body text; publisher restores the original
    // inline declaration as well as preserving explicitly styled descendants.
    assert.equal(doc.body.style.fontFamily,'system-ui');
    assert.equal(chapter.window.getComputedStyle(doc.querySelector('.title')).fontFamily,'publisher-title');
    assert.equal(chapter.window.getComputedStyle(doc.querySelector('.illus1')).fontFamily,'publisher-illustration');
    settings = {...settings,fontFamily:'publisher'}; interactions.refresh();
    assert.equal(doc.body.style.fontFamily,'publisher-body');
    assert.equal(doc.body.style.getPropertyPriority('font-family'),'important');
    checks++;

    if (process.env.EPUB_SAMPLE) {
      const sampleMarkup = execFileSync('python3',['-c',
        'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); sys.stdout.buffer.write(z.read("OEBPS/Text/Postscript.xhtml")); z.close()',
        process.env.EPUB_SAMPLE], {encoding:'utf8',maxBuffer:2*1024*1024});
      const sample = new JSDOM(sampleMarkup,{url:origin+'/book/OEBPS/Text/Postscript.xhtml',runScripts:'outside-only'});
      const sampleContents = {document:sample.window.document,window:sample.window,content:sample.window.document.body,sectionIndex:1};
      sections.push({index:1,url:origin+'/book/OEBPS/Text/Postscript.xhtml'});
      interactions.attach(sampleContents);
      click(sample.window.document.querySelector('a.duokan-footnote img'));
      const expectedNote = sample.window.document.querySelector('aside li').textContent.trim();
      assert(expectedNote.length > 5 && body().textContent.includes(expectedNote));
      assert.equal(body().querySelectorAll('li').length,1);
      assert(!body().querySelector('a[href], [id]'));
      interactions.closeOverlay();
      sample.window.close();
      checks++;
    }
    interactions.destroy();
    click(ref); assert.equal(popup(),null,'Disposal removes chapter event listeners');
    console.log(JSON.stringify({passed:true,checks,actualSample:!!process.env.EPUB_SAMPLE,
      coverage:'DOM interactions + actual EPUB.js CFI; no layout, WebKit or native rendering validation'}));
  } finally {
    interactions.destroy();
    notes.window.close(); chapter.window.close(); shell.window.close();
  }
}
main().catch(error => { console.error(error); process.exitCode=1; });
