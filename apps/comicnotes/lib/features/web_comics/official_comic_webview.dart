part of 'official_comic_reader.dart';

Future<Object?> _readAtDocumentReady(
  InAppWebViewController controller,
  String script, {
  bool chapter = false,
}) async {
  // A slow chapter can publish images after the initial document has been
  // idle for several seconds. Let the DOM notify us in the same bridge call.
  final result = await controller.callAsyncJavaScript(
    functionBody: chapter
        ? websiteContentProbe(script, observeMilliseconds: 12000)
        : websiteContentProbe(script),
  );
  return result?.value;
}

extension OfficialWebViewPolicy on OfficialComicSite {
  // Baozi publishes the complete list in the DOM. Skip its second image
  // fetch in WebKit, keeping cover images on the catalog page. CopyManga
  // needs the loaded page dimensions to publish its next batch on scroll.
  List<ContentBlocker> get chapterImageRules {
    if (this != OfficialComicSite.baozi ||
        !(Platform.isMacOS || Platform.isIOS)) {
      return const [];
    }
    return [
      ContentBlocker(
        trigger: ContentBlockerTrigger(
          urlFilter: r'^https://([^/]+\.)?bzcdn\.net/',
          ifTopUrl: [
            for (final host in hosts)
              '^https://${RegExp.escape(host)}/comic/chapter/',
          ],
          resourceType: [ContentBlockerTriggerResourceType.IMAGE],
        ),
        action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
      ),
    ];
  }

  List<ContentBlocker> get browseCoverRules {
    if (!(Platform.isMacOS || Platform.isIOS)) return const [];
    return [
      ContentBlocker(
        trigger: ContentBlockerTrigger(
          // Flutter loads visible covers. The native extractor only needs the
          // image attributes, regardless of the CDN's current path format.
          urlFilter: '.*',
          ifTopUrl: [
            for (final host in hosts) ...[
              '^https://${RegExp.escape(host)}/\$',
              '^https://${RegExp.escape(host)}/search[/?]',
              '^https://${RegExp.escape(host)}/comic/[^/?]+/?([?].*)?\$',
            ],
          ],
          resourceType: [ContentBlockerTriggerResourceType.IMAGE],
        ),
        action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
      ),
    ];
  }

  // Only the chapter's published page elements are used. Keep the URLs in
  // their display order and leave lazy images on the CDN until the reader asks.
  String get pageManifestScript {
    // l10n-ignore: navigation labels in these patterns come from the website.
    return '''
    (() => {
      const copy = $isCopyManga;
      const nodes = document.querySelectorAll(copy ? '.comicContent-list li img' :
        'amp-img.comic-contain__item[id^="chapter-img-"]');
      if (!nodes.length || nodes.length > 2000) return null;
      // CopyManga publishes a total independently of the lazy list. Read
      // only its contiguous prefix. Baozi needs every node in this part.
      const images = [];
      for (const img of nodes) {
        const raw = copy ? img.getAttribute('data-src') || img.getAttribute('src') :
          img.getAttribute('src') || img.getAttribute('data-src');
        if (!raw) break;
        const url = new URL(raw, document.baseURI);
        if (url.pathname.startsWith('/static/')) break;
        images.push(url.href);
      }
      if (!images.length || (!copy && images.length !== nodes.length)) return null;
      const titles = document.title.split(' - ');
      titles.pop();
      const label = (copy ? titles.pop() : titles.shift()) || '';
      const title = titles.join(' - ') || document.querySelector('h1')?.textContent.trim() || ${jsonEncode(title)};
      const links = Array.from(document.querySelectorAll('a[href]')).filter(a => a.getAttribute('href').trim());
      const prior = links.find(a => /上一[頁页]/.test(a.textContent)) ||
        links.find(a => /上一[話话]/.test(a.textContent));
      const next = links.find(a => /下一[頁页]/.test(a.textContent)) ||
        links.find(a => /下一[話话]/.test(a.textContent));
      const count = copy ? Number(document.querySelector('.comicCount')?.textContent) : nodes.length;
      if (!Number.isInteger(count) || count < nodes.length || count > 2000) return null;
      return JSON.stringify({url:location.href, images, title, label, total:count,
        previous:prior?.href, next:next?.href,
        previousTitle:prior?.textContent.trim(), nextTitle:next?.textContent.trim()});
    })()
    ''';
  }
}

// CopyManga publishes a small prefix, then appends image elements during a
// normal page turn. Advance only when the native reader requests a missing page.
class _CopyPageList {
  _CopyPageList(
    this.web,
    this.chapter,
    this.total,
    this.images,
    this.active,
    this.release,
  );
  final InAppWebViewController web;
  final Uri chapter;
  final int total;
  final List<String> images;
  final bool Function() active;
  final VoidCallback release;
  SharedWebRead<void>? _advancing;
  late final _seen = images.toSet();
  static int _batchId = 0;

  Future<String> resolve(int index, CancellationToken? cancellation) async {
    while (index >= images.length) {
      cancellation?.throwIfCancelled();
      if (!active()) throw ComicDocumentException(tr('阅读已结束。'));
      var advance = _advancing;
      if (advance == null || advance.abandoned) {
        advance = _advancing = SharedWebRead(
          (token) => _nextGroup(index, token),
        );
      }
      try {
        await advance.join(cancellation);
      } finally {
        if (advance.abandoned && identical(_advancing, advance)) {
          _advancing = null;
        }
      }
    }
    return images[index];
  }

  Future<void> _nextGroup(int index, CancellationToken token) async {
    final id = ++_batchId;
    final offset = images.length;
    // A distant jump still follows the website's own lazy-loading rules. Do a
    // bounded group of scrolls in the page instead of crossing the bridge for
    // every scroll or resending the URL prefix that we already have.
    void stopBatch() {
      web
          .evaluateJavascript(
            source:
                'if (window.__manjianPageBatch?.id === $id) window.__manjianPageBatch.stop();',
          )
          .ignore();
    }

    final stop = token.onCancel(stopBatch);
    try {
      final result = await token
          .wait(
            web.callAsyncJavaScript(
              arguments: {
                'id': id,
                'offset': offset,
                'target': (index + 1).clamp(offset + 1, offset + 16),
                'total': total,
                'origin': chapter.origin,
                'path': chapter.path,
              },
              functionBody: """
          if (location.origin !== origin || location.pathname !== path) return [];
          return await new Promise(resolve => {
            let timer, lastY = -1, lastSize = offset, lastGrowth = Date.now(), lastRewind = 0;
            const finish = urls => {
              clearTimeout(timer);
              if (window.__manjianPageBatch?.id === id) delete window.__manjianPageBatch;
              resolve(urls);
            };
            window.__manjianPageBatch?.stop();
            window.__manjianPageBatch = {id, stop: () => finish([])};
            function step() {
              const nodes = document.querySelectorAll('.comicContent-list li img');
              const size = Math.min(nodes.length, total);
              if (size > lastSize) { lastSize = size; lastGrowth = Date.now(); }
              if (size >= target || Date.now() - lastGrowth >= 12000) {
                const urls = [];
                for (let i = offset; i < size; i++) {
                  const raw = nodes[i].getAttribute('data-src') || nodes[i].getAttribute('src');
                  if (!raw) break;
                  try {
                    const page = new URL(raw, document.baseURI);
                    if (page.pathname.startsWith('/static/')) break;
                    urls.push(page.href);
                  } catch (_) { break; }
                }
                if (urls.length || Date.now() - lastGrowth >= 12000) {
                  finish(urls);
                  return;
                }
              }
              // A slow image can expand after we've passed the site's trigger.
              // At the bottom, scrolling further produces no scroll event.
              // Revisit the start of the last three published pages before advancing.
              const y = window.scrollY;
              if (size && y === lastY && Date.now() - Math.max(lastRewind, lastGrowth) >= 900) {
                nodes[Math.max(0, size - 3)].scrollIntoView({block: 'start'});
                lastRewind = Date.now();
              } else {
                window.scrollBy(0, Math.max(1, Math.round(innerHeight * 0.65)));
              }
              lastY = y;
              timer = setTimeout(step, 180);
            }
            step();
          });
        """,
            ),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              stopBatch();
              throw ComicPageUnavailable(tr('网站响应超时。'));
            },
          );
      token.throwIfCancelled();
      if (!active()) throw ComicDocumentException(tr('阅读已结束。'));
      if (result?.value case final List raw) {
        final added = raw.cast<String>();
        final distinct = added.toSet();
        if (added.isNotEmpty &&
            added.length <= total - offset &&
            distinct.length == added.length &&
            added.every(OfficialComicSite.copyManga.isPageImage) &&
            !distinct.any(_seen.contains)) {
          _seen.addAll(added);
          images.addAll(added);
          if (images.length == total) release();
          return;
        }
      }
      throw ComicPageUnavailable(
        trf('网站已提供前 {offset} 页，暂未载入第 {offset2} 页。请稍后重试。', {
          'offset': offset,
          'offset2': offset + 1,
        }),
      );
    } finally {
      stop();
    }
  }
}

// A hidden platform widget has a zero-sized WKWebView on macOS. The headless
// browser owns a real viewport without adding the website to the Flutter route.
class _BackgroundWebsiteView extends StatefulWidget {
  const _BackgroundWebsiteView({
    super.key,
    required this.configuration,
    required this.size,
    required this.onError,
  });
  final PlatformInAppWebViewWidgetCreationParams configuration;
  final Size size;
  final VoidCallback onError;
  @override
  State<_BackgroundWebsiteView> createState() => _BackgroundWebsiteViewState();
}

class _BackgroundWebsiteViewState extends State<_BackgroundWebsiteView> {
  late final HeadlessInAppWebView _browser;
  late final Future<void> _started;

  @override
  void initState() {
    super.initState();
    final config = widget.configuration;
    _browser = HeadlessInAppWebView.fromPlatformCreationParams(
      params: PlatformHeadlessInAppWebViewCreationParams(
        initialSize: widget.size,
        initialSettings: config.initialSettings,
        initialUrlRequest: config.initialUrlRequest,
        initialUserScripts: UnmodifiableListView([
          UserScript(
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            // WebKit's headless macOS view is still attached to the window.
            // Suppress paint while keeping the layout used by lazy chapters.
            source: '''
              (() => {
                const conceal = () => document.documentElement.style.setProperty('opacity', '0', 'important');
                if (document.documentElement) { conceal(); return; }
                const first = new MutationObserver(() => {
                  if (document.documentElement) { conceal(); first.disconnect(); }
                });
                first.observe(document, {childList: true});
              })();
            ''',
          ),
        ]),
        webViewEnvironment: config.webViewEnvironment,
        controllerFromPlatform: config.controllerFromPlatform,
        onWebViewCreated: (controller) {
          if (mounted) config.onWebViewCreated?.call(controller);
        },
        shouldOverrideUrlLoading: config.shouldOverrideUrlLoading,
        onCreateWindow: config.onCreateWindow,
        onLoadStart: config.onLoadStart,
        onProgressChanged: config.onProgressChanged,
        onPageCommitVisible: config.onPageCommitVisible,
        onLoadStop: config.onLoadStop,
        onUpdateVisitedHistory: config.onUpdateVisitedHistory,
        onReceivedHttpError: config.onReceivedHttpError,
        onReceivedError: config.onReceivedError,
      ),
    );
    _started = _browser
        .run()
        .then((_) {
          _running = true;
        })
        .catchError((Object _) {
          if (mounted) widget.onError();
        });
  }

  bool _running = false;

  @override
  void dispose() {
    // run() sets the plugin's running flag asynchronously. Disposing before
    // it completes would leave the new browser alive after a quick back.
    unawaited(
      _started.then((_) {
        if (_running) return _browser.dispose().catchError((Object _) {});
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
