part of '../comicnotes_source_115.dart';

/// Read-only storage backed by official 115 file IDs, scoped to one account.
final class Pan115StorageSource
    implements
        StorageSource,
        SessionBoundSource,
        SiblingStorageSource,
        DownloadStorageSource {
  Pan115StorageSource({
    required this.id,
    required this.displayName,
    required Pan115Api api,
    required Pan115Credentials credentials,
    required this.session,
  }) : _api = api,
       _credentials = credentials {
    session.cancellation.onCancel(_api.close);
  }

  /// Original content may be restricted even when listing and metadata work.
  static const originalUnavailable = _originalUnavailable;

  @override
  final SourceId id;
  @override
  final String displayName;
  @override
  final SourceSession session;
  final Pan115Api _api;
  final Pan115Credentials _credentials;
  final _pendingItems = <SourceLocator, _PendingPan115Item>{};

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
  }) => _run(cancellation, (token) async {
    final directory = Pan115Locator.directoryId(locator);
    if (directory == null) throw _protocol;
    return [
      for (final item in await _list(directory, token))
        SourceEntry(
          locator: item.locator,
          kind: item.kind,
          name: item.name,
          path: item.path,
          size: item.size,
          revision: item.revision,
          modifiedAt: item.modifiedAt,
        ),
    ];
  });

  Future<List<_Pan115Item>> _list(
    String directory,
    CancellationToken token,
  ) async {
    final entries = <_Pan115Item>[];
    final seen = <SourceLocator>{};
    int? total;
    do {
      token.throwIfCancelled();
      final page = await _credentials._withToken(
        token,
        (access) => _api._listPage(directory, entries.length, access, token),
      );
      total ??= page.count;
      if (page.count != total ||
          entries.length + page.items.length > total ||
          (page.items.isEmpty && entries.length < total)) {
        throw _listingChanged;
      }
      for (final item in page.items) {
        if (!seen.add(item.locator)) throw _listingChanged;
        entries.add(item);
      }
    } while (entries.length < total);
    token.throwIfCancelled();
    return entries;
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _run(cancellation, (token) async {
    if (locator == Pan115Locator.root) {
      await _credentials._withToken(
        token,
        (access) => _api._listPage('0', 0, access, token),
      );
      return SourceStat(
        locator: locator,
        kind: SourceEntryKind.directory,
        path: '/',
      );
    }
    final item = await _resolve(locator, token);
    return SourceStat(
      locator: item.locator,
      kind: item.kind,
      name: item.name,
      path: item.path,
      size: item.size,
      revision: item.revision,
      modifiedAt: item.modifiedAt,
    );
  });

  Future<_Pan115Item> _resolve(
    SourceLocator locator,
    CancellationToken token,
  ) async {
    token.throwIfCancelled();
    var pending = _pendingItems[locator];
    if (pending == null) {
      final created = _PendingPan115Item();
      created.result =
          _run(
            null,
            (operation) => _resolveFresh(locator, operation),
            reader: created.cancellation.token,
          ).whenComplete(() {
            if (identical(_pendingItems[locator], created)) {
              _pendingItems.remove(locator);
            }
          });
      _pendingItems[locator] = pending = created;
    }
    pending.waiters++;
    try {
      return await token.wait(pending.result);
    } finally {
      if (--pending.waiters == 0) {
        if (identical(_pendingItems[locator], pending))
          _pendingItems.remove(locator);
        pending.cancellation.cancel();
      }
    }
  }

  Future<_Pan115Item> _resolveFresh(
    SourceLocator locator,
    CancellationToken token,
  ) async {
    final id =
        Pan115Locator.fileId(locator) ?? Pan115Locator.directoryId(locator);
    if (id == null || id == '0') throw _protocol;
    final item = await _credentials._withToken(
      token,
      (access) => _api._item(id, access, token),
    );
    if (item.locator != locator) throw _protocol;
    return item;
  }

  Future<_Pan115Item> _file(
    SourceLocator locator,
    CancellationToken token,
  ) async {
    final item = await _resolve(locator, token);
    if (!item.isFile) throw _protocol;
    if (item.sha == null || item.pickCode == null) throw _originalUnavailable;
    return item;
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) => _run(cancellation, (token) async {
    final item = await _resolve(file, token);
    final parent = item.parent;
    if (!item.isFile || parent == null) return null;
    final name = '${item.name}$suffix';
    final matches = (await _list(
      parent,
      token,
    )).where((candidate) => candidate.isFile && candidate.name == name);
    return matches.length == 1 ? matches.single.locator : null;
  });

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _run(cancellation, (token) async {
    final item = await _file(locator, token);
    return _Pan115Reader(this, item);
  });

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    final (token, stop) = _operation(cancellation);
    _Pan115Reader? reader;
    try {
      final item = await _file(locator, token);
      final link = await _credentials._withToken(
        token,
        (access) => _api._link(item, access, token),
      );
      reader = _Pan115Reader(this, item, link);
      final response = await reader._response(token);
      try {
        if (response.status != 200) throw _contentError(response.status);
        _validatePayload(response, item.size!);
        final digests = <Digest>[];
        final hash = sha1.startChunkedConversion(
          ChunkedConversionSink<Digest>.withCallback(digests.addAll),
        );
        var count = 0;
        try {
          while (await response.moveNext()) {
            final bytes = response.bytes;
            count += bytes.length;
            if (count > item.size!) throw _changed;
            hash.add(bytes);
            yield bytes;
          }
        } finally {
          hash.close();
        }
        token.throwIfCancelled();
        if (count != item.size || digests.single.toString() != item.sha) {
          throw _changed;
        }
      } finally {
        await response.close();
      }
    } finally {
      // Cancellation during renewal must also stop the reader-owned request.
      try {
        await reader?.close();
      } finally {
        stop();
      }
    }
  }

  Future<T> _run<T>(
    CancellationToken? cancellation,
    Future<T> Function(CancellationToken) work, {
    CancellationToken? reader,
  }) async {
    final (token, stop) = _operation(cancellation, reader);
    try {
      token.throwIfCancelled();
      final result = await work(token);
      token.throwIfCancelled();
      return result;
    } finally {
      stop();
    }
  }

  (CancellationToken, void Function()) _operation(
    CancellationToken? cancellation, [
    CancellationToken? reader,
  ]) {
    final local = CancellationController();
    final stopSession = session.cancellation.onCancel(local.cancel);
    final stopCaller = cancellation?.onCancel(local.cancel);
    final stopReader = reader?.onCancel(local.cancel);
    return (
      local.token,
      () {
        stopSession();
        stopCaller?.call();
        stopReader?.call();
      },
    );
  }
}

// Share only in-flight metadata, never a completed revision. An abandoned
// caller leaves other waiters alive; the last cancellation stops provider IO.
final class _PendingPan115Item {
  final cancellation = CancellationController();
  late final Future<_Pan115Item> result;
  int waiters = 0;
}

const _listingChanged = SourceException(
  kind: SourceErrorKind.unavailable,
  message: '115 目录未能完整读取，请重新浏览。',
  retryable: true,
);

final class _Pan115Reader
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  _Pan115Reader(this._source, this._item, [this._link]);

  final Pan115StorageSource _source;
  final _Pan115Item _item;
  final _lifetime = CancellationController();
  Uri? _link;
  Future<void>? _linkRenewal;
  int _linkGeneration = 0;

  @override
  String get identifier => '115:${_source.id.value}:${_item.id}';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _lifetime.token.throwIfCancelled();
    _source.session.check();
    return _item.size!;
  }

  @override
  Future<String?> contentRevision() => _source._run(null, (token) async {
    final current = await _source._resolve(_item.locator, token);
    _compare(current);
    return _item.revision;
  }, reader: _lifetime.token);

  @override
  Future<String?> initialContentRevision() async {
    _lifetime.token.throwIfCancelled();
    _source.session.check();
    return _item.revision;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) => _source._run(cancellation, (token) async {
    final size = _item.size!;
    RangeError.checkValueInInterval(offset, 0, size, 'offset');
    if (maxLength < 0) throw RangeError.value(maxLength, 'maxLength');
    final requested = math.min(maxLength, size - offset);
    if (requested == 0) return Uint8List(0);
    final end = offset + requested - 1;
    final response = await _response(token, range: 'bytes=$offset-$end');
    try {
      if (response.status == 416) {
        final bounds = _invalidRangePattern.firstMatch(
          response.header(HttpHeaders.contentRangeHeader) ?? '',
        );
        if (bounds != null && int.tryParse(bounds[1]!) != size) throw _changed;
      }
      if (response.status == 200 || response.status == 416) {
        throw const SourceException(
          kind: SourceErrorKind.rangeUnsupported,
          message: '115 未提供分段读取，可以选择下载后阅读。',
          retryable: false,
        );
      }
      if (response.status != 206) throw _contentError(response.status);
      final bounds = _rangePattern.firstMatch(
        response.header(HttpHeaders.contentRangeHeader) ?? '',
      );
      if (bounds == null ||
          int.tryParse(bounds[1]!) != offset ||
          int.tryParse(bounds[2]!) != end) {
        throw _protocol;
      }
      if (int.tryParse(bounds[3]!) != size) throw _changed;
      _validatePayload(response, requested);
      final output = Uint8List(requested);
      var count = 0;
      while (await response.moveNext()) {
        final bytes = response.bytes;
        if (bytes.length > requested - count) throw _changed;
        output.setRange(count, count + bytes.length, bytes);
        count += bytes.length;
      }
      if (count != requested) throw _changed;
      return output;
    } finally {
      await response.close();
    }
  }, reader: _lifetime.token);

  void _compare(_Pan115Item current) {
    if (current.revision != _item.revision) throw _changed;
  }

  Future<_Pan115Response> _response(
    CancellationToken token, {
    String? range,
  }) async {
    if (_link == null) {
      final loading = _linkRenewal ??= _loadLink(
        revalidate: false,
      ).whenComplete(() => _linkRenewal = null);
      await token.wait(loading);
    }
    token.throwIfCancelled();
    final generation = _linkGeneration;
    final http = _source._api._http;
    final response = await http.content(_link!, token, range: range);
    if (!const {401, 403, 404, 410}.contains(response.status)) return response;
    await response.close();
    token.throwIfCancelled();
    if (_linkGeneration == generation) {
      final renewal = _linkRenewal ??= _loadLink(
        revalidate: true,
      ).whenComplete(() => _linkRenewal = null);
      await token.wait(renewal);
    }
    token.throwIfCancelled();
    return http.content(_link!, token, range: range);
  }

  // Cache hits need no signed link. Both first acquisition and renewal are
  // shared by this reader, so cancelling one page leaves other reads alive.
  Future<void> _loadLink({required bool revalidate}) =>
      _source._run(null, (token) async {
        final current = revalidate
            ? await _source._resolve(_item.locator, token)
            : _item;
        _compare(current);
        final link = await _source._credentials._withToken(
          token,
          (access) => _source._api._link(current, access, token),
        );
        token.throwIfCancelled();
        _link = link;
        _linkGeneration++;
      }, reader: _lifetime.token);

  @override
  Future<void> close() async {
    _lifetime.cancel();
    _link = null;
  }
}

final _rangePattern = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');
final _invalidRangePattern = RegExp(r'^bytes \*/(\d+)$');

void _validatePayload(_Pan115Response response, int expectedSize) {
  final encoding = response.header(HttpHeaders.contentEncodingHeader);
  final size = response.header(HttpHeaders.contentLengthHeader);
  final type = response.header(HttpHeaders.contentTypeHeader)?.toLowerCase();
  if ((encoding != null && encoding.toLowerCase() != 'identity') ||
      (type != null &&
          (type.startsWith('text/html') ||
              type.startsWith('application/json')))) {
    throw _originalUnavailable;
  }
  if (size != null && int.tryParse(size) != expectedSize) throw _changed;
}

SourceException _contentError(int status) => switch (status) {
  401 || 403 || 404 || 410 => _originalUnavailable,
  408 => _timeout,
  429 || >= 500 => _unavailable,
  _ => _protocol,
};
