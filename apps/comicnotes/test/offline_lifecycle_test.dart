import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'database_schema_fixture.dart';
import 'fixtures/library_navigation.dart';
import 'offline_replica_test.dart'
    show OfflineFixture, StreamedRemote, queueForFixture, queuedState;
import 'remote_fixture.dart';
import 'source_ui_test.dart' show pumpReal;

class GateLocal implements StorageSource {
  final inner = const LocalStorageSource();
  Future<void> Function()? before;
  SourceErrorKind? failure;
  int opens = 0;
  @override
  SourceId get id => inner.id;
  @override
  String get displayName => inner.displayName;
  @override
  SourceCapabilities get capabilities => inner.capabilities;
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => inner.list(locator, cancellation: cancellation);
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => inner.stat(locator, cancellation: cancellation);
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    opens++;
    await before?.call();
    if (failure != null) {
      throw SourceException(
        kind: failure!,
        message: 'synthetic',
        retryable: false,
      );
    }
    return inner.openRandomAccess(locator, cancellation: cancellation);
  }
}

Future<void> driveWork(WidgetTester tester, Future<Object?> work) async {
  var done = false;
  Object? failure;
  work.then(
    (_) => done = true,
    onError: (Object e, StackTrace _) {
      failure = e;
      done = true;
    },
  );
  final deadline = Stopwatch()..start();
  while (!done && deadline.elapsed < const Duration(seconds: 10)) {
    // Let native file I/O run, then advance the widget fake clock so the
    // verifier's per-page event-loop yield can execute. No timing assertion.
    await tester.runAsync(() => Future<void>(() {}));
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(done, isTrue, reason: 'offline operation must complete');
  if (failure != null) throw failure!;
}

void main() {
  late OfflineFixture f;
  setUp(() async {
    f = OfflineFixture();
    await f.init();
  });
  tearDown(() => f.close());
  test(
    'O18 opening window holds use lease before file handle exists',
    () async {
      await f.download();
      final local = GateLocal(),
          entered = Completer<void>(),
          release = Completer<void>();
      local.before = () async {
        entered.complete();
        await release.future;
      };
      f.registry.unregister(local.id);
      f.registry.register(local);
      final opening = f.open();
      await entered.future;
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<OfflineException>()),
      );
      release.complete();
      final opened = await opening;
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<OfflineException>()),
      );
      await opened.close();
      await f.coordinator.remove(f.entry.document.id);
    },
  );
  test(
    'O15 file deleted after selection is confirmed missing and falls back',
    () async {
      final downloaded = await f.download();
      final local = GateLocal();
      local.before = () =>
          File('${f.files.root}/${downloaded.target}').delete();
      f.registry.unregister(local.id);
      f.registry.register(local);
      final doc = await f.open();
      expect(local.opens, 1);
      await doc.close();
      expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.missing);
    },
  );
  for (final failure in [
    SourceErrorKind.unavailable,
    SourceErrorKind.cancelled,
  ]) {
    test('O16 $failure neither marks missing nor falls back', () async {
      await f.download();
      final local = GateLocal()..failure = failure;
      f.registry.unregister(local.id);
      f.registry.register(local);
      final requests = f.remote.opens;
      await expectLater(f.open(), throwsA(isA<SourceException>()));
      expect(f.remote.opens, requests);
      expect(
        f.documents
            .replicasForDocument(f.entry.document.id)
            .where((r) => r.kind == DocumentReplicaKind.managedLocal)
            .single
            .availability,
        DocumentAvailability.available,
      );
    });
  }
  test(
    'O16 corrupt local CBZ fails conservatively and releases use lock',
    () async {
      final r = await f.download();
      final requests = f.remote.opens;
      await File('${f.files.root}/${r.target}').writeAsString('broken');
      await expectLater(f.open(), throwsA(isA<ComicDocumentException>()));
      expect(f.remote.opens, requests);
      await f.coordinator.remove(f.entry.document.id);
    },
  );
  test('O16 actual permission denial is not classified as missing', () async {
    final file = File('${f.dir.path}/denied.cbz');
    await file.writeAsBytes([1]);
    final result = await Process.run('chmod', ['000', file.path]);
    expect(result.exitCode, 0);
    try {
      await expectLater(
        const LocalStorageSource().openRandomAccess(SourceLocator(file.path)),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.unavailable,
          ),
        ),
      );
    } finally {
      await Process.run('chmod', ['600', file.path]);
    }
  });
  test(
    'O13 completed record before notification survives recovery; missing is distinct',
    () async {
      final r = await f.download();
      final before = f.remote.opens;
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      await f.coordinator.recover();
      expect(
        f.store.latest(f.entry.document.id)!.phase,
        OfflinePhase.completed,
      );
      await File('${f.files.root}/${r.target}').delete();
      await f.coordinator.recover();
      expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.missing);
      expect(f.remote.opens, before);
    },
  );
  test(
    'O13 unconfirmed final ownership is quarantined, never automatically published or deleted',
    () async {
      f.store.failPublish = true;
      f.files.fault = 'delete';
      var r = await f.download();
      r = r.change(phase: OfflinePhase.publishing, ownsFinal: false);
      f.store.save(r);
      f.files.fault = '';
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      expect(
        f.store.latest(f.entry.document.id)!.phase,
        OfflinePhase.cleanupRequired,
      );
      expect(await f.files.length(r.target), r.size);
      expect(
        f.documents.replicasForDocument(f.entry.document.id),
        hasLength(1),
      );
    },
  );
  test(
    'O13 completed unsafe or wrong-length file is unavailable, not silently selected',
    () async {
      final r = await f.download();
      await File('${f.files.root}/${r.target}').writeAsString('short');
      await f.coordinator.recover();
      expect(
        f.store.latest(f.entry.document.id)!.phase,
        OfflinePhase.quarantined,
      );
      expect(
        f.documents
            .replicasForDocument(f.entry.document.id)
            .where((r) => r.kind == DocumentReplicaKind.managedLocal)
            .single
            .availability,
        DocumentAvailability.unavailable,
      );
      await f.coordinator.remove(f.entry.document.id);
    },
  );
  test(
    'O19 legacy managedLocal replica is never eligible for delete download',
    () async {
      final old = File('${f.dir.path}/old-import.cbz');
      await old.writeAsBytes(f.remote.bytes);
      f.documents.saveReplica(
        DocumentReplica(
          id: const DocumentReplicaId('old'),
          documentId: f.entry.document.id,
          sourceId: const SourceId('local'),
          location: old.path,
          kind: DocumentReplicaKind.managedLocal,
        ),
      );
      await expectLater(
        f.coordinator.remove(f.entry.document.id),
        throwsA(isA<OfflineException>()),
      );
      await expectLater(
        f.download(),
        throwsA(
          isA<OfflineException>().having((e) => e.code, 'code', 'alreadyLocal'),
        ),
      );
      expect(await old.exists(), isTrue);
    },
  );
  test(
    'O20 real v5 database migration preserves all original rows and reopens',
    () async {
      final identity = f.identity(legacyNames: true);
      f.db.execute('DROP TABLE offline_operations');
      for (final table in [
        'want_to_read_series',
        'shelf_exclusions',
        'shelf_documents',
        'document_editions',
        'download_queue_items',
        'comic_scan_reports',
        'comic_scan_items',
        'comic_scan_rules',
        'comic_roots',
        'series_metadata',
        'series_field_locks',
        'metadata_cache',
      ]) {
        f.db.execute('DROP TABLE $table');
      }
      dropCompanionSchema(f.db);
      f.db.execute('PRAGMA user_version=5');
      f.db.dispose();
      f.openDb();
      expect(
        f.db.select('PRAGMA user_version').single['user_version'],
        comicNotesSchemaVersion,
      );
      expect(f.identity(legacyNames: true), identity);
      f.db.dispose();
      f.openDb();
      expect(f.identity(legacyNames: true), identity);
    },
  );
  testWidgets('reader offers a whole-file download after a Range failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = StreamedRemote(remoteArchive(count: 2));
    final entry = await tester.runAsync(() => f.registerStreamed(source));
    final id = entry!.document.id;
    final queue = queueForFixture(f);
    addTearDown(queue.dispose);
    SourceErrorKind? failure;
    var disconnectWhileOpening = false;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: f.catalog,
        offline: f.coordinator,
        downloadQueue: queue,
        openDocument: (id) async {
          if (disconnectWhileOpening) f.registry.unregister(source.id);
          if (failure case final kind?) {
            throw SourceException(
              kind: kind,
              message: 'fixture',
              retryable: false,
            );
          }
          return f.open(id);
        },
      ),
    );

    Future<void> openBook() async {
      await tester.tap(find.text('Streamed series'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Streamed'));
      await tester.pumpAndSettle();
    }

    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await openBook();
    final add = find.widgetWithText(FilledButton, '加入下载队列');
    expect(add, findsOneWidget);
    expect(queue.items, isEmpty);
    expect(f.coordinator.status(id), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(queue.items, isEmpty);

    for (final kind in [
      SourceErrorKind.unauthorized,
      SourceErrorKind.notFound,
      SourceErrorKind.forbidden,
    ]) {
      failure = kind;
      await openBook();
      expect(add, findsNothing);
      expect(queue.items, isEmpty);
    }

    failure = SourceErrorKind.rangeUnsupported;
    f.registry.unregister(source.id);
    f.registry.register(RemoteFixture(source.bytes, id: source.id));
    await openBook();
    expect(add, findsNothing);
    expect(queue.items, isEmpty);

    f.registry.unregister(source.id);
    f.registry.register(source);
    disconnectWhileOpening = true;
    await openBook();
    expect(add, findsNothing);
    expect(queue.items, isEmpty);
    disconnectWhileOpening = false;
    f.registry.register(source);

    failure = null;
    await openBook();
    final completed = queuedState(queue, id, DownloadQueueState.completed);
    await tester.tap(add);
    await driveWork(tester, completed);
    await tester.pumpAndSettle();
    final item = queue.itemFor(id);
    expect(item?.sourceReplicaId, entry.replica!.id);
    expect(item?.sourceId, source.id);
    expect(source.downloadOpens, 1);
    expect(f.coordinator.status(id)?.phase, OfflinePhase.completed);
  });

  testWidgets(
    'O21 O22 App task survives navigation, cancel retry download restart read delete',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var sources = SourcesController(
        registry: f.registry,
        catalog: f.catalog,
        importer: AddRemotePublication(
          catalog: f.catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [],
      );
      Future<ComicDocument>? opening;
      final firstQueue = queueForFixture(f);
      addTearDown(firstQueue.dispose);
      var queue = firstQueue;
      Widget app() => ComicNotesApp(
        catalog: f.catalog,
        sources: sources,
        offline: f.coordinator,
        downloadQueue: queue,
        annotationStore: SqliteAnnotationStore(f.db),
        openDocument: (_) => opening = f.open(),
      );
      await tester.pumpWidget(app());
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      final entered = Completer<void>(), release = Completer<void>();
      f.files.beforeWrite = () async {
        if (!entered.isCompleted) {
          entered.complete();
          await release.future;
        }
      };
      final id = f.entry.document.id;
      await tester.tap(find.byTooltip('加入队列'));
      await driveWork(tester, entered.future);
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '网盘来源');
      await tester.pumpAndSettle();
      expect(f.coordinator.active, f.entry.document.id);
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      final pending = queuedState(queue, id, DownloadQueueState.cancelled);
      await tester.tap(find.byTooltip(RegExp(r'^取消当前下载(?: · |$)')));
      release.complete();
      await driveWork(tester, pending);
      await tester.pumpAndSettle();
      expect(find.byTooltip(RegExp(r'已取消$')), findsOneWidget);
      f.files.fault = 'write';
      final failed = queuedState(queue, id, DownloadQueueState.needsAttention);
      await tester.tap(find.byTooltip(RegExp(r'^重试(?: · |$)')));
      await driveWork(tester, failed);
      await tester.pumpAndSettle();
      expect(find.byTooltip(RegExp('待处理')), findsOneWidget);
      expect(queue.running, isFalse, reason: 'disk full stops dispatch');
      f.files.fault = '';
      final complete = queuedState(queue, id, DownloadQueueState.completed);
      await tester.tap(find.byTooltip(RegExp(r'^重试(?: · |$)')));
      await tester.pumpAndSettle();
      expect(queue.itemFor(id)?.state, DownloadQueueState.waiting);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '已下载');
      await tester.pumpAndSettle();
      expect(find.text('已在本机'), findsNothing);
      expect(find.text('下载队列'), findsNothing);
      await tester.tap(find.byTooltip('下载队列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续队列'));
      await driveWork(tester, complete);
      await tester.pumpAndSettle();
      expect(find.textContaining('下载完成'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Series'), findsOneWidget);
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('已下载 · 离线可读'), findsOneWidget);
      expect(find.byType(ComicReaderScreen), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      sources.dispose();
      final requests = f.remote.opens;
      f.session.revoke();
      f.registry = SourceRegistry([const LocalStorageSource()]);
      f.db.dispose();
      f.openDb();
      await tester.runAsync(f.coordinator.recover);
      queue = queueForFixture(f);
      addTearDown(queue.dispose);
      expect(queue.running, isFalse);
      expect(queue.itemFor(id)?.state, DownloadQueueState.completed);
      sources = SourcesController(
        registry: f.registry,
        catalog: f.catalog,
        importer: AddRemotePublication(
          catalog: f.catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [],
      );
      await tester.pumpWidget(app());
      await tapLibraryDestination(tester, '已下载');
      await tester.pumpAndSettle();
      expect(find.text('已在本机'), findsNothing);
      expect(find.text('下载队列'), findsNothing);
      await tester.tap(find.byTooltip('下载队列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除已结束记录'));
      await tester.pumpAndSettle();
      expect(queue.items, isEmpty);
      expect(f.coordinator.status(id)?.phase, OfflinePhase.completed);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Volume'));
      await tester.pump();
      await driveWork(tester, opening!);
      await driveWork(tester, opening!.then((doc) => doc.readPage(1)));
      await pumpReal(tester);
      expect(find.text('2 / 3'), findsOneWidget);
      expect(
        tester
            .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
            .annotations
            .single
            .body,
        'Retain',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await driveWork(tester, opening!.then((doc) => doc.close()));
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('移除下载'), findsNothing);
      await tester.tap(
        find.widgetWithText(ListTile, 'Volume'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理副本…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除下载…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('这是最后一个可用副本'), findsOneWidget);
      final deleted = f.coordinator.changes.firstWhere(
        (_) =>
            f.store.latest(f.entry.document.id)?.phase == OfflinePhase.deleted,
      );
      await tester.tap(find.text('仅移除下载'));
      await tester.pump();
      await driveWork(tester, deleted);
      await tester.pumpAndSettle();
      expect(f.store.latest(f.entry.document.id)!.phase, OfflinePhase.deleted);
      expect(queue.items, isEmpty);
      expect(f.catalog.entries, hasLength(1));
      expect(
        SqliteAnnotationStore(
          f.db,
        ).forDocument(f.entry.document.id).single.body,
        'Retain',
      );
      expect(f.remote.opens, requests);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      sources.dispose();
    },
  );
}
