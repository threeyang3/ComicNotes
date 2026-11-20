part of 'reading_statistics_store.dart';

/// Holds checkpoints whose database writes failed. An atomic replacement
/// keeps the previous successfully staged snapshot usable after a crash.
final class _ReadingCheckpointRecovery {
  final pending =
      <
        (String, String),
        ({ReadingTimeSession session, bool previouslySaved})
      >{};
  File? _file;
  String? _writerId;
  bool _readFailed = false, _durable = false;

  bool get hasUnsaved => _readFailed || (!_durable && pending.isNotEmpty);

  void open(File file, String writerId) {
    _file = file;
    _writerId = writerId;
    _load();
  }

  void reloadIfFailed() {
    if (_readFailed) _load();
    if (!_durable && pending.isNotEmpty) _write();
  }

  void _load() {
    final file = _file!;
    final mergeInMemory = pending.isNotEmpty;
    try {
      if (file.existsSync()) {
        if (file.lengthSync() > SqlitePersonalDataStore.maximumBytes) {
          throw const FormatException('Reading checkpoints are too large');
        }
        final json = jsonDecode(file.readAsStringSync());
        if (json is! Map ||
            json['version'] != 1 ||
            json['writerId'] is! String ||
            json['records'] is! List) {
          throw const FormatException('Invalid staged reading checkpoints');
        }
        if (json['writerId'] == _writerId) {
          final records = json['records'] as List;
          final loaded = [
            for (final record in records)
              (
                session: _timeFromSync(record['id'], record['value']),
                previouslySaved: record['previouslySaved'] as bool,
              ),
          ];
          for (final record in loaded) {
            _remember(record.session, record.previouslySaved);
          }
        }
      }
      _readFailed = false;
      _durable = !mergeInMemory;
      if (mergeInMemory) _write();
    } catch (_) {
      // Leave the on-disk file intact until it can be read and validated.
      _readFailed = true;
    }
  }

  void retain(ReadingTimeSession session, {required bool previouslySaved}) {
    _remember(session, previouslySaved);
    _write();
  }

  void _remember(ReadingTimeSession session, bool previouslySaved) {
    final key = (session.id, session.localDay);
    final existing = pending[key];
    pending[key] = (
      session:
          existing != null &&
              existing.session.elapsedMilliseconds > session.elapsedMilliseconds
          ? existing.session
          : session,
      previouslySaved: previouslySaved || existing?.previouslySaved == true,
    );
  }

  void clearThrough(ReadingTimeSession session) {
    final key = (session.id, session.localDay);
    final staged = pending[key]?.session;
    if (staged == null ||
        staged.elapsedMilliseconds > session.elapsedMilliseconds) {
      return;
    }
    pending.remove(key);
    _write();
  }

  void _write() {
    final file = _file;
    _durable = false;
    if (file == null || _readFailed) return;
    try {
      if (pending.isEmpty) {
        if (file.existsSync()) file.deleteSync();
      } else {
        for (final record in pending.values) {
          _validateTimeSyncValue(
            _timeSyncId(record.session),
            _timeSyncValue(record.session),
          );
        }
        final bytes = utf8.encode(
          jsonEncode({
            'version': 1,
            'writerId': _writerId,
            'records': [
              for (final record in pending.values)
                {
                  'id': _timeSyncId(record.session),
                  'value': _timeSyncValue(record.session),
                  'previouslySaved': record.previouslySaved,
                },
            ],
          }),
        );
        if (bytes.length > SqlitePersonalDataStore.maximumBytes) return;
        file.parent.createSync(recursive: true);
        final temporary = File('${file.path}.${generateUuidV4()}.tmp');
        try {
          temporary.writeAsBytesSync(bytes, flush: true);
          temporary.renameSync(file.path);
        } finally {
          if (temporary.existsSync()) temporary.deleteSync();
        }
      }
      _durable = true;
    } catch (_) {
      // Callers indicate that the newest checkpoint is still only in memory.
    }
  }
}
