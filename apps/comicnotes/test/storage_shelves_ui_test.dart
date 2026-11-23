import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';
import 'offline_lifecycle_test.dart' show driveWork;
import 'offline_replica_test.dart'
    show OfflineFixture, queueForFixture, queuedState;
import 'remote_fixture.dart' show checkImage;

void main() {
  late OfflineFixture fixture;
  setUp(() async {
    fixture = OfflineFixture();
    await fixture.init();
  });
  tearDown(() => fixture.close());

  testWidgets('logged-out downloaded shelf cancels and removes only its copy', (
    tester,
  ) async {
    _viewport(tester);
    final operation = (await tester.runAsync(fixture.download))!;
    final download = File('${fixture.files.root}/${operation.target}');
    fixture.session.revoke();
    fixture.registry.unregister(fixture.remote.id);
    final before = fixture.identity();
    final remoteOpens = fixture.remote.opens;
    await _mount(tester, fixture);
    await _goShelf(tester, '已下载');
    expect(_visibleFiles(tester), [fixture.entry.document.id]);

    await _singleMenu(tester, '移除下载…');
    expect(find.textContaining('最后一个可用副本'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(download.existsSync(), isTrue);
    expect(_visibleFiles(tester), [fixture.entry.document.id]);
    expect(fixture.identity(), before);

    await _singleMenu(tester, '移除下载…');
    final deleted = _downloadDeleted(fixture);
    await tester.tap(find.text('仅移除下载'));
    await driveWork(tester, deleted);
    await tester.pumpAndSettle();
    expect(download.existsSync(), isFalse);
    expect(find.byType(SingleBookView), findsNothing);
    expect(fixture.catalog.entries, hasLength(1));
    expect(fixture.identity(), before);
    expect(fixture.remote.opens, remoteOpens);
    await _goShelf(tester, '漫画');
    expect(_visibleFiles(tester), [fixture.entry.document.id]);
    await tester.longPress(find.byType(CNPosterCard));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理副本…'));
    await tester.pumpAndSettle();
    expect(find.text('移除下载…'), findsNothing);
    expect(find.text('删除本地文件…'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'local import removal keeps the external original and note identity',
    (tester) async {
      _viewport(tester);
      final documentsDirectory = '${fixture.dir.path}/documents';
      final original = File('${fixture.dir.path}/original.cbz');
      final imported = (await tester.runAsync(() async {
        await original.writeAsBytes(fixture.remote.bytes);
        final result = await CbzDocument.importCopy(
          original.path,
          documentsDirectory,
          id: fixture.entry.document.id,
        );
        await result.document.close();
        return result;
      }))!;
      final copy = File(imported.replicaLocation);
      final importReplica = DocumentReplica(
        id: const DocumentReplicaId('local-import-copy'),
        documentId: fixture.entry.document.id,
        sourceId: const SourceId('local'),
        locator: SourceLocator(copy.path),
        kind: DocumentReplicaKind.managedLocal,
        fingerprint: fixture.entry.document.fingerprint,
      );
      fixture.documents.saveReplica(importReplica);
      fixture.documents.removeReplica(fixture.entry.replica!.id);
      fixture.session.revoke();
      fixture.registry.unregister(fixture.remote.id);
      final before = fixture.identity();
      final remoteOpens = fixture.remote.opens;
      await _mount(tester, fixture, documentsDirectory: documentsDirectory);
      await _settleCovers(tester);
      await _goShelf(tester, '本地导入');
      await _settleCovers(tester);
      expect(_visibleFiles(tester), [fixture.entry.document.id]);
      await _singleMenu(tester, '删除本地文件…');
      expect(find.textContaining('外部原文件不会删除'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(copy.existsSync(), isTrue);
      expect(_visibleFiles(tester), [fixture.entry.document.id]);

      await _singleMenu(tester, '删除本地文件…');
      await tester.tap(find.text('仅删除本地文件'));
      await _waitFor(
        tester,
        () => fixture.documents
            .replicasForDocument(fixture.entry.document.id)
            .every((replica) => replica.id != importReplica.id),
      );
      await tester.pumpAndSettle();
      expect(copy.existsSync(), isFalse);
      expect(original.readAsBytesSync(), fixture.remote.bytes);
      expect(find.byType(SingleBookView), findsNothing);
      expect(fixture.identity(), before);
      expect(fixture.remote.opens, remoteOpens);
      await _goShelf(tester, '漫画');
      expect(_visibleFiles(tester), [fixture.entry.document.id]);
      expect(
        SqliteAnnotationStore(
          fixture.db,
        ).forDocument(fixture.entry.document.id).single.body,
        'Retain',
      );
      expect(fixture.catalog.entries.single.progress!.pageIndex, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'downloaded series excludes other volumes and survives last-copy deletion',
    (tester) async {
      _viewport(tester);
      await tester.runAsync(fixture.download);
      final other = LibraryEntry(
        series: fixture.entry.series,
        publication: Publication(
          id: const PublicationId('undownloaded-volume'),
          seriesId: fixture.entry.series.id,
          title: 'Undownloaded volume',
          number: 2,
        ),
        document: Document(
          id: const DocumentId('undownloaded-document'),
          format: DocumentFormat.cbz,
          pageCount: 3,
          fingerprint: fixture.entry.document.fingerprint,
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('undownloaded-remote'),
          documentId: const DocumentId('undownloaded-document'),
          sourceId: fixture.remote.id,
          locator: SourceLocator('undownloaded-file'),
          kind: DocumentReplicaKind.remote,
        ),
      );
      fixture.catalog.add(other);
      fixture.session.revoke();
      fixture.registry.unregister(fixture.remote.id);
      final before = fixture.identity();
      await _mount(tester, fixture);
      await _goShelf(tester, '已下载');
      expect(_visibleFiles(tester), [fixture.entry.document.id]);
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      final header = tester.widget<SeriesDetailHeader>(
        find.byType(SeriesDetailHeader),
      );
      expect(header.summary.documents.map((entry) => entry.document.id), [
        fixture.entry.document.id,
      ]);
      final overview = tester
          .widget<SeriesResourceOverviewPanel>(
            find.byType(SeriesResourceOverviewPanel),
          )
          .overview;
      expect(overview.fileCount, 2);
      expect(overview.localFileCount, 1);
      final resourceBar = find.byType(SeriesResourceOverviewPanel);
      for (final label in ['已入库 2 个文件', '本机可读 1 个文件']) {
        expect(
          find.descendant(of: resourceBar, matching: find.byTooltip(label)),
          findsOneWidget,
        );
      }
      expect(find.text('仅显示「已下载」中的文件'), findsOneWidget);
      expect(
        find.byKey(const ValueKey(DocumentId('undownloaded-document'))),
        findsNothing,
      );

      await tester.longPress(find.byKey(ValueKey(fixture.entry.document.id)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理副本…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除下载…'));
      await tester.pumpAndSettle();
      final deleted = _downloadDeleted(fixture);
      await tester.tap(find.text('仅移除下载'));
      await driveWork(tester, deleted);
      await tester.pumpAndSettle();
      expect(find.text('「已下载」中已没有这部作品的文件。'), findsOneWidget);
      expect(find.byType(SeriesDetailHeader), findsNothing);
      expect(fixture.identity(), before);
      expect(fixture.catalog.entries, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('返回书架'));
      await tester.pumpAndSettle();
      expect(find.byType(SeriesDetailHeader), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('series multiselect queues volumes and removes only downloads', (
    tester,
  ) async {
    _viewport(tester);
    final second = (await tester.runAsync(
      () =>
          AddRemotePublication(
            catalog: fixture.catalog,
            validateFirstPage: checkImage,
          ).execute(
            binding: SourceBinding(
              fixture.registry,
              fixture.registry.require(fixture.remote.id),
            ),
            entry: SourceEntry(
              locator: SourceLocator('second-volume'),
              name: 'Second.cbz',
              kind: SourceEntryKind.file,
            ),
            title: 'Second',
            volumeNumber: 2,
            seriesId: fixture.entry.series.id,
            cancellation: CancellationController().token,
          ),
    ))!.entry;
    final ids = [fixture.entry.document.id, second.document.id];
    final before = fixture.identity();
    final queue = queueForFixture(fixture);
    addTearDown(queue.dispose);
    await _mount(tester, fixture, downloadQueue: queue);
    await _goShelf(tester, '漫画');
    await tester.tap(find.byType(CNPosterCard));
    await tester.pumpAndSettle();

    final firstVolume = find.byKey(ValueKey(ids.first));
    await tester.longPress(firstVolume);
    await tester.pumpAndSettle();
    await tester.tap(find.text('离线下载…'));
    await tester.pumpAndSettle();
    final downloadPanel = find.widgetWithText(Dialog, '离线下载');
    expect(
      find.descendant(of: downloadPanel, matching: find.text('加入队列')),
      findsOneWidget,
    );
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(queue.items, isEmpty);

    Future<void> selectBoth() async {
      await tester.tap(find.byTooltip('多选'));
      await tester.pumpAndSettle();
      for (final id in ids) {
        await tester.tap(find.byKey(ValueKey(id)));
        await tester.pumpAndSettle();
      }
    }

    await selectBoth();
    final completed = Future.wait([
      for (final id in ids)
        queuedState(queue, id, DownloadQueueState.completed),
    ]);
    await tester.tap(find.text('下载所选'));
    await driveWork(tester, completed);
    await tester.pumpAndSettle();
    expect(queue.items.map((item) => item.documentId), ids.reversed);
    expect(find.byTooltip('多选'), findsOneWidget);
    expect(find.byTooltip('已下载 · 离线可读'), findsNWidgets(2));
    expect(find.byTooltip('移除下载'), findsNothing);

    await selectBoth();
    await tester.tap(find.text('移除下载'));
    await tester.pumpAndSettle();
    expect(find.text('移除 2 个下载？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出多选'), findsOneWidget);
    expect(
      ids.map((id) => fixture.store.latest(id)?.phase),
      everyElement(OfflinePhase.completed),
    );
    await tester.tap(find.text('移除下载'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅移除下载'));
    await _waitFor(
      tester,
      () => ids.every(
        (id) => fixture.store.latest(id)?.phase == OfflinePhase.deleted,
      ),
    );
    await tester.pumpAndSettle();
    expect(fixture.identity(), before);
    expect(find.byTooltip('多选'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _mount(
  WidgetTester tester,
  OfflineFixture fixture, {
  String? documentsDirectory,
  DownloadQueue? downloadQueue,
}) async {
  await tester.pumpWidget(
    ComicNotesApp(
      catalog: fixture.catalog,
      annotationStore: SqliteAnnotationStore(fixture.db),
      offline: fixture.coordinator,
      downloadQueue: downloadQueue,
      documentsDirectory: documentsDirectory,
      openDocument: (_) => fixture.open(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _goShelf(WidgetTester tester, String label) async {
  if (label == '漫画') {
    await tapLibraryManagement(tester);
  } else {
    await tapLibraryDestination(tester, label);
  }
  await tester.pumpAndSettle();
}

Iterable<DocumentId> _visibleFiles(WidgetTester tester) => tester
    .widget<SingleBookView>(find.byType(SingleBookView))
    .entries
    .map((entry) => entry.document.id);

Future<void> _singleMenu(WidgetTester tester, String action) async {
  await tester.longPress(find.byType(CNPosterCard));
  await tester.pumpAndSettle();
  await tester.tap(find.text('管理副本…'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

Future<void> _downloadDeleted(OfflineFixture fixture) =>
    fixture.coordinator.changes.firstWhere(
      (_) =>
          fixture.store.latest(fixture.entry.document.id)?.phase ==
          OfflinePhase.deleted,
    );

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  final deadline = Stopwatch()..start();
  while (!condition() && deadline.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(() => Future<void>(() {}));
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(condition(), isTrue, reason: 'The storage operation must finish');
}

Future<void> _settleCovers(WidgetTester tester) async {
  final pending = [
    for (final cover in tester.widgetList<ComicCover>(find.byType(ComicCover)))
      if (cover.cache != null) cover.cache!.load(cover.document),
  ];
  await driveWork(tester, Future.wait(pending));
  await tester.pumpAndSettle();
}
