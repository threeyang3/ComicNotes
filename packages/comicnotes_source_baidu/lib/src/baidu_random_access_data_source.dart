import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_credentials.dart';
import 'baidu_download_link_provider.dart';
import 'baidu_error_mapper.dart';
import 'baidu_http_transport.dart';
import 'baidu_read_budget.dart';

final class BaiduRandomAccessDataSource
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  BaiduRandomAccessDataSource({
    required this.sourceId,
    required this.fsid,
    required this.credentials,
    required this.downloadLinks,
    required this.transport,
  });

  final SourceId sourceId;
  final String fsid;
  final BaiduCredentialProvider credentials;
  final BaiduDownloadLinkProvider downloadLinks;
  final BaiduHttpTransport transport;
  bool _closed = false;
  int? _size;
  String? _revision;
  BaiduDownloadLink? _resolvedForLink;
  Uri? _resolvedCdnUri;
  Future<String?>? _initialRevision;
  bool _initialRevisionPinned = false;

  @override
  String get identifier => 'baidu:${sourceId.value}:file:$fsid';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _ensureOpen();
    final cached = _size;
    if (cached != null) return cached;
    final link = await downloadLinks.link(fsid);
    _revision = link.revision;
    return _size = link.size;
  }

  @override
  Future<String?> contentRevision() async {
    _ensureOpen();
    // PDF opens need a current version, not a link cached by an earlier book.
    await downloadLinks.invalidate(fsid);
    final link = await downloadLinks.link(fsid);
    _ensureOpen();
    if (_initialRevisionPinned &&
        (link.size != _size || link.revision != _revision)) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Remote file changed during reading',
        retryable: false,
      );
    }
    _size = link.size;
    return _revision = link.revision;
  }

  @override
  Future<String?> initialContentRevision() async {
    _ensureOpen();
    final revision = await (_initialRevision ??= () async {
      // A download URL can outlive a prior open. Refresh metadata once before
      // permitting any persistent byte-cache hit, then reuse the new link.
      final value = await contentRevision();
      _ensureOpen();
      _initialRevisionPinned = true;
      return value != null && RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value)
          ? 'md5:${value.toLowerCase()}'
          : null;
    }());
    _ensureOpen();
    return revision;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) => BaiduReadBudget.run(
    () => _readCancellable(offset, maxLength, cancellation: cancellation),
  );

  Future<Uint8List> _readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (offset < 0 || maxLength < 0) {
      throw RangeError('Negative read range: offset=$offset length=$maxLength');
    }
    final sourceLength = await length();
    if (offset > sourceLength) {
      throw RangeError(
        'Read offset $offset exceeds source length $sourceLength',
      );
    }
    if (maxLength == 0 || offset == sourceLength) return Uint8List(0);
    final requestedLength = maxLength > sourceLength - offset
        ? sourceLength - offset
        : maxLength;

    var refreshedLink = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      cancellation?.throwIfCancelled();
      final link = await downloadLinks.link(fsid, cancellation: cancellation);
      if (link.size != sourceLength ||
          (_revision != null && link.revision != _revision)) {
        throw const SourceException(
          kind: SourceErrorKind.integrity,
          message: 'Remote file changed during reading',
          retryable: false,
        );
      }
      final useCachedRedirect =
          _resolvedCdnUri != null && identical(_resolvedForLink, link);
      final targetUri = useCachedRedirect
          ? _resolvedCdnUri!
          : link.authorizedWith(
              await credentials.accessToken(cancellation: cancellation),
            );
      BaiduReadBudget.current?.request();
      final response = await transport.getRange(
        targetUri,
        headers: {
          'User-Agent': 'pan.baidu.com',
          'Accept-Encoding': 'identity',
          'Range': 'bytes=$offset-${offset + requestedLength - 1}',
        },
        maxBytes: requestedLength + 1,
        cancellation: cancellation,
      );
      cancellation?.throwIfCancelled();
      if (const {401, 403, 404, 410}.contains(response.statusCode)) {
        if (useCachedRedirect) {
          _resolvedCdnUri = null;
          _resolvedForLink = null;
          continue;
        }
        // Moving a file may invalidate its old temporary URL even when the
        // file ID still works. Revalidate it once before reporting it missing.
        if (!refreshedLink) {
          refreshedLink = true;
          _resolvedCdnUri = null;
          _resolvedForLink = null;
          BaiduReadBudget.current?.link();
          await downloadLinks.invalidateRejected(fsid, link);
          continue;
        }
      }
      if (response.statusCode != 206) {
        if (response.statusCode == 200) {
          throw const SourceException(
            kind: SourceErrorKind.rangeUnsupported,
            message: 'Baidu CDN ignored the Range request',
            retryable: false,
          );
        }
        throw BaiduErrorMapper.fromStatus(
          response.statusCode,
          'Baidu Range request',
        );
      }
      if (response.resolvedUri case final resolved?) {
        _resolvedForLink = link;
        _resolvedCdnUri = resolved;
      }
      final contentRange = _parseContentRange(response.header('content-range'));
      if (contentRange == null ||
          contentRange.start != offset ||
          contentRange.end != offset + requestedLength - 1 ||
          contentRange.total != sourceLength) {
        throw const SourceException(
          kind: SourceErrorKind.protocol,
          message: 'Baidu CDN returned an invalid Content-Range',
          retryable: false,
        );
      }
      if (response.body.length > requestedLength) {
        throw const SourceException(
          kind: SourceErrorKind.protocol,
          message: 'Baidu CDN returned more bytes than requested',
          retryable: false,
        );
      }
      if (response.body.length < requestedLength) {
        throw const SourceException(
          kind: SourceErrorKind.integrity,
          message: 'Baidu CDN returned a short Range response',
          retryable: false,
        );
      }
      return response.body;
    }
    throw const SourceException(
      kind: SourceErrorKind.forbidden,
      message: 'Baidu temporary download link was rejected after retry',
      retryable: false,
    );
  }

  @override
  Future<void> close() async => _closed = true;

  static _ContentRange? _parseContentRange(String? value) {
    if (value == null || !value.startsWith('bytes ')) return null;
    try {
      final parts = value.substring(6).split('/');
      if (parts.length != 2) return null;
      final bounds = parts.first.split('-');
      if (bounds.length != 2) return null;
      return _ContentRange(
        int.parse(bounds[0]),
        int.parse(bounds[1]),
        int.parse(parts[1]),
      );
    } on FormatException {
      return null;
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}

final class _ContentRange {
  const _ContentRange(this.start, this.end, this.total);

  final int start;
  final int end;
  final int total;
}
