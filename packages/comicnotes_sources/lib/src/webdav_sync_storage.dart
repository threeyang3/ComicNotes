part of 'webdav_storage_source.dart';

/// A restricted sync store under a selected WebDAV directory. General manga
/// access never needs these write operations.
final class WebDavSyncStorage {
  WebDavSyncStorage._(this._source, List<String> parent)
    : _directory = [...parent, 'Manjian Sync'];

  static const maximumManifestBytes = 8 * 1024 * 1024;
  static const maximumImageBytes = 256 * 1024 * 1024;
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
  static final _imageHash = RegExp(r'^[a-f0-9]{64}$');

  final WebDavStorageSource _source;
  final List<String> _directory;
  List<String> get _images => [..._directory, 'images'];

  Future<void> ensureDirectories({CancellationToken? cancellation}) async {
    await _ensureDirectory(_directory, cancellation);
    await _ensureDirectory(_images, cancellation);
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
      List<String> quark,
      List<String> quarkLocal,
      List<String> quarkAccounts,
      List<String> pan115,
    })
  >
  listSyncManifests({CancellationToken? cancellation}) async {
    final files = await _source._list(
      _locator(_directory, SourceEntryKind.directory),
      cancellation,
      allowRedirects: false,
    );
    final names = [
      for (final entry in files)
        if (entry.kind == SourceEntryKind.file) entry.name,
    ]..sort();
    return (
      library: names.where(_manifestName.hasMatch).toList(),
      chapters: names.where(_chapterManifestName.hasMatch).toList(),
      chapterEdits: names.where(_chapterEditsManifestName.hasMatch).toList(),
      remarks: names.where(_remarkManifestName.hasMatch).toList(),
      relocations: names.where(_relocationManifestName.hasMatch).toList(),
      quark: names.where(_quarkManifestName.hasMatch).toList(),
      quarkLocal: names.where(_quarkLocalManifestName.hasMatch).toList(),
      quarkAccounts: names.where(_quarkAccountManifestName.hasMatch).toList(),
      pan115: names.where(_pan115ManifestName.hasMatch).toList(),
    );
  }

  Future<Uint8List?> readManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _read(
    _directory,
    _checkManifest(name, _manifestName),
    maximumManifestBytes,
    cancellation,
  );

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

  Future<Uint8List?> readChapterManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _read(
    _directory,
    _checkManifest(name, _chapterManifestName),
    maximumManifestBytes,
    cancellation,
  );

  Future<Uint8List?> readChapterEditsManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _read(
    _directory,
    _checkManifest(name, _chapterEditsManifestName),
    maximumManifestBytes,
    cancellation,
  );

  Future<Uint8List?> readRemarkManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _read(
    _directory,
    _checkManifest(name, _remarkManifestName),
    maximumManifestBytes,
    cancellation,
  );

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

  Future<Uint8List?> readRelocationManifest(
    String name, {
    CancellationToken? cancellation,
  }) => _read(
    _directory,
    _checkManifest(name, _relocationManifestName),
    maximumManifestBytes,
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
  }) => _read(
    _directory,
    _checkManifest(name, local ? _quarkLocalManifestName : _quarkManifestName),
    maximumManifestBytes,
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
  }) => _read(
    _directory,
    _checkManifest(name, _pan115ManifestName),
    maximumManifestBytes,
    cancellation,
  );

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
  }) => _read(
    _directory,
    _checkManifest(name, _quarkAccountManifestName),
    maximumManifestBytes,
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
    if (replaceExisting) {
      // Nutstore rejects MOVE over an existing file even with Overwrite: T.
      // Each device writes only its own snapshot, so update it in place.
      await _request(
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

  Future<Uint8List?> readImage(
    String sha256, {
    CancellationToken? cancellation,
  }) async {
    final name = _imageName(sha256);
    final bytes = await _read(_images, name, maximumImageBytes, cancellation);
    if (bytes != null) _checkImage(sha256, bytes);
    return bytes;
  }

  Future<void> writeImage(
    String sha256,
    Uint8List bytes, {
    CancellationToken? cancellation,
  }) async {
    final name = _imageName(sha256);
    _checkSize(bytes, maximumImageBytes);
    _checkImage(sha256, bytes);
    if (await readImage(sha256, cancellation: cancellation) != null) return;
    final published = await _publish(
      _images,
      name,
      bytes,
      contentType: 'image/png',
      overwrite: false,
      cancellation: cancellation,
    );
    if (!published &&
        await readImage(sha256, cancellation: cancellation) == null) {
      throw _changed;
    }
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
    final extension = overwrite ? '.json' : '.png';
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

  static void _checkImage(String hash, Uint8List bytes) {
    if (sha256.convert(bytes).toString() != hash) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'WebDAV sync image digest did not match',
        retryable: false,
      );
    }
  }
}
