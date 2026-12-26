import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, HttpHeaders, IOException, SocketException;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' show WebPDecoder;

import 'shared_web_read.dart';
import 'web_source_session.dart';
import 'web_comic_http.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef WebPageOrigin = ({
  String? episode,
  String version,
  int pages,
  Uri? url,
});

class WebComicDocument extends ComicDocument
    implements CancellableComicPageReads, ComicPresentation, ComicReadShutdown {
  WebComicDocument(
    WebSourceSession session,
    String comic,
    String? episode,
    List<String> images, {
    bool rightToLeft = false,
    PersistentRangeCache? pageCache,
  }) : this._source(
         session,
         comic,
         episode,
         images,
         _pageVersion(images),
         rightToLeft,
         pageCache,
       );

  WebComicDocument._source(
    WebSourceSession session,
    this.comic,
    this.episode,
    this.images,
    this.fingerprint,
    this.rightToLeft,
    this.pageCache,
  ) : _websiteHttp = null,
      source = session.metadata['key'],
      chapterUrl = null,
      _parts = null,
      pagination = null,
      _pageCount = images.length,
      _resolve = null,
      session = session,
      id = DocumentId(
        'web-${_digest([session.metadata['key'], comic, episode])}',
      );

  static Future<WebComicDocument> openSourceChapter(
    WebSourceSession session,
    String comic,
    String? episode, {
    CancellationToken? token,
    bool rightToLeft = false,
    PersistentRangeCache? pageCache,
  }) async {
    token?.throwIfCancelled();
    final List<String> urls;
    if (session is CancellableWebChapterSession) {
      urls = await session.chapterPages(comic, episode, cancellation: token);
    } else {
      final pending = session.call('chapter', [comic, episode]);
      final images = (await (token?.wait(pending) ?? pending)) as List;
      urls = images.cast<String>();
    }
    token?.throwIfCancelled();
    // Large source manifests can contain up to 20,000 signed addresses.
    // Only the URL list is sent to the worker, never a session or its client.
    final String version;
    if (urls.length >= 512) {
      final building = _backgroundPageVersion(urls);
      version = await (token?.wait(building) ?? building);
      token?.throwIfCancelled();
    } else {
      version = _pageVersion(urls);
    }
    return WebComicDocument._source(
      session,
      comic,
      episode,
      urls,
      version,
      rightToLeft,
      pageCache,
    );
  }

  WebComicDocument.website(
    this.source,
    this.comic,
    this.episode,
    this.images, {
    this.pagination,
    WebComicHttp? chapterHttp,
    this.chapterUrl,
    List<WebPageOrigin>? parts,
    this.rightToLeft = false,
    this.pageCache,
    int? publishedCount,
    Future<String> Function(int, CancellationToken?)? resolve,
  }) : _websiteHttp = chapterHttp,
       _parts = parts,
       session = null,
       _resolve = resolve,
       _pageCount = publishedCount ?? images.length,
       id = DocumentId('web-${_digest([source, comic, episode])}'),
       fingerprint = publishedCount == null
           ? _pageVersion(images)
           : _digest([
               publishedCount,
               _pageVersion([images.first]),
             ]);

  final String source;
  final Uri? chapterUrl;
  final List<WebPageOrigin>? _parts;
  List<WebPageOrigin> get pageOrigins =>
      _parts ??
      [
        (
          episode: episode,
          version: fingerprint,
          pages: pageCount,
          url: chapterUrl ?? pagination?.url,
        ),
      ];
  final ({Uri url, Uri? previous, Uri? next})? pagination;
  @override
  final bool rightToLeft;
  @override
  Future<Uint8List> readCover() => readPage(0);

  /// Some chapters span several HTML pages. Only their published page lists
  /// are joined here; original image bytes still stream one at a time.
  Future<WebComicDocument> completeWebsiteChapter(
    String source,
    CancellationToken token,
    Future<WebComicDocument> Function(Uri, CancellationToken) load,
  ) async {
    final part = pagination;
    if (part == null) return this;
    final seen = {part.url};
    Future<List<({List<String> images, WebPageOrigin origin})>> follow(
      Uri? link, {
      required bool backwards,
    }) async {
      final groups = <({List<String> images, WebPageOrigin origin})>[];
      while (link != null) {
        token.throwIfCancelled();
        if (!seen.add(link)) throw FormatException(tr('网站章节分页链接重复。'));
        final other = await load(link, token);
        try {
          if (other.comic != comic) throw FormatException(tr('网站返回了其他作品。'));
          groups.add((images: other.images, origin: other.pageOrigins.single));
          link = backwards
              ? other.pagination?.previous
              : other.pagination?.next;
        } finally {
          other.close();
        }
      }
      return groups;
    }

    final before = await follow(part.previous, backwards: true);
    final after = await follow(part.next, backwards: false);
    return WebComicDocument.website(
      source,
      comic,
      episode,
      [
        for (final group in before.reversed) ...group.images,
        ...images,
        for (final group in after) ...group.images,
      ],
      chapterHttp: _websiteHttp,
      parts: [
        for (final group in before.reversed) group.origin,
        ...pageOrigins,
        for (final group in after) group.origin,
      ],
      rightToLeft: rightToLeft,
      pageCache: pageCache,
    );
  }

  final int _pageCount;
  @override
  int get pageCount => _pageCount;
  final Future<String> Function(int, CancellationToken?)? _resolve;
  static Future<String> _backgroundPageVersion(List<String> images) =>
      Isolate.run(
        () => _pageVersion(images),
        debugName: 'Web chapter page IDs',
      );

  // CDNs can change host or rotate a signed URL between visits. Prefer the
  // ordered image filenames when they uniquely identify all pages in this chapter.
  static String _pageVersion(List<String> images) {
    final names = <String>{};
    for (final image in images) {
      final uri = Uri.tryParse(image);
      final name = uri?.pathSegments.lastOrNull;
      if (uri?.scheme != 'https' ||
          name == null ||
          name.isEmpty ||
          !names.add(name)) {
        return _digest(images);
      }
    }
    return _digest(names.toList());
  }

  static String _digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();
  final WebSourceSession? session;
  final String comic;
  final String? episode;
  final List<String> images;
  final PersistentRangeCache? pageCache;
  // The reader route may outlive several documents and lazy browser views.
  // A document only owns the fallback client it created itself.
  final WebComicHttp? _websiteHttp;
  WebComicHttp? _ownHttp;
  WebComicHttp get _http {
    final owner = session;
    if (owner is WebChapterImageSession) return owner.chapterHttp;
    return _websiteHttp ??
        (_ownHttp ??= owner == null
            ? WebComicHttp.websiteImages()
            : WebComicHttp(imageOnly: true));
  }

  // Reuse originals still held by the reader when downloading the open
  // chapter. Weak entries do not extend the lifetime of a page's bytes.
  final _recentPages = <int, WeakReference<Uint8List>>{};
  final _pending = <int, SharedWebRead<Uint8List>>{};
  bool _closed = false;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  // Opening at a saved position only needs that page, not a chapter's
  // worth of locators. Keep IDs stable for full-document exports too.
  late final _slots = List<ComicPage?>.filled(_pageCount, null);
  @override
  ComicPage pageAt(int index) => _slots[index] ??= ComicPage(
    id: PageId('${id.value}-$fingerprint-$index'),
    index: index,
    size: 0,
    locator: SourcePageLocator.remote(
      resourceId: id.value,
      contentVersion: fingerprint,
      pageIndex: index,
    ),
  );
  @override
  late final pages = List.generate(_pageCount, pageAt, growable: false);
  @override
  late final documentPages = [
    for (final p in pages)
      DocumentPage(
        id: p.id,
        pageIndex: p.index,
        locator: p.locator,
        sourceName: p.sourceName,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) => _read(index, null);
  @override
  CancellableComicPageRead get cancellablePageRead => _read;

  Future<Uint8List> _read(int index, CancellationToken? token) async {
    token?.throwIfCancelled();
    if (_closed) throw StateError(tr('阅读已结束。'));
    RangeError.checkValueInInterval(index, 0, pageCount - 1, 'index');
    final cached = _recentPages[index]?.target;
    if (cached != null) return cached;
    var read = _pending[index];
    if (read == null || read.abandoned) {
      read = _pending[index] = SharedWebRead((token) => _fetch(index, token));
    }
    try {
      return await read.join(token);
    } catch (_) {
      if (_closed) throw StateError(tr('阅读已结束。'));
      rethrow;
    } finally {
      if (read.abandoned && identical(_pending[index], read)) {
        _pending.remove(index);
      }
    }
  }

  Future<Uint8List> _fetch(int index, CancellationToken token) async {
    var url = index < images.length
        ? images[index]
        : await token.wait(_resolve!(index, token));
    if (_closed) throw StateError(tr('阅读已结束。'));
    token.throwIfCancelled();
    Map headers = const {};
    if (session case final source?) {
      final config =
          await token.wait(source.call('image', [url, comic, episode])) as Map;
      url = config['url'] as String;
      headers = config['headers'] as Map;
      if (_closed) throw StateError(tr('阅读已结束。'));
      token.throwIfCancelled();
    }
    // Keep image variants separate even if their filenames (used for reading
    // progress) match. Refresh mutable, unversioned CDN addresses daily.
    final cache = pageCache;
    final bytes = cache == null
        ? await _downloadImage(url, headers, token)
        : await _cachedImage(cache, index, url, headers, token);
    token.throwIfCancelled();
    return _rememberPage(index, bytes);
  }

  // The first open can scan the entire cache. Give local pixels a head start
  // but don't let maintenance or a stalled disk block the current page.
  Future<Uint8List> _cachedImage(
    PersistentRangeCache cache,
    int index,
    String url,
    Map headers,
    CancellationToken token,
  ) async {
    PersistentRangeCacheSession? disk;
    var finished = false;
    Future<Uint8List?> lookup() async {
      try {
        final handle = await cache.open(
          identity: id.value,
          revision: _digest([
            url,
            headers,
            DateTime.now().millisecondsSinceEpoch ~/
                Duration.millisecondsPerDay,
          ]),
          blockSize: 16 * 1024 * 1024,
          length: null,
        );
        if (finished) {
          await handle.close();
          return null;
        }
        disk = handle;
        return await handle.read(index);
      } on IOException {
        return null;
      } on StateError {
        // Cache cleanup may have closed the lease while we were opening it.
        return null;
      }
    }

    final probe = lookup();
    // A website already had the navigation interval to scan its cache. If
    // acquiring the lease is still blocked, race the first read sooner.
    const grace = Duration(milliseconds: 180);
    const openingGrace = Duration(milliseconds: 48);
    var slow = false;
    try {
      Uint8List? miss() {
        slow = true;
        return null;
      }

      final hit = await token.wait(
        session != null
            ? probe.timeout(grace, onTimeout: miss)
            : probe.timeout(
                openingGrace,
                onTimeout: () => disk == null
                    ? miss()
                    : probe.timeout(grace - openingGrace, onTimeout: miss),
              ),
      );
      token.throwIfCancelled();
      if (hit != null) return hit;
      if (!slow) {
        final bytes = await _downloadImage(url, headers, token);
        token.throwIfCancelled();
        disk?.write(index, bytes);
        return bytes;
      }

      // An indexed hit can still win after the request has started. Stop
      // the losing HTTP request without cancelling unrelated page consumers.
      final request = CancellationController();
      final cancel = token.onCancel(request.cancel);
      try {
        final remote = _downloadImage(url, headers, request.token);
        final result = await token.wait(
          Future.any<Uint8List>([
            remote,
            request.token
                .wait(probe)
                .then<Uint8List>((value) async => value ?? await remote),
          ]),
        );
        token.throwIfCancelled();
        if (disk case final session? when session.missBlocks > 0) {
          session.write(index, result);
        }
        return result;
      } on ComicPageUnavailable {
        // A temporary loss of connectivity should still allow a slow hit.
        final cached = await token.wait(
          probe.timeout(const Duration(seconds: 2), onTimeout: () => null),
        );
        if (cached != null) return cached;
        rethrow;
      } finally {
        cancel();
        request.cancel();
      }
    } finally {
      finished = true;
      if (disk case final session?) unawaited(session.close());
    }
  }

  // Retry only the original GET, inside the shared page read. Never replay
  // chapter discovery, a script invocation, or an entire offline download.
  Future<WebComicResponse> _readOriginal(
    String url,
    Map headers,
    CancellationToken token,
  ) async {
    final clock = Stopwatch()..start();
    Future<WebComicResponse> attempt(
      CancellationToken cancellation, {
      required bool first,
    }) => _http.read(
      url,
      firstImageAttempt: first,
      headers: headers,
      limit: 16 * 1024 * 1024,
      cancellation: cancellation,
    );

    try {
      final response = await attempt(token, first: true);
      if (!const {408, 500, 502, 503, 504}.contains(response.status) ||
          response.headers.containsKey(HttpHeaders.retryAfterHeader)) {
        return response;
      }
    } on SocketException catch (error) {
      // EPERM, EACCES or WSAEACCES indicate a local permission failure.
      if (const {1, 13, 10013}.contains(error.osError?.errorCode)) rethrow;
    } on HttpException {
      // A connection can close between headers and the last image chunk.
    } on TimeoutException {
      // A stalled request may still have time left in the page budget.
    }

    token.throwIfCancelled();
    const delay = Duration(milliseconds: 220);
    if (clock.elapsed + delay >= WebComicHttp.requestTimeout) {
      throw TimeoutException(tr('网站响应超时。'));
    }
    // Give new foreground requests and a delayed disk hit the first chance.
    final ready = Completer<void>();
    final timer = Timer(delay, ready.complete);
    try {
      await token.wait(ready.future);
    } finally {
      timer.cancel();
    }
    token.throwIfCancelled();
    final remaining = WebComicHttp.requestTimeout - clock.elapsed;
    if (remaining <= Duration.zero) throw TimeoutException(tr('网站响应超时。'));
    final retry = CancellationController();
    final unsubscribe = token.onCancel(retry.cancel);
    try {
      return await attempt(retry.token, first: false).timeout(
        remaining,
        onTimeout: () {
          retry.cancel();
          throw TimeoutException(tr('网站响应超时。'));
        },
      );
    } finally {
      unsubscribe();
    }
  }

  Future<Uint8List> _downloadImage(
    String url,
    Map headers,
    CancellationToken token,
  ) async {
    final WebComicResponse result;
    try {
      result = await _readOriginal(url, headers, token);
    } on TimeoutException {
      throw ComicPageUnavailable(tr('网站图片加载超时，请重试。'));
    } on IOException {
      throw ComicPageUnavailable(tr('未能连接图片服务器，请检查网络后重试。'));
    } on FormatException {
      throw ComicPageUnavailable(tr('网站图片地址或响应超出阅读器支持的范围。'));
    }
    if (result.status != 200) {
      throw ComicPageUnavailable(
        trf('网站未返回本页图片（HTTP {status}）。', {'status': result.status}),
      );
    }
    token.throwIfCancelled();
    final bytes = result.bytes;
    if (bytes.length >= 12 &&
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) == 'WEBP') {
      final header = WebPDecoder().startDecode(bytes);
      if (header == null ||
          header.hasAnimation ||
          header.width < 1 ||
          header.height < 1 ||
          header.width * header.height > 40000000) {
        throw ComicPageUnavailable(tr('网站 WebP 图片无效或超出阅读上限。'));
      }
    } else {
      try {
        inspectCatalogImage(bytes);
      } on CatalogException {
        throw ComicPageUnavailable(tr('网站返回的内容无法作为漫画图片显示。'));
      }
    }
    return bytes;
  }

  Uint8List _rememberPage(int index, Uint8List bytes) {
    _recentPages.remove(index);
    if (_recentPages.length >= 12) _recentPages.remove(_recentPages.keys.first);
    _recentPages[index] = WeakReference(bytes);
    return bytes;
  }

  @override
  void stopPendingReads() {
    if (_closed) return;
    _closed = true;
    for (final read in _pending.values) {
      read.cancel();
    }
    _pending.clear();
    _recentPages.clear();
  }

  @override
  void close() {
    stopPendingReads();
    _ownHttp?.close();
  }
}
