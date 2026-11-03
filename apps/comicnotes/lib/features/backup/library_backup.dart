import 'package:comicnotes_database/comicnotes_database.dart'
    show comicNotesSchemaVersion;
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import '../notes/note_publication_store.dart';
import '../notes/saved_note_views.dart';

/// Same-Mac snapshots. Keychain and replaceable caches are intentionally absent.
class LibraryBackup {
  LibraryBackup(this.dataDirectory);
  final String dataDirectory;
  String get _parent => p.dirname(dataDirectory);
  String get _request => p.join(_parent, '.manjian-restore-request.json');
  bool get hasPendingRestore => File(_request).existsSync();
  static const _files = [
    'comicnotes.sqlite',
    'reader-preferences.json',
    'app-preferences.json',
    SavedNoteViews.fileName,
    NotePublicationStore.fileName,
    'sidebar-width.txt',
  ];
  static const _folders = ['documents', 'offline', 'note-attachments'];

  Future<String> create(String destination) async {
    if (p.equals(p.normalize(destination), p.normalize(dataDirectory)) ||
        p.isWithin(dataDirectory, destination)) {
      throw StateError('请选择应用数据目录之外的备份位置');
    }
    final stage = await Directory(destination).createTemp('.manjian-backup-');
    var published = false;
    try {
      final sourcePath = p.join(dataDirectory, 'comicnotes.sqlite');
      final targetPath = p.join(stage.path, 'comicnotes.sqlite');
      await Isolate.run(() async {
        final source = sqlite3.open(sourcePath, mode: OpenMode.readOnly);
        final target = sqlite3.open(targetPath);
        try {
          await source.backup(target, nPage: 64).drain<void>();
          target.execute('PRAGMA wal_checkpoint(TRUNCATE)');
          if (target
                  .select('PRAGMA journal_mode=DELETE')
                  .single
                  .values
                  .single !=
              'delete') {
            throw StateError('备份快照无法独立保存');
          }
          _validateDatabase(target);
        } finally {
          target.dispose();
          source.dispose();
        }
      });
      // SQLite can leave empty sidecars after the backup changes journal mode.
      // Only remove snapshot sidecars after both connections are closed.
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('$targetPath$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      for (final name in [..._files.skip(1), ..._folders]) {
        final path = p.join(dataDirectory, name);
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          await _copy(path, p.join(stage.path, name));
        }
      }
      final hashes = await _hashes(stage.path);
      await File(p.join(stage.path, 'backup.json')).writeAsString(
        jsonEncode({
          'format': 'manjian-library-backup',
          'version': 1,
          'dataDirectory': p.normalize(p.absolute(dataDirectory)),
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'files': hashes,
          'includesCredentials': false,
        }),
        flush: true,
      );
      final output = p.join(destination, 'Manjian-backup-${generateUuidV4()}');
      await stage.rename(output);
      published = true;
      return output;
    } finally {
      if (!published && await stage.exists()) {
        await stage.delete(recursive: true);
      }
    }
  }

  Future<Map<String, dynamic>> inspect(String backup) async {
    final json =
        jsonDecode(await File(p.join(backup, 'backup.json')).readAsString())
            as Map<String, dynamic>;
    if (json['format'] != 'manjian-library-backup' ||
        json['version'] != 1 ||
        json['dataDirectory'] != p.normalize(p.absolute(dataDirectory))) {
      throw StateError('仅支持恢复此 Mac、此应用资料目录生成的备份');
    }
    final files = (json['files'] as Map<String, dynamic>);
    if (!files.containsKey('comicnotes.sqlite')) throw StateError('备份缺少数据库');
    for (final entry in files.entries) {
      final parts = p.split(entry.key);
      if (p.isAbsolute(entry.key) ||
          parts.contains('..') ||
          p.normalize(entry.key) != entry.key ||
          !(_files.contains(entry.key) ||
              (parts.length > 1 && _folders.contains(parts.first)))) {
        throw StateError('备份包含不支持的路径: ${entry.key}');
      }
      var current = backup;
      for (final part in parts) {
        current = p.join(current, part);
        if (await FileSystemEntity.type(current, followLinks: false) ==
            FileSystemEntityType.link) {
          throw StateError('备份不能包含链接');
        }
      }
      if ((await sha256.bind(File(current).openRead()).first).toString() !=
          entry.value) {
        throw StateError('备份文件校验失败');
      }
    }
    final database = sqlite3.open(
      p.join(backup, 'comicnotes.sqlite'),
      mode: OpenMode.readOnly,
    );
    try {
      _validateDatabase(database);
    } finally {
      database.dispose();
    }
    return json;
  }

  /// Copy into app-owned storage now; replace only on next launch, before DB open.
  Future<void> prepareRestore(String backup) async {
    if (await File(_request).exists()) throw StateError('已有待恢复任务，请重启完成或取消');
    final manifest = await inspect(backup);
    final id = generateUuidV4();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    await stage.create();
    var ready = false;
    try {
      for (final name in (manifest['files'] as Map<String, dynamic>).keys) {
        await _copy(p.join(backup, name), p.join(stage.path, name));
      }
      final actual = await _hashes(stage.path);
      if (jsonEncode(actual) !=
          jsonEncode(
            await _sortedHashes(manifest['files'] as Map<String, dynamic>),
          )) {
        throw StateError('复制后校验失败');
      }
      final request = {'id': id, 'dataDirectory': dataDirectory};
      final temp = File('$_request.tmp');
      await temp.writeAsString(jsonEncode(request), flush: true);
      await temp.rename(_request);
      ready = true;
    } finally {
      if (!ready && await stage.exists()) await stage.delete(recursive: true);
    }
  }

  Future<void> cancelRestore() async {
    if (!await File(_request).exists()) return;
    final id = await _readRequest();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    // The app is still running, so replacement has not started.
    if (await Directory(
      p.join(_parent, 'Manjian-before-restore-$id'),
    ).exists()) {
      throw StateError('恢复已开始');
    }
    await File(_request).delete();
    if (await stage.exists()) await stage.delete(recursive: true);
  }

  Future<String?> applyPendingRestore() async {
    if (!await File(_request).exists()) return null;
    final id = await _readRequest();
    final stage = Directory(p.join(_parent, '.manjian-restore-$id'));
    final previous = Directory(p.join(_parent, 'Manjian-before-restore-$id'));
    final current = Directory(dataDirectory);
    if (await stage.exists()) {
      final check = sqlite3.open(
        p.join(stage.path, 'comicnotes.sqlite'),
        mode: OpenMode.readOnly,
      );
      try {
        _validateDatabase(check);
      } finally {
        check.dispose();
      }
      if (!await previous.exists()) {
        if (await current.exists()) await current.rename(previous.path);
      } else if (await current.exists()) {
        // path_provider may recreate an empty support directory after a crash.
        if (await current.list().isEmpty) {
          await current.delete();
        } else {
          throw StateError('恢复中断：原资料保留，需检查目录');
        }
      }
      await stage.rename(dataDirectory);
    } else if (!await previous.exists()) {
      throw StateError('恢复暂存文件缺失，原资料未修改');
    } else if (!await current.exists()) {
      if (await previous.exists()) await previous.rename(dataDirectory);
      throw StateError('恢复暂存文件缺失，已保留原资料');
    }
    await File(_request).delete();
    return previous.path;
  }

  Future<String> _readRequest() async {
    final request =
        jsonDecode(await File(_request).readAsString()) as Map<String, dynamic>;
    final id = request['id'] as String;
    if (!RegExp(r'^[a-zA-Z0-9-]{1,64}$').hasMatch(id) ||
        request['dataDirectory'] != dataDirectory) {
      throw StateError('无效恢复请求');
    }
    return id;
  }

  static void _validateDatabase(Database db) {
    if (db.userVersion < 7 ||
        db.userVersion > comicNotesSchemaVersion ||
        db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw StateError('数据库版本或完整性校验失败');
    }
  }

  static Future<void> _copy(String source, String target) async {
    final type = await FileSystemEntity.type(source, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(target).create(recursive: true);
      await for (final child in Directory(source).list(followLinks: false)) {
        await _copy(child.path, p.join(target, p.basename(child.path)));
      }
    } else if (type == FileSystemEntityType.file) {
      final before = await File(source).stat();
      await File(target).parent.create(recursive: true);
      await File(source).copy(target);
      final after = await File(source).stat();
      if (before.size != after.size || before.modified != after.modified) {
        throw StateError('文件在备份时变化，请稍后重试');
      }
    } else {
      throw StateError('备份不支持链接或缺失文件');
    }
  }

  static Future<Map<String, String>> _sortedHashes(
    Map<String, dynamic> hashes,
  ) async => {
    for (final key in hashes.keys.toList()..sort()) key: hashes[key] as String,
  };
  static Future<Map<String, String>> _hashes(String root) async {
    final hashes = <String, String>{};
    await for (final entry in Directory(
      root,
    ).list(recursive: true, followLinks: false)) {
      if (entry is File) {
        hashes[p.relative(entry.path, from: root)] =
            (await sha256.bind(entry.openRead()).first).toString();
      }
    }
    return _sortedHashes(hashes);
  }
}
