import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import 'catalog_exception.dart';
import 'catalog_http_client.dart';
import 'catalog_models.dart';

/// A changed page count or saved mapping requires an explicit new observation.
/// No progress or note is silently clamped or rebound to another image.
final class CatalogContentChangedException extends ComicDocumentException {
  const CatalogContentChangedException()
    : super('在线漫画的页面版本已变化，请核对后重新建立阅读版本。原进度和笔记已保留。');

  @override
  String get message => tr(super.message);
}

/// Header-only image inspection. No pixel buffer is allocated here.
final class CatalogImageInfo {
  const CatalogImageInfo({
    required this.width,
    required this.height,
    required this.mediaType,
    this.requestedMaxWidth,
  });

  final int width, height;
  final String mediaType;
  final int? requestedMaxWidth;

  /// PSE describes a delivered image, not proof of an original scan.
  bool get originalResolutionGuaranteed => false;
}

/// A reader adapter for OPDS-PSE, initialized without fetching any page.
///
/// [contentVersion] is a durable, locally assigned observation ID. It must not
/// be an Atom update date, a download URL, or a claimed whole-file hash. Within
/// this observation, rendition size changes do not create different PageIds.
final class RemotePagesDocument extends ComicDocument
    implements CancellableComicPageReads, ComicReadShutdown {
  RemotePagesDocument._({
    required this.id,
    required this.resourceId,
    required this.contentVersion,
    required this.stream,
    required this.http,
    required this.pages,
    required this.documentPages,
    required this.maxWidth,
    required this.maxPageBytes,
    required this.maxCachedBytes,
    required this.ownsHttpClient,
    required this.fingerprint,
    CancellationToken? ownerCancellation,
  }) {
    _removeOwner = ownerCancellation?.onCancel(() => unawaited(close()));
  }

  static RemotePagesDocument open({
    required DocumentId id,
    required String resourceId,
    required String contentVersion,
    required CatalogPseLink stream,
    required CatalogHttpClient http,
    List<DocumentPage> pageMap = const [],
    int? expectedPageCount,
    int maxWidth = 2048,
    int maxPageBytes = 16 * 1024 * 1024,
    int maxCachedBytes = 8 * 1024 * 1024,
    bool ownsHttpClient = true,
    CancellationToken? ownerCancellation,
  }) {
    try {
      if (resourceId.isEmpty ||
          contentVersion.isEmpty ||
          maxWidth < 1 ||
          maxWidth > 8192 ||
          maxPageBytes < 1 ||
          maxPageBytes > 32 * 1024 * 1024 ||
          maxCachedBytes < 0 ||
          maxCachedBytes > 32 * 1024 * 1024) {
        throw ArgumentError('Invalid online page identity or resource budget');
      }
      if (stream.count < 1 || stream.count > 20000) {
        throw CatalogException(
          kind: CatalogErrorKind.unsupported,
          message: tr('按页漫画的页面数量超出本机阅读上限。'),
        );
      }
      final mime = stream.mediaType.split(';').first.trim().toLowerCase();
      if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
        throw CatalogException(
          kind: CatalogErrorKind.unsupported,
          message: tr('当前按页图片格式不受支持。'),
        );
      }
      if ((expectedPageCount != null && expectedPageCount != stream.count) ||
          (pageMap.isNotEmpty && pageMap.length != stream.count)) {
        throw CatalogContentChangedException();
      }
      final savedIds = <PageId>{};
      for (var i = 0; i < pageMap.length; i++) {
        final page = pageMap[i];
        final locator = page.locator;
        if (page.pageIndex != i ||
            !savedIds.add(page.id) ||
            locator.kind != SourcePageLocatorKind.remoteImage ||
            locator.remoteResourceId != resourceId ||
            locator.remoteContentVersion != contentVersion ||
            locator.remotePageIndex != i) {
          throw CatalogContentChangedException();
        }
      }
    } catch (_) {
      if (ownsHttpClient) http.dispose();
      rethrow;
    }
    final pages = <ComicPage>[];
    final stored = <DocumentPage>[];
    for (var i = 0; i < stream.count; i++) {
      final pageId = pageMap.isEmpty
          ? PageId(
              'opds-page-v1-${sha256.convert(utf8.encode(jsonEncode([id.value, resourceId, contentVersion, i])))}',
            )
          : pageMap[i].id;
      final name = 'page-${i + 1}';
      final locator = SourcePageLocator.remote(
        resourceId: resourceId,
        contentVersion: contentVersion,
        pageIndex: i,
        renditionMaxWidth: stream.hasWidthParameter ? maxWidth : null,
      );
      pages.add(
        ComicPage(
          id: pageId,
          index: i,
          locator: locator,
          sourceName: name,
          size: 0,
        ),
      );
      stored.add(
        DocumentPage(
          id: pageId,
          pageIndex: i,
          sourceName: name,
          locator: locator,
        ),
      );
    }
    return RemotePagesDocument._(
      id: id,
      resourceId: resourceId,
      contentVersion: contentVersion,
      stream: stream,
      http: http,
      pages: List.unmodifiable(pages),
      documentPages: List.unmodifiable(stored),
      maxWidth: maxWidth,
      maxPageBytes: maxPageBytes,
      maxCachedBytes: maxCachedBytes,
      ownsHttpClient: ownsHttpClient,
      ownerCancellation: ownerCancellation,
      fingerprint:
          'opds-observation-v1:${sha256.convert(utf8.encode(jsonEncode([resourceId, contentVersion])))}',
    );
  }

  @override
  final DocumentId id;
  final String resourceId, contentVersion;
  final CatalogPseLink stream;
  final CatalogHttpClient http;
  final int maxWidth, maxPageBytes, maxCachedBytes;
  final bool ownsHttpClient;
  @override
  final String fingerprint;
  @override
  final List<ComicPage> pages;
  @override
  final List<DocumentPage> documentPages;

  final _lifetime = CancellationController();
  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap();
  late final _requests = InFlightSourceRequests<int, Uint8List>(_schedule);
  final _transfers = <CancellationController, Future<Uint8List>>{};
  final Map<int, CatalogImageInfo> _imageInfo = {};
  final Queue<Completer<bool>> _waiting = Queue();
  void Function()? _removeOwner;
  Future<void>? _closing;
  int _active = 0, _cacheBytes = 0;

  int get sourceReadRequests => _sourceReadRequests;
  int get sourceReadBytes => _sourceReadBytes;
  int get cacheHits => _cacheHits;
  int get cachedBytes => _cacheBytes;
  int _sourceReadRequests = 0, _sourceReadBytes = 0, _cacheHits = 0;

  CatalogImageInfo? imageInfoAt(int index) => _imageInfo[index];

  @override
  Future<Uint8List> readPage(int index) => readPageCancellable(index);

  @override
  CancellableComicPageRead get cancellablePageRead =>
      (index, cancellation) =>
          readPageCancellable(index, cancellation: cancellation);

  /// The last consumer to leave cancels both queued and active transfers.
  Future<Uint8List> readPageCancellable(
    int index, {
    CancellationToken? cancellation,
  }) async {
    _lifetime.token.throwIfCancelled();
    cancellation?.throwIfCancelled();
    RangeError.checkValidIndex(index, pages);
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      _cacheHits++;
      return cached;
    }
    final result = await _requests.run(index, cancellation ?? _lifetime.token);
    _lifetime.token.throwIfCancelled();
    cancellation?.throwIfCancelled();
    return result;
  }

  Future<Uint8List> _schedule(int index, CancellationToken lastWaiter) async {
    if (_active + _waiting.length >= 8) {
      throw SourceException(
        kind: SourceErrorKind.unavailable,
        message: tr('在线页面请求较多，请稍后重试。'),
        retryable: true,
      );
    }
    // A replacement read can start before the cancelled one has drained.
    // Track each transfer independently so close still waits for both.
    final transfer = CancellationController();
    final unregister = lastWaiter.onCancel(transfer.cancel);
    final task = _load(index, transfer.token);
    _transfers[transfer] = task;
    try {
      return await task;
    } finally {
      unregister();
      _transfers.remove(transfer);
    }
  }

  Future<Uint8List> _load(int index, CancellationToken cancellation) async {
    final acquired = await _acquire(cancellation);
    try {
      cancellation.throwIfCancelled();
      _sourceReadRequests++;
      final response = await http.get(
        stream.pageUri(index, maxWidth: maxWidth),
        maxBytes: maxPageBytes,
        cancellation: cancellation,
        headers: {'accept': stream.mediaType},
        validateHeaders: (headers) {
          final mime = _mime(headers['content-type']);
          if (!const {'image/jpeg', 'image/png', 'image/gif'}.contains(mime)) {
            throw CatalogException(
              kind: CatalogErrorKind.invalidResponse,
              message: tr('服务器未返回受支持的漫画图片。'),
            );
          }
        },
      );
      cancellation.throwIfCancelled();
      final bytes = response.body;
      _sourceReadBytes += bytes.length;
      final info = inspectCatalogImage(
        bytes,
        mediaType: response.header('content-type'),
        requestedMaxWidth: stream.hasWidthParameter ? maxWidth : null,
      );
      _imageInfo[index] = info;
      if (bytes.length <= maxCachedBytes) {
        while (_cacheBytes + bytes.length > maxCachedBytes &&
            _cache.isNotEmpty) {
          _cacheBytes -= _cache.remove(_cache.keys.first)!.length;
        }
        _cache[index] = bytes;
        _cacheBytes += bytes.length;
      }
      return bytes;
    } finally {
      if (acquired) _release();
    }
  }

  Future<bool> _acquire(CancellationToken cancellation) async {
    if (_active < 2) {
      _active++;
      return true;
    }
    final ready = Completer<bool>();
    _waiting.add(ready);
    final unregister = cancellation.onCancel(() {
      // Free queue capacity immediately. If a slot was already handed to us,
      // _load must release it even when cancelled before its next microtask.
      if (_waiting.remove(ready)) ready.complete(false);
    });
    try {
      return await ready.future;
    } finally {
      unregister();
    }
  }

  void _release() {
    if (!_lifetime.token.isCancelled && _waiting.isNotEmpty) {
      // Transfer the occupied slot without letting a new arrival overtake it.
      _waiting.removeFirst().complete(true);
    } else {
      _active--;
    }
  }

  @override
  void stopPendingReads() {
    _lifetime.cancel();
    for (final transfer in _transfers.keys) {
      transfer.cancel();
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _removeOwner?.call();
    _removeOwner = null;
    stopPendingReads();
    if (ownsHttpClient) http.dispose();
    _cache.clear();
    _cacheBytes = 0;
    _imageInfo.clear();
    await Future.wait([
      for (final future in _transfers.values)
        future.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    ]);
  }
}

String _mime(String? value) =>
    (value ?? '').split(';').first.trim().toLowerCase();

/// Validate format, dimensions and frame budget without decoding pixels or
/// compressed metadata. The same 40-million-pixel ceiling protects note export.
CatalogImageInfo inspectCatalogImage(
  Uint8List bytes, {
  String? mediaType,
  int? requestedMaxWidth,
  int maxPixels = 40000000,
}) {
  Never invalid() => throw CatalogException(
    kind: CatalogErrorKind.invalidResponse,
    message: tr('页面图片无效、为动态图，或超过四千万像素的安全上限。'),
  );
  if (bytes.length < 10 || bytes.length > 32 * 1024 * 1024) invalid();
  var width = 0, height = 0;
  String? mime;
  int be16(int p) => (bytes[p] << 8) | bytes[p + 1];
  int be32(int p) =>
      (bytes[p] << 24) |
      (bytes[p + 1] << 16) |
      (bytes[p + 2] << 8) |
      bytes[p + 3];
  int le16(int p) => bytes[p] | (bytes[p + 1] << 8);
  bool prefix(List<int> value) {
    if (bytes.length < value.length) return false;
    for (var i = 0; i < value.length; i++) {
      if (bytes[i] != value[i]) return false;
    }
    return true;
  }

  if (prefix(const [137, 80, 78, 71, 13, 10, 26, 10])) {
    mime = 'image/png';
    var offset = 8, chunks = 0;
    var hasHeader = false, hasData = false, hasEnd = false;
    while (offset + 12 <= bytes.length && chunks++ < 4096) {
      final length = be32(offset);
      if (length < 0 || length > bytes.length - offset - 12) invalid();
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      if (type == 'IHDR') {
        if (hasHeader || offset != 8 || length != 13) invalid();
        width = be32(offset + 8);
        height = be32(offset + 12);
        hasHeader = true;
      } else if (type == 'acTL') {
        if (length != 8 || be32(offset + 8) > 1) invalid();
      } else if (type == 'IDAT') {
        hasData = true;
      } else if (type == 'IEND') {
        hasEnd = true;
        break;
      }
      offset += length + 12;
    }
    if (!hasHeader || !hasData || !hasEnd) invalid();
  } else if (prefix(const [71, 73, 70, 56, 55, 97]) ||
      prefix(const [71, 73, 70, 56, 57, 97])) {
    if (bytes.length < 14) invalid();
    mime = 'image/gif';
    width = le16(6);
    height = le16(8);
    var offset = 13;
    if (bytes[10] & 0x80 != 0) offset += 3 * (1 << ((bytes[10] & 7) + 1));
    var frames = 0, terminated = false;
    void subBlocks() {
      while (true) {
        if (offset >= bytes.length) invalid();
        final count = bytes[offset++];
        if (count == 0) return;
        if (count > bytes.length - offset) invalid();
        offset += count;
      }
    }

    while (offset < bytes.length) {
      final marker = bytes[offset++];
      if (marker == 0x3b) {
        terminated = true;
        break;
      }
      if (marker == 0x21) {
        if (offset >= bytes.length) invalid();
        offset++;
        subBlocks();
      } else if (marker == 0x2c) {
        if (++frames > 1 || offset + 9 > bytes.length) invalid();
        final frameWidth = le16(offset + 4), frameHeight = le16(offset + 6);
        if (frameWidth < 1 ||
            frameHeight < 1 ||
            frameWidth * frameHeight > maxPixels)
          invalid();
        final packed = bytes[offset + 8];
        offset += 9;
        if (packed & 0x80 != 0) offset += 3 * (1 << ((packed & 7) + 1));
        if (offset >= bytes.length) invalid();
        offset++;
        subBlocks();
      } else {
        invalid();
      }
    }
    if (!terminated || frames != 1) invalid();
  } else if (prefix(const [0xff, 0xd8])) {
    mime = 'image/jpeg';
    var offset = 2, segments = 0;
    while (offset + 4 <= bytes.length && segments++ < 4096) {
      if (bytes[offset++] != 0xff) invalid();
      while (offset < bytes.length && bytes[offset] == 0xff) offset++;
      if (offset >= bytes.length) invalid();
      final marker = bytes[offset++];
      if (marker == 0xd9 || marker == 0xda) break;
      if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
      if (offset + 2 > bytes.length) invalid();
      final length = be16(offset);
      if (length < 2 || length > bytes.length - offset) invalid();
      if (const {
        0xc0,
        0xc1,
        0xc2,
        0xc3,
        0xc5,
        0xc6,
        0xc7,
        0xc9,
        0xca,
        0xcb,
        0xcd,
        0xce,
        0xcf,
      }.contains(marker)) {
        if (length < 8) invalid();
        height = be16(offset + 3);
        width = be16(offset + 5);
        break;
      }
      offset += length;
    }
  }
  final declared = _mime(mediaType);
  if (mime == null ||
      width < 1 ||
      height < 1 ||
      width > 32768 ||
      height > 32768 ||
      width * height > maxPixels ||
      (declared.isNotEmpty && declared != mime))
    invalid();
  return CatalogImageInfo(
    width: width,
    height: height,
    mediaType: mime,
    requestedMaxWidth: requestedMaxWidth,
  );
}
