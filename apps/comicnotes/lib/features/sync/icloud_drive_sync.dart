import 'dart:async';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../privacy/private_library_store.dart';
import 'drive_sync_report.dart';
import 'notes_sync_data.dart';
import 'personal_data_sync_data.dart';
import 'epub_study_sync_data.dart';
import 'nutstore_sync.dart';
import 'portable_library_archive.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Uses the selected folder for sync data and the readable library files.
class ICloudDriveSyncController extends ChangeNotifier {
  ICloudDriveSyncController({
    required File settings,
    required NotesSyncData notes,
    required SqliteLibraryCatalog catalog,
    required SourceAccountStore accounts,
    required SourceRegistry registry,
    required NutstoreSyncController nutstore,
    VoidCallback? onLibraryMerged,
    VoidCallback? onAccountsMerged,
    bool quarkAccountSyncEnabled = false,
    PortableLibraryArchive? portableArchive,
    MethodChannel channel = const MethodChannel('comicnotes/icloud-drive-sync'),
  }) : _nutstore = nutstore,
       _portableArchive = portableArchive {
    _folder = _ICloudDriveFolder(
      channel,
      onAccessLost: () {
        _folderName = null;
        _changed();
      },
    );
    _source = WebDavStorageSource.forFolderSync(id: _sourceId, folder: _folder);
    _engine = NutstoreSyncController(
      settings: settings,
      notes: notes,
      catalog: catalog,
      accounts: accounts,
      registry: registry,
      folderSource: _source,
      reviewPrivacy: nutstore.reviewPrivacy,
      canUseBackend: () => folderName != null && !blockedByNutstore,
      onLibraryMerged: onLibraryMerged,
      onAccountsMerged: onAccountsMerged,
      quarkAccountSyncEnabled: quarkAccountSyncEnabled,
    );
    _engine.addListener(_changed);
    _nutstore.addListener(_changed);
  }

  static const _sourceId = SourceId('icloud-drive-sync');
  static const settingsFileName = 'icloud-sync.json';

  final NutstoreSyncController _nutstore;
  final PortableLibraryArchive? _portableArchive;
  DateTime? _archivedSync;
  int _scopeEpoch = 0;
  late final _ICloudDriveFolder _folder;
  late final WebDavStorageSource _source;
  late final NutstoreSyncController _engine;
  bool _authorizing = false;
  bool _disposed = false;
  String? _folderName;
  String? _authorizationError;

  String? get folderName => _folderName;
  String? get message => _authorizationError ?? _engine.message;
  bool get enabled => _engine.target != null;
  bool get busy => _authorizing || _engine.busy;
  bool get syncing => _engine.syncing;
  bool get blockedByNutstore => _nutstore.target != null || _nutstore.busy;
  bool get blocksNutstore => enabled || _authorizing;
  bool get canChooseFolder =>
      !busy && !blockedByNutstore && (!enabled || folderName == null);
  bool get canSyncNow => enabled && !busy && !blockedByNutstore;
  DriveSyncReport? get lastReport => _engine.lastReport;
  DriveConflictResolver? get conflictResolver =>
      enabled && !blockedByNutstore ? _engine : null;
  DateTime? get lastSuccessfulSyncAt => _engine.lastSuccessfulSyncAt;
  int get libraryRevision => _engine.libraryRevision;
  int get notesRevision => _engine.notesRevision;

  EpubStudySyncData? get readingData => _engine.readingData;
  void attachReadingData(EpubStudySyncData? data) =>
      _engine.attachReadingData(data);

  PersonalDataSyncData? get personalData => _engine.personalData;
  void attachPersonalData(PersonalDataSyncData? data) =>
      _engine.attachPersonalData(data);

  void attachPrivateLibrary(PrivateLibraryStore? data) =>
      _engine.attachPrivateLibrary(data);

  Future<void> restore() async {
    if (blockedByNutstore || !await _engine.settings.exists() || _disposed) {
      return;
    }
    try {
      _folderName = await _folder.status();
    } on PlatformException {
      _folderName = null;
    } on MissingPluginException {
      _folderName = null;
    }
    if (_disposed) return;
    await _engine.restore();
    if (enabled && folderName == null) {
      _authorizationError = tr('请重新授权访问原来的 iCloud Drive 文件夹。');
    }
    _changed();
  }

  Future<void> chooseFolder() async {
    if (!canChooseFolder) return;
    _scopeEpoch++;
    _authorizing = true;
    _authorizationError = null;
    _changed();
    try {
      final selected = await _folder.choose();
      if (_disposed || selected == null) return;
      _folderName = selected;
      await _engine.chooseFolder(
        _sourceId,
        WebDavStorageSource.root,
        resetSyncHistory: true,
      );
    } on PlatformException catch (error) {
      _authorizationError = switch (error.code) {
        'not_icloud_folder' => tr('请选择 iCloud Drive 内的专用文件夹。'),
        'folder_unavailable' => tr('无法访问所选文件夹，请检查 iCloud Drive 后重试。'),
        _ => tr('无法打开 iCloud Drive 文件夹，请稍后重试。'),
      };
    } on MissingPluginException {
      _authorizationError = tr('此版本无法使用 iCloud Drive 文件夹。');
    } finally {
      _authorizing = false;
      _changed();
    }
  }

  Future<void> syncNow() async {
    if (!canSyncNow) return;
    _authorizing = true;
    _authorizationError = null;
    _changed();
    try {
      _folderName = await _folder.status();
      if (_disposed) return;
      if (folderName == null) {
        _authorizationError = tr('请重新授权访问原来的 iCloud Drive 文件夹。');
        return;
      }
      await _engine.syncNow();
    } on PlatformException {
      _authorizationError = tr('无法检查 iCloud Drive 文件夹，请稍后重试。');
    } on MissingPluginException {
      _authorizationError = tr('此版本无法使用 iCloud Drive 文件夹。');
    } finally {
      _authorizing = false;
      _changed();
    }
  }

  Future<void> disable() async {
    if (!enabled || busy) return;
    _scopeEpoch++;
    _authorizationError = null;
    await _engine.disable();
  }

  void schedule() => _engine.schedule();

  void setPollingPaused(bool paused) => _engine.setPollingPaused(paused);

  void _changed() {
    if (_disposed) return;
    final target = _engine.target;
    final success = _engine.lastSuccessfulSyncAt;
    final archive = _portableArchive;
    if (archive != null &&
        folderName != null &&
        target != null &&
        success != null &&
        success != _archivedSync &&
        !_engine.busy) {
      _archivedSync = success;
      final epoch = _scopeEpoch;
      bool stillAuthorized() =>
          !_disposed && enabled && folderName != null && epoch == _scopeEpoch;
      final output = _folder.restrictedTo(stillAuthorized);
      archive.scheduleLocal();
      unawaited(
        archive.refreshCloud(
          output,
          output.replaceIfMatches,
          target.deviceId,
          stillAuthorized: stillAuthorized,
        ),
      );
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _nutstore.removeListener(_changed);
    _engine.removeListener(_changed);
    _engine.dispose();
    _source.dispose();
    super.dispose();
  }
}

final class _ICloudDriveFolder implements SyncFolderAccess {
  const _ICloudDriveFolder(
    this._channel, {
    required this.onAccessLost,
    bool Function()? stillAuthorized,
  }) : _stillAuthorized = stillAuthorized;
  final MethodChannel _channel;
  final VoidCallback onAccessLost;
  final bool Function()? _stillAuthorized;

  _ICloudDriveFolder restrictedTo(bool Function() stillAuthorized) =>
      _ICloudDriveFolder(
        _channel,
        onAccessLost: onAccessLost,
        stillAuthorized: stillAuthorized,
      );

  Future<String?> choose() => _name('choose');
  Future<String?> status() => _name('status');

  Future<String?> _name(String method) async {
    final detail = await _channel.invokeMapMethod<String, Object?>(method);
    final name = detail?['name'];
    return name is String && name.isNotEmpty ? name : null;
  }

  @override
  Future<List<SyncFolderEntry>?> list(List<String> path) async {
    final rows = await _invoke<List<Object?>>('list', path);
    if (rows == null) return null;
    return [
      for (final row in rows)
        switch (row) {
          {'name': final String name, 'directory': final bool directory} =>
            SyncFolderEntry(
              name,
              directory: directory,
              size: row['size'] as int?,
            ),
          _ => throw const SourceException(
            kind: SourceErrorKind.protocol,
            message: 'Invalid iCloud Drive folder listing',
            retryable: false,
          ),
        },
    ];
  }

  @override
  Future<Uint8List?> read(List<String> path, {required int maxBytes}) =>
      _invoke<Uint8List>('read', {'path': path, 'maxBytes': maxBytes});

  @override
  Future<bool> createDirectory(List<String> path) => _perform('mkdir', path);

  @override
  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  }) => _perform('write', {
    'path': path,
    'bytes': bytes,
    'createOnly': createOnly,
  });

  @override
  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  }) => _perform('move', {'from': from, 'to': to, 'overwrite': overwrite});

  @override
  Future<bool> delete(List<String> path) => _perform('delete', path);

  Future<bool> replaceIfMatches(
    List<String> path,
    Uint8List expected,
    Uint8List replacement,
  ) => _perform('replaceIfMatches', {
    'path': path,
    'expected': expected,
    'replacement': replacement,
  });

  Future<bool> _perform(String method, Object arguments) async =>
      await _invoke<bool>(method, arguments) ??
      (throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Missing iCloud Drive write result',
        retryable: false,
      ));

  Future<T?> _invoke<T>(String method, Object arguments) async {
    if (_stillAuthorized?.call() == false) {
      throw const SourceException(
        kind: SourceErrorKind.unauthorized,
        message: 'The portable output folder changed',
        retryable: false,
      );
    }
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      final accessLost = error.code == 'folder_unavailable';
      if (accessLost) onAccessLost();
      throw SourceException(
        kind: accessLost
            ? SourceErrorKind.unauthorized
            : SourceErrorKind.unavailable,
        message: error.code,
        retryable: !accessLost,
      );
    } on MissingPluginException {
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: 'iCloud Drive is unavailable',
        retryable: false,
      );
    }
  }
}
