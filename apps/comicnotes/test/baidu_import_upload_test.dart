import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/upload/baidu_import_upload.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart' show checkImage, remoteArchive;

const _documentId = DocumentId('local-comic');
const _sourceId = SourceId('connected-baidu');
const _accountId = '1234567';
const _fsid = '9876543';

void main() {
  test(
    'upload records a Baidu copy and keeps the local replica first',
    () async {
      BaiduImportUploadJob? sentJob;
      StorageSource? usedSource;
      final fixture = await _fixture((
        source,
        job,
        cancellation,
        progress,
      ) async {
        usedSource = source;
        sentJob = job;
        cancellation.throwIfCancelled();
        final size = await File(job.localPath).length();
        progress(size, size);
        return _uploaded(job, size);
      });
      final states = <BaiduImportUploadState?>{};
      fixture.controller.addListener(
        () => states.add(fixture.controller.jobs.firstOrNull?.state),
      );

      expect(fixture.enqueue(), isTrue);
      final queued = fixture.controller.jobs.single;
      expect(queued.state, BaiduImportUploadState.queued);
      expect(queued.sourceId, _sourceId);
      expect(queued.localPath, fixture.file.path);
      expect(
        queued.remotePath,
        matches(r'^/漫画同步/第一卷 \[漫笺-[a-f0-9]{16}\]\.cbz$'),
      );
      expect(fixture.enqueue(), isFalse);
      await _waitFor(fixture.controller, () => fixture.controller.jobs.isEmpty);

      expect(usedSource, same(fixture.source));
      expect(states, contains(BaiduImportUploadState.uploading));
      expect(sentJob?.remotePath, queued.remotePath);
      expect(fixture.controller.sent, await fixture.file.length());
      expect(fixture.controller.total, fixture.controller.sent);
      final entry = fixture.catalog.entries.single;
      expect(entry.baiduUpload, _link);
      expect(entry.replica?.id, fixture.local.id);
      expect(fixture.catalog.exportLibraryEntries().single.baiduUpload, _link);

      final remote = fixture.replicas
          .replicasForDocument(_documentId)
          .singleWhere((replica) => replica.kind == DocumentReplicaKind.remote);
      expect(remote.sourceId, _sourceId);
      expect(remote.location, BaiduLocator.file(_fsid).value);
      expect(remote.availability, DocumentAvailability.available);
      expect(fixture.enqueue(), isFalse);
      await _checkLocalReading(fixture);
    },
  );

  test('a failed upload leaves a readable local comic and can retry', () async {
    final destinations = <String>[];
    final fixture = await _fixture((_, job, _, _) async {
      destinations.add(job.remotePath);
      if (destinations.length == 1) {
        throw const SourceException(
          kind: SourceErrorKind.offline,
          message: 'private provider diagnostic',
          retryable: true,
        );
      }
      return _uploaded(job, await File(job.localPath).length());
    });

    expect(fixture.enqueue(), isTrue);
    await _waitFor(
      fixture.controller,
      () =>
          fixture.controller.jobs.firstOrNull?.state ==
          BaiduImportUploadState.failed,
    );
    expect(fixture.controller.jobs.single.error, '网络不可用，恢复连接后可重试。');
    final entry = fixture.catalog.entries.single;
    expect(entry.baiduUpload, isNull);
    expect(entry.replica?.id, fixture.local.id);
    expect(fixture.replicas.replicasForDocument(_documentId), hasLength(1));

    await _checkLocalReading(fixture);

    fixture.controller.retry(_documentId);
    expect(fixture.controller.jobs.single.state, BaiduImportUploadState.queued);
    expect(fixture.controller.jobs.single.error, isNull);
    await _waitFor(fixture.controller, () => fixture.controller.jobs.isEmpty);
    expect(destinations, [destinations.first, destinations.first]);
    expect(fixture.catalog.entries.single.baiduUpload, _link);
    expect(fixture.catalog.entries.single.replica?.id, fixture.local.id);
  });

  test('unsupported or missing local files never reach the uploader', () async {
    var sends = 0;
    final fixture = await _fixture((_, job, _, _) async {
      sends++;
      return _uploaded(job, 0);
    });
    expect(fixture.enqueue(name: 'unsupported.txt'), isFalse);
    expect(fixture.controller.jobs, isEmpty);

    await fixture.file.delete();
    expect(fixture.enqueue(), isTrue);
    await _waitFor(
      fixture.controller,
      () =>
          fixture.controller.jobs.firstOrNull?.state ==
          BaiduImportUploadState.failed,
    );
    expect(fixture.controller.jobs.single.error, '找不到可上传的本机导入副本。');
    expect(sends, 0);
    expect(fixture.catalog.entries.single.baiduUpload, isNull);
  });
}

BaiduUploadedReplica get _link => BaiduUploadedReplica(
  accountKey: BaiduImportUploadController.accountKey(_accountId),
  fsid: _fsid,
);

BaiduFileMetadata _uploaded(BaiduImportUploadJob job, int size) =>
    BaiduFileMetadata(
      fsid: _fsid,
      name: p.posix.basename(job.remotePath),
      path: job.remotePath,
      size: size,
    );

Future<void> _waitFor(
  BaiduImportUploadController controller,
  bool Function() done,
) async {
  if (done()) return;
  final completed = Completer<void>();
  void check() {
    if (!completed.isCompleted && done()) completed.complete();
  }

  controller.addListener(check);
  try {
    await completed.future.timeout(const Duration(seconds: 5));
  } finally {
    controller.removeListener(check);
  }
}

Future<void> _checkLocalReading(_Fixture fixture) async {
  final document = await OpenDocumentUseCase(
    documents: fixture.replicas,
    replicas: fixture.replicas,
    pageMaps: fixture.catalog,
    sources: fixture.registry,
  ).execute(_documentId);
  try {
    expect(document.pageCount, 1);
    await checkImage(await document.readPage(0));
  } finally {
    await document.close();
  }
}

typedef _Fixture = ({
  BaiduImportUploadController controller,
  SqliteLibraryCatalog catalog,
  SqliteDocumentStore replicas,
  SourceRegistry registry,
  DocumentReplica local,
  File file,
  StorageSource source,
  bool Function({String name}) enqueue,
});

Future<_Fixture> _fixture(SendBaiduImport send) async {
  final temporary = await Directory.systemTemp.createTemp('baidu-import-test-');
  addTearDown(() => temporary.delete(recursive: true));
  final documents = await Directory(
    p.join(temporary.path, 'documents'),
  ).create();
  final file = await File(
    p.join(documents.path, 'comic.cbz'),
  ).writeAsBytes(remoteArchive(count: 1));
  final database = sqlite3.open(p.join(temporary.path, 'library.sqlite'));
  final catalog = SqliteLibraryCatalog(database);
  addTearDown(catalog.close);
  final replicas = SqliteDocumentStore(database);
  final accounts = SqliteSourceAccountStore(database);
  final now = DateTime.utc(2026);
  accounts.save(
    SourceAccount(
      id: _sourceId,
      provider: 'baidu',
      accountId: _accountId,
      authProfileId: 'fixture',
      displayName: '测试网盘',
      credentialRef: 'unused-fixture',
      createdAt: now,
      updatedAt: now,
      lifecycle: SourceLifecycle.configured,
      enabled: true,
    ),
  );
  final source = BaiduNetdiskStorageSource(
    id: _sourceId,
    credentials: StaticBaiduCredentialProvider(''),
  );
  addTearDown(source.dispose);
  final registry = SourceRegistry([const LocalStorageSource(), source]);

  final inspected = await const DefaultDocumentFactory().inspect(
    id: _documentId,
    format: DocumentFormat.cbz,
    source: await LocalFileDataSource.open(file.path),
  );
  final document = Document(
    id: _documentId,
    format: DocumentFormat.cbz,
    pageCount: inspected.pageCount,
    fingerprint: inspected.fingerprint,
    pages: inspected.documentPages,
  );
  await inspected.close();
  const seriesId = SeriesId('series');
  final local = DocumentReplica(
    id: const DocumentReplicaId('managed-copy'),
    documentId: _documentId,
    sourceId: const SourceId('local'),
    location: file.path,
    kind: DocumentReplicaKind.managedLocal,
  );
  catalog.add(
    LibraryEntry(
      series: Series(id: seriesId, title: '测试漫画'),
      publication: Publication(
        id: const PublicationId('volume'),
        seriesId: seriesId,
        title: '第一卷',
      ),
      document: document,
      replica: local,
      originLocations: ['/imports/第一卷.cbz'],
    ),
  );
  final controller = BaiduImportUploadController(
    database: database,
    catalog: catalog,
    replicas: replicas,
    accounts: accounts,
    registry: registry,
    documentsDirectory: documents.path,
    send: send,
  );
  addTearDown(controller.dispose);
  controller.chooseFolder(_sourceId, '/漫画同步');
  bool enqueue({String name = '第一卷.cbz'}) =>
      controller.enqueue(_documentId, file.path, name, controller.target!);
  return (
    controller: controller,
    catalog: catalog,
    replicas: replicas,
    registry: registry,
    local: local,
    file: file,
    source: source,
    enqueue: enqueue,
  );
}
