import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum BaiduImportUploadState { queued, uploading, failed }

class BaiduImportUploadTarget {
  const BaiduImportUploadTarget({
    required this.sourceId,
    required this.accountKey,
    required this.directory,
    required this.enabled,
  });

  final SourceId sourceId;
  final String accountKey, directory;
  final bool enabled;
}

class BaiduImportUploadJob {
  const BaiduImportUploadJob({
    required this.documentId,
    required this.sourceId,
    required this.accountKey,
    required this.localPath,
    required this.remotePath,
    required this.state,
    this.error,
  });

  final DocumentId documentId;
  final SourceId sourceId;
  final String accountKey, localPath, remotePath;
  final BaiduImportUploadState state;
  final String? error;
}

typedef SendBaiduImport =
    Future<BaiduFileMetadata> Function(
      StorageSource source,
      BaiduImportUploadJob job,
      CancellationToken cancellation,
      void Function(int sent, int total) onProgress,
    );

class BaiduImportUploadController extends ChangeNotifier {
  BaiduImportUploadController({
    required this.database,
    required this.catalog,
    required this.replicas,
    required this.accounts,
    required this.registry,
    required this.documentsDirectory,
    SendBaiduImport? send,
  }) : _send = send ?? _upload {
    database.execute(
      "UPDATE baidu_upload_jobs SET state='failed', error=? WHERE state='uploading'",
      [tr('上次上传中断。可以重试，网盘上的同名文件会保留。')],
    );
    _sourceChanges = registry.changes.listen((_) {
      reconcile();
      _schedule();
      if (!_disposed) notifyListeners();
    });
    reconcile();
    _schedule();
  }

  final Database database;
  final SqliteLibraryCatalog catalog;
  final DocumentReplicaStore replicas;
  final SourceAccountStore accounts;
  final SourceRegistry registry;
  final String documentsDirectory;
  final SendBaiduImport _send;
  late final StreamSubscription<void> _sourceChanges;
  bool _scheduled = false;
  bool _disposed = false;
  BaiduImportUploadJob? _active;
  CancellationController? _cancellation;
  int sent = 0, total = 0;
  int bindingRevision = 0;

  static String accountKey(String accountId) =>
      sha256.convert(utf8.encode('baidu:$accountId')).toString();

  Iterable<SourceAccount> get _baiduAccounts =>
      accounts.all().where((row) => row.provider == 'baidu');

  static bool _canUpload(SourceAccount row) =>
      row.authProfileId != BaiduOpenListTokenExchange.authProfileId;

  bool canChooseFolder(SourceId id) =>
      registry.contains(id) &&
      _baiduAccounts.any((row) => row.id == id && _canUpload(row));

  String accountLabel(SourceId id) =>
      _baiduAccounts.where((row) => row.id == id).firstOrNull?.displayName ??
      '百度网盘';

  BaiduImportUploadTarget? get target {
    final row = database
        .select('SELECT * FROM baidu_upload_target WHERE id=1')
        .firstOrNull;
    if (row == null) return null;
    return BaiduImportUploadTarget(
      sourceId: SourceId(row['source_id'] as String),
      accountKey: row['account_key'] as String,
      directory: row['directory'] as String,
      enabled: row['enabled'] == 1,
    );
  }

  List<BaiduImportUploadJob> get jobs => [
    for (final row in database.select(
      'SELECT * FROM baidu_upload_jobs ORDER BY created_at, document_id',
    ))
      BaiduImportUploadJob(
        documentId: DocumentId(row['document_id'] as String),
        sourceId: SourceId(row['source_id'] as String),
        accountKey: row['account_key'] as String,
        localPath: row['local_path'] as String,
        remotePath: row['remote_path'] as String,
        state: BaiduImportUploadState.values.byName(row['state'] as String),
        error: row['error'] as String?,
      ),
  ];

  void chooseFolder(SourceId sourceId, String path) {
    if (!canChooseFolder(sourceId)) {
      throw StateError('Baidu account disconnected');
    }
    final account = _baiduAccounts.firstWhere((row) => row.id == sourceId);
    final directory = BaiduLocator.directory(path).value;
    database.execute(
      '''INSERT INTO baidu_upload_target VALUES (1,?,?,?,1)
      ON CONFLICT(id) DO UPDATE SET source_id=excluded.source_id,
        account_key=excluded.account_key, directory=excluded.directory, enabled=1''',
      [sourceId.value, accountKey(account.accountId), directory],
    );
    notifyListeners();
  }

  void setEnabled(bool enabled) {
    database.execute('UPDATE baidu_upload_target SET enabled=? WHERE id=1', [
      enabled ? 1 : 0,
    ]);
    notifyListeners();
  }

  /// [destination] is the one the user saw in this import's confirmation.
  bool enqueue(
    DocumentId id,
    String path,
    String originalName,
    BaiduImportUploadTarget destination,
  ) {
    if (_disposed || !destination.enabled) return false;
    final entry = catalog.entries
        .where((entry) => entry.document.id == id)
        .firstOrNull;
    if (entry == null ||
        entry.baiduUpload != null ||
        !canSyncReadingProgress((
          format: entry.document.format.name,
          fingerprint: entry.document.fingerprint ?? '',
          pageCount: entry.document.pageCount,
        ))) {
      return false;
    }
    final extension = p.extension(originalName).toLowerCase();
    if (!{'.cbz', '.epub', '.pdf', '.mobi'}.contains(extension)) return false;
    final cleaned = p
        .basenameWithoutExtension(originalName)
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .trim();
    final name = String.fromCharCodes(cleaned.runes.take(46));
    final suffix = sha256
        .convert(utf8.encode(id.value))
        .toString()
        .substring(0, 16);
    final filename = trf('{isEmptyName} [漫笺-{suffix}]{extension}', {
      'isEmptyName': name.isEmpty ? '漫画' : name,
      'suffix': suffix,
      'extension': extension,
    });
    final directory = destination.directory.replaceFirst(RegExp(r'/+$'), '');
    database.execute(
      "INSERT OR IGNORE INTO baidu_upload_jobs VALUES (?,?,?,?,?,'queued',NULL,?)",
      [
        id.value,
        destination.sourceId.value,
        destination.accountKey,
        path,
        '$directory/$filename',
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
    if (database.updatedRows == 0) return false;
    notifyListeners();
    _schedule();
    return true;
  }

  void retry(DocumentId id) {
    database.execute(
      "UPDATE baidu_upload_jobs SET state='queued', error=NULL WHERE document_id=? AND state='failed'",
      [id.value],
    );
    notifyListeners();
    _schedule();
  }

  void remove(DocumentId id) {
    if (_active?.documentId == id) _cancellation?.cancel();
    _removeJob(id);
    notifyListeners();
  }

  void _removeJob(DocumentId id) {
    database.execute('DELETE FROM baidu_upload_jobs WHERE document_id=?', [
      id.value,
    ]);
  }

  void reconcile() {
    final connected = <String, SourceId>{
      for (final account in _baiduAccounts)
        if (registry.contains(account.id))
          accountKey(account.accountId): account.id,
    };
    if (catalog.reconcileBaiduUploads(connected) > 0) {
      bindingRevision++;
      if (!_disposed) notifyListeners();
    }
  }

  bool accountReady(BaiduImportUploadJob job) =>
      registry.contains(job.sourceId) &&
      _baiduAccounts.any(
        (row) =>
            row.id == job.sourceId &&
            _canUpload(row) &&
            accountKey(row.accountId) == job.accountKey,
      );

  void _schedule() {
    if (_disposed || _scheduled || _active != null) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!_disposed) unawaited(_next());
    });
  }

  Future<void> _next() async {
    final job = jobs
        .where(
          (job) =>
              job.state == BaiduImportUploadState.queued && accountReady(job),
        )
        .firstOrNull;
    if (job == null) return;
    final binding = SourceBinding(registry, registry.require(job.sourceId));
    final cancellation = _cancellation = CancellationController();
    final source = binding.source;
    final removeSession = source is SessionBoundSource
        ? (source as SessionBoundSource).session.cancellation.onCancel(
            cancellation.cancel,
          )
        : () {};
    _active = job;
    sent = 0;
    total = 0;
    try {
      _setState(job.documentId, BaiduImportUploadState.uploading);
      notifyListeners();
      final registered = replicas
          .replicasForDocument(job.documentId)
          .any(
            (replica) =>
                replica.sourceId == const SourceId('local') &&
                replica.kind == DocumentReplicaKind.managedLocal &&
                replica.availability == DocumentAvailability.available &&
                replica.location == job.localPath,
          );
      final entry = catalog.entries
          .where((entry) => entry.document.id == job.documentId)
          .firstOrNull;
      if (entry == null || entry.baiduUpload != null) {
        _removeJob(job.documentId);
        return;
      }
      if (!registered) {
        _setState(
          job.documentId,
          BaiduImportUploadState.failed,
          tr('此 Mac 的导入副本已移除。'),
        );
        return;
      }
      final root = await Directory(documentsDirectory).resolveSymbolicLinks();
      final path = await File(job.localPath).resolveSymbolicLinks();
      if (!p.isWithin(root, path)) {
        _setState(
          job.documentId,
          BaiduImportUploadState.failed,
          tr('找不到可上传的本机导入副本。'),
        );
        return;
      }
      binding.check(cancellation.token);
      final uploaded = await _send(source, job, cancellation.token, (
        sent,
        total,
      ) {
        this.sent = sent;
        this.total = total;
        if (!_disposed) notifyListeners();
      });
      binding.check(cancellation.token);
      if (catalog.recordBaiduUpload(
        job.documentId,
        BaiduUploadedReplica(accountKey: job.accountKey, fsid: uploaded.fsid),
      )) {
        reconcile();
        _removeJob(job.documentId);
      } else {
        _setState(
          job.documentId,
          BaiduImportUploadState.failed,
          tr('漫画已上传，但无法关联到当前书库记录。'),
        );
      }
    } catch (error) {
      if (!_disposed) {
        _setState(
          job.documentId,
          BaiduImportUploadState.failed,
          _message(error),
        );
      }
    } finally {
      removeSession();
      _active = null;
      _cancellation = null;
      if (!_disposed) notifyListeners();
      _schedule();
    }
  }

  void _setState(DocumentId id, BaiduImportUploadState state, [String? error]) {
    database.execute(
      'UPDATE baidu_upload_jobs SET state=?, error=? WHERE document_id=?',
      [state.name, error, id.value],
    );
  }

  static String _message(Object error) => switch (error) {
    SourceException(kind: SourceErrorKind.unauthorized) => tr(
      '百度账号需要重新连接，或当前应用尚无写入权限。',
    ),
    SourceException(kind: SourceErrorKind.forbidden) => tr(
      '当前百度应用无法写入此目录，请检查上传权限。',
    ),
    SourceException(kind: SourceErrorKind.cancelled) => tr('连接已断开，可重新连接后重试。'),
    SourceException(kind: SourceErrorKind.offline) => tr('网络不可用，恢复连接后可重试。'),
    SourceException(kind: SourceErrorKind.timeout) => tr('百度网盘响应超时，可重试。'),
    FileSystemException() => tr('找不到可上传的本机导入副本。'),
    _ => tr('上传未完成。请检查百度网盘目录、写入权限和剩余空间。'),
  };

  static Future<BaiduFileMetadata> _upload(
    StorageSource source,
    BaiduImportUploadJob job,
    CancellationToken cancellation,
    void Function(int, int) onProgress,
  ) {
    final inner = source is SessionStorageSource ? source.inner : source;
    if (inner is! BaiduNetdiskStorageSource) {
      throw StateError('Expected a Baidu Netdisk source');
    }
    return inner.uploadFile(
      localPath: job.localPath,
      remotePath: job.remotePath,
      cancellation: cancellation,
      onProgress: onProgress,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _cancellation?.cancel();
    unawaited(_sourceChanges.cancel());
    super.dispose();
  }
}
