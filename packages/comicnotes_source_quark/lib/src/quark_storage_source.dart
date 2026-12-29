part of '../comicnotes_source_quark.dart';

/// Transfer observations contain byte counts and timing only.
final class QuarkReadSample {
  const QuarkReadSample({
    required this.fullDownload,
    required this.totalBytes,
    required this.offset,
    required this.bytes,
    required this.contentRequests,
    required this.elapsed,
  });

  final bool fullDownload;
  final int totalBytes;
  final int offset;
  final int bytes;

  /// Content GETs, including redirects and the expiry retry.
  final int contentRequests;

  final Duration elapsed;
}

final class QuarkStorageSource
    implements
        StorageSource,
        SessionBoundSource,
        SiblingStorageSource,
        DownloadStorageSource {
  QuarkStorageSource({
    required this.id,
    required this.displayName,
    required QuarkApi api,
    required this.session,
    this.onReadSample,
  }) : _api = api {
    session.cancellation.onCancel(() {
      _index.clear();
      _lastParents.clear();
      _metadataRequests.clear();
      _directoryRequests.clear();
      _api.close();
    });
  }

  @override
  final SourceId id;
  @override
  final String displayName;
  @override
  final SourceSession session;
  final QuarkApi _api;
  late final _metadataRequests = InFlightSourceRequests<String, _QuarkItem>(
    (fid, cancellation) =>
        _api._run(cancellation, (token) => _loadStat(fid, token)),
  );
  late final _directoryRequests =
      InFlightSourceRequests<String, List<_QuarkItem>>(
        (parent, cancellation) =>
            _api._run(cancellation, (token) => _loadDirectory(parent, token)),
      );

  static final _originalDownloadTooLargeByLocale =
      <AppLanguage, SourceException>{};
  static SourceException get rangeUnsupported => SourceException(
    kind: SourceErrorKind.rangeUnsupported,
    message: tr('此文件暂时无法在线读取，可以下载后阅读。'),
    retryable: false,
  );
  static SourceException get originalDownloadTooLarge =>
      _originalDownloadTooLargeByLocale.putIfAbsent(
        AppLocale.current,
        () => SourceException(
          kind: SourceErrorKind.protocol,
          message: tr('夸克网页版因文件过大拒绝提供原件。请用夸克客户端下载后，在漫笺本地导入。'),
          retryable: false,
          cause: (httpStatus: 400, providerCode: _originalDownloadSizeCode),
        ),
      );

  // An in-flight request may finish after the user changes the app language.
  // Recognize only errors issued by this provider, regardless of their locale.
  static bool isOriginalDownloadTooLarge(SourceException error) =>
      _originalDownloadTooLargeByLocale.values.any(
        (known) => identical(known, error),
      );

  final void Function(QuarkReadSample)? onReadSample;
  final _index = <String, _QuarkItem>{};
  final _lastParents = <String, String>{};

  /// Candidates from this account's successful directory listings. Callers
  /// must re-stat and prove content identity before changing a stored source.
  List<SourceEntry> get knownFiles {
    session.check();
    return [
      for (final item in _index.values)
        if (item.isFile) _entry(item),
    ];
  }

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    browse: true,
    stat: true,
    randomAccess: true,
    download: true,
  );

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _api._run(cancellation, (token) async {
    final parent = QuarkLocator.directoryId(locator);
    if (parent == null) throw _badResponse;
    await _api._ensureBound(token);
    final items = await _list(parent, token);
    return items.map(_entry).toList();
  });

  Future<List<_QuarkItem>> _list(
    String parent,
    CancellationToken cancellation,
  ) => _directoryRequests.run(parent, cancellation);

  // Do not retain a completed listing: a companion can change independently
  // from the comic's digest, and knownFiles is not freshness evidence.
  Future<List<_QuarkItem>> _loadDirectory(
    String parent,
    CancellationToken cancellation,
  ) async {
    final items = await _api._list(parent, cancellation);
    cancellation.throwIfCancelled();
    _index.removeWhere((_, item) => item.parent == parent);
    for (final item in items) {
      _index[item.fid] = item;
      _lastParents[item.fid] = parent;
    }
    return items;
  }

  /// First page of Quark's server search results.
  Future<List<SourceEntry>> search(
    String query, {
    CancellationToken? cancellation,
  }) => _api._run(cancellation, (token) async {
    final text = query.trim();
    if (text.isEmpty) return [];
    await _api._ensureBound(token);
    final items = await _api._search(text, token);
    token.throwIfCancelled();
    for (final item in items) {
      if (item.parent case final parent?) _lastParents[item.fid] = parent;
    }
    return items.map(_entry).toList();
  });

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _api._run(cancellation, (token) async {
    await _api._ensureBound(token);
    if (locator == QuarkLocator.root) {
      await _api._listPage('0', 1, 1, token);
      return SourceStat(
        locator: locator,
        kind: SourceEntryKind.directory,
        path: '/',
      );
    }
    final file = QuarkLocator.fileId(locator);
    final directory = QuarkLocator.directoryId(locator);
    final fid = file ?? directory;
    if (fid == null) throw _badResponse;
    final item = await _metadataRequests.run(fid, token);
    if (item.isFile != (file != null)) throw _badResponse;
    final entry = _entry(item);
    return SourceStat(
      locator: locator,
      kind: entry.kind,
      name: entry.name,
      size: entry.size,
      modifiedAt: entry.modifiedAt,
      revision: entry.revision,
      path: entry.path,
    );
  });

  Future<_QuarkItem> _loadStat(String fid, CancellationToken cancellation) =>
      _api._inFileStage(QuarkFileStage.metadata, () async {
        try {
          final item = await _api._stat(fid, cancellation);
          cancellation.throwIfCancelled();
          if (_index.containsKey(fid)) _index[fid] = item;
          if (item.parent case final parent?) _lastParents[fid] = parent;
          return item;
        } on SourceException catch (error) {
          // Some deployments may not expose the direct metadata route. In a
          // known parent, refresh its actual contents and match by FID only.
          final parent = _lastParents[fid];
          if (parent == null ||
              (error.kind != SourceErrorKind.protocol &&
                  error.kind != SourceErrorKind.notFound)) {
            rethrow;
          }
          final items = await _list(parent, cancellation);
          return items.where((item) => item.fid == fid).firstOrNull ??
              (throw _missing);
        }
      });

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) => _api._run(cancellation, (token) async {
    await _api._ensureBound(token);
    final original = await _file(file, token);
    final parent = original.parent;
    if (parent == null) return null;
    final items = await _list(parent, token);
    final name = '${original.name}$suffix';
    final matches = items.where((item) => item.isFile && item.name == name);
    return matches.length == 1 ? QuarkLocator.file(matches.single.fid) : null;
  });

  SourceEntry _entry(_QuarkItem item) => SourceEntry(
    locator: item.isFile
        ? QuarkLocator.file(item.fid)
        : QuarkLocator.directory(item.fid),
    name: item.name,
    kind: item.isFile ? SourceEntryKind.file : SourceEntryKind.directory,
    size: item.size,
    modifiedAt: item.modifiedAt,
    revision: item.revision,
    path: item.path ?? _indexedPath(item),
  );

  String? _indexedPath(_QuarkItem item) {
    final parts = [item.name];
    final visited = {item.fid};
    var parent = item.parent;
    while (parent != '0') {
      if (parent == null || !visited.add(parent)) return null;
      final ancestor = _index[parent];
      if (ancestor == null || ancestor.isFile) return null;
      parts.add(ancestor.name);
      parent = ancestor.parent;
    }
    return '/${parts.reversed.join('/')}';
  }

  Future<_QuarkItem> _file(
    SourceLocator locator,
    CancellationToken cancellation,
  ) async {
    final fid = QuarkLocator.fileId(locator);
    if (fid == null) throw _badResponse;
    final item = await _metadataRequests.run(fid, cancellation);
    if (!item.isFile || item.size == null) throw _badResponse;
    return item;
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
    void Function(QuarkReadSample)? onReadSample,
  }) => _api._run(cancellation, (token) async {
    await _api._ensureBound(token);
    final item = await _file(locator, token);
    return _QuarkRandomAccess(this, item, onReadSample: onReadSample);
  });

  /// Opens the provider's PDF preview as a distinct byte representation.
  Future<({RandomAccessDataSource source, int? pageCount})> openPdfPreview(
    SourceLocator locator, {
    CancellationToken? cancellation,
    void Function(QuarkReadSample)? onReadSample,
  }) => _api._run(cancellation, (token) async {
    await _api._ensureBound(token);
    final item = await _file(locator, token);
    if (!item.name.toLowerCase().endsWith('.pdf')) throw _badResponse;
    final preview = await _api._pdfPreview(item.fid, token);
    return (
      source: _QuarkRandomAccess.preview(
        this,
        item,
        preview,
        onReadSample ?? this.onReadSample,
      ),
      pageCount: preview.pageCount,
    );
  });

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    final (token, dispose) = _api._operation(cancellation);
    _QuarkRandomAccess? file;
    try {
      await _api._ensureBound(token);
      final item = await _file(locator, token);
      final size = item.size!;
      if (size == 0) return;
      file = _QuarkRandomAccess(this, item);
      final clock = onReadSample == null ? null : (Stopwatch()..start());
      var requests = 0;
      final (link, response) = await file._openResponse(
        token,
        onRequest: clock == null ? null : () => requests++,
      );
      try {
        _api._validateContentResponse(response, () {
          if (response.statusCode != 200) {
            throw _statusError(response.statusCode);
          }
          _checkPayload(response, size);
        });
        final iterator = StreamIterator(response.body);
        final digests = <Digest>[];
        final hash = link.md5 == null
            ? null
            : md5.startChunkedConversion(
                ChunkedConversionSink<Digest>.withCallback(digests.addAll),
              );
        var received = 0;
        try {
          while (await token.wait(iterator.moveNext())) {
            token.throwIfCancelled();
            final bytes = iterator.current;
            if (bytes.length > size - received) throw _badResponse;
            received += bytes.length;
            hash?.add(bytes);
            yield bytes;
          }
          token.throwIfCancelled();
        } catch (error) {
          token.throwIfCancelled();
          throw _networkError(error);
        } finally {
          hash?.close();
          await HttpQuarkTransport._cancelBody(iterator);
        }
        if (received != size ||
            (hash != null && digests.single.toString() != link.md5)) {
          throw _changed;
        }
        await file._checkCurrentVersion(token);
        if (clock != null) {
          onReadSample!(
            QuarkReadSample(
              fullDownload: true,
              totalBytes: size,
              offset: 0,
              bytes: received,
              contentRequests: requests,
              elapsed: clock.elapsed,
            ),
          );
        }
      } finally {
        await response.close();
      }
    } finally {
      // Link acquisition/renewal can still be pending when its caller leaves.
      // Close its owning reader even if no response was returned yet.
      try {
        await file?.close();
      } finally {
        dispose();
      }
    }
  }
}

final class _QuarkRandomAccess
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  _QuarkRandomAccess(
    this._source,
    this._item, {
    void Function(QuarkReadSample)? onReadSample,
  }) : _preview = null,
       _observe = onReadSample ?? _source.onReadSample;

  _QuarkRandomAccess.preview(
    this._source,
    this._item,
    _QuarkPdfPreview preview,
    this._observe,
  ) : _preview = (
        size: preview.link.size!,
        pageCount: preview.pageCount,
        mtime: preview.link.mtime,
      ),
      _cachedLink = preview.link,
      _md5 = preview.link.md5;

  final QuarkStorageSource _source;
  final _QuarkItem _item;
  final ({int size, int? pageCount, int? mtime})? _preview;
  final void Function(QuarkReadSample)? _observe;
  final _lifetime = CancellationController();
  _QuarkLink? _cachedLink;
  Future<_QuarkLink>? _pendingLink;
  Future<String?>? _initialRevision;
  bool _linkNeedsValidation = false;
  String? _etag;
  String? _md5;

  QuarkApi get _api => _source._api;
  int get _size => _preview?.size ?? _item.size!;

  @override
  String get identifier =>
      'quark:${_source.id.value}:${QuarkLocator.file(_item.fid).value}'
      '${_preview == null ? '' : ':pdf-preview'}';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _source.session.check();
    _api._lifetime.token.throwIfCancelled();
    _lifetime.token.throwIfCancelled();
    return _size;
  }

  @override
  Future<String?> contentRevision() => _api._run(_lifetime.token, (
    token,
  ) async {
    await _checkCurrentVersion(token);
    final preview = _preview;
    final revision = _item.revision;
    if (preview == null || revision == null) return revision;
    return 'pdf-preview:$revision:${preview.size}:${preview.pageCount ?? ''}'
        ':${preview.mtime ?? ''}:${_md5 ?? ''}';
  });

  @override
  Future<String?> initialContentRevision() => _api._run(_lifetime.token, (
    token,
  ) async {
    // The preview endpoint does not establish that its md5 describes the
    // rendered representation rather than the original PDF.
    if (_preview != null) return null;
    // The stat endpoint supplies only mtime. The fresh link response can carry
    // a content digest; retain that link for the first actual cache miss.
    final revision = await (_initialRevision ??= () async {
      final link = await _getLink(token, ranged: true);
      final digest = link.md5;
      return digest == null ? null : 'md5:$digest';
    }());
    token.throwIfCancelled();
    return revision;
  });

  Future<void> _checkCurrentVersion(CancellationToken cancellation) async {
    final current = await _source._metadataRequests.run(
      _item.fid,
      cancellation,
    );
    if (!current.isFile ||
        current.size != _item.size ||
        current.revision != _item.revision) {
      throw _changed;
    }
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    final (token, dispose) = _api._operation(cancellation, _lifetime.token);
    try {
      RangeError.checkValueInInterval(offset, 0, _size, 'offset');
      if (maxLength < 0) throw RangeError.value(maxLength, 'maxLength');
      if (maxLength == 0 || offset == _size) return Uint8List(0);
      final requested = maxLength < _size - offset ? maxLength : _size - offset;
      final end = offset + requested - 1;
      final observe = _observe;
      final clock = observe == null ? null : (Stopwatch()..start());
      var requests = 0;
      final (_, response) = await _openResponse(
        token,
        range: 'bytes=$offset-$end',
        onRequest: clock == null ? null : () => requests++,
      );
      try {
        _api._validateContentResponse(response, () {
          if (response.statusCode == 200) {
            if (_preview == null) throw QuarkStorageSource.rangeUnsupported;
            throw SourceException(
              kind: SourceErrorKind.rangeUnsupported,
              message: tr('夸克 PDF 预览暂时无法分段读取。'),
              retryable: false,
            );
          }
          if (response.statusCode != 206) {
            throw _statusError(response.statusCode);
          }
          final bounds = _rangePattern.firstMatch(
            response.header('content-range') ?? '',
          );
          if (bounds == null ||
              int.tryParse(bounds[1]!) != offset ||
              int.tryParse(bounds[2]!) != end ||
              int.tryParse(bounds[3]!) != _size) {
            throw _badResponse;
          }
          _checkPayload(response, requested);
        });
        final etag = response.header('etag');
        if (etag != null && etag.startsWith('"') && etag.endsWith('"')) {
          if (_etag != null && etag != _etag) throw _changed;
          _etag = etag;
        }
        final bytes = await _readBounded(response, requested, token);
        if (bytes.length != requested) throw _changed;
        if (clock != null) {
          observe!(
            QuarkReadSample(
              fullDownload: false,
              totalBytes: _size,
              offset: offset,
              bytes: bytes.length,
              contentRequests: requests,
              elapsed: clock.elapsed,
            ),
          );
        }
        return bytes;
      } finally {
        await response.close();
      }
    } finally {
      dispose();
    }
  }

  Future<(_QuarkLink, QuarkResponse)> _openResponse(
    CancellationToken cancellation, {
    String? range,
    void Function()? onRequest,
  }) async {
    Future<QuarkResponse> request(_QuarkLink link) => _api._inFileStage(
      QuarkFileStage.contentRequest,
      () => _api._download(
        link,
        cancellation,
        preview: _preview != null,
        range: range,
        ifMatch: _etag,
        onRequest: onRequest,
      ),
    );
    var link = await _getLink(cancellation, ranged: range != null);
    var response = await request(link);
    if (const {401, 403, 404, 410}.contains(response.statusCode)) {
      await response.close();
      if (identical(link, _cachedLink)) {
        _cachedLink = null;
        _linkNeedsValidation = true;
      }
      link = await _getLink(cancellation, ranged: range != null);
      response = await request(link);
    }
    return (link, response);
  }

  Future<_QuarkLink> _getLink(
    CancellationToken cancellation, {
    required bool ranged,
  }) async {
    cancellation.throwIfCancelled();
    final cached = _cachedLink;
    if (cached != null) return cached;
    var pending = _pendingLink;
    if (pending == null) {
      // Page requests share both link creation and renewal. Bind that work to
      // this open document, so cancelling one page only stops its own wait.
      late final Future<_QuarkLink> created;
      created = _api
          ._run(_lifetime.token, (token) async {
            if (_linkNeedsValidation) await _checkCurrentVersion(token);
            return _loadLink(token, ranged: ranged);
          })
          .whenComplete(() {
            if (identical(_pendingLink, created)) _pendingLink = null;
          });
      _pendingLink = pending = created;
    }
    return cancellation.wait(pending);
  }

  Future<_QuarkLink> _loadLink(
    CancellationToken cancellation, {
    required bool ranged,
  }) async {
    final preview = _preview;
    final _QuarkLink next;
    if (preview == null) {
      next = await _api._inFileStage(
        QuarkFileStage.downloadLink,
        () => _api._link(_item, cancellation, ranged: ranged),
      );
      if (next.mtime != null &&
          _item.modifiedAt != null &&
          next.mtime != _item.modifiedAt!.millisecondsSinceEpoch) {
        throw _changed;
      }
    } else {
      final refreshed = await _api._pdfPreview(_item.fid, cancellation);
      next = refreshed.link;
      if (refreshed.pageCount != preview.pageCount ||
          next.mtime != preview.mtime) {
        throw _changed;
      }
    }
    if ((next.size != null && next.size != _size) ||
        (_md5 != null && next.md5 != _md5)) {
      throw _changed;
    }
    cancellation.throwIfCancelled();
    _md5 ??= next.md5;
    _linkNeedsValidation = false;
    return _cachedLink = next;
  }

  @override
  Future<void> close() async {
    _lifetime.cancel();
    _cachedLink = null;
    _pendingLink = null;
    _etag = null;
    _md5 = null;
  }
}

final _rangePattern = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

void _checkPayload(QuarkResponse response, int expectedLength) {
  final encoding = response.values('content-encoding');
  final length = response.values('content-length');
  final contentType = response.header('content-type')?.toLowerCase();
  if ((encoding.isNotEmpty &&
          (encoding.length != 1 ||
              encoding.single.toLowerCase() != 'identity')) ||
      (length.isNotEmpty &&
          (length.length != 1 ||
              int.tryParse(length.single) != expectedLength)) ||
      (contentType != null &&
          (contentType.startsWith('text/html') ||
              contentType.startsWith('application/json')))) {
    throw _badResponse;
  }
}
