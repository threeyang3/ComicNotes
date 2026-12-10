import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'catalog_exception.dart';
import 'catalog_http_client.dart';

SourceException get _rangeUnsupported => SourceException(
  kind: SourceErrorKind.rangeUnsupported,
  message: tr('此服务未提供可核验的分段读取，请明确下载完整文件后阅读。'),
  retryable: false,
);
SourceException get _changed => SourceException(
  kind: SourceErrorKind.integrity,
  message: tr('远端文件版本或长度已变化，已停止读取并保留原进度与笔记。'),
  retryable: false,
);
SourceException get _badFile => SourceException(
  kind: SourceErrorKind.protocol,
  message: tr('来源没有返回有效的漫画文件。'),
  retryable: false,
);

/// A strict, versioned HTTP range handle. It never consumes a 200 fallback.
/// Wrap with the app's CachedRandomAccessDataSource for shared cache budgets.
final class CatalogFileDataSource
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  CatalogFileDataSource._({
    required this.http,
    required this.uri,
    required this.identifier,
    required int length,
    required String etag,
    required this.ownsHttpClient,
    this.onClose,
    CancellationToken? ownerCancellation,
  }) : _length = length,
       _etag = etag {
    _stopOnOwner = ownerCancellation?.onCancel(_lifetime.cancel);
  }

  /// [identity] must include source instance/account and stable resource ID,
  /// never a token-bearing URL. Opening transfers client ownership on success
  /// when [ownsHttpClient] is true; a failed open also disposes that client.
  static Future<CatalogFileDataSource> open(
    CatalogHttpClient http,
    Uri uri, {
    required String identity,
    bool ownsHttpClient = true,
    CancellationToken? cancellation,
    CancellationToken? ownerCancellation,
    void Function()? onClose,
  }) async {
    if (identity.isEmpty) throw ArgumentError.value(identity, 'identity');
    final operation = CancellationController();
    final stopOwner = ownerCancellation?.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    try {
      String? etag;
      int? length;
      final response = await http.get(
        uri,
        maxBytes: 1,
        expectedStatus: 206,
        headers: const {'Range': 'bytes=0-0', 'Accept-Encoding': 'identity'},
        cancellation: operation.token,
        validateHeaders: (headers) {
          _validateEncoding(headers);
          _validateFileType(headers);
          final range = _range(headers['content-range']);
          if (range == null || range.first != 0 || range.last != 0) {
            throw _rangeUnsupported;
          }
          final revision = _strongEtag(headers['etag']);
          if (revision == null) throw _rangeUnsupported;
          final declared = _contentLength(headers);
          if (declared != null && declared != 1) throw _rangeUnsupported;
          etag = revision;
          length = range.total;
        },
      );
      operation.token.throwIfCancelled();
      if (response.body.length != 1 || length == null || etag == null) {
        throw _rangeUnsupported;
      }
      return CatalogFileDataSource._(
        http: http,
        uri: uri,
        identifier: identity,
        length: length!,
        etag: etag!,
        ownsHttpClient: ownsHttpClient,
        ownerCancellation: ownerCancellation,
        onClose: onClose,
      );
    } catch (error) {
      if (ownsHttpClient) http.dispose();
      onClose?.call();
      throw _asSourceException(error, rangeRequest: true);
    } finally {
      stopOwner?.call();
      stopCaller?.call();
    }
  }

  final CatalogHttpClient http;
  final Uri uri;
  @override
  final String identifier;
  final bool ownsHttpClient;
  final void Function()? onClose;
  final int _length;
  final String _etag;
  final _lifetime = CancellationController();
  void Function()? _stopOnOwner;
  bool _closed = false;

  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async {
    _check();
    return _length;
  }

  @override
  Future<String?> contentRevision() async {
    _check();
    return _etag;
  }

  @override
  Future<String?> initialContentRevision() => contentRevision();

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    _check();
    cancellation?.throwIfCancelled();
    if (offset < 0 || offset > _length || maxLength < 0) {
      throw RangeError('Invalid online file range');
    }
    if (maxLength == 0 || offset == _length) return Uint8List(0);
    // Random-access consumers support short reads. Bound each transfer and
    // allocation even if an archive accidentally asks for the entire file.
    final count = math.min(
      math.min(maxLength, _length - offset),
      4 * 1024 * 1024,
    );
    final last = offset + count - 1;
    final operation = CancellationController();
    final stopOwner = _lifetime.token.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    try {
      final response = await http.get(
        uri,
        maxBytes: count,
        expectedStatus: 206,
        headers: {
          'Range': 'bytes=$offset-$last',
          'If-Match': _etag,
          'Accept-Encoding': 'identity',
        },
        cancellation: operation.token,
        validateHeaders: (headers) {
          _validateEncoding(headers);
          _validateFileType(headers);
          final range = _range(headers['content-range']);
          if (range == null ||
              range.first != offset ||
              range.last != last ||
              range.total != _length ||
              _strongEtag(headers['etag']) != _etag) {
            throw _changed;
          }
          final declared = _contentLength(headers);
          if (declared != null && declared != count) throw _changed;
        },
      );
      _check();
      cancellation?.throwIfCancelled();
      if (response.body.length != count) throw _changed;
      return response.body;
    } catch (error) {
      throw _asSourceException(error, rangeRequest: true);
    } finally {
      stopOwner();
      stopCaller?.call();
    }
  }

  void _check() {
    _lifetime.token.throwIfCancelled();
    if (_closed) throw StateError('Online file is closed');
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _stopOnOwner?.call();
    _stopOnOwner = null;
    _lifetime.cancel();
    if (ownsHttpClient) http.dispose();
    onClose?.call();
  }
}

/// Access material resolved from a stable opaque locator at request time.
final class CatalogFileResource {
  const CatalogFileResource({
    required this.uri,
    required this.name,
    this.mediaType,
  });
  final Uri uri;
  final String name;
  final String? mediaType;
}

/// File-only adapter for the existing range reader and explicit download queue.
/// Catalog navigation and publication search deliberately remain elsewhere.
final class CatalogFileStorageSource
    implements StorageSource, DownloadStorageSource, SessionBoundSource {
  CatalogFileStorageSource({
    required this.id,
    required this.displayName,
    required this.createClient,
    required this.resolve,
    this.resolveCancellable,
    SourceSession? session,
    this.maxDownloadBytes = 4 * 1024 * 1024 * 1024,
  }) : session = session ?? SourceSession() {
    if (maxDownloadBytes < 1) throw ArgumentError.value(maxDownloadBytes);
    this.session.cancellation.onCancel(() {
      for (final client in _clients.toList()) client.dispose();
      _clients.clear();
      _metadata.clear();
    });
  }

  @override
  final SourceId id;
  @override
  final String displayName;
  @override
  final SourceSession session;
  final CatalogHttpClient Function() createClient;
  final FutureOr<CatalogFileResource> Function(SourceLocator) resolve;

  /// Allows the application to stop a refresh when its last consumer leaves.
  /// Legacy resolvers still return promptly to cancelled callers via [_resolve].
  final FutureOr<CatalogFileResource> Function(
    SourceLocator,
    CancellationToken,
  )?
  resolveCancellable;
  final int maxDownloadBytes;
  final Set<CatalogHttpClient> _clients = {};
  final LinkedHashMap<SourceLocator, SourceStat> _metadata = LinkedHashMap();

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(stat: true, randomAccess: true, download: true);

  CatalogHttpClient _client() {
    session.check();
    final client = createClient();
    _clients.add(client);
    return client;
  }

  void _release(CatalogHttpClient client) {
    _clients.remove(client);
    client.dispose();
  }

  Future<CatalogFileResource> _resolve(
    SourceLocator locator,
    CancellationToken cancellation,
  ) {
    cancellation.throwIfCancelled();
    return cancellation.wait(
      Future.sync(
        () =>
            resolveCancellable?.call(locator, cancellation) ?? resolve(locator),
      ),
    );
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    throw SourceException(
      kind: SourceErrorKind.protocol,
      message: tr('请从在线书库浏览目录。'),
      retryable: false,
    );
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    final operation = CancellationController();
    final stopSession = session.cancellation.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    CatalogHttpClient? client;
    try {
      final resource = await _resolve(locator, operation.token);
      operation.token.throwIfCancelled();
      client = _client();
      final response = await client.head(
        resource.uri,
        headers: const {'Accept-Encoding': 'identity'},
        cancellation: operation.token,
        validateHeaders: (headers) {
          _validateEncoding(headers);
          _validateFileType(headers);
        },
      );
      operation.token.throwIfCancelled();
      session.check();
      final result = SourceStat(
        locator: locator,
        kind: SourceEntryKind.file,
        name: resource.name,
        size: _contentLength(response.headers),
        revision: _strongEtag(response.header('etag')),
      );
      _metadata.remove(locator);
      _metadata[locator] = result;
      while (_metadata.length > 32) _metadata.remove(_metadata.keys.first);
      return result;
    } catch (error) {
      _metadata.remove(locator);
      throw _asSourceException(error);
    } finally {
      stopSession();
      stopCaller?.call();
      if (client != null) _release(client);
    }
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    cancellation?.throwIfCancelled();
    final operation = CancellationController();
    final stopSession = session.cancellation.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    try {
      final resource = await _resolve(locator, operation.token);
      operation.token.throwIfCancelled();
      final client = _client();
      return await CatalogFileDataSource.open(
        client,
        resource.uri,
        identity: 'opds-file:${id.value}:${locator.value}',
        cancellation: operation.token,
        ownerCancellation: session.cancellation,
        onClose: () => _clients.remove(client),
      );
    } finally {
      stopSession();
      stopCaller?.call();
    }
  }

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    session.check();
    final operation = CancellationController();
    final stopSession = session.cancellation.onCancel(operation.cancel);
    final stopCaller = cancellation?.onCancel(operation.cancel);
    CatalogHttpClient? client;
    try {
      final before =
          _metadata[locator] ??
          await stat(locator, cancellation: operation.token);
      final size = before.size;
      if (size == null || size <= 0) {
        throw SourceException(
          kind: SourceErrorKind.protocol,
          message: tr('服务器未提供完整文件长度，暂不能安全离线下载。'),
          retryable: false,
        );
      }
      if (size > maxDownloadBytes) {
        throw SourceException(
          kind: SourceErrorKind.protocol,
          message: tr('此文件超过本次离线下载大小上限。'),
          retryable: false,
        );
      }
      final resource = await _resolve(locator, operation.token);
      operation.token.throwIfCancelled();
      client = _client();
      final chunks = client.streamDownload(
        resource.uri,
        maxBytes: maxDownloadBytes,
        expectedLength: size,
        headers: {if (before.revision != null) 'If-Match': before.revision!},
        cancellation: operation.token,
        validateHeaders: (headers) {
          _validateFileType(headers);
          final length = _contentLength(headers);
          if (length != null && length != size) throw _changed;
          if (before.revision != null &&
              _strongEtag(headers['etag']) != before.revision)
            throw _changed;
        },
      );
      // Validate the signature before forwarding any bytes to the queue. The
      // queue later verifies the complete archive/PDF and atomically publishes.
      final prefix = BytesBuilder(copy: false);
      var verified = false;
      await for (final chunk in chunks) {
        operation.token.throwIfCancelled();
        session.check();
        if (!verified) {
          prefix.add(chunk);
          if (prefix.length < 5) continue;
          final bytes = prefix.takeBytes();
          _validateFileSignature(bytes, resource.mediaType);
          verified = true;
          yield bytes;
        } else {
          yield chunk;
        }
      }
      if (!verified) throw _badFile;
    } catch (error) {
      _metadata.remove(locator);
      throw _asSourceException(error);
    } finally {
      stopSession();
      stopCaller?.call();
      if (client != null) _release(client);
    }
  }

  void dispose() => session.revoke();
}

({int first, int last, int total})? _range(String? value) {
  if (value == null) return null;
  final match = RegExp(
    r'^bytes ([0-9]+)-([0-9]+)/([0-9]+)$',
    caseSensitive: false,
  ).firstMatch(value.trim());
  if (match == null) return null;
  final first = int.tryParse(match[1]!);
  final last = int.tryParse(match[2]!);
  final total = int.tryParse(match[3]!);
  if (first == null ||
      last == null ||
      total == null ||
      first < 0 ||
      last < first ||
      total <= last)
    return null;
  return (first: first, last: last, total: total);
}

String? _strongEtag(String? value) {
  if (value == null) return null;
  final etag = value.trim();
  return RegExp(r'^"[\x21\x23-\x7e\x80-\xff]*"$').hasMatch(etag) &&
          etag.length <= 1024
      ? etag
      : null;
}

int? _contentLength(Map<String, String> headers) {
  final value = headers['content-length'];
  if (value == null) return null;
  if (!RegExp(r'^[0-9]+$').hasMatch(value)) throw _badFile;
  final length = int.tryParse(value);
  if (length == null || length < 0) throw _badFile;
  return length;
}

void _validateEncoding(Map<String, String> headers) {
  final encoding = headers['content-encoding']?.trim().toLowerCase();
  if (encoding != null && encoding != 'identity') throw _rangeUnsupported;
}

void _validateFileType(Map<String, String> headers) {
  final mime = (headers['content-type'] ?? '')
      .split(';')
      .first
      .trim()
      .toLowerCase();
  if (mime.startsWith('text/') ||
      mime.contains('html') ||
      mime.contains('json') ||
      mime.contains('xml') ||
      mime.startsWith('image/'))
    throw _badFile;
}

void _validateFileSignature(Uint8List bytes, String? declaredType) {
  final zip =
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4b &&
      ((bytes[2] == 3 && bytes[3] == 4) || (bytes[2] == 5 && bytes[3] == 6));
  final pdf =
      bytes.length >= 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2d;
  final mime = (declaredType ?? '').split(';').first.trim().toLowerCase();
  final requiresZip = const {
    'application/zip',
    'application/x-cbz',
    'application/vnd.comicbook+zip',
    'application/epub+zip',
  }.contains(mime);
  if ((!zip && !pdf) ||
      (mime == 'application/pdf' && !pdf) ||
      (requiresZip && !zip))
    throw _badFile;
}

Object _asSourceException(Object error, {bool rangeRequest = false}) {
  if (error is! CatalogException) return error;
  if (rangeRequest && error.statusCode == 200) return _rangeUnsupported;
  if (error.statusCode == 412 || error.statusCode == 416) return _changed;
  return SourceException(
    kind: switch (error.kind) {
      CatalogErrorKind.unauthorized => SourceErrorKind.unauthorized,
      CatalogErrorKind.forbidden => SourceErrorKind.forbidden,
      CatalogErrorKind.notFound => SourceErrorKind.notFound,
      CatalogErrorKind.timeout => SourceErrorKind.timeout,
      CatalogErrorKind.cancelled => SourceErrorKind.cancelled,
      CatalogErrorKind.offline => SourceErrorKind.offline,
      CatalogErrorKind.rateLimited ||
      CatalogErrorKind.unavailable => SourceErrorKind.unavailable,
      _ => SourceErrorKind.protocol,
    },
    message: error.message,
    retryable: const {
      CatalogErrorKind.timeout,
      CatalogErrorKind.offline,
      CatalogErrorKind.rateLimited,
      CatalogErrorKind.unavailable,
    }.contains(error.kind),
  );
}
