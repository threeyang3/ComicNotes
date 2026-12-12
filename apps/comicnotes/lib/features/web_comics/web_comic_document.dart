import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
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
    implements CancellableComicPageReads, ComicPresentation {
  WebComicDocument(
    WebSourceSession session,
    this.comic,
    this.episode,
    this.images, {
    this.rightToLeft = false,
    this.pageCache,
  }) : source = session.metadata['key'],
       chapterUrl = null,
       _parts = null,
       pagination = null,
       _pageCount = images.length,
       _resolve = null,
       session = session,
       id = DocumentId(
         'web-${_digest([session.metadata['key'], comic, episode])}',
       ),
       fingerprint = _pageVersion(images);

  static Future<WebComicDocument> openSourceChapter(
    WebSourceSession session,
    String comic,
    String? episode, {
    CancellationToken? token,
    bool rightToLeft = false,
    PersistentRangeCache? pageCache,
  }) async {
    token?.throwIfCancelled();
    final pending = session.call('chapter', [comic, episode]);
    final images = (await (token?.wait(pending) ?? pending)) as List;
    token?.throwIfCancelled();
    return WebComicDocument(
      session,
      comic,
      episode,
      images.cast<String>(),
      rightToLeft: rightToLeft,
      pageCache: pageCache,
    );
  }

  WebComicDocument.website(
    this.source,
    this.comic,
    this.episode,
    this.images, {
    this.pagination,
    this.chapterUrl,
    List<WebPageOrigin>? parts,
    this.rightToLeft = false,
    this.pageCache,
    int? publishedCount,
    Future<String> Function(int, CancellationToken?)? resolve,
  }) : _parts = parts,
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
  final _http = WebComicHttp();
  // Reuse originals still held by the reader when downloading the open
  // chapter. Weak entries do not extend the lifetime of a page's bytes.
  final _recentPages = <int, WeakReference<Uint8List>>{};
  final _pending = <int, SharedWebRead<Uint8List>>{};
  bool _closed = false;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  late final pages = List.generate(
    _pageCount,
    (i) => ComicPage(
      id: PageId('${id.value}-$fingerprint-$i'),
      index: i,
      size: 0,
      locator: SourcePageLocator.remote(
        resourceId: id.value,
        contentVersion: fingerprint,
        pageIndex: i,
      ),
    ),
    growable: false,
  );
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
    final disk = await pageCache?.open(
      identity: id.value,
      revision: _digest([
        url,
        headers,
        DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay,
      ]),
      blockSize: 16 * 1024 * 1024,
      length: null,
    );
    try {
      token.throwIfCancelled();
      final hit = await disk?.read(index);
      token.throwIfCancelled();
      final bytes = hit ?? await _downloadImage(url, headers, token);
      token.throwIfCancelled();
      if (hit == null) disk?.write(index, bytes);
      return _rememberPage(index, bytes);
    } finally {
      if (disk != null) unawaited(disk.close());
    }
  }

  Future<Uint8List> _downloadImage(
    String url,
    Map headers,
    CancellationToken token,
  ) async {
    final ({Uint8List bytes, int status, Map<String, String> headers}) result;
    try {
      result = await _http.read(
        url,
        headers: headers,
        limit: 16 * 1024 * 1024,
        cancellation: token,
      );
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
  void close() {
    if (_closed) return;
    _closed = true;
    for (final read in _pending.values) {
      read.cancel();
    }
    _pending.clear();
    _recentPages.clear();
    _http.close();
  }
}
