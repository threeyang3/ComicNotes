import AppKit
import WebKit

// Run via tools/test_web_comic_webkit.sh. By default only synthetic HTML is loaded.
// Real WebKit supplies layout, scrolling, timers, MutationObserver and the
// JavaScript bridge. The Flutter route and image downloads are separate tests.
struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

struct Scripts {
    let home, browse, probe, manifest, batch: String
    private let chapterDeadline: String

    init() throws {
        func read(_ file: String) throws -> String {
            try String(contentsOfFile: file, encoding: .utf8)
        }
        // Use the app's actual Dart string bodies. Fail if their format changes
        // instead of silently testing stale copies of the extractors.
        func body(_ source: String, after anchor: String, quote: String = "'''") throws -> String {
            guard let start = source.range(of: anchor)?.upperBound,
                  let open = source[start...].range(of: quote)?.upperBound,
                  let end = source[open...].range(of: quote)?.lowerBound else {
                throw Failure("Cannot find JS body after \(anchor)")
            }
            return String(source[open..<end])
        }
        home = try read("website_home.js")
        browse = try read("website_browse.js")
        probe = try body(read("website_content_probe.dart"), after: "String websiteContentProbe(")
        let reader = try read("official_comic_webview.dart")
        if probe.contains("$observeMilliseconds") {
            guard let parameter = reader.range(of: "observeMilliseconds:") else { throw Failure("Missing chapter deadline") }
            chapterDeadline = String(reader[parameter.upperBound...].drop(while: \.isWhitespace).prefix(while: \.isNumber))
            try require(!chapterDeadline.isEmpty, "Invalid chapter deadline")
        } else {
            chapterDeadline = "1500"  // Older versions hard-code the timeout inside the probe.
        }
        manifest = try body(reader, after: "String get pageManifestScript")
            .replacingOccurrences(of: "${jsonEncode(title)}", with: "'Fixture'")
        batch = try body(reader, after: "Future<void> _nextGroup(", quote: "\"\"\"")
        try require(probe.contains("$script") && manifest.contains("$isCopyManga") &&
                    batch.contains("__manjianPageBatch"), "Unexpected JS templates")
    }

    func chapter(copy: Bool) -> String {
        manifest.replacingOccurrences(of: "$isCopyManga", with: String(copy))
    }

    func observe(_ script: String, chapter: Bool = false) -> String {
        probe.replacingOccurrences(of: "$observeMilliseconds", with: chapter ? chapterDeadline : "1500")
            .replacingOccurrences(of: "$script", with: script)
    }
}

@MainActor
func verifyDetached(_ view: WKWebView) throws {
    try require(view.window == nil && !view.configuration.websiteDataStore.isPersistent, "Non-isolated view")
    try require(NSApp.activationPolicy() == .prohibited && !NSApp.isActive, "Unexpected activation")
    // TextInputUI may create an invisible TUINSWindow even for detached views.
    try require(!NSApp.windows.contains(where: { $0.isVisible }), "Unexpected visible window")
}

@MainActor
func detachedView(rules: WKContentRuleList) throws -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    config.mediaTypesRequiringUserActionForPlayback = .all
    if #available(macOS 14, *) { config.preferences.inactiveSchedulingPolicy = .none }
    config.userContentController.add(rules)
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
    try verifyDetached(view)
    return view
}

@MainActor
private final class Fixture: NSObject, WKNavigationDelegate {
    let view: WKWebView
    private var ready = false
    private var rejected = false

    init(rules: WKContentRuleList) throws {
        view = try detachedView(rules: rules)
        super.init()
        view.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true
        if !allowed { rejected = true }
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true }

    func close() {
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeAllContentRuleLists()
    }

    func check(_ name: String, base: String, html: String, test: String) async throws {
        ready = false
        // A base tag resolves relative links in the fixture. It is never loaded.
        view.loadHTMLString("""
            <!doctype html><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; form-action 'none'">
            <meta http-equiv="x-dns-prefetch-control" content="off">
            <base href="\(base)">
            \(html)
            """, baseURL: nil)
        for _ in 0..<500 {
            if ready || rejected { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try require(ready && !rejected, "\(name) failed to create an in-memory document")
        // Supply the location to the extractor just as the Flutter integration
        // fixture does. There is no URL request for any of the example sites.
        let result = try await view.callAsyncJavaScript("""
            const location = new URL(document.baseURI);
            const check = (ok, message) => { if (!ok) throw Error(message); };
            try {
              check(window.location.href === 'about:blank' && innerHeight > 0 && innerWidth > 0, 'viewport');
              \(test)
              return 'ok';
            } catch (e) { return String(e); }
            """, arguments: [:], in: nil, contentWorld: .page)
        try require(result as? String == "ok", "\(name) \(String(describing: result))")
        try require(!rejected, "Unexpected navigation")
        try verifyDetached(view)
        print("PASS \(name)")
    }
}

@main
@MainActor
private struct WebComicWebKitTests {
    static func main() async {
        do {
            let app = NSApplication.shared
            if app.activationPolicy() != .prohibited { app.setActivationPolicy(.prohibited) }
            try require(app.activationPolicy() == .prohibited && !app.isActive,
                        "Cannot prohibit activation (policy \(app.activationPolicy().rawValue), active \(app.isActive))")
            try require(app.windows.isEmpty, "Unexpected AppKit windows \(app.windows.map { String(describing: type(of: $0)) })")
            let center = NotificationCenter.default
            let guards = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
                          NSWindow.didBecomeMainNotification, NSWindow.didExposeNotification].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { _ in
                    FileHandle.standardError.write(Data("FAIL Unexpected UI activation\n".utf8))
                    exit(1)
                }
            }
            defer { guards.forEach { center.removeObserver($0) } }
            let scripts = try Scripts()
            let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("rules")
            guard let store = WKContentRuleListStore(url: folder) else { throw Failure("No isolated rule store") }
            if CommandLine.arguments.dropFirst().elementsEqual(["--reader"]) {
                try await readerBridge(store)
                return
            }
            if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--live" {
                try await measureWebsites(store, scripts, filter: CommandLine.arguments[2])
                return
            }
            guard let rules = try await store.compileContentRuleList(forIdentifier: "offline",
                encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#)
            else { throw Failure("Cannot install offline rules") }
            let fixture = try Fixture(rules: rules)
            defer { fixture.close() }
            try await catalogs(fixture, scripts)
            try await copyChapter(fixture, scripts)
            try await baoziChapter(fixture, scripts)
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }

    static func catalogs(_ page: Fixture, _ js: Scripts) async throws {
        try await page.check("CopyManga split ranking cards", base: "https://www.copy4000.com/", html: """
            <input url="/search" q_type="author">
            <div class="index-all-icon"><h4>排行</h4></div>
            <div><a href="/comic/book"><img data-src="/cover/a.jpg"></a>
            <a href="/comic/book"><span class="edit-txt">星河</span></a></div>
            """, test: """
            const home = JSON.parse(await (async () => { \(js.observe(js.home)) })());
            const items = home.sections[0].items;
            check(items.length === 1 && items[0].title === '星河' && items[0].cover === '/cover/a.jpg', 'card merge');
            check(home.search === location.origin + '/search?q_type=author', 'search');
            """)
        try await page.check("CopyManga delayed search and confirmed empty", base: "https://www.mangacopy.com/search?q=test", html: """
            <h4><span id="searchKey">星河</span>（0）</h4>
            <div id="comic"><div class="row"></div><ul class="page-all"><li class="page-total">/1000</li></ul></div>
            """, test: """
            const read = () => (\(js.browse));
            check(read() === null, 'pending search');
            document.querySelector('.page-total').textContent = '/0';
            check(!JSON.parse(read()).sections[0].items.length, 'confirmed empty');
            document.querySelector('.page-total').textContent = '/1';
            setTimeout(() => document.querySelector('.row').innerHTML =
              '<div class="exemptComic_Item"><div class="exemptComicItem-txt"><a href="/comic/book"><p class="twoLines">星河</p></a></div></div>', 80);
            const result = JSON.parse(await (async () => { \(js.observe(js.browse)) })());
            check(result.sections[0].items[0].url === location.origin + '/comic/book', 'late result');
            """)
        try await page.check("CopyManga delayed directory", base: "https://www.mangacopy.com/comic/book", html: """
            <ul class="comicParticulars-right"><li><h6 title="星河">星河</h6></li></ul>
            <span>默認</span><div class="table-default"><a href="#all">話</a><div class="tab-pane" id="all"></div></div>
            """, test: """
            setTimeout(() => document.querySelector('#all').innerHTML =
              '<a href="/comic/book/chapter/1">第一話</a><a href="/comic/book/chapter/2">第二話</a>', 80);
            const dir = JSON.parse(await (async () => { \(js.observe(js.browse)) })());
            check(dir.groups[0].label === '默認 · 話' && dir.groups[0].links[1][0] === location.href + '/chapter/2', 'group or chapter');
            """)
        try await page.check("Baozi homepage and search form", base: "https://www.baozimh.com/", html: """
            <form action="/search"><input name="q"></form>
            <div class="catalog-head"><h2>最近更新</h2></div>
            <div><div class="comics-card"><a class="comics-card__poster" href="/comic/book" title="星河">
              <amp-img placeholder src="/static/empty"></amp-img><amp-img src="/cover/b.jpg"></amp-img></a>
              <div class="comics-card__info"><small>第2話</small></div></div></div>
            """, test: """
            const home = JSON.parse(await (async () => { \(js.observe(js.home)) })());
            const card = home.sections[0].items[0];
            check(card.cover === '/cover/b.jpg' && card.update === '第2話' && card.url === location.origin + '/comic/book', 'card');
            check(home.search === location.origin + '/search' && home.param === 'q', 'search');
            """)
        try await page.check("Baozi late search after observer deadline", base: "https://www.baozimh.com/search?q=test", html: """
            <div class="text-body">搜尋結果（1）</div><main></main>
            <a href="?q=test&amp;page=2">下一頁</a>
            <a href="?q=test&amp;page=1">上一页</a>
            <a href="?q=test&amp;page=3">下頁</a><a href="?q=test&amp;page=4">下一</a>
            <a href="?q=test&amp;page=5">5</a><a href="/comic/book">下一話</a>
            """, test: """
            const early = await (async () => { \(js.observe(js.browse)) })();
            check(early == null, 'unfinished search');
            document.querySelector('main').innerHTML =
              '<div class="comics-card"><a class="comics-card__poster" href="/comic/book"><h3>星河</h3></a></div>';
            const result = JSON.parse(\(js.browse));
            check(result.sections[0].items[0].title === '星河', 'late results');
            check(result.nav.map(p => p.label).join() === '下一頁,上一页,下頁,下一,5' &&
              result.nav[0].url.endsWith('page=2'), 'traditional, simplified and compact pagination');
            """)
        try await page.check("Baozi chapter groups and redirect", base: "https://www.baozimh.com/comic/book", html: """
            <h1 class="comics-detail__title">星河</h1>
            <div id="chapter-items"><a class="comics-chapters__item" href="/user/page_direct?comic_id=book&amp;section_slot=0&amp;chapter_slot=1">第一話</a></div>
            <div id="chapters_other_list"><a class="comics-chapters__item" href="/comic/chapter/book/0_2.html">第二話</a></div>
            """, test: """
            const dir = JSON.parse(await (async () => { \(js.observe(js.browse)) })());
            check(dir.groups[0].links[0][0] === location.origin + '/user/page_direct?comic_id=book&section_slot=0&chapter_slot=1', 'redirect');
            check(dir.groups[1].links[0][1] === '第二話', 'other chapters');
            """)
    }

    static func copyChapter(_ page: Fixture, _ js: Scripts) async throws {
        try await page.check("CopyManga delayed first image and ordered scroll batches", base: "https://www.mangacopy.com/comic/book/chapter/2", html: """
            <title>星河 - 第二話 - 拷貝</title>
            <style>.comicContent-list li { height: 75vh; }</style>
            <span class="comicCount">5</span>
            <ul class="comicContent-list"><li><img src="/static/loading.png"></li><li><img src="/static/loading.png"></li></ul>
            <a href="/comic/book/chapter/3">下一話</a>
            """, test: """
            const url = n => 'https://test.mangafunb.fun/' + n + '.webp';
            const list = document.querySelector('.comicContent-list');
            const publish = n => list.children[n-1].querySelector('img').setAttribute('data-src', url(n));
            setTimeout(() => publish(1), 80);
            const first = JSON.parse(await (async () => { \(js.observe(js.chapter(copy: true), chapter: true)) })());
            check(first.total === 5 && first.images.length === 1 && first.images[0] === url(1), 'initial prefix');
            check(first.label === '第二話' && first.next.endsWith('/chapter/3'), 'chapter links');
            const batch = async (id, path, offset, target) => {
              const origin = location.origin, total = first.total;
              \(js.batch)
            };
            const stale = await batch(1, '/stale', 1, 2);
            check(!stale.length && !window.__manjianPageBatch, 'wrong chapter');
            const cancelled = batch(2, location.pathname, 1, 2);
            window.__manjianPageBatch.stop();
            check(!(await cancelled).length && !window.__manjianPageBatch, 'cancelled batch');
            window.scrollTo(0, 0);
            addEventListener('scroll', () => {
              if (!scrollY || list.children.length !== 2) return;
              list.insertAdjacentHTML('beforeend', '<li><img src="/static/loading.png"></li>'.repeat(3));
              publish(2); publish(3); publish(5);
              setTimeout(() => publish(4), 450);
            });
            // Match _CopyPageList.resolve: a contiguous prefix can arrive
            // before the next placeholder turns into an actual page.
            const rest = [];
            while (rest.length < 4) {
              const added = await batch(3 + rest.length, location.pathname, 1 + rest.length, 5);
              check(added.length, 'no progress while scrolling');
              rest.push(...added);
            }
            check(!window.__manjianPageBatch && rest.join() === [2,3,4,5].map(url).join(), 'scroll gap or stale placeholder');
            """)
    }

    static func baoziChapter(_ page: Fixture, _ js: Scripts) async throws {
        try await page.check("Baozi delayed AMP image and multipart links", base: "https://www.twmanga.com/comic/chapter/book/0_1.html", html: """
            <title>第一話 - 星河 - 包子</title>
            <amp-img class="comic-contain__item" id="chapter-img-1" src="https://test.bzcdn.net/1.jpg"></amp-img>
            <amp-img class="comic-contain__item" id="chapter-img-2"></amp-img>
            <a href="/comic/chapter/book/0_2.html">下一話</a>
            <a href="/comic/chapter/book/0_1_2.html">下一頁</a>
            """, test: """
            setTimeout(() => document.querySelector('#chapter-img-2').setAttribute('data-src', 'https://test.bzcdn.net/2.jpg'), 1750);
            const chapter = JSON.parse(await (async () => { \(js.observe(js.chapter(copy: false), chapter: true)) })());
            check(chapter.total === 2 && chapter.images.join() === 'https://test.bzcdn.net/1.jpg,https://test.bzcdn.net/2.jpg', 'AMP order');
            check(chapter.title === '星河' && chapter.next.endsWith('/0_1_2.html'), 'multipart link priority');
            """)
        try await page.check("Baozi multipart neighbor and unrelated images", base: "https://www.twmanga.com/comic/chapter/book/0_1_2.html", html: """
            <title>第一話 - 星河 - 包子</title>
            <a href="/comic/chapter/book/0_1.html">上一頁</a>
            <a href="/comic/chapter/book/0_2.html">下一話</a>
            <amp-img id="chapter-img-ad" src="/cover.jpg"></amp-img>
            <amp-img class="comic-contain__item" id="chapter-img-3" src="https://test.bzcdn.net/3.jpg"></amp-img>
            """, test: """
            const part = JSON.parse(await (async () => { \(js.observe(js.chapter(copy: false), chapter: true)) })());
            check(part.total === 1 && part.images[0] === 'https://test.bzcdn.net/3.jpg', 'unrelated image');
            check(part.previous.endsWith('/0_1.html') && part.next.endsWith('/0_2.html'), 'multipart neighbors');
            """)
    }
}
