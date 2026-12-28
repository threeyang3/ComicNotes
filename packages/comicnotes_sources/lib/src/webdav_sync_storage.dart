part of 'webdav_storage_source.dart';

/// A restricted sync store under a selected WebDAV directory. General manga
/// access never needs these write operations.
final class WebDavSyncStorage {
  WebDavSyncStorage._(
    this._source,
    List<String> parent, {
    required this.incremental,
    required PersistentRangeCache? basesCache,
  }) : _basesCache = basesCache,
       _directory = [
         ...parent,
         incremental ? incrementalDirectoryName : compatibleDirectoryName,
       ];

  static const compatibleDirectoryName = 'Manjian Sync';
  static const incrementalDirectoryName = 'Manjian Sync Incremental';
  final bool incremental;

  static const maximumManifestBytes = 8 * 1024 * 1024;
  static const maximumImageBytes = 256 * 1024 * 1024;
  static const responseLimitExceeded = SourceException(
    kind: SourceErrorKind.protocol,
    message: 'The WebDAV response exceeds the configured size limit',
    retryable: false,
  );

  static bool isCapacityFailure(Object error) =>
      identical(error, responseLimitExceeded) ||
      error is SourceException && (error.cause == 413 || error.cause == 507);
  static final _manifestName = RegExp(
    r'^manjian-(?:progress-)?[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _chapterManifestName = RegExp(
    r'^manjian-chapters-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _chapterEditsManifestName = RegExp(
    r'^manjian-chapter-edits-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _remarkManifestName = RegExp(
    r'^manjian-remarks-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _opdsManifestName = RegExp(
    r'^manjian-opds-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _relocationManifestName = RegExp(
    r'^manjian-relocations-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _quarkManifestName = RegExp(
    r'^manjian-quark-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _pan115ManifestName = RegExp(
    r'^manjian-115-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _quarkLocalManifestName = RegExp(
    r'^manjian-quark-local-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _quarkAccountManifestName = RegExp(
    r'^manjian-quark-accounts-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _readingDataManifestName = RegExp(
    r'^manjian-reading-data-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _personalDataManifestName = RegExp(
    r'^manjian-personal-data-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _privateLibraryManifestName = RegExp(
    r'^manjian-private-library-[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.json$',
  );
  static final _imageHash = RegExp(r'^[a-f0-9]{64}$');

  static bool isPersonalDataObjectId(String id) =>
      _personalObjectId.hasMatch(id);
  final _lastPersonalObjectCollection = <String, DateTime>{};

  final WebDavStorageSource _source;
  final PersistentRangeCache? _basesCache;
  final List<String> _directory;

  /// An opaque identity for this source session and sync directory.
  final personalDataVerificationScope = Object();

  List<String> get _images => [..._directory, 'images'];
  List<String> get _bases => [..._directory, 'bases'];
  List<String> get _personalDataChunks => [
    ..._directory,
    'personal-data-chunks',
  ];

  // Base objects are immutable and verified against their names. Keep a
  // bounded hot set for currently active device manifests.
  final _baseCache = <String, Uint8List>{};
  int _baseCacheBytes = 0;
  final _heads = <String, _DeltaHead>{};

  // Reuse only representations associated with a strong HTTP ETag. Scope
  // this cache to the selected source session and directory.
  static const _manifestCacheBudget = 32 * 1024 * 1024;
  final _manifests = <String, ({String etag, Uint8List bytes})>{};
  int _manifestBytes = 0;
  final _listedVersions = <String, String>{};
  final _oversizedPersonalManifests = <String>{};
  Future<Map<String, int?>?>? _imageListing;

  static String? _strongVersion(String? value) =>
      value != null && _strongEtag.hasMatch(value) ? value : null;

  Future<void> ensureDirectories({CancellationToken? cancellation}) async {
    await _ensureDirectory(_directory, cancellation);
    await _ensureDirectory(_images, cancellation);
    if (incremental) await _ensureDirectory(_bases, cancellation);
  }

  Future<void> _ensureDirectory(
    List<String> path,
    CancellationToken? cancellation,
  ) async {
    final locator = _locator(path, SourceEntryKind.directory);
    Future<void> verifyDirectory() async {
      final metadata = await _source._stat(
        locator,
        cancellation,
        allowRedirects: false,
      );
      if (metadata.kind != SourceEntryKind.directory) throw _protocol;
    }

    try {
      await verifyDirectory();
      return;
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound) rethrow;
    }
    final response = await _request(
      'MKCOL',
      locator,
      status: HttpStatus.created,
      alternateStatuses: const {HttpStatus.methodNotAllowed},
      cancellation: cancellation,
    );
    // Another device may have created the collection after our first check.
    if (response.status == HttpStatus.methodNotAllowed) await verifyDirectory();
  }

  Future<List<String>> listManifests({CancellationToken? cancellation}) async =>
      (await listSyncManifests(cancellation: cancellation)).library;

  Future<
    ({
      List<String> library,
      List<String> chapters,
      List<String> chapterEdits,
      List<String> remarks,
      List<String> relocations,
      List<String> opds,
      List<String> quark,
      List<String> quarkLocal,
      List<String> quarkAccounts,
      List<String> pan115,
      List<String> readingData,
      List<String> personalData,
      List<String> privateLibrary,
    })
  >
  listSyncManifests({CancellationToken? cancellation}) async {
    _listedVersions.clear();
    _oversizedPersonalManifests.clear();
    _heads.clear();
    _imageListing = null;
    final files = await _source._list(
      _locator(_directory, SourceEntryKind.directory),
      cancellation,
      allowRedirects: false,
    );
    final names = <String>[];
    for (final file in files) {
      if (file.kind != SourceEntryKind.file) continue;
      names.add(file.name);
      if (_personalDataManifestName.hasMatch(file.name) &&
          (file.size ?? 0) > maximumManifestBytes) {
        _oversizedPersonalManifests.add(file.name);
      }
      if (file.revision case final revision?) {
        _listedVersions[file.name] = revision;
      }
    }
    names.sort();
    return (
      library: names.where(_manifestName.hasMatch).toList(),
      chapters: names.where(_chapterManifestName.hasMatch).toList(),
      chapterEdits: names.where(_chapterEditsManifestName.hasMatch).toList(),
      remarks: names.where(_remarkManifestName.hasMatch).toList(),
      opds: names.where(_opdsManifestName.hasMatch).toList(),
      relocations: names.where(_relocationManifestName.hasMatch).toList(),
      quark: names.where(_quarkManifestName.hasMatch).toList(),
      quarkLocal: names.where(_quarkLocalManifestName.hasMatch).toList(),
      quarkAccounts: names.where(_quarkAccountManifestName.hasMatch).toList(),
      pan115: names.where(_pan115ManifestName.hasMatch).toList(),
      readingData: names.where(_readingDataManifestName.hasMatch).toList(),
      personalData: names.where(_personalDataManifestName.hasMatch).toList(),
      privateLibrary: names
          .where(_privateLibraryManifestName.hasMatch)
          .toList(),
    );
  }

  Future<Uint8List?> readManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(_checkManifest(name, _manifestName), cancellation);

  Future<void> writeManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) async => _writeManifest(
    _checkManifest(name, _manifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readPrivateLibraryManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifestPayload(
    _checkManifest(name, _privateLibraryManifestName),
    cancellation,
  );

  // Keep a replaceable manifest in the incremental folder too. Immutable
  // delta bases would retain prior PIN and recovery verifiers after a reset.
  Future<void> writePrivateLibraryManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifestPayload(
    _checkManifest(name, _privateLibraryManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readReadingDataManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(
    _checkManifest(name, _readingDataManifestName),
    cancellation,
  );

  Future<Uint8List?> readPersonalDataManifest(
    String name, {
    CancellationToken? cancellation,
  }) {
    final checked = _checkManifest(name, _personalDataManifestName);
    if (_oversizedPersonalManifests.contains(checked)) {
      _source.session.check();
      cancellation?.throwIfCancelled();
      throw responseLimitExceeded;
    }
    return _readManifest(checked, cancellation, allowChunkedPersonalData: true);
  }

  Future<void> writePersonalDataManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    bool chunked = false,
    CancellationToken? cancellation,
  }) {
    final checked = _checkManifest(name, _personalDataManifestName);
    // A V3 pointer is already small. Writing it directly avoids creating
    // another immutable base whenever a cumulative delta gets too large.
    if (chunked) {
      _heads.remove(checked);
      return _writeManifestPayload(
        checked,
        bytes,
        replaceExisting: replaceExisting,
        cancellation: cancellation,
      );
    }
    return _writeManifest(
      checked,
      bytes,
      replaceExisting: replaceExisting,
      cancellation: cancellation,
    );
  }

  Future<Uint8List?> readPersonalDataChunk(
    String digest, {
    CancellationToken? cancellation,
  }) => _readManifestPayload(
    _personalDataChunkName(digest),
    cancellation,
    directory: _personalDataChunks,
  );

  /// Immutable chunks are fully written and checked before the caller updates
  /// its device manifest. Publication never deletes old or shared chunks.
  Future<void> writePersonalDataChunks(
    Map<String, Uint8List> chunks, {
    CancellationToken? cancellation,
  }) async {
    if (chunks.isEmpty) return;
    await _ensureDirectory(_personalDataChunks, cancellation);
    for (final MapEntry(key: digest, value: bytes) in chunks.entries) {
      final name = _personalDataChunkName(digest);
      _checkSize(bytes, maximumManifestBytes);
      if (sha256.convert(bytes).toString() != digest) throw _changed;
      Future<bool> existingVerified() async {
        final existing = await readPersonalDataChunk(
          digest,
          cancellation: cancellation,
        );
        if (existing == null) return false;
        if (existing.length != bytes.length ||
            sha256.convert(existing).toString() != digest) {
          throw _changed;
        }
        return true;
      }

      if (await existingVerified()) continue;
      final published = await _publish(
        _personalDataChunks,
        name,
        bytes,
        contentType: 'application/json; charset=utf-8',
        overwrite: false,
        cancellation: cancellation,
      );
      if (!published && !await existingVerified()) throw _changed;
    }
  }

  static String _personalDataChunkName(String digest) {
    if (!_imageHash.hasMatch(digest)) {
      throw const FormatException('Invalid personal data chunk digest');
    }
    return '$digest.json';
  }

  Future<void> writeReadingDataManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _readingDataManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readChapterManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(_checkManifest(name, _chapterManifestName), cancellation);

  Future<Uint8List?> readChapterEditsManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(
    _checkManifest(name, _chapterEditsManifestName),
    cancellation,
  );

  Future<Uint8List?> readRemarkManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(_checkManifest(name, _remarkManifestName), cancellation);

  Future<void> writeRemarkManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _remarkManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<void> writeChapterManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) async => _writeManifest(
    _checkManifest(name, _chapterManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<void> writeChapterEditsManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _chapterEditsManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readOpdsManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(_checkManifest(name, _opdsManifestName), cancellation);

  Future<void> writeOpdsManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _opdsManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readRelocationManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(
    _checkManifest(name, _relocationManifestName),
    cancellation,
  );

  Future<void> writeRelocationManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _relocationManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readQuarkManifest(
    String name, {
    bool local = false,
    CancellationToken? cancellation,
  }) => _readManifest(
    _checkManifest(name, local ? _quarkLocalManifestName : _quarkManifestName),
    cancellation,
  );

  Future<void> writeQuarkManifest(
    String name,
    Uint8List bytes, {
    bool local = false,
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, local ? _quarkLocalManifestName : _quarkManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readPan115Manifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(_checkManifest(name, _pan115ManifestName), cancellation);

  Future<void> writePan115Manifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _pan115ManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<Uint8List?> readQuarkAccountManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _readManifest(
    _checkManifest(name, _quarkAccountManifestName),
    cancellation,
  );

  Future<void> writeQuarkAccountManifest(
    String name,
    Uint8List bytes, {
    bool replaceExisting = false,
    CancellationToken? cancellation,
  }) => _writeManifest(
    _checkManifest(name, _quarkAccountManifestName),
    bytes,
    replaceExisting: replaceExisting,
    cancellation: cancellation,
  );

  Future<void> _writeManifest(
    String manifest,
    Uint8List bytes, {
    required bool replaceExisting,
    required CancellationToken? cancellation,
  }) async {
    _checkSize(bytes, maximumManifestBytes);
    var payload = bytes;
    if (incremental) {
      final digest = sha256.convert(bytes).toString();
      final previous = _heads[manifest];
      if (previous?.digest == digest) return;
      final base = previous?.base;
      Uint8List head(String base, List<Object?> operations) =>
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'version': 1,
                'base': base,
                'digest': digest,
                'operations': operations,
              }),
            ),
          );
      Uint8List? patch;
      if (base != null) {
        final baseBytes = await _readBase(base, cancellation);
        final operations = _makeSyncDelta(baseBytes, bytes);
        if (operations != null &&
            sha256.convert(_applySyncDelta(baseBytes, operations)).toString() ==
                digest) {
          patch = head(base, operations);
        }
      }
      // Avoid downloading long patch histories or sending large cumulative
      // deltas. Publish the new immutable base before switching its head.
      if (patch == null ||
          patch.length > 512 * 1024 ||
          patch.length * 5 >= bytes.length * 3) {
        await _writeBase(digest, bytes, cancellation);
        payload = head(digest, const []);
      } else {
        payload = patch;
      }
    }
    await _writeManifestPayload(
      manifest,
      payload,
      replaceExisting: replaceExisting,
      cancellation: cancellation,
    );
  }

  Future<void> _writeManifestPayload(
    String manifest,
    Uint8List bytes, {
    required bool replaceExisting,
    required CancellationToken? cancellation,
  }) async {
    _checkSize(bytes, maximumManifestBytes);
    _forgetManifest(manifest);
    _listedVersions.remove(manifest);
    _oversizedPersonalManifests.remove(manifest);
    if (replaceExisting) {
      // Nutstore rejects MOVE over an existing file even with Overwrite: T.
      // Each device writes only its own snapshot, so update it in place.
      final response = await _request(
        'PUT',
        _locator([..._directory, manifest], SourceEntryKind.file),
        status: HttpStatus.noContent,
        alternateStatuses: const {HttpStatus.ok, HttpStatus.created},
        headers: {
          HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
        },
        body: bytes,
        cancellation: cancellation,
      );
      _rememberManifest(manifest, response.etag, bytes);
      return;
    }
    await _publish(
      _directory,
      manifest,
      bytes,
      contentType: 'application/json; charset=utf-8',
      overwrite: true,
      cancellation: cancellation,
    );
  }

  Future<Uint8List?> _readManifest(
    String name,
    CancellationToken? cancellation, {
    bool allowChunkedPersonalData = false,
  }) async {
    final payload = await _readManifestPayload(name, cancellation);
    if (!incremental) return payload;
    _heads.remove(name);
    if (payload == null) return null;
    final decoded = jsonDecode(utf8.decode(payload));
    if (decoded case {
      'format': 'manjian-personal-data',
      'version': 3,
    } when allowChunkedPersonalData) {
      return payload;
    }
    final head = _decodeDeltaHead(decoded);
    final base = await _readBase(head.base, cancellation);
    final bytes = head.operations.isEmpty
        ? base
        : _applySyncDelta(base, head.operations);
    if (bytes.length > maximumManifestBytes ||
        sha256.convert(bytes).toString() != head.digest) {
      throw _invalidDelta;
    }
    _heads[name] = head;
    return Uint8List.fromList(bytes);
  }

  Future<Uint8List> _readBase(
    String digest,
    CancellationToken? cancellation,
  ) async {
    _source.session.check();
    cancellation?.throwIfCancelled();
    final cached = _baseCache.remove(digest);
    if (cached != null) {
      _baseCache[digest] = cached;
      return cached;
    }
    final disk = await _openBaseCache(digest);
    try {
      final local = await disk?.read(0);
      _source.session.check();
      cancellation?.throwIfCancelled();
      if (local != null && _validBase(digest, local)) {
        _rememberBase(digest, local);
        return local;
      }
      final bytes = await _read(
        _bases,
        '$digest.json',
        maximumManifestBytes,
        cancellation,
      );
      if (bytes == null || !_validBase(digest, bytes)) throw _invalidDelta;
      _rememberBase(digest, bytes);
      disk?.write(0, bytes);
      return bytes;
    } finally {
      await disk?.close();
    }
  }

  bool _validBase(String digest, Uint8List bytes) =>
      bytes.isNotEmpty &&
      bytes.length <= maximumManifestBytes &&
      sha256.convert(bytes).toString() == digest;

  Future<PersistentRangeCacheSession?> _openBaseCache(String digest) async =>
      _basesCache?.open(
        identity: jsonEncode([
          _source.endpoint.toString(),
          _source.id.value,
          _directory,
        ]),
        revision: digest,
        length: null,
        blockSize: maximumManifestBytes,
      );

  void _rememberBase(String digest, Uint8List bytes) {
    _baseCacheBytes -= _baseCache.remove(digest)?.length ?? 0;
    while (_baseCacheBytes + bytes.length > _manifestCacheBudget) {
      _baseCacheBytes -= _baseCache.remove(_baseCache.keys.first)!.length;
    }
    _baseCache[digest] = Uint8List.fromList(bytes);
    _baseCacheBytes += bytes.length;
  }

  Future<void> _writeBase(
    String digest,
    Uint8List bytes,
    CancellationToken? cancellation,
  ) async {
    final name = '$digest.json';
    try {
      final metadata = await _source._stat(
        _locator([..._bases, name], SourceEntryKind.file),
        cancellation,
        allowRedirects: false,
      );
      if (metadata.kind != SourceEntryKind.file ||
          metadata.size != null && metadata.size != bytes.length) {
        throw _invalidDelta;
      }
      await _readBase(digest, cancellation);
      return;
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound) rethrow;
    }
    final published = await _publish(
      _bases,
      name,
      bytes,
      contentType: 'application/json; charset=utf-8',
      overwrite: false,
      cancellation: cancellation,
    );
    if (!published) {
      await _readBase(digest, cancellation);
    } else {
      _rememberBase(digest, bytes);
      final disk = await _openBaseCache(digest);
      disk?.write(0, bytes);
      await disk?.close();
    }
  }

  Future<Uint8List?> _readManifestPayload(
    String name,
    CancellationToken? cancellation, {
    List<String>? directory,
  }) async {
    _source.session.check();
    cancellation?.throwIfCancelled();
    final key = directory == null ? name : '${directory.join('/')}/$name';
    final cached = _manifests[key];
    // Consume the listing evidence once. Reads outside a fresh sync round
    // always revalidate with the server.
    final listed = directory == null ? _listedVersions.remove(key) : null;
    if (cached != null && listed == cached.etag) {
      return _reuseManifest(key, cached);
    }
    final validator = listed == null ? cached?.etag : null;
    try {
      final response = await _request(
        'GET',
        _locator([...(directory ?? _directory), name], SourceEntryKind.file),
        status: HttpStatus.ok,
        alternateStatuses: {if (validator != null) HttpStatus.notModified},
        headers: {
          if (validator != null) HttpHeaders.ifNoneMatchHeader: validator,
        },
        maxBytes: maximumManifestBytes,
        cancellation: cancellation,
      );
      if (response.status == HttpStatus.notModified) {
        return _reuseManifest(key, cached!);
      }
      _rememberManifest(key, response.etag, response.body);
      return response.body;
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound) rethrow;
      _forgetManifest(key);
      return null;
    }
  }

  Uint8List _reuseManifest(
    String name,
    ({String etag, Uint8List bytes}) cached,
  ) {
    _manifests.remove(name);
    _manifests[name] = cached;
    return Uint8List.fromList(cached.bytes);
  }

  void _forgetManifest(String name) {
    _manifestBytes -= _manifests.remove(name)?.bytes.length ?? 0;
  }

  void _rememberManifest(String name, String? version, Uint8List bytes) {
    _forgetManifest(name);
    final etag = _strongVersion(version);
    if (etag == null || bytes.isEmpty) return;
    while (_manifestBytes + bytes.length > _manifestCacheBudget) {
      _forgetManifest(_manifests.keys.first);
    }
    _manifests[name] = (etag: etag, bytes: Uint8List.fromList(bytes));
    _manifestBytes += bytes.length;
  }

  Future<Uint8List?> readImage(
    String sha256, {
    CancellationToken? cancellation,
  }) async {
    final name = _imageName(sha256);
    final bytes = await _read(_images, name, maximumImageBytes, cancellation);
    if (bytes == null) return null;
    final image = await _verifiedImage(sha256, bytes);
    _source.session.check();
    cancellation?.throwIfCancelled();
    return image;
  }

  Future<void> writeImage(
    String sha256,
    Uint8List bytes, {
    CancellationToken? cancellation,
  }) async {
    final name = _imageName(sha256);
    _checkSize(bytes, maximumImageBytes);
    _source.session.check();
    cancellation?.throwIfCancelled();
    final image = await _verifiedImage(sha256, bytes);
    if (await _imagePresent(sha256, name, image.length, cancellation)) return;
    final published = await _publish(
      _images,
      name,
      image,
      contentType: 'image/png',
      overwrite: false,
      cancellation: cancellation,
    );
    if (!published &&
        await readImage(sha256, cancellation: cancellation) == null) {
      throw _changed;
    }
    (await _imageListing)?[name] = image.length;
  }

  Future<Map<String, int?>?> _listImages(
    CancellationToken? cancellation,
  ) async {
    try {
      final entries = await _source._list(
        _locator(_images, SourceEntryKind.directory),
        cancellation,
        allowRedirects: false,
      );
      return {
        for (final entry in entries)
          if (entry.kind == SourceEntryKind.file) entry.name: entry.size,
      };
    } on SourceException catch (error) {
      // A full Nutstore directory can exceed the listing cap. Check each
      // candidate's metadata instead of downloading its bytes.
      if (error == WebDavStorageSource.directoryLimit) return null;
      rethrow;
    }
  }

  Future<bool> _imagePresent(
    String digest,
    String name,
    int length,
    CancellationToken? cancellation,
  ) async {
    _source.session.check();
    cancellation?.throwIfCancelled();
    final listing = await (_imageListing ??= _listImages(cancellation));
    if (listing != null && !listing.containsKey(name)) return false;
    var size = listing?[name];
    if (size == null) {
      try {
        final metadata = await _source._stat(
          _locator([..._images, name], SourceEntryKind.file),
          cancellation,
          allowRedirects: false,
        );
        if (metadata.kind != SourceEntryKind.file) throw _protocol;
        size = metadata.size;
      } on SourceException catch (error) {
        if (error.kind == SourceErrorKind.notFound) return false;
        rethrow;
      }
    }
    if (size == length) return true;
    // No useful size, or a possible damaged file. Keep the existing
    // byte-level integrity check instead of replacing a shared asset.
    return await readImage(digest, cancellation: cancellation) != null;
  }

  Future<Uint8List?> _read(
    List<String> directory,
    String name,
    int limit,
    CancellationToken? cancellation,
  ) async {
    try {
      final response = await _request(
        'GET',
        _locator([...directory, name], SourceEntryKind.file),
        status: HttpStatus.ok,
        maxBytes: limit,
        cancellation: cancellation,
      );
      return response.body;
    } on SourceException catch (error) {
      if (error.kind == SourceErrorKind.notFound) return null;
      rethrow;
    }
  }

  Future<bool> _publish(
    List<String> directory,
    String name,
    Uint8List bytes, {
    required String contentType,
    required bool overwrite,
    required CancellationToken? cancellation,
  }) async {
    // Nutstore can ignore .tmp files. Keep the target extension with a
    // distinct prefix that never matches a published sync filename.
    final extension = name.endsWith('.json') ? '.json' : '.png';
    final staging = _locator([
      ...directory,
      'manjian-pending-${generateUuidV4()}$extension',
    ], SourceEntryKind.file);
    final destination = _source._resourceUri(
      _locator([...directory, name], SourceEntryKind.file),
    );
    await _request(
      'PUT',
      staging,
      status: HttpStatus.created,
      alternateStatuses: const {HttpStatus.noContent, HttpStatus.ok},
      headers: {
        HttpHeaders.contentTypeHeader: contentType,
        HttpHeaders.ifNoneMatchHeader: '*',
      },
      body: bytes,
      cancellation: cancellation,
    );
    var moved = false;
    try {
      final response = await _request(
        'MOVE',
        staging,
        status: HttpStatus.created,
        alternateStatuses: {
          HttpStatus.noContent,
          if (!overwrite) HttpStatus.preconditionFailed,
        },
        headers: {
          'Destination': destination.toString(),
          'Overwrite': overwrite ? 'T' : 'F',
        },
        cancellation: cancellation,
      );
      moved = response.status != HttpStatus.preconditionFailed;
      return moved;
    } finally {
      if (!moved &&
          _source.session.active &&
          !(cancellation?.isCancelled ?? false)) {
        try {
          await _request(
            'DELETE',
            staging,
            status: HttpStatus.noContent,
            alternateStatuses: const {HttpStatus.ok, HttpStatus.notFound},
            cancellation: cancellation,
          );
        } on SourceException {
          // The unique staging file is ignored by readers if cleanup fails.
        }
      }
    }
  }

  Future<_DavResponse> _request(
    String method,
    SourceLocator locator, {
    required int status,
    required CancellationToken? cancellation,
    int maxBytes = 0,
    Set<int> alternateStatuses = const {},
    Map<String, String> headers = const {},
    Uint8List? body,
  }) => _source._request(
    method,
    _source._resourceUri(locator),
    headers: headers,
    body: body,
    expectedStatus: status,
    alternateStatuses: alternateStatuses,
    maxBytes: maxBytes,
    allowRedirects: false,
    readBody: method == 'GET',
    cancellation: cancellation,
  );

  static String _checkManifest(String name, RegExp pattern) {
    if (!pattern.hasMatch(name)) {
      throw ArgumentError('Invalid WebDAV sync manifest name');
    }
    return name;
  }

  static String _imageName(String hash) {
    if (!_imageHash.hasMatch(hash)) {
      throw ArgumentError('Invalid WebDAV sync image digest');
    }
    return '$hash.png';
  }

  static void _checkSize(Uint8List bytes, int limit) {
    if (bytes.isEmpty || bytes.lengthInBytes > limit) {
      throw ArgumentError('Invalid WebDAV sync file size');
    }
  }

  static Future<Uint8List> _verifiedImage(String hash, Uint8List bytes) async {
    // Freeze caller-owned bytes before yielding. The hashing isolate returns
    // the same large snapshot that will be published.
    if (bytes.lengthInBytes < 64 * 1024) {
      return _checkDigest(hash, Uint8List.fromList(bytes));
    }
    final snapshot = TransferableTypedData.fromList([bytes]);
    return Isolate.run(
      () => _checkDigest(hash, snapshot.materialize().asUint8List()),
    );
  }

  static Uint8List _checkDigest(String hash, Uint8List image) {
    if (sha256.convert(image).toString() != hash) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'WebDAV sync image digest did not match',
        retryable: false,
      );
    }
    return image;
  }
}
