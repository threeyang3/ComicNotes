import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' show WebPDecoder;

import 'shared_web_read.dart';
import 'venera_session.dart';
import 'web_comic_http.dart';

class WebComicDocument extends ComicDocument
    implements CancellableComicPageReads {
  WebComicDocument(VeneraSession session, this.comic, this.episode, this.images)
    : pagination = null,
      _pageCount = images.length,
      _resolve = null,
      session = session,
      id = DocumentId(
        'web-${_digest([session.metadata['key'], comic, episode])}',
      ),
      fingerprint = _pageVersion(images);

  static Future<WebComicDocument> openSourceChapter(
    VeneraSession session,
    String comic,
    String? episode, {
    CancellationToken? token,
  }) async {
    token?.throwIfCancelled();
    final pending = session.call('chapter', [comic, episode]);
    final images = (await (token?.wait(pending) ?? pending)) as List;
    token?.throwIfCancelled();
    return WebComicDocument(session, comic, episode, images.cast<String>());
  }

  WebComicDocument.website(
    String source,
    this.comic,
    this.episode,
    this.images, {
    this.pagination,
    int? publishedCount,
    Future<String> Function(int, CancellationToken?)? resolve,
  }) : session = null,
       _resolve = resolve,
       _pageCount = publishedCount ?? images.length,
       id = DocumentId('web-${_digest([source, comic, episode])}'),
       fingerprint = publishedCount == null
           ? _pageVersion(images)
           : _digest([
               publishedCount,
               _pageVersion([images.first]),
             ]);

  final ({Uri url, Uri? previous, Uri? next})? pagination;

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
    Future<List<List<String>>> follow(
      Uri? link, {
      required bool backwards,
    }) async {
      final groups = <List<String>>[];
      while (link != null) {
        token.throwIfCancelled();
        if (!seen.add(link)) throw const FormatException('网站章节分页链接重复。');
        final other = await load(link, token);
        try {
          if (other.comic != comic) throw const FormatException('网站返回了其他作品。');
          groups.add(other.images);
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
    return WebComicDocument.website(source, comic, episode, [
      for (final group in before.reversed) ...group,
      ...images,
      for (final group in after) ...group,
    ]);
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
  final VeneraSession? session;
  final String comic;
  final String? episode;
  final List<String> images;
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
    if (_closed) throw StateError('阅读已结束。');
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
      if (_closed) throw StateError('阅读已结束。');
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
    if (_closed) throw StateError('阅读已结束。');
    token.throwIfCancelled();
    Map headers = const {};
    if (session case final source?) {
      final config =
          await token.wait(source.call('image', [url, comic, episode])) as Map;
      url = config['url'] as String;
      headers = config['headers'] as Map;
      if (_closed) throw StateError('阅读已结束。');
      token.throwIfCancelled();
    }
    final result = await _http.read(
      url,
      headers: headers,
      limit: 16 * 1024 * 1024,
      cancellation: token,
    );
    if (result.status != 200) {
      throw ComicDocumentException('网站未返回本页图片（HTTP ${result.status}）。');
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
        throw const ComicDocumentException('WebP 图片超出阅读上限。');
      }
    } else {
      inspectCatalogImage(bytes);
    }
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
