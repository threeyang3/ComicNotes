import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import 'library_sync_codec.dart';
import 'notes_sync_data.dart';
import 'reading_progress_sync.dart';
import 'source_sync_configs.dart';

class NutstoreSyncTarget {
  const NutstoreSyncTarget(this.sourceId, this.directory, this.deviceId);
  final SourceId sourceId;
  final SourceLocator directory;
  final String deviceId;

  String get displayPath {
    try {
      return Uri.decodeFull(directory.value.replaceFirst('webdav:', ''));
    } on FormatException {
      return directory.value;
    }
  }
}

class NutstoreSyncController extends ChangeNotifier {
  NutstoreSyncController({
    required this.settings,
    required this.notes,
    required this.catalog,
    required this.accounts,
    required this.registry,
    this.onLibraryMerged,
  }) {
    notes.store.onChanged = schedule;
    _changes = registry.changes.listen((_) {
      if (target == null || _disposed) return;
      notifyListeners();
      schedule();
    });
  }

  final File settings;
  final NotesSyncData notes;
  final SqliteLibraryCatalog catalog;
  final SourceAccountStore accounts;
  final SourceRegistry registry;
  final VoidCallback? onLibraryMerged;
  late final StreamSubscription<void> _changes;
  Timer? _outbound, _poll;
  CancellationController? _operation;
  bool _configuring = false;
  bool _disposed = false;
  NutstoreSyncTarget? _lastTarget;
  NutstoreSyncTarget? target;
  DateTime? lastSyncedAt;
  String? message;
  int libraryRevision = 0;
  int notesRevision = 0;

  bool get busy => _operation != null || _configuring;
  bool get wasConfigured => _lastTarget != null;

  bool canChooseFolder(SourceId id) =>
      registry.contains(id) &&
      accounts.all().any((row) => row.id == id && row.provider == 'nutstore') &&
      registry.require(id) is WebDavStorageSource;

  Future<void> restore() async {
    if (!settings.existsSync()) return;
    try {
      final value = jsonDecode(await settings.readAsString());
      if (value case {
        'version': 1,
        'source': final String source,
        'directory': final String directory,
        'device': final String device,
      } when _uuid.hasMatch(device)) {
        if (_disposed) return;
        _lastTarget = NutstoreSyncTarget(
          SourceId(source),
          SourceLocator(directory),
          device,
        );
        if (value['enabled'] != false) {
          target = _lastTarget;
          _startPolling();
        }
        notifyListeners();
        schedule();
        return;
      }
      throw const FormatException('Invalid Nutstore sync setting');
    } catch (_) {
      if (_disposed) return;
      message = '坚果云同步设置无法读取，请重新选择目录。';
      notifyListeners();
    }
  }

  Future<void> chooseFolder(SourceId source, SourceLocator directory) async {
    if (busy || _disposed || !canChooseFolder(source)) return;
    _configuring = true;
    notifyListeners();
    try {
      final selected = NutstoreSyncTarget(
        source,
        directory,
        _lastTarget?.deviceId ?? generateUuidV4(),
      );
      await _saveTarget(selected, enabled: true);
      if (_disposed) return;
      _lastTarget = target = selected;
      lastSyncedAt = null;
      message = null;
      _startPolling();
    } on FileSystemException {
      message = '无法保存坚果云同步设置，请检查本机资料库权限。';
      return;
    } finally {
      _configuring = false;
      if (!_disposed) notifyListeners();
    }
    await syncNow();
  }

  Future<void> disable() async {
    final current = target;
    if (busy || _disposed || current == null) return;
    _configuring = true;
    notifyListeners();
    try {
      await _saveTarget(current, enabled: false);
      if (_disposed) return;
      _outbound?.cancel();
      _poll?.cancel();
      target = null;
      message = null;
      lastSyncedAt = null;
    } on FileSystemException {
      message = '无法停用坚果云同步，请检查本机资料库权限。';
    } finally {
      _configuring = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _saveTarget(
    NutstoreSyncTarget value, {
    required bool enabled,
  }) async {
    final temp = File('${settings.path}.tmp');
    await temp.parent.create(recursive: true);
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'source': value.sourceId.value,
        'directory': value.directory.value,
        'device': value.deviceId,
        'enabled': enabled,
      }),
      flush: true,
    );
    await temp.rename(settings.path);
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(
      const Duration(minutes: 2),
      (_) => unawaited(syncNow()),
    );
  }

  void schedule() {
    final current = target;
    if (_disposed || current == null || !canChooseFolder(current.sourceId)) {
      return;
    }
    _outbound?.cancel();
    _outbound = Timer(const Duration(seconds: 8), () => unawaited(syncNow()));
  }

  Future<void> syncNow() async {
    final current = target;
    if (_disposed || busy || current == null) return;
    if (!canChooseFolder(current.sourceId)) {
      message = '等待连接原来的坚果云账号。';
      notifyListeners();
      return;
    }
    final source = registry.require(current.sourceId) as WebDavStorageSource;
    final operation = _operation = CancellationController();
    final token = operation.token;
    final removeSession = source.session.cancellation.onCancel(
      operation.cancel,
    );
    message = null;
    notifyListeners();
    try {
      final store = source.syncStorage(current.directory);
      await store.ensureDirectories(cancellation: token);
      await _exchange(
        store,
        'manjian-progress-${current.deviceId}.json',
        token,
      );
      token.throwIfCancelled();
      lastSyncedAt = DateTime.now();
    } on SourceException catch (error) {
      message = switch (error.kind) {
        SourceErrorKind.unauthorized => '坚果云连接已失效，请重新连接。',
        SourceErrorKind.forbidden => '无法写入该目录，请选择你可编辑的坚果云文件夹。',
        SourceErrorKind.offline => '当前离线，本机改动会保留。',
        SourceErrorKind.timeout => '坚果云响应超时，请稍后重试。',
        SourceErrorKind.cancelled => '同步已中断，请确认坚果云连接。',
        _ => '坚果云未能完成读写，请稍后重试。',
      };
    } on FormatException {
      message = '同步已暂停。目录中有无法识别或已损坏的同步文件，原文件已保留。';
    } catch (_) {
      message = '同步未完成，本机资料可继续使用。';
    } finally {
      removeSession();
      _operation = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _exchange(
    WebDavSyncStorage store,
    String ownName,
    CancellationToken token,
  ) async {
    final names = await store.listManifests(cancellation: token);
    final snapshots = <_NutstoreSnapshot>[];
    String? ownText;
    // Validate the complete input before applying any record or publishing.
    for (final name in {...names, ownName}) {
      final bytes = await store.readManifest(name, cancellation: token);
      if (bytes == null) continue;
      final text = utf8.decode(bytes);
      snapshots.add(_NutstoreSnapshot.decode(text));
      if (name == ownName) ownText = text;
    }
    token.throwIfCancelled();

    final previousNotes = [for (final snapshot in snapshots) snapshot.notes];
    final noteChanges = await notes.merge(
      previousNotes,
      fetchAsset: (digest) => store.readImage(digest, cancellation: token),
      onCommittedChange: () => notesRevision++,
    );
    token.throwIfCancelled();

    final tombstones = <DocumentId>{
      for (final snapshot in snapshots) ...snapshot.libraryDeleted,
    };
    final incomingLibrary = <LibraryEntry>[
      for (final snapshot in snapshots) ...snapshot.library,
    ];
    final incomingProgress = <ProgressSyncIdentity, ProgressSyncValue>{};
    var configChanges = 0;
    for (final snapshot in snapshots) {
      mergeLatestReadingProgress(incomingProgress, snapshot.progress);
      configChanges += mergeSourceSyncConfigs(accounts, snapshot.accounts);
    }
    final deletions = tombstones.isEmpty
        ? 0
        : catalog.mergeLibraryDeletions(tombstones);
    final additions = incomingLibrary.isEmpty
        ? 0
        : catalog.mergeLibraryEntries(incomingLibrary);
    final progress = catalog.mergeReadingProgress(incomingProgress);
    if (deletions + additions + progress + configChanges > 0) libraryRevision++;
    if (deletions + additions > 0) onLibraryMerged?.call();

    final outgoingNotes = await notes.snapshot(
      previous: previousNotes,
      uploadAsset: (digest, bytes) =>
          store.writeImage(digest, bytes, cancellation: token),
    );
    token.throwIfCancelled();
    final latest = {...incomingProgress};
    mergeLatestReadingProgress(latest, catalog.exportReadingProgress());
    final text = jsonEncode({
      'version': 1,
      'notes': outgoingNotes.toJson(),
      'reading': jsonDecode(
        encodeReadingSyncSnapshot(
          latest,
          library: encodeLibraryEntries(
            catalog.exportLibraryEntries(includeSynced: true),
          ),
          libraryDeleted: encodeLibraryDeletions(
            catalog.exportLibraryDeletions(),
          ),
        ),
      ),
      'accounts': exportSourceSyncConfigs(accounts),
    });
    if (text != ownText) {
      _NutstoreSnapshot.decode(text);
      await store.writeManifest(
        ownName,
        utf8.encode(text),
        replaceExisting: ownText != null,
        cancellation: token,
      );
    }
    if (noteChanges.conflicts > 0) {
      message = '检测到笔记编辑冲突，已保留本机版本。';
    } else if (noteChanges.pendingAttachments +
            outgoingNotes.missingAttachments >
        0) {
      message = '部分笔记图片暂不可用，稍后会再次检查。';
    }
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  @override
  void dispose() {
    _disposed = true;
    _operation?.cancel();
    _outbound?.cancel();
    _poll?.cancel();
    if (notes.store.onChanged == schedule) notes.store.onChanged = null;
    unawaited(_changes.cancel());
    super.dispose();
  }
}

class _NutstoreSnapshot {
  const _NutstoreSnapshot(
    this.notes,
    this.progress,
    this.library,
    this.libraryDeleted,
    this.accounts,
  );
  final NotesSyncManifest notes;
  final Map<ProgressSyncIdentity, ProgressSyncValue> progress;
  final List<LibraryEntry> library;
  final List<DocumentId> libraryDeleted;
  final List<Object?> accounts;

  factory _NutstoreSnapshot.decode(String text) {
    final payload = jsonDecode(text);
    if (payload
        case final Map<String, Object?> object &&
            {
              'version': final int version,
              'notes': final Map<String, Object?> notes,
              'reading': final Map<String, Object?> reading,
              'accounts': final List<Object?> accounts,
            } when version == 1 && object.length == 4) {
      final library = decodeReadingSyncPayload(reading);
      validateSourceSyncConfigs(accounts);
      return _NutstoreSnapshot(
        NotesSyncManifest.fromJson(notes),
        library.progress,
        library.library,
        library.libraryDeleted,
        accounts,
      );
    }
    throw const FormatException('Unknown Nutstore sync snapshot');
  }
}
