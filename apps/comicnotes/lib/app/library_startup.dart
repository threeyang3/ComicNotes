import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../features/backup/database_snapshot.dart';
import '../features/settings/local_storage_service.dart' show StorageCacheKind;
import 'startup_progress.dart';

/// Safe, user-facing startup failures; never display a raw SQLite exception.
class LibraryStartupException implements Exception {
  const LibraryStartupException(this.message);
  final String message;
}

const _databaseName = 'comicnotes.sqlite';
const _establishedName = '.manjian-library-established';
const _recoveryName = 'upgrade-recovery';

/// Opens the effective library directory AFTER any explicitly requested restore.
/// Existing files are opened without CREATE; errors never fall back to an empty
/// database. This does not change the bundle ID or relocate an existing library.
Future<Database> openLibraryDatabase(
  Directory directory, {
  void Function(StartupProgress)? onProgress,
}) async {
  Database? probe;
  Database? database;
  String? recovery;
  try {
    onProgress?.call(const StartupProgress(StartupStage.inspectingDatabase));
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, _databaseName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    final existed = type != FileSystemEntityType.notFound;
    if (!existed) {
      // Only explicitly rebuildable caches may survive a genuinely
      // new library. Unknown files and even empty durable directories are not
      // evidence that it is safe to recreate a missing database.
      final disposable = {
        for (final kind in StorageCacheKind.values) kind.directoryName,
      };
      await for (final item in directory.list(followLinks: false)) {
        final name = p.basename(item.path);
        if (item is File && name == '.DS_Store') continue;
        if (item is Directory && disposable.contains(name)) continue;
        throw LibraryStartupException(
          tr(
            '发现已有资料，但书库数据库缺失。已停止启动，不会创建空书库。'
            '请保留资料目录，并从备份恢复或联系维护者。',
          ),
        );
      }
    } else if (type != FileSystemEntityType.file || await file.length() == 0) {
      throw LibraryStartupException(
        tr(
          '书库数据库为空或不是普通文件。已停止启动，不会覆盖或重新初始化。'
          '请保留资料目录并检查备份。',
        ),
      );
    }

    var previous = 0;
    if (existed) {
      probe = sqlite3.open(file.path, mode: OpenMode.readOnly);
      previous = probe.userVersion;
      if (previous > comicNotesSchemaVersion) {
        throw LibraryStartupException(
          tr(
            '这份资料库由更新版本的漫笺创建。请安装相同或更新版本；'
            '不要删除资料目录。回退旧版需要另外恢复升级前的备份。',
          ),
        );
      }
      if (probe
          .select(
            "SELECT name FROM sqlite_master WHERE type='table' "
            "AND name NOT LIKE 'sqlite_%' LIMIT 1",
          )
          .isEmpty) {
        throw LibraryStartupException(tr('已有数据库中没有书库表。已停止启动，不会用空书库替换原资料。'));
      }
      probe.dispose();
      probe = null;
      if (previous < comicNotesSchemaVersion) {
        final result = await _upgrade(directory.path, previous, onProgress);
        recovery = result.recovery;
        if (!result.success) throw StateError('Library upgrade failed');
      }
    }

    onProgress?.call(const StartupProgress(StartupStage.openingLibrary));
    if (existed) _requireDatabaseFile(file);
    database = sqlite3.open(
      file.path,
      mode: existed ? OpenMode.readWrite : OpenMode.readWriteCreate,
    );
    if (database.userVersion != (existed ? comicNotesSchemaVersion : 0)) {
      throw LibraryStartupException(tr('资料库版本在启动期间发生变化。请退出其他漫笺版本后重试；未重建资料库。'));
    }
    if (!existed) {
      migrateComicNotesDatabase(database);
      _checkDatabase(database);
    }
    // Connection-local pragmas from the migration worker do not carry over.
    database.execute('PRAGMA foreign_keys = ON');
    final marker = File(p.join(directory.path, _establishedName));
    final markerType = await FileSystemEntity.type(
      marker.path,
      followLinks: false,
    );
    if (markerType == FileSystemEntityType.notFound) {
      await marker.create(exclusive: true);
      await marker.writeAsString('1\n', flush: true);
    } else if (markerType != FileSystemEntityType.file) {
      throw LibraryStartupException(tr('资料库标记不可用。请保留原资料并联系维护者。'));
    }
    final opened = database;
    database = null;
    return opened;
  } on LibraryStartupException {
    rethrow;
  } catch (_) {
    throw LibraryStartupException(
      recovery == null
          ? tr(
              '资料库未能安全打开，已停止启动，不会自动重建。'
              '请保留原资料，检查存储空间、权限及备份后重试。',
            )
          : trf(
              '资料库升级未完成，已停止启动。升级前的数据库快照保存在：\n'
              '{recovery}\n请保留原资料和该快照，退出其他版本后联系维护者。'
              '快照不包含漫画、附件或钥匙串，不能作为完整资料库备份。',
              {'recovery': recovery},
            ),
    );
  } finally {
    probe?.dispose();
    database?.dispose();
  }
}

typedef _UpgradeResult = ({String? recovery, bool success});

void _requireDatabaseFile(File file) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw StateError('Missing library');
  }
}

/// Never pass an open database or a widget callback to another isolate.
/// Both connections close before the UI opens its long-lived connection.
Future<_UpgradeResult> _upgrade(
  String path,
  int previous,
  void Function(StartupProgress)? onProgress,
) async {
  final progress = ReceivePort();
  progress.listen((message) => onProgress?.call(message as StartupProgress));
  try {
    return await _spawnUpgrade(path, previous, progress.sendPort);
  } finally {
    progress.close();
  }
}

// Keep the worker closure out of the scope that captures the UI listener.
Future<_UpgradeResult> _spawnUpgrade(
  String path,
  int previous,
  SendPort port,
) => Isolate.run(
  () => _runUpgrade(path, previous, port),
  debugName: 'manjian-library-upgrade',
);

Future<_UpgradeResult> _runUpgrade(
  String path,
  int previous,
  SendPort progress,
) async {
  final file = File(p.join(path, _databaseName));
  String? recovery;
  try {
    _requireDatabaseFile(file);
    final source = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      if (source.userVersion != previous) throw StateError('Library changed');
      final revision = source
          .select('PRAGMA data_version')
          .single
          .values
          .single;
      recovery = await _checkpoint(source, Directory(path), previous, progress);
      if (source.select('PRAGMA data_version').single.values.single !=
          revision) {
        throw StateError('Library changed during backup');
      }
    } finally {
      source.dispose();
    }

    // Keep the existing migrator's transaction and rollback semantics. Never
    // open a writable connection until the verified snapshot is published.
    _requireDatabaseFile(file);
    final database = sqlite3.open(file.path, mode: OpenMode.readWrite);
    try {
      if (database.userVersion != previous) throw StateError('Library changed');
      progress.send(
        StartupProgress(
          StartupStage.migrating,
          fromVersion: previous,
          toVersion: comicNotesSchemaVersion,
        ),
      );
      migrateComicNotesDatabase(database);
      progress.send(const StartupProgress(StartupStage.checkingUpgrade));
      _checkDatabase(database);
    } finally {
      database.dispose();
    }
    return (recovery: recovery, success: true);
  } catch (_) {
    // The UI selects the localized, safe error using the recovery location.
    return (recovery: recovery, success: false);
  }
}

void _checkDatabase(Database database) {
  if (database.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      database.select('PRAGMA foreign_key_check').isNotEmpty) {
    throw StateError('Library integrity check failed');
  }
}

/// A small, WAL-aware DATABASE-ONLY checkpoint before schema changes. Durable
/// files are untouched by these migrations. Full backups remain LibraryBackup's
/// responsibility; no automatic restore or pruning is performed here.
Future<String> _checkpoint(
  Database source,
  Directory directory,
  int previous,
  SendPort progress,
) async {
  progress.send(const StartupProgress(StartupStage.checkingSource));
  _checkDatabase(source);
  final root = Directory(p.join(directory.path, _recoveryName));
  final type = await FileSystemEntity.type(root.path, followLinks: false);
  if (type != FileSystemEntityType.notFound &&
      type != FileSystemEntityType.directory) {
    throw StateError('Recovery directory is not an owned directory');
  }
  await root.create();
  final stage = await root.createTemp('.incomplete-v$previous-');
  var published = false;
  try {
    final snapshot = File(p.join(stage.path, _databaseName));
    final target = sqlite3.open(snapshot.path);
    try {
      await copyDatabaseSnapshot(
        source,
        target,
        onProgress: (copied, total) {
          progress.send(
            StartupProgress(
              StartupStage.copyingSnapshot,
              completedBytes: copied,
              totalBytes: total,
            ),
          );
        },
      );
      progress.send(const StartupProgress(StartupStage.checkingSnapshot));
      target.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      if (target.select('PRAGMA journal_mode=DELETE').single.values.single !=
          'delete') {
        throw StateError('Checkpoint is not self-contained');
      }
      _checkDatabase(target);
      if (target.userVersion != previous) {
        throw StateError('Library changed while creating its checkpoint');
      }
    } finally {
      target.dispose();
    }
    // A completed snapshot must be independent of journal sidecars.
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('${snapshot.path}$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
    final size = await snapshot.length();
    var hashed = 0;
    var last = 0;
    void reportHash() => progress.send(
      StartupProgress(
        StartupStage.hashingSnapshot,
        completedBytes: hashed,
        totalBytes: size,
      ),
    );
    reportHash();
    final digest = await sha256
        .bind(
          snapshot.openRead().map((chunk) {
            hashed += chunk.length;
            if (hashed < size && hashed - last >= 4 * 1024 * 1024) {
              last = hashed;
              reportHash();
            }
            return chunk;
          }),
        )
        .first;
    if (hashed != size || size == 0) throw StateError('Snapshot size changed');
    reportHash();
    await File(p.join(stage.path, 'recovery.json')).writeAsString(
      jsonEncode({
        'format': 'manjian-database-recovery',
        'version': 1,
        'fromSchema': previous,
        'toSchema': comicNotesSchemaVersion,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'databaseSha256': digest.toString(),
        'includesAssets': false,
        'includesCredentials': false,
      }),
      flush: true,
    );
    final name = p.basename(stage.path).replaceFirst('.incomplete-', '');
    final destination = p.join(root.path, name);
    await stage.rename(destination);
    published = true;
    return destination;
  } finally {
    if (!published && await stage.exists()) await stage.delete(recursive: true);
  }
}
