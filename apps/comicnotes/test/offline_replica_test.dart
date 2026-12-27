import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/offline/download_queue_ui.dart';
import 'package:comicnotes/features/offline/offline_actions.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_115/comicnotes_source_115.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'remote_fixture.dart';

DownloadQueue queueForFixture(OfflineFixture fixture) => DownloadQueue(
  store: SqliteDownloadQueueStore(fixture.db),
  offline: fixture.coordinator,
  readingActivity: const AlwaysStoppedAnimation(false),
  isReading: () => false,
  inspect: (_, _, _) async => fail('fixture is already inspected'),
)..recover();

Future<void> queuedState(
  DownloadQueue queue,
  DocumentId id,
  DownloadQueueState state,
) {
  final reached = Completer<void>();
  void check() {
    if (queue.itemFor(id)?.state != state) return;
    queue.removeListener(check);
    reached.complete();
  }

  queue.addListener(check);
  check();
  return reached.future;
}

class ControlledRemote extends RemoteFixture {
  ControlledRemote(super.bytes);
  String mode = '';
  int peak = 0, inFlight = 0, peakFlight = 0;
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => _ControlledData(
    await super.openRandomAccess(locator, cancellation: cancellation),
    this,
  );
}

class StreamedRemote extends RemoteFixture implements DownloadStorageSource {
  StreamedRemote(super.bytes, {this.truncated = false, this.downloadError})
    : super(id: const SourceId('streamed'));

  final bool truncated;
  final Object? downloadError;
  static const chunkSize = 8192;
  int downloadOpens = 0;

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    browse: true,
    stat: true,
    randomAccess: true,
    download: true,
  );

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    opens++;
    throw const SourceException(
      kind: SourceErrorKind.rangeUnsupported,
      message: 'This fixture only serves whole-file requests',
      retryable: false,
    );
  }

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    downloadOpens++;
    if (downloadError case final error?) throw error;
    final end = truncated ? bytes.length - 1 : bytes.length;
    for (var start = 0; start < end; start += chunkSize) {
      cancellation?.throwIfCancelled();
      yield Uint8List.sublistView(bytes, start, min(start + chunkSize, end));
    }
  }
}

class _ControlledData implements RandomAccessDataSource {
  _ControlledData(this.inner, this.owner);
  final RandomAccessDataSource inner;
  final ControlledRemote owner;
  @override
  String get identifier => inner.identifier;
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async =>
      await inner.length() + (owner.mode == 'length' ? 1 : 0);
  @override
  Future<Uint8List> read(int offset, int length) async {
    owner.peak = max(owner.peak, length);
    owner.peakFlight = max(owner.peakFlight, ++owner.inFlight);
    try {
      if (owner.mode == 'eof' && offset > 0) return Uint8List(0);
      if (owner.mode == 'long') return Uint8List(length + 1);
      return await inner.read(
        offset,
        owner.mode == 'short' ? min(length, 997) : length,
      );
    } finally {
      owner.inFlight--;
    }
  }

  @override
  Future<void> close() => inner.close();
}

class FaultFiles extends OfflineFiles {
  FaultFiles(super.root, {super.resolveLocation});
  String fault = '';
  Future<void> Function()? afterMove, beforeWrite, beforeRead;
  @override
  Future<OfflineWriter> create(String relative) async {
    final writer = await super.create(relative);
    return _FaultWriter(writer.handle, this);
  }

  @override
  Future<void> publish(String a, String b) async {
    if (fault == 'rename') throw const FileSystemException('synthetic');
    if (fault == 'collision') {
      final target = File(await path(b));
      await target.parent.create(recursive: true);
      await target.writeAsString('unknown');
    }
    await super.publish(a, b);
    await afterMove?.call();
  }

  @override
  Stream<List<int>> read(
    String relative, {
    int chunkSize = 1024 * 1024,
  }) async* {
    await beforeRead?.call();
    if (fault == 'digest') {
      final file = File(await path(relative));
      final handle = await file.open(mode: FileMode.append);
      await handle.writeByte(0);
      await handle.close();
    }
    yield* super.read(relative, chunkSize: chunkSize);
  }

  @override
  Future<int?> length(String relative) async {
    if (fault == 'inspect' && relative.startsWith('objects/')) {
      throw const FileSystemException('temporary inspection failure');
    }
    return super.length(relative);
  }

  @override
  Future<void> delete(String p) async {
    if (fault == 'delete' ||
        fault == 'deleteFinal' && p.startsWith('objects/')) {
      throw const FileSystemException('synthetic');
    }
    await super.delete(p);
  }
}

class _FaultWriter extends OfflineWriter {
  _FaultWriter(super.handle, this.files);
  final FaultFiles files;
  @override
  Future<void> write(Uint8List bytes) async {
    await files.beforeWrite?.call();
    if (files.fault == 'write' || files.fault == 'permission') {
      throw FileSystemException(
        'synthetic',
        '',
        OSError('synthetic', files.fault == 'permission' ? 13 : 28),
      );
    }
    await super.write(bytes);
  }

  @override
  Future<void> flush() async {
    if (files.fault == 'flush') throw const FileSystemException('synthetic');
    await super.flush();
  }

  @override
  Future<void> close() async {
    await super.close();
    if (files.fault == 'close') throw const FileSystemException('synthetic');
  }
}

class FaultStore extends SqliteOfflineStore {
  FaultStore(super.db);
  bool failPublish = false, failDelete = false;
  int summaryReads = 0;
  final transferCheckpoints = <int>[];
  void Function()? committed;

  @override
  OfflineStatus? summary(DocumentId id) {
    summaryReads++;
    return super.summary(id);
  }

  @override
  void save(OfflineOperation o) {
    super.save(o);
    if (o.phase == OfflinePhase.transferring && o.written > 0) {
      transferCheckpoints.add(o.written);
    }
  }

  @override
  void publish(OfflineOperation o, String p, void Function() check) {
    if (failPublish) throw StateError('synthetic DB failure');
    super.publish(o, p, check);
    committed?.call();
  }

  @override
  void finishDelete(OfflineOperation o) {
    if (failDelete) throw StateError('synthetic DB failure');
    super.finishDelete(o);
  }
}

class OfflineFixture {
  late Directory dir;
  late Database db;
  late SqliteLibraryCatalog catalog;
  late SqliteDocumentStore documents;
  late FaultStore store;
  late FaultFiles files;
  late ControlledRemote remote;
  late SourceRegistry registry;
  late OfflineCoordinator coordinator;
  late SourceSession session;
  var usage = ReplicaUsage();
  final locations = <String, String>{};
  String? activeLocationId;
  late LibraryEntry entry;
  Future<void> init() async {
    final temporary = await Directory.systemTemp.createTemp('f4a-');
    dir = Directory(await temporary.resolveSymbolicLinks());
    remote = ControlledRemote(remoteArchive(count: 3));
    session = SourceSession();
    registry = SourceRegistry([
      const LocalStorageSource(),
      SessionStorageSource(remote, session),
    ]);
    files = FaultFiles('${dir.path}/offline');
    openDb();
    entry =
        (await AddRemotePublication(
              catalog: catalog,
              validateFirstPage: checkImage,
            ).execute(
              binding: SourceBinding(registry, registry.require(remote.id)),
              entry: candidate,
              title: 'Volume',
              newSeriesTitle: 'Series',
              cancellation: CancellationController().token,
            ))
            .entry;
    catalog.updateProgress(
      DocumentProgress(
        documentId: entry.document.id,
        pageIndex: 1,
        pageId: entry.documentPages[1].id,
        updatedAt: DateTime.utc(2026),
      ),
    );
    SqliteAnnotationStore(db).save(
      Annotation(
        id: 'note',
        documentId: entry.document.id,
        pageId: entry.documentPages[1].id,
        kind: AnnotationKind.region,
        body: 'Retain',
        region: NormalizedRect(.1, .1, .2, .2),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
    remote.peak = 0;
    remote.peakFlight = 0;
  }

  void openDb({String? offlineRoot}) {
    usage = ReplicaUsage();
    files = FaultFiles(
      offlineRoot ?? '${dir.path}/offline',
      resolveLocation: (id) async => locations[id],
    );
    db = sqlite3.open('${dir.path}/library.sqlite');
    catalog = SqliteLibraryCatalog(db);
    documents = SqliteDocumentStore(db);
    store = FaultStore(db);
    coordinator = OfflineCoordinator(
      store: store,
      documents: documents,
      replicas: documents,
      registry: registry,
      files: files,
      usage: usage,
      validateImage: checkImage,
      catalog: catalog,
      blockSize: 65536,
      activeLocationId: () => activeLocationId,
    );
  }

  Future<LibraryEntry> registerStreamed(StreamedRemote source) async {
    registry.register(source);
    final registered =
        await AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ).register(
          binding: SourceBinding(registry, source),
          entry: SourceEntry(
            locator: candidate.locator,
            name: 'Streamed.cbz',
            kind: SourceEntryKind.file,
            size: source.bytes.length,
            revision: source.revision,
          ),
          title: 'Streamed',
          newSeriesTitle: 'Streamed series',
          cancellation: CancellationController().token,
        );
    return registered.entry;
  }

  Future<OfflineOperation> download() =>
      coordinator.download(entry.document.id);
  Future<ComicDocument> open([DocumentId? id]) => OpenDocumentUseCase(
    documents: documents,
    replicas: documents,
    pageMaps: catalog,
    sources: registry,
    usage: usage,
    offline: store,
    offlineFiles: files,
  ).execute(id ?? entry.document.id);
  List<Object?> identity({bool legacyNames = false}) => [
    for (final t in [
      'series',
      'publications',
      'documents',
      'publication_documents',
      'document_pages',
      'reading_progress',
      'annotations',
    ])
      [
        t,
        db
            .select('SELECT * FROM $t ORDER BY 1')
            .map(
              (row) => [
                for (final column in row.keys)
                  if (!legacyNames ||
                      !const {
                        'full_title',
                        'custom_display_title',
                        'original_filename',
                      }.contains(column))
                    row[column],
              ],
            )
            .toList(),
      ],
  ];
  Future<void> close() async {
    db.dispose();
    await dir.delete(recursive: true);
  }
}

void main() {
  late OfflineFixture f;
  setUp(() async {
    f = OfflineFixture();
    await f.init();
  });
  tearDown(() => f.close());
  const location = '1e3a6368-98bc-438b-bc40-dcac61f0ed22';

  test(
    'downloads keep their original folder after changing the default',
    () async {
      final chosen = await Directory('${f.dir.path}/chosen').create();
      f.locations[location] = chosen.path;
      f.activeLocationId = location;
      f.files.beforeWrite = () async => f.activeLocationId = null;

      final external = await f.download();
      expect(external.phase, OfflinePhase.completed);
      expect(external.locationId, location);
      expect(external.target, startsWith('locations/$location/objects/'));
      final original = await f.files.path(external.target);
      expect(
        p.isWithin(
          p.join(chosen.path, 'Manjian Downloads', location),
          original,
        ),
        isTrue,
      );
      expect(await File(original).readAsBytes(), f.remote.bytes);

      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      final id = f.entry.document.id;
      expect(f.store.latest(id)!.locationId, location);
      final opened = await f.open();
      await opened.close();

      final source = StreamedRemote(remoteArchive(count: 2));
      final next = await f.registerStreamed(source);
      final downloaded = await f.coordinator.download(next.document.id);
      expect(downloaded.phase, OfflinePhase.completed);
      expect(downloaded.locationId, isNull);
      expect(downloaded.target, startsWith('objects/'));

      await f.coordinator.remove(id);
      expect(await File(original).exists(), isFalse);
      expect(await f.files.length(downloaded.target), downloaded.size);
    },
  );

  test(
    'unavailable custom location preserves ownership and reopens after reauthorization',
    () async {
      final chosen = await Directory('${f.dir.path}/chosen').create();
      f.locations[location] = chosen.path;
      f.activeLocationId = location;
      final downloaded = await f.download();
      final original = File(await f.files.path(downloaded.target));
      final id = f.entry.document.id;

      f.locations.remove(location);
      // A live authorization failure is temporary, including when offline.
      f.registry.unregister(f.remote.id);
      await expectLater(
        f.open(),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.offline,
          ),
        ),
      );

      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      final retained = f.store.latest(id)!;
      expect(retained.phase, OfflinePhase.completed);
      expect(retained.ownsFinal, isTrue);
      expect(retained.error, 'storageUnavailable');
      expect(await original.readAsBytes(), f.remote.bytes);
      expect(await Directory(f.files.root).exists(), isFalse);
      expect(
        () => f.coordinator.download(id),
        throwsA(
          isA<OfflineException>().having(
            (e) => e.code,
            'code',
            'storageUnavailable',
          ),
        ),
      );

      f.locations[location] = chosen.path;
      await f.coordinator.recover();
      expect(f.store.latest(id)!.error, isNull);
      expect(
        f.documents
            .replicasForDocument(id)
            .singleWhere((replica) => replica.id == retained.replicaId)
            .availability,
        DocumentAvailability.available,
      );
      final opened = await f.open();
      await opened.close();
    },
  );

  test('custom publication preserves an unexpected existing target', () async {
    final chosen = await Directory('${f.dir.path}/chosen').create();
    f.locations[location] = chosen.path;
    f.activeLocationId = location;
    f.files.fault = 'collision';

    final operation = await f.download();
    expect(operation.phase, OfflinePhase.cleanupRequired);
    expect(operation.ownsFinal, isFalse);
    expect(
      await File(await f.files.path(operation.target)).readAsString(),
      'unknown',
    );
    expect(await f.files.length(operation.staging), isNull);
  });

  test(
    'recovery recognizes an exclusive rename committed before the database update',
    () async {
      final chosen = await Directory('${f.dir.path}/chosen').create();
      f.locations[location] = chosen.path;
      final document = f.entry.document;
      final bytes = f.remote.bytes;
      final operation = OfflineOperation(
        id: 'a1a117a7-413f-4649-8df8-a95c11da65f1',
        locationId: location,
        documentId: document.id,
        sourceId: f.remote.id,
        sourceReplicaId: f.entry.replica!.id,
        fingerprint: document.fingerprint!,
        pageMap: pageMapSignature(document.pages),
        size: bytes.length,
        written: bytes.length,
        digest: sha256.convert(bytes).toString(),
        phase: OfflinePhase.publishing,
        ownsStage: true,
      );
      final exclusive = f.files.movesStagingOnPublish(operation.target);
      final writer = await f.files.create(operation.staging);
      await writer.write(bytes);
      await writer.flush();
      await writer.close();
      f.store.save(operation);
      await f.files.publish(operation.staging, operation.target);
      expect(
        await f.files.length(operation.staging),
        exclusive ? isNull : bytes.length,
      );

      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      final published = f.store.latest(document.id)!;
      if (!exclusive) {
        expect(published.phase, OfflinePhase.cleanupRequired);
        expect(await f.files.length(published.target), bytes.length);
        return;
      }
      expect(published.phase, OfflinePhase.completed);
      expect(published.locationId, location);
      expect(published.ownsFinal, isTrue);
      expect(published.ownsStage, isFalse);
      expect(await f.files.length(published.target), bytes.length);
      final reader = await f.open();
      await reader.close();
    },
  );

  test(
    'whole-file stream prepares a Range-less CBZ under the registered ID',
    () async {
      final source = StreamedRemote(remoteArchive(count: 2));
      final registered = await f.registerStreamed(source);
      final id = registered.document.id;
      expect(registered.document.needsPreparation, isTrue);
      expect(source.stats, 0);

      final result = await f.coordinator.download(id);

      expect(result.phase, OfflinePhase.completed);
      expect(result.documentId, id);
      expect(result.written, source.bytes.length);
      expect(source.downloadOpens, 1);
      expect(source.opens, 0);
      expect(f.store.transferCheckpoints.first, StreamedRemote.chunkSize);
      expect(
        f.store.transferCheckpoints.length,
        lessThan((source.bytes.length / StreamedRemote.chunkSize).ceil()),
      );
      f.registry.unregister(source.id);
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();

      final prepared = f.catalog.browseDocument(id)!;
      final pages = f.catalog.pagesForDocument(id);
      expect(prepared.publication.id, registered.publication.id);
      expect(prepared.document.needsPreparation, isFalse);
      expect(prepared.document.fingerprint, isNotEmpty);
      expect(pages, hasLength(2));
      final opened = await f.open(id);
      try {
        expect(opened.fingerprint, prepared.document.fingerprint);
        expect(opened.documentPages.last.id, pages.last.id);
        await checkImage(await opened.readPage(1));
      } finally {
        await opened.close();
      }
    },
  );
  test(
    'truncated whole-file stream keeps the registered CBZ pending',
    () async {
      final source = StreamedRemote(remoteArchive(count: 2), truncated: true);
      final registered = await f.registerStreamed(source);
      final id = registered.document.id;

      final result = await f.coordinator.download(id);

      expect(result.phase, OfflinePhase.failed);
      expect(result.error, 'invalidLength');
      expect(f.coordinator.status(id)?.written, source.bytes.length - 1);
      expect(source.downloadOpens, 1);
      expect(source.opens, 0);
      expect(await f.files.length(result.staging), isNull);
      expect(await f.files.length(result.target), isNull);
      final pending = f.catalog.browseDocument(id)!;
      expect(pending.publication.id, registered.publication.id);
      expect(pending.document.needsPreparation, isTrue);
      expect(pending.document.fingerprint, isNull);
      expect(f.catalog.pagesForDocument(id), isEmpty);
      expect(
        f.documents.replicasForDocument(id).single.id,
        registered.replica!.id,
      );
    },
  );

  for (final scenario in [
    'storage restored',
    'moved',
    'previously quarantined',
    'replaced bytes',
    'wrong fingerprint',
    'wrong page map',
  ]) {
    test('recovery verifies legacy direct downloads ($scenario)', () async {
      final source = StreamedRemote(remoteArchive(count: 2));
      final id = (await f.registerStreamed(source)).document.id;
      final downloaded = await f.coordinator.download(id);
      final original = File(await f.files.path(downloaded.target));
      final moved = scenario != 'storage restored';
      final newRoot = moved
          ? '${f.dir.path}/new-container/offline'
          : '${f.dir.path}/offline';
      final target = File(p.normalize('$newRoot/${downloaded.target}'));
      if (moved) {
        await target.parent.create(recursive: true);
        await original.copy(target.path);
      }
      // Recreate the exact draft identity left in older completed SQLite rows.
      f.db.execute(
        "UPDATE offline_operations SET fingerprint='',page_map='[]' WHERE id=?",
        [downloaded.id],
      );
      if (!moved) {
        f.store.locationUnavailable(f.store.latest(id)!);
      } else if (scenario == 'previously quarantined') {
        f.store.quarantine(f.store.latest(id)!);
      } else if (scenario == 'replaced bytes') {
        final bytes = await target.readAsBytes();
        bytes[0] ^= 1;
        await target.writeAsBytes(bytes);
      } else if (scenario == 'wrong fingerprint') {
        f.db.execute(
          "UPDATE documents SET fingerprint='different' WHERE id=?",
          [id.value],
        );
      } else if (scenario == 'wrong page map') {
        f.db.execute(
          "UPDATE document_pages SET source_name='other.png' WHERE document_id=?",
          [id.value],
        );
      }
      f.registry.unregister(source.id);
      f.db.dispose();
      f.openDb(offlineRoot: newRoot);
      await f.coordinator.recover();
      final latest = f.store.latest(id)!;
      final replica = f.documents
          .replicasForDocument(id)
          .singleWhere((r) => r.id == downloaded.replicaId);
      expect(await target.length(), downloaded.size);
      if (!moved ||
          scenario == 'moved' ||
          scenario == 'previously quarantined') {
        expect(latest.phase, OfflinePhase.completed);
        expect(latest.fingerprint, downloaded.fingerprint);
        expect(latest.pageMap, downloaded.pageMap);
        expect(replica.location, target.path);
        expect(replica.availability, DocumentAvailability.available);
        f.files.beforeRead = () async =>
            fail('identity should be repaired once');
        await f.coordinator.recover();
        expect(f.store.latest(id)!.phase, OfflinePhase.completed);
        final opened = await f.open(id);
        try {
          await checkImage(await opened.readPage(1));
        } finally {
          await opened.close();
        }
      } else {
        expect(latest.phase, OfflinePhase.quarantined);
        expect(latest.fingerprint, isEmpty);
        expect(replica.availability, DocumentAvailability.unavailable);
        expect(replica.location, original.path);
      }
    });
  }
  for (final (error, reason, label) in [
    (
      Pan115StorageSource.originalUnavailable,
      'originalUnavailable',
      '当前来源限制访问此文件的原件',
    ),
    (
      const SourceException(
        kind: SourceErrorKind.forbidden,
        message: 'upstream details',
        retryable: false,
      ),
      'forbidden',
      '当前文件无访问权限',
    ),
    (
      const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'upstream details',
        retryable: false,
      ),
      'integrity',
      '文件内容已改变或校验失败，原阅读记录仍保留',
    ),
    (
      const SourceException(
        kind: SourceErrorKind.unauthorized,
        message: 'upstream details',
        retryable: false,
      ),
      'unauthorized',
      '所选来源需要重新授权',
    ),
    (
      const AccountException(AccountProblem.repairRequired),
      'authRequired',
      '所选来源需要重新授权',
    ),
    (
      const AccountException(AccountProblem.offline),
      'offline',
      '网络离线，请恢复连接后继续',
    ),
    (const AccountException(AccountProblem.timeout), 'timeout', '来源响应超时，请手动重试'),
  ]) {
    test('whole-file download preserves and reports $reason', () async {
      final source = StreamedRemote(
        remoteArchive(count: 2),
        downloadError: error,
      );
      final registered = await f.registerStreamed(source);
      final id = registered.document.id;
      final queue = queueForFixture(f);
      addTearDown(queue.dispose);
      expect(queue.enqueue(id), DownloadEnqueueResult.added);

      final failed = queuedState(queue, id, DownloadQueueState.needsAttention);
      queue.start();
      await failed.timeout(const Duration(seconds: 8));

      final operation = f.coordinator.status(id)!;
      expect(operation.phase, OfflinePhase.failed);
      expect(operation.error, reason);
      final saved = SqliteDownloadQueueStore(f.db).load().single;
      expect(saved.reason, reason);
      expect(downloadQueueReason(saved.reason), label);
      expect(
        f.documents.replicasForDocument(id).single.id,
        registered.replica!.id,
      );
    });
  }
  testWidgets('compact offline actions download and keep cancellation safe', (
    tester,
  ) async {
    final identity = f.identity();
    final queue = queueForFixture(f);
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: OfflineActions(
              coordinator: f.coordinator,
              queue: queue,
              documentId: f.entry.document.id,
              compact: true,
            ),
          ),
        ),
      ),
    );
    expect(find.byTooltip('加入队列'), findsOneWidget);
    await tester.runAsync(() async {
      final completed = queuedState(
        queue,
        f.entry.document.id,
        DownloadQueueState.completed,
      );
      await tester.tap(find.byTooltip('加入队列'));
      await completed.timeout(const Duration(seconds: 8));
    });
    await tester.pumpAndSettle();
    expect(
      f.coordinator.status(f.entry.document.id)?.phase,
      OfflinePhase.completed,
    );
    expect(
      find.textContaining('已下载 · 离线可读', findRichText: true),
      findsOneWidget,
    );
    expect(find.byTooltip('移除下载'), findsOneWidget);
    await tester.tap(find.byTooltip('移除下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      f.coordinator.status(f.entry.document.id)?.phase,
      OfflinePhase.completed,
    );
    expect(f.identity(), identity);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test(
    'O01 O03 O14 O20 O22 download same identity, reopen SQLite and read without remote',
    () async {
      final identity = f.identity();
      final result = await f.download();
      expect(result.phase, OfflinePhase.completed);
      expect(result.written, f.remote.bytes.length);
      expect(
        await File(await f.files.path(result.target)).readAsBytes(),
        f.remote.bytes,
      );
      expect(f.remote.peak, lessThanOrEqualTo(65536));
      expect(f.remote.peakFlight, 1);
      expect(f.identity(), identity);
      final before = f.remote.opens;
      f.session.revoke();
      f.registry.unregister(f.remote.id);
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      final opened = await f.open();
      await checkImage(await opened.readPage(1));
      expect(opened.documentPages[1].id, f.entry.documentPages[1].id);
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<OfflineException>()),
      );
      await opened.close();
      expect(f.remote.opens, before);
      expect(f.identity(), identity);
      await f.coordinator.remove(f.entry.document.id);
      expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.deleted);
      expect(
        f.documents.replicasForDocument(f.entry.document.id),
        hasLength(1),
      );
      expect(f.identity(), identity);
    },
  );
  for (final mode in ['short', 'eof', 'long', 'length']) {
    test('O02 $mode preserves bounds or refuses publication', () async {
      f.remote.mode = mode;
      final r = await f.download();
      expect(
        r.phase,
        mode == 'short' ? OfflinePhase.completed : OfflinePhase.failed,
      );
      expect(
        f.documents.replicasForDocument(f.entry.document.id).length,
        mode == 'short' ? 2 : 1,
      );
      expect(f.remote.closes, f.remote.opens);
    });
  }
  test(
    'O04 later compressed page changed with central directory untouched is rejected',
    () async {
      final data = f.remote.bytes;
      var headers = 0;
      for (var i = 0; i < data.length - 30; i++) {
        if (ByteData.sublistView(data).getUint32(i, Endian.little) ==
                0x04034b50 &&
            ++headers == 2) {
          final view = ByteData.sublistView(data);
          final start =
              i +
              30 +
              view.getUint16(i + 26, Endian.little) +
              view.getUint16(i + 28, Endian.little);
          data[start + 10] ^= 255;
          break;
        }
      }
      expect(headers, 2);
      final r = await f.download();
      expect(r.phase, OfflinePhase.failed);
      expect(
        f.documents.replicasForDocument(f.entry.document.id),
        hasLength(1),
      );
    },
  );
  for (final fault in [
    'write',
    'permission',
    'flush',
    'close',
    'rename',
    'collision',
  ]) {
    test(
      'O06 O07 $fault never publishes and collision preserves unknown file',
      () async {
        f.files.fault = fault;
        final r = await f.download();
        expect(r.phase, isNot(OfflinePhase.completed));
        expect(
          f.documents.replicasForDocument(f.entry.document.id),
          hasLength(1),
        );
        if (fault == 'collision') {
          expect(
            await File(await f.files.path(r.target)).readAsString(),
            'unknown',
          );
        }
      },
    );
  }
  test(
    'verification reports actual counts without library invalidations',
    () async {
      final progress = <OfflineVerificationProgress>[];
      final model = f.coordinator;
      final id = f.entry.document.id;
      var verifyingChanges = 0;
      final lifecycle = model.changes.listen((_) {
        if (model.status(id)?.phase == OfflinePhase.verifying) {
          verifyingChanges++;
        }
      });
      addTearDown(lifecycle.cancel);
      final samples = model.verificationChanges.listen((event) {
        expect(model.verificationProgress, same(event));
        progress.add(event);
      });
      addTearDown(samples.cancel);
      final result = await f.download();
      expect(result.phase, OfflinePhase.completed);
      expect(verifyingChanges, 1);
      expect(
        progress.map((event) => event.operationId),
        everyElement(result.id),
      );
      final file = progress.where(
        (e) => e.stage == OfflineVerificationStage.file,
      );
      expect(file.first.completed, 0);
      expect(file.last.completed, f.remote.bytes.length);
      expect(file.last.total, f.remote.bytes.length);
      final pages = progress.where(
        (e) => e.stage == OfflineVerificationStage.pages,
      );
      expect(pages.first.total, isNull);
      expect(pages.where((e) => e.total != null).first.completed, 0);
      expect(pages.last.completed, f.entry.document.pageCount);
      expect(pages.last.total, f.entry.document.pageCount);
      expect(progress.last.stage, OfflineVerificationStage.source);
      expect(model.verificationProgress, isNull);
    },
  );
  test(
    'cancellation from a page sample prevents publication and resets on retry',
    () async {
      final model = f.coordinator;
      final id = f.entry.document.id;
      final samples = model.verificationChanges.listen((event) {
        if (event.stage == OfflineVerificationStage.pages &&
            event.total != null) {
          model.cancel(id);
        }
      });
      final cancelled = await f.download();
      await samples.cancel();
      expect(cancelled.phase, OfflinePhase.cancelled);
      expect(model.verificationProgress, isNull);
      expect(await f.files.length(cancelled.staging), isNull);
      expect(await f.files.length(cancelled.target), isNull);
      final firstRetry = model.verificationChanges.first;
      final retry = await f.download();
      expect(retry.phase, OfflinePhase.completed);
      expect(retry.id, isNot(cancelled.id));
      expect((await firstRetry).operationId, retry.id);
      expect((await firstRetry).completed, 0);
    },
  );
  test(
    'a new revision after checking the last page prevents publication',
    () async {
      final changes = f.coordinator.verificationChanges.listen((sample) {
        if (sample.stage == OfflineVerificationStage.source) {
          f.remote.revision = 'changed';
        }
      });
      addTearDown(changes.cancel);
      final result = await f.download();
      expect(result.phase, OfflinePhase.failed);
      expect(result.error, 'versionChanged');
      expect(f.coordinator.verificationProgress, isNull);
      expect(await f.files.length(result.target), isNull);
    },
  );
  test('O05 SHA readback detects changed disk bytes', () async {
    f.files.fault = 'digest';
    final samples = <OfflineVerificationProgress>[];
    final changes = f.coordinator.verificationChanges.listen(samples.add);
    addTearDown(changes.cancel);
    final result = await f.download();
    expect(result.phase, OfflinePhase.failed);
    expect(result.error, 'digestMismatch');
    expect(samples, isNotEmpty);
    expect(
      samples.every((e) => e.stage == OfflineVerificationStage.file),
      isTrue,
    );
    expect(samples.last.fraction, lessThan(1));
    expect(f.coordinator.verificationProgress, isNull);
    expect(f.documents.replicasForDocument(f.entry.document.id), hasLength(1));
  });
  for (final change in ['pageCount', 'fingerprint', 'pageMap']) {
    test('O05 $change mismatch never replaces original records', () async {
      if (change == 'pageCount') f.remote.bytes = remoteArchive(count: 2);
      if (change == 'fingerprint') {
        f.db.execute("UPDATE documents SET fingerprint='different'");
      }
      if (change == 'pageMap') {
        f.db.execute(
          "UPDATE document_pages SET source_name='unmatched' WHERE page_index=1",
        );
      }
      final before = f.identity();
      final result = await f.download();
      expect(result.phase, OfflinePhase.failed);
      expect(f.identity(), before);
      expect(
        f.documents.replicasForDocument(f.entry.document.id),
        hasLength(1),
      );
    });
  }
  test(
    'O07 failed DB publish cleans moved file and permits retry with new ID',
    () async {
      f.store.failPublish = true;
      final failed = await f.download();
      expect(failed.phase, OfflinePhase.failed);
      expect(await f.files.length(failed.target), isNull);
      f.store.failPublish = false;
      final success = await f.download();
      expect(success.phase, OfflinePhase.completed);
      expect(success.id, isNot(failed.id));
    },
  );
  for (final point in ['open', 'transfer', 'verify', 'moved']) {
    test(
      'O08 O09 O12 cancellation at $point waits for owned resource and retry starts fresh',
      () async {
        final entered = Completer<void>(), release = Completer<void>();
        Future<void> block() async {
          if (!entered.isCompleted) {
            entered.complete();
            await release.future;
          }
        }

        if (point == 'open') f.remote.beforeOpen = block;
        if (point == 'transfer') f.files.beforeWrite = block;
        if (point == 'verify') {
          f.coordinator = OfflineCoordinator(
            store: f.store,
            documents: f.documents,
            replicas: f.documents,
            registry: f.registry,
            files: f.files,
            usage: f.usage,
            blockSize: 65536,
            validateImage: (_) => block(),
          );
        }
        if (point == 'moved') f.files.afterMove = block;
        final pending = f.download();
        await entered.future;
        expect(identical(f.download(), pending), isTrue);
        expect(
          () => f.coordinator.download(const DocumentId('other')),
          throwsA(isA<OfflineException>()),
        );
        f.coordinator.cancel(f.entry.document.id);
        release.complete();
        final r = await pending;
        expect(r.phase, OfflinePhase.cancelled);
        expect(
          f.documents.replicasForDocument(f.entry.document.id),
          hasLength(1),
        );
        expect(f.remote.closes, f.remote.opens);
        final next = await f.download();
        expect(next.phase, OfflinePhase.completed);
        expect(next.id, isNot(r.id));
      },
    );
  }
  test(
    'O10 cancel and disconnect after SQL commit cannot delete completed artifact',
    () async {
      f.store.committed = () {
        f.coordinator.cancel(f.entry.document.id);
        f.session.revoke();
      };
      final r = await f.download();
      expect(r.phase, OfflinePhase.completed);
      expect(await f.files.length(r.target), r.size);
      final doc = await f.open();
      await doc.close();
    },
  );
  test(
    'O11 replacing runtime under same SourceId cancels prior attempt',
    () async {
      final reached = Completer<void>(), release = Completer<void>();
      f.remote.beforeOpen = () async {
        reached.complete();
        await release.future;
      };
      final future = f.download();
      await reached.future;
      f.registry.unregister(f.remote.id);
      f.registry.register(SessionStorageSource(f.remote, SourceSession()));
      release.complete();
      expect((await future).phase, OfflinePhase.cancelled);
      expect(f.remote.closes, f.remote.opens);
    },
  );
  test(
    'O05 changed revision and changed page map are rejected without overwriting identity',
    () async {
      final original = f.identity();
      f.remote.beforeStat = () async {
        if (f.remote.stats == 4) f.remote.revision = 'v2';
      };
      expect((await f.download()).phase, OfflinePhase.failed);
      expect(f.identity(), original);
      f.remote.beforeStat = null;
      f.files.afterMove = () async {
        f.db.execute(
          "UPDATE document_pages SET source_name='changed' WHERE page_index=1",
        );
      };
      expect((await f.download()).phase, OfflinePhase.failed);
      expect(
        f.documents.replicasForDocument(f.entry.document.id),
        hasLength(1),
      );
    },
  );
  for (final phase in [
    OfflinePhase.preparing,
    OfflinePhase.transferring,
    OfflinePhase.verifying,
    OfflinePhase.publishing,
  ]) {
    test(
      'O13 recover $phase with real files and reopened SQLite, no network',
      () async {
        f.files.fault = 'delete';
        f.files.beforeWrite = () async {
          throw const FileSystemException('synthetic interrupted');
        };
        var r = await f.download();
        expect(r.phase, OfflinePhase.cleanupRequired);
        r = r.change(phase: phase);
        f.store.save(r);
        f.files.fault = '';
        f.files.beforeWrite = null;
        final requests = f.remote.opens;
        f.db.dispose();
        f.openDb();
        await f.coordinator.recover();
        await f.coordinator.recover();
        expect(
          f.store.latest(f.entry.document.id)!.phase,
          OfflinePhase.interrupted,
        );
        expect(await f.files.length(r.staging), isNull);
        expect(await f.files.length(r.target), isNull);
        expect(f.remote.opens, requests);
      },
    );
  }
  for (final (altered, observerThrows) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    test('completed replica recovery in a new storage root '
        '(altered: $altered, observerThrows: $observerThrows)', () async {
      final identity = f.identity();
      final downloaded = await f.download();
      final id = downloaded.documentId;
      final original = File(await f.files.path(downloaded.target));
      final previous = f.documents
          .replicasForDocument(id)
          .singleWhere((replica) => replica.id == downloaded.replicaId);
      final newRoot = '${f.dir.path}/new-container/offline';
      final target = File(p.normalize('$newRoot/${downloaded.target}'));
      await target.parent.create(recursive: true);
      await original.copy(target.path);
      if (altered) {
        final bytes = await target.readAsBytes();
        bytes[0] ^= 1;
        await target.writeAsBytes(bytes);
      }
      await original.writeAsString('old path is outside current storage');
      f.registry.unregister(f.remote.id);
      f.db.dispose();
      f.openDb(offlineRoot: newRoot);

      final progress = <OfflineRecoveryProgress>[];
      await f.coordinator.recover(
        onProgress: (value) {
          progress.add(value);
          if (observerThrows && value.fileBytes > 0) {
            throw StateError('Synthetic progress observer failure');
          }
        },
      );
      expect(progress.first.completed, 0);
      expect(progress.first.total, 1);
      final hashing = progress.where((p) => p.fileBytes > 0).toList();
      expect(hashing.first.verifiedBytes, 0);
      expect(hashing.last.verifiedBytes, downloaded.size);
      expect(hashing.last.fileBytes, downloaded.size);
      expect(progress.last.completed, 1);
      expect(progress.last.fraction, 1);

      final restored = f.documents
          .replicasForDocument(id)
          .singleWhere((replica) => replica.id == downloaded.replicaId);
      expect(
        await original.readAsString(),
        'old path is outside current storage',
      );
      expect(f.identity(), identity);
      if (altered) {
        expect(f.store.latest(id)?.phase, OfflinePhase.quarantined);
        expect(restored.availability, DocumentAvailability.unavailable);
        expect(restored.location, previous.location);
        expect(await target.length(), downloaded.size);
      } else {
        expect(f.store.latest(id)?.phase, OfflinePhase.completed);
        expect(restored.location, target.path);
        expect(restored.sourceId, previous.sourceId);
        expect(restored.fingerprint, previous.fingerprint);
        expect(restored.cachedAt, previous.cachedAt);
        expect(restored.updatedAt, previous.updatedAt);
        // A second recovery with the current locator should only check length.
        f.files.fault = 'digest';
        progress.clear();
        await f.coordinator.recover(onProgress: progress.add);
        expect(progress.every((p) => p.fileBytes == 0), isTrue);
        expect(progress.last.completed, 1);
        expect(await target.length(), downloaded.size);
        final opened = await f.open(id);
        try {
          expect(opened.id, id);
          await checkImage(await opened.readPage(1));
        } finally {
          await opened.close();
        }
      }
    });
  }
  test(
    'R1 quarantined published file survives repeated restart recovery',
    () async {
      final identity = f.identity();
      final r = await f.download();
      final opens = f.remote.opens, stats = f.remote.stats;
      f.files.fault = 'inspect';
      await f.coordinator.recover();
      expect(
        f.documents
            .replicasForDocument(f.entry.document.id)
            .singleWhere((r) => r.kind == DocumentReplicaKind.managedLocal)
            .availability,
        DocumentAvailability.unavailable,
      );
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      await f.coordinator.recover();
      expect(
        await File(await f.files.path(r.target)).readAsBytes(),
        f.remote.bytes,
      );
      expect(f.remote.opens, opens);
      expect(f.remote.stats, stats);
      expect(f.identity(), identity);
      await f.coordinator.remove(f.entry.document.id);
      expect(await f.files.length(r.target), isNull);
    },
  );
  test('N1 explicit deletion removes both owned publication links', () async {
    final identity = f.identity();
    f.files.fault = 'delete';
    final r = await f.download();
    expect(r.phase, OfflinePhase.cleanupRequired);
    expect(r.ownsStage && r.ownsFinal, isTrue);
    expect(await f.files.length(r.staging), r.size);
    expect(await f.files.length(r.target), r.size);
    f.files.fault = '';
    await f.coordinator.remove(f.entry.document.id);
    expect(await f.files.length(r.staging), isNull);
    expect(await f.files.length(r.target), isNull);
    f.db.dispose();
    f.openDb();
    await f.coordinator.recover();
    expect(await f.files.length(r.staging), isNull);
    expect(await f.files.length(r.target), isNull);
    expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.deleted);
    expect(f.identity(), identity);
  });
  test(
    'R1 legacy published cleanupRequired retains content on recovery',
    () async {
      final r = await f.download();
      f.store.save(r.change(phase: OfflinePhase.cleanupRequired));
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      await f.coordinator.recover();
      expect(
        f.store.latest(f.entry.document.id)!.phase,
        OfflinePhase.quarantined,
      );
      expect(
        await File(await f.files.path(r.target)).readAsBytes(),
        f.remote.bytes,
      );
    },
  );
  test(
    'N1 partial explicit deletion retains intent until restart cleanup',
    () async {
      final identity = f.identity();
      f.files.fault = 'delete';
      final r = await f.download();
      f.files.fault = 'deleteFinal';
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<FileSystemException>()),
      );
      expect(await f.files.length(r.staging), isNull);
      expect(await f.files.length(r.target), r.size);
      final pending = f.store.latest(f.entry.document.id)!;
      expect(pending.phase, OfflinePhase.deleting);
      expect(pending.ownsFinal, isTrue);
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      await f.coordinator.recover();
      expect(await f.files.length(r.staging), isNull);
      expect(await f.files.length(r.target), isNull);
      expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.deleted);
      expect(f.identity(), identity);
    },
  );
  test('O13 linked final before SQL commit is cleaned on restart', () async {
    f.files.fault = 'delete';
    final r = await f.download();
    expect(r.ownsFinal, isTrue);
    expect(f.documents.replicasForDocument(f.entry.document.id), hasLength(1));
    f.files.fault = '';
    f.db.dispose();
    f.openDb();
    await f.coordinator.recover();
    await f.coordinator.recover();
    expect(await f.files.length(r.target), isNull);
    expect(await f.files.length(r.staging), isNull);
    expect(
      f.store.latest(f.entry.document.id)!.phase,
      OfflinePhase.interrupted,
    );
  });
  test(
    'O12 failed initial stat is persisted and retry starts a new attempt',
    () async {
      f.remote.beforeStat = () async {
        throw const SourceException(
          kind: SourceErrorKind.offline,
          message: 'synthetic',
          retryable: true,
        );
      };
      final failed = await f.download();
      expect(failed.phase, OfflinePhase.failed);
      expect(failed.written, 0);
      f.remote.beforeStat = null;
      final completed = await f.download();
      expect(completed.phase, OfflinePhase.completed);
      expect(completed.id, isNot(failed.id));
    },
  );
  for (final failure in ['file', 'database']) {
    test(
      'O17 deleting $failure failure survives DB reopen and preserves all identities',
      () async {
        await f.download();
        final identity = f.identity();
        f.files.fault = failure == 'file' ? 'delete' : '';
        f.store.failDelete = failure == 'database';
        await expectLater(
          f.coordinator.remove(f.entry.document.id),
          throwsA(anything),
        );
        expect(
          f.store.latest(f.entry.document.id)!.phase,
          OfflinePhase.deleting,
        );
        expect(
          f.documents
              .replicasForDocument(f.entry.document.id)
              .where((r) => r.kind == DocumentReplicaKind.managedLocal)
              .single
              .availability,
          DocumentAvailability.unavailable,
        );
        f.files.fault = '';
        f.db.dispose();
        f.openDb();
        await f.coordinator.recover();
        await f.coordinator.recover();
        expect(
          f.store.latest(f.entry.document.id)!.phase,
          OfflinePhase.deleted,
        );
        expect(f.identity(), identity);
      },
    );
  }
  test(
    'O15 missing local file falls back once and is marked missing',
    () async {
      final r = await f.download();
      await File(await f.files.path(r.target)).delete();
      final before = f.remote.opens;
      final doc = await f.open();
      await doc.close();
      expect(f.remote.opens, before + 1);
      expect(
        f.documents
            .replicasForDocument(f.entry.document.id)
            .firstWhere((r) => r.kind == DocumentReplicaKind.managedLocal)
            .availability,
        DocumentAvailability.missing,
      );
    },
  );
  test(
    'O19 paths and symlinks are refused, old imports and unknown files stay intact',
    () async {
      await expectLater(f.files.delete('../outside'), throwsA(anything));
      await Directory('${f.dir.path}/offline').create();
      final external = File('${f.dir.path}/important');
      await external.writeAsString('keep');
      await Link('${f.dir.path}/offline/objects').create(f.dir.path);
      await expectLater(
        f.files.delete('objects/${generateUuidV4()}.cbz'),
        throwsA(anything),
      );
      expect(await external.readAsString(), 'keep');
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<OfflineException>()),
      );
    },
  );
}
