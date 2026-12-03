part of 'official_comic_reader.dart';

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
          urlFilter: '/cover/',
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
    final copy = this == OfficialComicSite.copyManga;
    return """
    (() => {
      const copy = $copy;
      const nodes = document.querySelectorAll(copy ? '.comicContent-list li img' :
        'amp-img.comic-contain__item[id^="chapter-img-"]');
      if (!nodes.length || nodes.length > 2000) return null;
      const images = Array.from(nodes, img => {
        const raw = copy ? img.getAttribute('data-src') || img.getAttribute('src') :
          img.getAttribute('src') || img.getAttribute('data-src');
        return raw ? new URL(raw, document.baseURI).href : '';
      });
      const titles = document.title.split(' - ');
      titles.pop();
      const label = (copy ? titles.pop() : titles.shift()) || '';
      const title = titles.join(' - ') || document.querySelector('h1')?.textContent.trim() || '$title';
      const links = Array.from(document.querySelectorAll('a[href]')).filter(a => a.getAttribute('href').trim());
      const prior = links.find(a => /上一[頁页]/.test(a.textContent)) ||
        links.find(a => /上一[話话]/.test(a.textContent));
      const next = links.find(a => /下一[頁页]/.test(a.textContent)) ||
        links.find(a => /下一[話话]/.test(a.textContent));
      const count = copy ? Number(document.querySelector('.comicCount')?.textContent) : nodes.length;
      return JSON.stringify({url:location.href, images, title, label, total:count,
        previous:prior?.href, next:next?.href,
        previousTitle:prior?.textContent.trim(), nextTitle:next?.textContent.trim()});
    })()
    """;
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
      if (!active()) throw const ComicDocumentException('阅读已结束。');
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
    final stop = token.onCancel(() {
      web
          .evaluateJavascript(
            source:
                'if (window.__manjianPageBatch?.id === $id) window.__manjianPageBatch.stop();',
          )
          .ignore();
    });
    try {
      final result = await token.wait(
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
            let timer, lastSize = offset, lastGrowth = Date.now();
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
                  urls.push(nodes[i].getAttribute('data-src') || nodes[i].src);
                }
                finish(urls);
                return;
              }
              window.scrollBy(0, Math.max(1, Math.round(innerHeight * 0.65)));
              timer = setTimeout(step, 180);
            }
            step();
          });
        """,
        ),
      );
      token.throwIfCancelled();
      if (!active()) throw const ComicDocumentException('阅读已结束。');
      if (result?.value case final List raw) {
        final added = raw.cast<String>();
        final distinct = added.toSet();
        if (added.isNotEmpty &&
            distinct.length == added.length &&
            added.every(OfficialComicSite.copyManga.isPageImage) &&
            !distinct.any(_seen.contains)) {
          _seen.addAll(added);
          images.addAll(added);
          if (images.length == total) release();
          return;
        }
      }
      throw const ComicDocumentException('网站暂未提供后续页图，请稍后重试。');
    } finally {
      stop();
    }
  }
}
