import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'library_sync_codec.dart';
import 'sync_timestamp.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class ReadingProgressSyncController extends ChangeNotifier {
  ReadingProgressSyncController({
    required this.catalog,
    ReadingProgressSyncTransport? transport,
    this.onLibraryMerged,
    bool enabled = true,
  }) : _transport = transport ?? const MacReadingProgressSyncTransport(),
       _enabled = enabled {
    if (supported) {
      catalog.onLocalProgressChanged = _scheduleSync;
      catalog.onLocalLibraryChanged = _libraryChanged;
    }
  }

  final SqliteLibraryCatalog catalog;
  final ReadingProgressSyncTransport _transport;
  final bool _enabled;
  final VoidCallback? onLibraryMerged;
  Timer? _poll, _outbound;
  bool _pollingPaused = false;
  bool _disposed = false;

  bool get supported => _enabled && _transport.supported;
  String? folderName;
  String? error;
  DateTime? lastSyncedAt;
  DateTime? _lastSuccessfulSyncAt;

  /// The most recent complete read or sync for the selected folder.
  DateTime? get lastSuccessfulSyncAt => _lastSuccessfulSyncAt;
  bool busy = false;
  bool waitingForICloud = false;
  bool librarySyncEnabled = false;
  bool nutstoreActive = false;
  int revision = 0;

  Future<void> restore() => _run(() async {
    folderName = await _transport.folderName();
    _lastSuccessfulSyncAt = null;
    if (!_disposed && folderName != null) {
      final transport = _transport;
      if (transport is ReadingSyncHistoryPreferences) {
        try {
          _lastSuccessfulSyncAt =
              await (transport as ReadingSyncHistoryPreferences)
                  .readLastSuccessfulSyncAt();
        } on Exception {
          // The optional history must not prevent the folder from restoring.
        }
      }
      await _readLibrarySyncPreference();
      _startPolling();
      if (!nutstoreActive) await _sync();
    }
  });

  Future<void> _readLibrarySyncPreference() async {
    final preferences = _transport;
    librarySyncEnabled =
        preferences is LibrarySyncPreferences &&
        await (preferences as LibrarySyncPreferences).readLibrarySyncEnabled();
  }

  Future<void> chooseFolder() => _run(() async {
    final selected = await _transport.chooseFolder();
    if (_disposed || selected == null) return;
    folderName = selected;
    librarySyncEnabled = false;
    lastSyncedAt = null;
    _lastSuccessfulSyncAt = null;
    waitingForICloud = false;
    _startPolling();
    await _sync();
  });

  Future<void> setLibrarySyncEnabled(bool enabled) => _run(() async {
    final preferences = _transport;
    if (folderName == null ||
        preferences is! LibrarySyncPreferences ||
        enabled == librarySyncEnabled) {
      return;
    }
    await (preferences as LibrarySyncPreferences).writeLibrarySyncEnabled(
      enabled,
    );
    librarySyncEnabled = enabled;
    if (enabled) await _sync();
  });

  Future<void> syncNow() =>
      folderName == null ? Future<void>.value() : _run(_sync);

  void setNutstoreActive(bool active) {
    if (nutstoreActive == active) return;
    nutstoreActive = active;
    _outbound?.cancel();
    _startPolling();
    if (!_disposed) notifyListeners();
  }

  Future<void> disable() => _run(() async {
    await _transport.disable();
    _poll?.cancel();
    _outbound?.cancel();
    folderName = null;
    librarySyncEnabled = false;
    lastSyncedAt = null;
    _lastSuccessfulSyncAt = null;
    waitingForICloud = false;
  });

  /// Pauses periodic sync while keeping manual and change-driven sync available.
  void setPollingPaused(bool paused) {
    if (_disposed || _pollingPaused == paused) return;
    _pollingPaused = paused;
    _startPolling();
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = null;
    if (_disposed || _pollingPaused || nutstoreActive || folderName == null) {
      return;
    }
    _poll = Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(syncNow()),
    );
  }

  void _libraryChanged() {
    if (librarySyncEnabled) _scheduleSync();
  }

  void _scheduleSync() {
    if (folderName == null || nutstoreActive) return;
    _outbound?.cancel();
    _outbound = Timer(const Duration(seconds: 3), () => unawaited(syncNow()));
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (!supported || busy || _disposed) return;
    busy = true;
    notifyListeners();
    try {
      error = null;
      await operation();
    } on PlatformException catch (exception) {
      error = exception.message ?? tr('无法访问同步文件夹，请重新选择。');
    } on FormatException {
      error = tr('这台 Mac 的同步文件无法读取。请保留原文件并检查同步文件夹。');
    } catch (_) {
      error = tr('无法完成 iCloud 同步，请稍后重试。');
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _sync() async {
    final batch = await _transport.readSnapshots();
    if (_disposed) return;
    waitingForICloud = batch.pending || batch.ownPending;
    final own = batch.ownSnapshot == null
        ? null
        : decodeReadingSyncSnapshot(batch.ownSnapshot!);
    final incomingProgress = {...?own?.progress};
    final incomingLibrary = <LibraryEntry>[
      if (librarySyncEnabled) ...?own?.library,
    ];
    final incomingDeleted = <DocumentId>{
      if (librarySyncEnabled) ...?own?.libraryDeleted,
    };
    for (final snapshot in batch.peers) {
      try {
        final peer = decodeReadingSyncSnapshot(snapshot);
        mergeLatestReadingProgress(incomingProgress, peer.progress);
        if (librarySyncEnabled) {
          incomingLibrary.addAll(peer.library);
          incomingDeleted.addAll(peer.libraryDeleted);
        }
      } on FormatException {
        error = tr('有一份其他设备的同步数据无法读取，已跳过。');
      }
    }
    final deletionChanges = incomingDeleted.isEmpty
        ? 0
        : catalog.mergeLibraryDeletions(incomingDeleted);
    final libraryChanges = incomingLibrary.isEmpty
        ? 0
        : catalog.mergeLibraryEntries(incomingLibrary);
    if (deletionChanges > 0 || libraryChanges > 0) onLibraryMerged?.call();
    final progressChanges = catalog.mergeReadingProgress(incomingProgress);
    if (deletionChanges > 0 || libraryChanges > 0 || progressChanges > 0) {
      revision++;
    }
    if (!batch.ownPending && !nutstoreActive) {
      // Keep this Mac's already published history even if a comic is removed
      // from its library. A different Mac can still recover that progress.
      final outgoingProgress = own?.progress ?? {};
      mergeLatestReadingProgress(
        outgoingProgress,
        catalog.exportReadingProgress(),
      );
      final librarySections = librarySyncEnabled
          ? _exportLibrarySections(own?.library ?? const [])
          : own?.librarySections ?? const <String, Object?>{};
      if (outgoingProgress.isNotEmpty || librarySections.isNotEmpty) {
        final snapshot = jsonEncode(
          encodeReadingSyncPayload(outgoingProgress, librarySections),
        );
        if (snapshot != batch.ownSnapshot) {
          await _transport.writeSnapshot(snapshot);
        }
      }
    }
    if (_disposed) return;
    final completedAt = lastSyncedAt = DateTime.now();
    if (!waitingForICloud && error == null) {
      _lastSuccessfulSyncAt = completedAt;
      final transport = _transport;
      if (transport is ReadingSyncHistoryPreferences) {
        try {
          await (transport as ReadingSyncHistoryPreferences)
              .writeLastSuccessfulSyncAt(completedAt);
        } on Exception {
          // The sync succeeded. Keep its time available in this session.
        }
      }
    }
  }

  Map<String, Object?> _exportLibrarySections(List<LibraryEntry> published) {
    final deleted = catalog.exportLibraryDeletions().toSet();
    final local = catalog.exportLibraryEntries().toList();
    final localIds = local.map((entry) => entry.document.id).toSet();
    return {
      'library': encodeLibraryEntries([
        ...local,
        // A rebuilt database restores this Mac's earlier entries as mirrors.
        // Keep them in this snapshot until their document is permanently deleted.
        for (final entry in published)
          if (!localIds.contains(entry.document.id) &&
              !deleted.contains(entry.document.id))
            entry,
      ]),
      'libraryDeleted': encodeLibraryDeletions(deleted),
    };
  }

  @override
  void dispose() {
    _disposed = true;
    if (catalog.onLocalProgressChanged == _scheduleSync) {
      catalog.onLocalProgressChanged = null;
    }
    if (catalog.onLocalLibraryChanged == _libraryChanged) {
      catalog.onLocalLibraryChanged = null;
    }
    _poll?.cancel();
    _outbound?.cancel();
    super.dispose();
  }
}

class ProgressSyncSnapshots {
  const ProgressSyncSnapshots({
    this.ownSnapshot,
    this.peers = const [],
    this.pending = false,
    this.ownPending = false,
  });

  final String? ownSnapshot;
  final List<String> peers;
  final bool pending;
  final bool ownPending;
}

abstract interface class ReadingProgressSyncTransport {
  bool get supported;
  Future<String?> folderName();
  Future<String?> chooseFolder();
  Future<ProgressSyncSnapshots> readSnapshots();
  Future<void> writeSnapshot(String snapshot);
  Future<void> disable();
}

abstract interface class LibrarySyncPreferences {
  Future<bool> readLibrarySyncEnabled();
  Future<void> writeLibrarySyncEnabled(bool enabled);
}

abstract interface class ReadingSyncHistoryPreferences {
  Future<DateTime?> readLastSuccessfulSyncAt();
  Future<void> writeLastSuccessfulSyncAt(DateTime value);
}

class MacReadingProgressSyncTransport
    implements
        ReadingProgressSyncTransport,
        LibrarySyncPreferences,
        ReadingSyncHistoryPreferences {
  const MacReadingProgressSyncTransport();
  static const _channel = MethodChannel('comicnotes/reading-progress-sync');

  @override
  bool get supported => Platform.isMacOS;
  @override
  Future<String?> folderName() => _channel.invokeMethod<String>('folderName');
  @override
  Future<String?> chooseFolder() =>
      _channel.invokeMethod<String>('chooseFolder');
  @override
  Future<void> writeSnapshot(String snapshot) =>
      _channel.invokeMethod<void>('writeSnapshot', snapshot);
  @override
  Future<void> disable() => _channel.invokeMethod<void>('disable');
  @override
  Future<bool> readLibrarySyncEnabled() async =>
      await _channel.invokeMethod<bool>('librarySyncEnabled') ?? false;
  @override
  Future<void> writeLibrarySyncEnabled(bool enabled) =>
      _channel.invokeMethod<void>('setLibrarySyncEnabled', enabled);
  @override
  Future<DateTime?> readLastSuccessfulSyncAt() async {
    final value = await _channel.invokeMethod<String>('lastSuccessfulSyncAt');
    return value == null ? null : DateTime.tryParse(value);
  }

  @override
  Future<void> writeLastSuccessfulSyncAt(DateTime value) =>
      _channel.invokeMethod<void>(
        'recordSuccessfulSync',
        value.toUtc().toIso8601String(),
      );

  @override
  Future<ProgressSyncSnapshots> readSnapshots() async {
    final data = (await _channel.invokeMapMethod<String, Object?>(
      'readSnapshots',
    ))!;
    return ProgressSyncSnapshots(
      ownSnapshot: data['ownSnapshot'] as String?,
      peers: (data['peers'] as List<Object?>).cast<String>(),
      pending: data['pending'] == true,
      ownPending: data['ownPending'] == true,
    );
  }
}

void mergeLatestReadingProgress(
  Map<ProgressSyncIdentity, ProgressSyncValue> into,
  Map<ProgressSyncIdentity, ProgressSyncValue> incoming,
) {
  for (final entry in incoming.entries) {
    final current = into[entry.key];
    if (current == null ||
        compareReadingProgressForSync(entry.value, current) > 0) {
      into[entry.key] = entry.value;
    }
  }
}

typedef ReadingSyncSnapshot = ({
  Map<ProgressSyncIdentity, ProgressSyncValue> progress,
  List<LibraryEntry> library,
  List<DocumentId> libraryDeleted,
  Map<String, Object?> librarySections,
});

ReadingSyncSnapshot decodeReadingSyncSnapshot(String text) =>
    decodeReadingSyncPayload(jsonDecode(text));

ReadingSyncSnapshot decodeReadingSyncPayload(Object? decoded) {
  if (decoded
      case final Map<String, Object?> object &&
          {'version': final int version, 'progress': final List<Object?> rows}
      when version == 1 &&
          object.keys.every(
            const {'version', 'progress', 'library', 'libraryDeleted'}.contains,
          )) {
    final librarySection = object['library'];
    final deletedSection = object['libraryDeleted'];
    final library = librarySection == null
        ? const <LibraryEntry>[]
        : decodeLibraryEntries(librarySection);
    final deleted = deletedSection == null
        ? const <DocumentId>[]
        : decodeLibraryDeletions(deletedSection);
    final deletedIds = deleted.toSet();
    if (library.any((entry) => deletedIds.contains(entry.document.id))) {
      throw const FormatException('Library entries include deleted documents');
    }
    final values = <ProgressSyncIdentity, ProgressSyncValue>{};
    for (final row in rows) {
      if (row case [
        final String format,
        final String fingerprint,
        final int pageCount,
        final int index,
        final bool completed,
        final String time,
      ]) {
        final key = (
          format: format,
          fingerprint: fingerprint,
          pageCount: pageCount,
        );
        final date = readSyncTimestamp(time);
        if (canSyncReadingProgress(key) && index >= 0 && index < pageCount) {
          final value = (
            pageIndex: index,
            completed: completed,
            updatedAt: date,
          );
          final current = values[key];
          if (current != null && current != value) {
            throw const FormatException('Conflicting reading progress rows');
          }
          values[key] = value;
          continue;
        }
      }
      throw const FormatException('Invalid reading progress');
    }
    return (
      progress: values,
      library: library,
      libraryDeleted: deleted,
      librarySections: {
        if (object.containsKey('library')) 'library': librarySection,
        if (object.containsKey('libraryDeleted'))
          'libraryDeleted': deletedSection,
      },
    );
  }
  throw const FormatException('Unknown reading progress snapshot');
}

String encodeReadingSyncSnapshot(
  Map<ProgressSyncIdentity, ProgressSyncValue> values, {
  List<Map<String, Object?>>? library,
  List<String>? libraryDeleted,
}) => jsonEncode(
  encodeReadingSyncPayload(values, {
    'library': ?library,
    'libraryDeleted': ?libraryDeleted,
  }),
);

Map<String, Object?> encodeReadingSyncPayload(
  Map<ProgressSyncIdentity, ProgressSyncValue> values,
  Map<String, Object?> librarySections,
) {
  final entries = values.entries.toList()
    ..sort((a, b) {
      final byFormat = a.key.format.compareTo(b.key.format);
      if (byFormat != 0) return byFormat;
      final byFingerprint = a.key.fingerprint.compareTo(b.key.fingerprint);
      if (byFingerprint != 0) return byFingerprint;
      return a.key.pageCount.compareTo(b.key.pageCount);
    });
  return {
    'version': 1,
    ...librarySections,
    'progress': [
      for (final entry in entries)
        [
          entry.key.format,
          entry.key.fingerprint,
          entry.key.pageCount,
          entry.value.pageIndex,
          entry.value.completed,
          entry.value.updatedAt.toUtc().toIso8601String(),
        ],
    ],
  };
}
