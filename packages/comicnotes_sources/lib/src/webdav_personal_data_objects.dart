part of 'webdav_storage_source.dart';

const _personalObjectUuid =
    r'[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}';
final _personalObjectId = RegExp('^$_personalObjectUuid-[0-9a-f]{64}\$');
final _personalObjectShard = RegExp(r'^[0-9a-f]$');
final _personalObjectStaging = RegExp(
  r'^manjian-pending-' + _personalObjectUuid + r'\.json$',
);
const _unreferencedFile = 'unreferenced.json';
const _collectionInterval = Duration(days: 1);
const _objectGrace = Duration(days: 7);

extension PersonalDataObjectStorage on WebDavSyncStorage {
  Future<Uint8List?> readPersonalDataObject(
    String manifest,
    String id, {
    CancellationToken? cancellation,
  }) {
    final name = _objectFile(id);
    return _readManifestPayload(
      name,
      cancellation,
      directory: [..._deviceObjectDirectory(manifest), id[0]],
    );
  }

  /// The caller assigns fresh object names or retains references from its
  /// current verified head. Even identical retired content gets a fresh name.
  Future<void> writePersonalDataObjects(
    String manifest,
    Map<String, Uint8List> objects, {
    CancellationToken? cancellation,
  }) async {
    if (objects.isEmpty) return;
    final directory = _deviceObjectDirectory(manifest);
    await _ensureDirectory(
      directory.sublist(0, directory.length - 1),
      cancellation,
    );
    await _ensureDirectory(directory, cancellation);
    final shards = <String>{};
    for (final MapEntry(key: id, value: bytes) in objects.entries) {
      final name = _objectFile(id);
      WebDavSyncStorage._checkSize(
        bytes,
        WebDavSyncStorage.maximumManifestBytes,
      );
      if (!id.endsWith(sha256.convert(bytes).toString())) throw _changed;
      final shard = [...directory, id[0]];
      if (shards.add(id[0])) await _ensureDirectory(shard, cancellation);
      if (!await _publish(
        shard,
        name,
        bytes,
        contentType: 'application/json; charset=utf-8',
        overwrite: false,
        cancellation: cancellation,
      )) {
        throw _changed;
      }
    }
  }

  /// Run only for the local device, after reading all current heads and
  /// finishing publication, in the same serialized sync operation. No other
  /// device can name objects in this namespace, and retired names never return.
  /// Persist the *observation* of absence so a long-lived object is protected
  /// for the full grace period after retirement, including across app restarts.
  Future<void> collectPersonalDataObjects(
    String manifest,
    Set<String> referenced, {
    required DateTime now,
    CancellationToken? cancellation,
  }) async {
    final directory = _deviceObjectDirectory(manifest);
    final last = _lastPersonalObjectCollection[manifest];
    if (last != null && now.difference(last) < _collectionInterval) return;
    _lastPersonalObjectCollection[manifest] = now;
    final List<SourceEntry> listing;
    try {
      listing = await _source._list(
        _locator(directory, SourceEntryKind.directory),
        cancellation,
        allowRedirects: false,
      );
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound) rethrow;
      return;
    }

    final unreferenced = <(String, String)>[];
    final cappedShards = <String>{};
    for (final shard in listing) {
      if (shard.kind != SourceEntryKind.directory ||
          !_personalObjectShard.hasMatch(shard.name)) {
        continue;
      }
      final List<SourceEntry> entries;
      try {
        entries = await _source._list(
          _locator([...directory, shard.name], SourceEntryKind.directory),
          cancellation,
          allowRedirects: false,
        );
      } on SourceException catch (error) {
        if (!identical(error, WebDavStorageSource.directoryLimit)) rethrow;
        cappedShards.add(shard.name);
        continue;
      }
      for (final file in entries) {
        if (file.kind != SourceEntryKind.file ||
            !_isManagedObjectFile(shard.name, file.name)) {
          continue;
        }
        final id = file.name.substring(0, file.name.length - '.json'.length);
        if (!referenced.contains(id)) unreferenced.add((shard.name, file.name));
      }
    }

    final previous = await _readUnreferenced(directory, cancellation);
    final remaining = {
      for (final entry in previous.entries)
        if (cappedShards.contains(entry.key[0])) entry.key: entry.value,
    };
    final cutoff = now.subtract(_objectGrace).millisecondsSinceEpoch;
    for (final (shard, file) in unreferenced) {
      final key = '$shard/$file';
      final firstSeen = previous[key];
      if (firstSeen == null || firstSeen > cutoff) {
        remaining[key] = firstSeen ?? now.millisecondsSinceEpoch;
        continue;
      }
      await _request(
        'DELETE',
        _locator([...directory, shard, file], SourceEntryKind.file),
        status: HttpStatus.noContent,
        alternateStatuses: const {HttpStatus.ok, HttpStatus.notFound},
        cancellation: cancellation,
      );
      _forgetManifest('${directory.join('/')}/$shard/$file');
    }

    if (remaining.length == previous.length &&
        remaining.entries.every(
          (entry) => previous[entry.key] == entry.value,
        )) {
      return;
    }
    final state = utf8.encode(jsonEncode({'version': 1, 'objects': remaining}));
    WebDavSyncStorage._checkSize(state, WebDavSyncStorage.maximumManifestBytes);
    await _request(
      'PUT',
      _locator([...directory, _unreferencedFile], SourceEntryKind.file),
      status: HttpStatus.noContent,
      alternateStatuses: const {HttpStatus.ok, HttpStatus.created},
      headers: {
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
      },
      body: state,
      cancellation: cancellation,
    );
  }

  Future<Map<String, int>> _readUnreferenced(
    List<String> directory,
    CancellationToken? cancellation,
  ) async {
    final bytes = await _read(
      directory,
      _unreferencedFile,
      WebDavSyncStorage.maximumManifestBytes,
      cancellation,
    );
    if (bytes == null) return const {};
    final raw = jsonDecode(utf8.decode(bytes));
    if (raw case {
      'version': 1,
      'objects': final Map<String, Object?> objects,
    } when raw.length == 2) {
      final dates = <String, int>{};
      for (final entry in objects.entries) {
        if (entry.key.split('/') case [final shard, final file]
            when _personalObjectShard.hasMatch(shard) &&
                _isManagedObjectFile(shard, file) &&
                entry.value is int &&
                (entry.value as int) > 0) {
          dates[entry.key] = entry.value as int;
          continue;
        }
        throw const FormatException('Invalid personal data collection state');
      }
      return dates;
    }
    throw const FormatException('Invalid personal data collection state');
  }

  List<String> _deviceObjectDirectory(String manifest) {
    final checked = WebDavSyncStorage._checkManifest(
      manifest,
      WebDavSyncStorage._personalDataManifestName,
    );
    return [
      ..._directory,
      'personal-data-objects',
      checked.substring(
        'manjian-personal-data-'.length,
        checked.length - '.json'.length,
      ),
    ];
  }
}

String _objectFile(String id) {
  if (!WebDavSyncStorage.isPersonalDataObjectId(id)) {
    throw const FormatException('Invalid personal data object ID');
  }
  return '$id.json';
}

bool _isManagedObjectFile(String shard, String file) =>
    _personalObjectStaging.hasMatch(file) ||
    (file.startsWith(shard) &&
        file.endsWith('.json') &&
        WebDavSyncStorage.isPersonalDataObjectId(
          file.substring(0, file.length - '.json'.length),
        ));
