import 'package:comicnotes_database/comicnotes_database.dart'
    show
        comicNotesSchemaVersion,
        migrateComicNotesDatabase,
        SqlitePersonalDataStore;
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import '../notes/note_publication_store.dart';
import '../notes/saved_note_views.dart';
import '../light_novel/light_novel_store.dart';
import '../automation/agent_credential_store.dart';
import '../library/series_background_selection.dart';
import '../reader/epub_reader_state.dart';
import '../privacy/private_library_store.dart';
import '../web_comics/web_comic_store.dart' show WebComicBackup;
import 'database_snapshot.dart';

/// Snapshots for the same library directory.
/// Credentials and disposable caches stay local.
class LibraryBackup {
  LibraryBackup(
    this.dataDirectory, {
    this.allowProtectedAccess,
    this.beforeCreate,
  });
  final String dataDirectory;
  final bool Function()? allowProtectedAccess;
  final Future<void> Function()? beforeCreate;
  String get _parent => p.dirname(dataDirectory);
  String get _request => p.join(_parent, '.manjian-restore-request.json');
  bool get hasPendingRestore => File(_request).existsSync();
  static const _format = 'manjian-library-backup';
  static const _version = 3;
  static const _privacyVersion = 4;
  static const _webVersion = 5;
  static const _privateWebVersion = 6;
  static const _databaseFile = 'comicnotes.sqlite';
  static const _syncSettings = 'nutstore-sync.json';
  static const _agentFlag = 'agent-enabled';
  static const _backgrounds = 'series_backgrounds';
  static const _settings = [_syncSettings, _agentFlag];
  static final _sha256 = RegExp(r'^[a-f0-9]{64}$');
  static final _backgroundAsset = SeriesBackgroundManifest.assetName;
  static final _invalidWindowsFilename = RegExp(r'[\x00-\x1f<>:"\\|?*]|[. ]$');
  static final _windowsDeviceName = RegExp(
    r'^(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]|conin\$|conout\$) *(?:\.|$)',
    caseSensitive: false,
  );
  static const _files = [
    _databaseFile,
    'reader-preferences.json',
    'app-preferences.json',
    // Comic and EPUB readers share these provider/model/prompt preferences.
    // API credentials stay in Keychain and are never part of this file.
    'translation-settings.json',
    LightNovelStore.fileName,
    SavedNoteViews.fileName,
    NotePublicationStore.fileName,
    'sidebar-width.txt',
  ];
  static const _v1Folders = ['documents', 'offline', 'note-attachments'];
  static const _v2Folders = [
    ..._v1Folders,
    'organization-covers',
    'metadata-covers',
  ];
  static const _v3Folders = [..._v2Folders, _backgrounds];

  static int _manifestVersion({required bool privacy, required bool web}) => web
      ? (privacy ? _privateWebVersion : _webVersion)
      : (privacy ? _privacyVersion : _version);

  static String get onlineBackupSummary =>
      tr('在线漫画只保存可识别的历史、收藏和下载关联。链接、缓存、脚本和书源设置不备份，自定义书源需重新导入。');

  static String onlineRestoreSummary(Map<String, dynamic> manifest) =>
      (manifest['files'] as Map).containsKey(WebComicBackup.fileName)
      ? onlineBackupSummary
      : tr('此备份没有在线漫画记录。当前记录将留在资料库同级的 Manjian-before-restore- 开头的恢复前副本中。');

  static File _privacyFile(String root) =>
      File(p.join(root, PrivateLibraryStore.fileName));

  void _requireProtectedAccess() {
    final store = PrivateLibraryStore(file: _privacyFile(dataDirectory));
    try {
      if (store.unavailable) throw StateError(tr('无法读取隐私空间设置'));
      if (store.hiddenSeriesIds.isNotEmpty &&
          allowProtectedAccess?.call() != true) {
        throw StateError(tr('请先解锁隐私空间，再操作完整资料库'));
      }
    } finally {
      store.dispose();
    }
  }

  Future<String> create(String destination) async {
    _requireProtectedAccess();
    if (p.equals(p.normalize(destination), p.normalize(dataDirectory)) ||
        p.isWithin(dataDirectory, destination)) {
      throw StateError(tr('请选择应用数据目录之外的备份位置'));
    }
    await beforeCreate?.call();
    final stage = await Directory(destination).createTemp('.manjian-backup-');
    var published = false;
    try {
      final sourcePath = p.join(dataDirectory, _databaseFile);
      final targetPath = p.join(stage.path, _databaseFile);
      await Isolate.run(() async {
        final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
        Database? target;
        try {
          target = sqlite3.open(targetPath);
          await copyDatabaseSnapshot(source, target);
          target.execute('PRAGMA wal_checkpoint(TRUNCATE)');
          if (target
                  .select('PRAGMA journal_mode=DELETE')
                  .single
                  .values
                  .single !=
              'delete') {
            throw StateError(tr('备份快照无法独立保存'));
          }
          _validateDatabase(target);
        } finally {
          target?.dispose();
          source.dispose();
        }
      });
      // SQLite can leave empty sidecars after the backup changes journal mode.
      // Only remove snapshot sidecars after both connections are closed.
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('$targetPath$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      for (final name in [
        ..._files.skip(1),
        ..._v3Folders.where(
          (name) => name != 'metadata-covers' && name != _backgrounds,
        ),
      ]) {
        final path = p.join(dataDirectory, name);
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          await _copy(
            path,
            p.join(stage.path, name),
            // Unpublished downloads and their checkpoints are disposable.
            // Keep completed objects; older backups retain their restore path.
            excludedSubtree: name == 'offline' ? p.join(path, 'staging') : null,
          );
        }
      }
      await _copySeriesBackgrounds(stage.path);
      await _copyAutomationSettings(stage.path);
      await _copyReferencedMetadataCovers(targetPath, stage.path);
      final webPath = p.join(dataDirectory, WebComicBackup.fileName);
      final webType = await FileSystemEntity.type(webPath, followLinks: false);
      final includeWeb = webType != FileSystemEntityType.notFound;
      if (includeWeb) {
        if (webType != FileSystemEntityType.file) {
          throw StateError(tr('备份不支持链接或缺失文件'));
        }
        final targetWeb = p.join(stage.path, WebComicBackup.fileName);
        await Isolate.run(
          () => WebComicBackup.snapshot(webPath, targetWeb, restoring: false),
        );
      }
      _requireProtectedAccess();
      final includePrivacy = await _privacyFile(dataDirectory).exists();
      if (includePrivacy) {
        await _copy(
          _privacyFile(dataDirectory).path,
          _privacyFile(stage.path).path,
        );
      }
      final hashes = _readFiles(
        await _hashes(stage.path),
        _v3Folders,
        includeSettings: true,
        includePrivacy: includePrivacy,
        includeWeb: includeWeb,
      );
      await File(p.join(stage.path, 'backup.json')).writeAsString(
        jsonEncode({
          'format': _format,
          'version': _manifestVersion(privacy: includePrivacy, web: includeWeb),
          'dataDirectory': p.normalize(p.absolute(dataDirectory)),
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'files': hashes,
          'includesCredentials': false,
        }),
        flush: true,
      );
      final output = p.join(destination, 'Manjian-backup-${generateUuidV4()}');
      _requireProtectedAccess();
      await stage.rename(output);
      published = true;
      return output;
    } finally {
      if (!published && await stage.exists()) {
        await stage.delete(recursive: true);
      }
    }
  }

  Future<void> _copySeriesBackgrounds(String stage) async {
    final root = Directory(p.join(dataDirectory, _backgrounds));
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory) {
      throw StateError(tr('作品背景目录不能包含链接'));
    }
    await for (final series in root.list(followLinks: false)) {
      final key = p.basename(series.path);
      if (!_sha256.hasMatch(key)) continue;
      if (series is! Directory) {
        throw StateError(tr('作品背景目录格式无效'));
      }
      final manifest = File(p.join(series.path, 'background.json'));
      final manifestType = await FileSystemEntity.type(
        manifest.path,
        followLinks: false,
      );
      if (manifestType == FileSystemEntityType.notFound) continue;
      if (manifestType != FileSystemEntityType.file) {
        throw StateError(tr('作品背景设置不能包含链接'));
      }
      if (await manifest.length() > SeriesBackgroundManifest.maxBytes) continue;
      late final List<int> selectionBytes;
      Object? value;
      try {
        selectionBytes = await manifest.readAsBytes();
        if (selectionBytes.length > SeriesBackgroundManifest.maxBytes) continue;
        value = jsonDecode(utf8.decode(selectionBytes));
      } on FormatException {
        // A corrupt optional manifest includes invalid UTF-8, not just invalid
        // JSON. Match the reader's automatic fallback without losing the rest
        // of an otherwise healthy library snapshot.
        continue;
      }
      // Invalid optional artwork uses the normal cover in the app. Do not
      // let a missing background stop an otherwise complete library backup.
      final background = SeriesBackgroundManifest.fromJson(value);
      if (background == null) continue;
      final name = background.asset;
      // Copy only the committed selection. Pending writes and unused previous
      // images are excluded, without recursively scanning each series folder.
      final target = p.join(stage, _backgrounds, key);
      if (name != null) {
        final asset = File(p.join(series.path, name));
        final assetType = await FileSystemEntity.type(
          asset.path,
          followLinks: false,
        );
        if (assetType == FileSystemEntityType.notFound) continue;
        if (assetType != FileSystemEntityType.file) {
          throw StateError(tr('作品背景图片不能包含链接'));
        }
        await _copy(asset.path, p.join(target, name));
      }
      final copiedManifest = File(p.join(target, 'background.json'));
      final currentBytes = await manifest.readAsBytes();
      if (currentBytes.length != selectionBytes.length ||
          currentBytes.indexed.any(
            (entry) => entry.$2 != selectionBytes[entry.$1],
          )) {
        throw StateError(tr('作品背景在备份时变化，请稍后重试'));
      }
      // Persist only validated appearance and public attribution. Unknown
      // fields and malformed source URLs must not enter a portable snapshot.
      await copiedManifest.parent.create(recursive: true);
      await copiedManifest.writeAsString(
        jsonEncode(background.toJson()),
        flush: true,
      );
    }
  }

  static bool _isBackgroundFile(String name) =>
      name == 'background.json' || _backgroundAsset.hasMatch(name);

  Future<void> _copyAutomationSettings(String stage) async {
    for (final name in _settings) {
      final source = File(p.join(dataDirectory, name));
      final type = await FileSystemEntity.type(source.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      if (type != FileSystemEntityType.file) {
        throw StateError(tr('备份设置不是普通文件'));
      }
      final target = File(p.join(stage, name));
      if (name == _agentFlag) {
        // AgentSettings only checks existence; its token lives in Keychain.
        await target.writeAsString('enabled\n', flush: true);
        continue;
      }
      final settings = jsonDecode(await source.readAsString());
      if (settings case {
        'version': 1,
        'source': final String sourceId,
        'directory': final String directory,
        'device': final String device,
      }) {
        final locator = Uri.tryParse(directory);
        if (locator != null &&
            locator.scheme == 'webdav' &&
            !locator.hasAuthority &&
            locator.path.startsWith('/') &&
            !locator.hasQuery &&
            !locator.hasFragment) {
          final lastSuccess = settings['lastSuccessfulSyncAt'];
          final timestamp = lastSuccess is String
              ? DateTime.tryParse(lastSuccess)
              : null;
          // Export only the persisted target and device identity. Do not copy
          // unrecognized fields or an endpoint with embedded credentials.
          await target.writeAsString(
            jsonEncode({
              'version': 1,
              'source': sourceId,
              'directory': directory,
              'device': device,
              if (settings['incremental'] == true) 'incremental': true,
              'enabled': settings['enabled'] != false,
              if (timestamp != null)
                'lastSuccessfulSyncAt': timestamp.toUtc().toIso8601String(),
            }),
            flush: true,
          );
          continue;
        }
      }
      throw StateError(tr('坚果云同步设置无效，无法安全备份'));
    }
  }

  Future<void> _copyReferencedMetadataCovers(
    String snapshot,
    String stage,
  ) async {
    final db = sqlite3.open(snapshot, mode: OpenMode.readOnly);
    final paths = <String>{};
    final cache = p.normalize(p.join(dataDirectory, 'metadata-covers'));
    try {
      final hasLocks = db
          .select("SELECT 1 FROM sqlite_master WHERE name='series_field_locks'")
          .isNotEmpty;
      final rows = db.select("""
        SELECT cover_uri FROM publications WHERE cover_uri IS NOT NULL
        ${hasLocks ? """
        UNION
        SELECT s.cover_uri FROM series s JOIN series_field_locks f
          ON f.series_id=s.id WHERE f.field='cover_uri' AND s.cover_uri IS NOT NULL
        """ : ""}
      """);
      for (final row in rows) {
        final uri = Uri.tryParse(row['cover_uri'] as String);
        if (uri?.scheme != 'file' || uri!.host.isNotEmpty) continue;
        final path = p.normalize(uri.toFilePath());
        if (p.dirname(path) == cache) paths.add(path);
      }
    } finally {
      db.dispose();
    }
    for (final path in paths) {
      if (await FileSystemEntity.type(cache, followLinks: false) !=
              FileSystemEntityType.directory ||
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
        continue;
      }
      final target = p.join(stage, 'metadata-covers', p.basename(path));
      await Directory(p.dirname(target)).create(recursive: true);
      await _copy(path, target);
    }
  }

  Future<Map<String, dynamic>> inspect(String backup) async {
    final json = jsonDecode(
      await File(p.join(backup, 'backup.json')).readAsString(),
    );
    if (json is! Map<String, dynamic> || json['format'] != _format) {
      throw FormatException(tr('无效的资料库备份格式'));
    }
    final files = _versionedFiles(json);
    if (!_matchesDataDirectory(json['dataDirectory'])) {
      throw StateError(tr('仅支持恢复原应用资料目录生成的备份'));
    }
    for (final entry in files.entries) {
      var current = backup;
      for (final part in entry.key.split('/')) {
        current = p.join(current, part);
        if (await FileSystemEntity.type(current, followLinks: false) ==
            FileSystemEntityType.link) {
          throw StateError(tr('备份不能包含链接'));
        }
      }
      if ((await sha256.bind(File(current).openRead()).first).toString() !=
          entry.value) {
        throw StateError(tr('备份文件校验失败'));
      }
    }
    if (files.containsKey(PrivateLibraryStore.fileName)) {
      final privacy = PrivateLibraryStore(file: _privacyFile(backup));
      try {
        if (privacy.unavailable) throw StateError(tr('备份中的隐私空间设置无法读取'));
      } finally {
        privacy.dispose();
      }
    }
    _validateSnapshot(backup);
    return {...json, 'files': files};
  }

  static Map<String, String> _versionedFiles(
    Map<String, dynamic> manifest, {
    bool request = false,
  }) {
    final version = manifest['version'];
    if (version is! int || version < 1 || version > _privateWebVersion) {
      throw FormatException(request ? tr('不支持的恢复请求版本') : tr('不支持的资料库备份版本'));
    }
    return _readFiles(
      manifest['files'],
      version == 1
          ? _v1Folders
          : version == 2
          ? _v2Folders
          : _v3Folders,
      includeSettings: version >= _version,
      includePrivacy:
          version == _privacyVersion || version == _privateWebVersion,
      includeWeb: version >= _webVersion,
    );
  }

  static Map<String, String> _readFiles(
    Object? value,
    List<String> folders, {
    bool includeSettings = false,
    bool includePrivacy = false,
    bool includeWeb = false,
  }) {
    if (value is! Map<String, dynamic> ||
        !value.containsKey(_databaseFile) ||
        (includeWeb && !value.containsKey(WebComicBackup.fileName)) ||
        (includePrivacy && !value.containsKey(PrivateLibraryStore.fileName))) {
      throw FormatException(tr('无效的备份文件清单'));
    }
    final hashes = <String, String>{};
    final windowsNames = <String>{};
    for (final entry in value.entries) {
      final name = entry.key;
      final parts = name.split('/');
      if (parts.any(_invalidManifestPart) ||
          (Platform.isWindows && !windowsNames.add(name.toLowerCase())) ||
          !(_files.contains(name) ||
              (includeSettings && _settings.contains(name)) ||
              (includePrivacy && name == PrivateLibraryStore.fileName) ||
              (includeWeb && name == WebComicBackup.fileName) ||
              (parts.length > 1 &&
                  folders.contains(parts.first) &&
                  (parts.first != _backgrounds ||
                      (parts.length == 3 &&
                          _sha256.hasMatch(parts[1]) &&
                          _isBackgroundFile(parts.last)))))) {
        throw FormatException(trf('备份包含不支持的路径: {name}', {'name': name}));
      }
      final digest = entry.value;
      if (digest is! String || !_sha256.hasMatch(digest)) {
        throw FormatException(tr('无效的备份文件校验值'));
      }
      hashes[name] = digest;
    }
    return _sortedHashes(hashes);
  }

  bool _matchesDataDirectory(Object? value) =>
      value is String &&
      p.isAbsolute(value) &&
      !p.isRootRelative(value) &&
      p.equals(value, p.absolute(dataDirectory));

  static bool _invalidManifestPart(String part) =>
      part.isEmpty ||
      part == '.' ||
      part == '..' ||
      part.contains('\u0000') ||
      (Platform.isWindows &&
          (_invalidWindowsFilename.hasMatch(part) ||
              _windowsDeviceName.hasMatch(part)));

  static String _manifestPath(String root, String name) =>
      p.joinAll([root, ...name.split('/')]);

  /// Copy into app-owned storage now; replace only on next launch, before DB open.
  Future<void> prepareRestore(String backup) async {
    _requireProtectedAccess();
    if (await File(_request).exists()) throw StateError(tr('已有待恢复任务，请重启完成或取消'));
    final manifest = await inspect(backup);
    final files = manifest['files'] as Map<String, String>;
    final id = generateUuidV4();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    await stage.create();
    var ready = false;
    try {
      for (final name in files.keys) {
        await _copy(
          _manifestPath(backup, name),
          _manifestPath(stage.path, name),
        );
      }
      await _verifyHashes(stage.path, files);
      await _validateStagedSnapshot(stage.path);
      // An older backup may contain counters already published by this device.
      // Rotate only the restored writer incarnation, retaining every observed
      // clock and content. The original backup and current library stay intact.
      final stagedFiles = {...files};
      if (files.containsKey(WebComicBackup.fileName)) {
        final path = p.join(stage.path, WebComicBackup.fileName);
        final rebuilt = File('$path.rebuilt');
        await Isolate.run(
          () => WebComicBackup.snapshot(path, rebuilt.path, restoring: true),
        );
        final web = await rebuilt.rename(path);
        stagedFiles[WebComicBackup.fileName] =
            (await sha256.bind(web.openRead()).first).toString();
      }
      final stagedDatabase = File(p.join(stage.path, 'comicnotes.sqlite'));
      final db = sqlite3.open(stagedDatabase.path);
      try {
        if (db.select('PRAGMA journal_mode=DELETE').single.values.single !=
            'delete') {
          throw StateError(tr('恢复快照无法独立保存'));
        }
        SqlitePersonalDataStore.rotateWriterForRestore(db);
        rotateStoredEpubReaderWriter(db);
      } finally {
        db.dispose();
      }
      stagedFiles['comicnotes.sqlite'] =
          (await sha256.bind(stagedDatabase.openRead()).first).toString();
      for (final name in [
        'reader-preferences.json',
        LightNovelStore.fileName,
      ]) {
        if (!stagedFiles.containsKey(name)) continue;
        final file = File(p.join(stage.path, name));
        if (await _rotateReadingWriter(
          file,
          lightNovel: name == LightNovelStore.fileName,
        )) {
          stagedFiles[name] = (await sha256.bind(file.openRead()).first)
              .toString();
        }
      }
      await _verifyHashes(stage.path, stagedFiles);
      _requireProtectedAccess();
      final request = {
        'version': _manifestVersion(
          privacy: stagedFiles.containsKey(PrivateLibraryStore.fileName),
          web: stagedFiles.containsKey(WebComicBackup.fileName),
        ),
        'id': id,
        'dataDirectory': p.normalize(p.absolute(dataDirectory)),
        'files': stagedFiles,
      };
      final temp = File('$_request.tmp');
      try {
        await temp.writeAsString(jsonEncode(request), flush: true);
        _requireProtectedAccess();
        await temp.rename(_request);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      ready = true;
    } finally {
      if (!ready && await stage.exists()) await stage.delete(recursive: true);
    }
  }

  static Future<bool> _rotateReadingWriter(
    File file, {
    required bool lightNovel,
  }) async {
    Object? value;
    try {
      value = jsonDecode(await file.readAsString());
    } on FormatException {
      return false;
    } // Retain an unreadable optional file verbatim.
    if (value is! Map<String, dynamic>) return false;
    final owner = lightNovel ? value : value['epub'];
    if (owner is! Map<String, dynamic> || owner['readingSync'] == null) {
      return false;
    }
    // Validate reference digests before changing even this private staging copy.
    if (lightNovel) {
      final store = LightNovelStore(json: value);
      try {
        if (store.loadError case final error?) throw FormatException(error);
      } finally {
        store.dispose();
      }
    } else {
      final store = EpubReaderStateStore(json: owner);
      if (store.syncError case final error?) throw FormatException(error);
    }
    final sync = Map<String, Object?>.from(owner['readingSync'] as Map);
    sync['deviceId'] = generateUuidV4();
    owner['readingSync'] = sync;
    await file.writeAsString(jsonEncode(value), flush: true);
    return true;
  }

  Future<bool> canCancelPendingRestore() async {
    if (!await File(_request).exists()) return false;
    try {
      final (id: id, files: _) = await _readRequest();
      return !await Directory(
        p.join(_parent, 'Manjian-before-restore-$id'),
      ).exists();
    } catch (_) {
      return false;
    }
  }

  Future<void> cancelRestore() async {
    if (!await File(_request).exists()) return;
    final (id: id, files: _) = await _readRequest();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    // The app is still running, so replacement has not started.
    if (await Directory(
      p.join(_parent, 'Manjian-before-restore-$id'),
    ).exists()) {
      throw StateError(tr('恢复已开始'));
    }
    await File(_request).delete();
    if (await stage.exists()) await stage.delete(recursive: true);
  }

  Future<String?> applyPendingRestore() async {
    if (!await File(_request).exists()) return null;
    final (id: id, files: files) = await _readRequest();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    final previous = Directory(p.join(_parent, 'Manjian-before-restore-$id'));
    final current = Directory(dataDirectory);
    if (await stage.exists()) {
      if (files != null) await _verifyHashes(stage.path, files);
      await _validateStagedSnapshot(stage.path);
      if (!await previous.exists()) {
        if (await current.exists()) await current.rename(previous.path);
      } else if (await current.exists()) {
        // path_provider may recreate an empty support directory after a crash.
        if (await current.list().isEmpty) {
          await current.delete();
        } else {
          throw StateError(tr('恢复中断：原资料保留，需检查目录'));
        }
      }
      await stage.rename(dataDirectory);
    } else if (!await previous.exists()) {
      throw StateError(tr('恢复暂存文件缺失，原资料未修改'));
    } else if (!await current.exists()) {
      if (await previous.exists()) await previous.rename(dataDirectory);
      throw StateError(tr('恢复暂存文件缺失，已保留原资料'));
    }
    // Credentials are not part of a library backup. Keep the currently active
    // reference, not one from an old snapshot, so restore cannot undo revocation.
    // The request remains on failure; the same step is safe to retry at startup.
    if (await previous.exists()) {
      await AgentCredentialStore.preserveOnRestore(
        File(p.join(previous.path, AgentCredentialStore.referenceFileName)),
        File(p.join(current.path, AgentCredentialStore.referenceFileName)),
      );
      final previousFile = _privacyFile(previous.path);
      if (await previousFile.exists()) {
        final live = PrivateLibraryStore(file: previousFile);
        final restored = PrivateLibraryStore(file: _privacyFile(current.path));
        try {
          restored.merge(live);
        } finally {
          live.dispose();
          restored.dispose();
        }
      }
    }
    await File(_request).delete();
    return previous.path;
  }

  Future<({String id, Map<String, String>? files})> _readRequest() async {
    final request = jsonDecode(await File(_request).readAsString());
    if (request is! Map<String, dynamic> ||
        request['id'] is! String ||
        !RegExp(r'^[a-zA-Z0-9-]{1,64}$').hasMatch(request['id'] as String) ||
        !_matchesDataDirectory(request['dataDirectory'])) {
      throw StateError(tr('无效恢复请求'));
    }
    final files = request.containsKey('version')
        ? _versionedFiles(request, request: true)
        : null;
    return (id: request['id'] as String, files: files);
  }

  static int _validateSnapshot(String directory) {
    // The manifest hashes only the standalone database. Check those same
    // bytes, independently of unlisted SQLite journal and WAL sidecars.
    final file = File(p.join(directory, _databaseFile)).absolute;
    final snapshot = sqlite3.open(
      file.uri.replace(queryParameters: {'immutable': '1'}).toString(),
      mode: OpenMode.readOnly,
      uri: true,
    );
    try {
      _validateDatabase(snapshot);
      return snapshot.userVersion;
    } finally {
      snapshot.dispose();
    }
  }

  static Future<void> _validateStagedSnapshot(String directory) => Isolate.run(
    () async {
      if (_validateSnapshot(directory) == comicNotesSchemaVersion) return;
      // Run the same migration startup will use without modifying the
      // verified snapshot. Startup may run a newer app than preparation.
      final temp = await Directory.systemTemp.createTemp('manjian-migration-');
      try {
        final copy = await File(
          p.join(directory, _databaseFile),
        ).copy(p.join(temp.path, _databaseFile));
        final db = sqlite3.open(copy.path);
        try {
          migrateComicNotesDatabase(db);
          _validateDatabase(db);
        } finally {
          db.dispose();
        }
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  static void _validateDatabase(Database db) {
    if (db.userVersion < 7 ||
        db.userVersion > comicNotesSchemaVersion ||
        db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError(tr('数据库版本或完整性校验失败'));
    }
  }

  static Future<void> _copy(
    String source,
    String target, {
    String? excludedSubtree,
  }) async {
    if (source == excludedSubtree) return;
    final type = await FileSystemEntity.type(source, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(target).create(recursive: true);
      await for (final child in Directory(source).list(followLinks: false)) {
        await _copy(
          child.path,
          p.join(target, p.basename(child.path)),
          excludedSubtree: excludedSubtree,
        );
      }
    } else if (type == FileSystemEntityType.file) {
      final before = await File(source).stat();
      await File(target).parent.create(recursive: true);
      await File(source).copy(target);
      final after = await File(source).stat();
      if (before.size != after.size || before.modified != after.modified) {
        throw StateError(tr('文件在备份时变化，请稍后重试'));
      }
    } else {
      throw StateError(tr('备份不支持链接或缺失文件'));
    }
  }

  static Map<String, String> _sortedHashes(Map<String, String> hashes) => {
    for (final key in hashes.keys.toList()..sort()) key: hashes[key]!,
  };

  static Future<void> _verifyHashes(
    String root,
    Map<String, String> expected,
  ) async {
    final actual = await _hashes(root);
    if (actual.length != expected.length ||
        actual.entries.any((entry) => expected[entry.key] != entry.value)) {
      throw StateError(tr('恢复暂存文件校验失败，原资料未修改'));
    }
  }

  static Future<Map<String, String>> _hashes(String root) async {
    final hashes = <String, String>{};
    await for (final entry in Directory(
      root,
    ).list(recursive: true, followLinks: false)) {
      if (entry is File) {
        final key = p.split(p.relative(entry.path, from: root)).join('/');
        hashes[key] = (await sha256.bind(entry.openRead()).first).toString();
      } else if (entry is! Directory) {
        throw StateError(tr('备份不能包含链接'));
      }
    }
    return _sortedHashes(hashes);
  }
}
