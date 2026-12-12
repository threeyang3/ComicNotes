import 'dart:async';

import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_panel.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/offline/download_queue_ui.dart';
import 'package:comicnotes/features/offline/offline_actions.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart'
    show OfflineFixture, queueForFixture, queuedState;
import 'remote_fixture.dart' show checkImage;

void main() {
  late OfflineFixture fixture;
  late DownloadQueue queue;
  late _SummaryOnlyCatalog catalog;

  setUp(() async {
    fixture = OfflineFixture();
    await fixture.init();
    queue = queueForFixture(fixture);
    catalog = _SummaryOnlyCatalog(fixture.catalog);
  });

  tearDown(() async {
    queue.dispose();
    await fixture.close();
  });

  testWidgets('only active controls rebuild as verification advances', (
    tester,
  ) async {
    final id = fixture.entry.document.id;
    queue.dispose();
    late _Pause hash, pages, source;
    late Future<void> finished;
    await tester.runAsync(() async {
      hash = _Pause();
      pages = _Pause();
      source = _Pause();
      fixture.files.beforeRead = hash.wait;
      fixture.coordinator = OfflineCoordinator(
        store: fixture.store,
        documents: fixture.documents,
        replicas: fixture.documents,
        registry: fixture.registry,
        files: fixture.files,
        usage: fixture.usage,
        blockSize: 65536,
        validateImage: (bytes) async {
          await checkImage(bytes);
          await pages.wait();
        },
      );
      fixture.remote.beforeStat = () async {
        if (fixture.coordinator.verificationProgress?.stage ==
            OfflineVerificationStage.source) {
          await source.wait();
        }
      };
      queue = queueForFixture(fixture)..enqueue(id);
      finished = queuedState(queue, id, DownloadQueueState.completed);
      queue.start();
    });
    try {
      await tester.runAsync(() => hash.entered);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: DownloadQueuePanel(queue: queue, catalog: catalog),
                ),
                OfflineActions(
                  coordinator: fixture.coordinator,
                  queue: queue,
                  documentId: id,
                ),
                OfflineActions(
                  coordinator: fixture.coordinator,
                  queue: queue,
                  documentId: id,
                  compact: true,
                  iconOnly: true,
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.textContaining('校验文件 · 0 B / '), findsNWidgets(3));
      final indicators = find.byType(LinearProgressIndicator);
      Iterable<double?> fractions() => tester
          .widgetList<LinearProgressIndicator>(indicators)
          .map((widget) => widget.value);
      expect(fractions(), [0, 0]);
      expect(catalog.documentQueries, isNotEmpty);
      catalog.documentQueries.clear();
      final initialReads = fixture.store.summaryReads;
      var queueNotifications = 0;
      queue.addListener(() => queueNotifications++);
      await tester.runAsync(() {
        hash.release();
        return pages.entered;
      });
      await tester.pump();
      expect(find.textContaining('已检查 0 / 3 页'), findsNWidgets(3));
      expect(find.byTooltip('取消当前下载 · 已检查 0 / 3 页'), findsOneWidget);
      expect(fractions(), [0, 0]);
      await tester.runAsync(() {
        pages.release();
        return source.entered;
      });
      await tester.pump();
      expect(find.textContaining('正在核对来源版本…'), findsNWidgets(3));
      expect(fractions(), [null, null]);
      expect(queueNotifications, 0);
      expect(catalog.documentQueries, isEmpty);
      expect(fixture.store.summaryReads, initialReads);
    } finally {
      await tester.runAsync(() {
        hash.release();
        pages.release();
        source.release();
        return finished.timeout(const Duration(seconds: 8));
      });
    }
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('已下载 · 离线可读'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('verification labels and bars use only the current stage counts', () {
    final status = OfflineStatus(
      id: 'trial',
      documentId: fixture.entry.document.id,
      phase: OfflinePhase.verifying,
      size: 8192,
      written: 8192,
      ownsFinal: false,
    );
    for (final (stage, done, total, label, value) in [
      (
        OfflineVerificationStage.file,
        2048,
        8192,
        '校验文件 · 2.0 KiB / 8.0 KiB',
        .25,
      ),
      (OfflineVerificationStage.file, 123, 0, '已校验 123 B', null),
      (OfflineVerificationStage.pages, 0, null, '正在确认页数…', null),
      (OfflineVerificationStage.pages, 1, null, '已检查 1 页', null),
      (OfflineVerificationStage.pages, 1, 4, '已检查 1 / 4 页', .25),
    ]) {
      final progress = OfflineVerificationProgress(
        operationId: status.id,
        stage: stage,
        completed: done,
        total: total,
      );
      expect(activeDownloadLabel(status, progress), label);
      expect(downloadFraction(status, progress), value);
    }
  });

  testWidgets('empty hidden download tab performs no library queries', (
    tester,
  ) async {
    expect(fixture.entry.documentPages, isNotEmpty);
    // iPad keeps the download panel mounted while the library tab is selected.
    await tester.pumpWidget(_app(queue, catalog, selectedTab: 0));
    expect(
      find.byType(DownloadQueuePanel, skipOffstage: false),
      findsOneWidget,
    );
    expect(catalog.documentQueries, isEmpty);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_app(queue, catalog, selectedTab: 1));
    expect(find.text('队列为空。可以从作品详情选择文件加入队列。'), findsOneWidget);
    expect(catalog.documentQueries, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('network retry is explicit and still yields to reading', (
    tester,
  ) async {
    queue.dispose();
    queue = DownloadQueue(
      store: SqliteDownloadQueueStore(fixture.db),
      offline: fixture.coordinator,
      readingActivity: const AlwaysStoppedAnimation(true),
      isReading: () => true,
      inspect: (_, _, _) async => fail('reading must defer queued work'),
    )..recover();
    final id = fixture.entry.document.id;
    queue.enqueue(id);
    SqliteDownloadQueueStore(fixture.db).save([
      queue
          .itemFor(id)!
          .change(DownloadQueueState.needsAttention, reason: 'offline'),
    ]);
    queue.recover();
    final opens = fixture.remote.opens;
    await tester.pumpWidget(_app(queue, catalog));
    expect(find.text('重试网络任务（1）'), findsOneWidget);
    expect(queue.running, isFalse);
    await tester.tap(find.byKey(const ValueKey('download-retry-network')));
    await tester.pump();
    expect(queue.running, isTrue);
    expect(queue.blockedByReading, isTrue);
    expect(queue.itemFor(id)?.state, DownloadQueueState.waiting);
    expect(fixture.remote.opens, opens);
    expect(find.byKey(const ValueKey('download-retry-network')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('queue rows load only their summaries and include new imports', (
    tester,
  ) async {
    final unrelated = (await tester.runAsync(
      () => _register(fixture, 'Unrelated volume'),
    ))!;
    final first = fixture.entry.document.id;
    expect(queue.enqueue(first), DownloadEnqueueResult.added);
    await tester.pumpWidget(_app(queue, catalog));

    expect(
      find.byKey(ValueKey('download-item-${first.value}')),
      findsOneWidget,
    );
    expect(catalog.documentQueries.toSet(), {first});
    expect(catalog.loadedPageCounts, everyElement(0));
    expect(tester.takeException(), isNull);

    // The panel remains mounted while another book is imported and enqueued.
    final added = (await tester.runAsync(
      () => _register(fixture, 'Fresh volume'),
    ))!;
    final second = added.document.id;
    expect(queue.enqueue(second), DownloadEnqueueResult.added);
    await tester.pump();

    expect(
      find.byKey(ValueKey('download-item-${second.value}')),
      findsOneWidget,
    );
    expect(find.textContaining('Fresh volume'), findsOneWidget);
    expect(find.text('书库文件不可用'), findsNothing);
    expect(catalog.documentQueries.toSet(), {first, second});
    expect(catalog.documentQueries, isNot(contains(unrelated.document.id)));
    expect(catalog.loadedPageCounts, everyElement(0));
    expect(tester.takeException(), isNull);

    queue.remove(first);
    queue.remove(second);
    catalog.documentQueries.clear();
    await tester.pump();
    expect(find.text('队列为空。可以从作品详情选择文件加入队列。'), findsOneWidget);
    expect(catalog.documentQueries, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('macOS enqueue feedback distinguishes added and missing files', (
    tester,
  ) async {
    final id = fixture.entry.document.id;
    final results = [
      queue.enqueue(id),
      queue.enqueue(const DocumentId('missing')),
    ];
    expect(results, [
      DownloadEnqueueResult.added,
      DownloadEnqueueResult.missingDocument,
    ]);
    var started = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => CNNoticeTheme(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                finishDownloadEnqueue(context, queue, results);
                started = queue.running;
                queue.stop();
              },
              child: const Text('离线下载'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('离线下载'));
    await tester.pumpAndSettle();
    expect(started, isTrue);
    expect(queue.itemFor(id)?.state, DownloadQueueState.waiting);
    expect(find.text('部分文件需要检查'), findsOneWidget);
    expect(find.text('已排队 1 个，文件不可用 1 个。'), findsOneWidget);
    expect(find.text('已加入下载队列'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('macOS reports a successful enqueue on one line', (tester) async {
    final first = fixture.entry.document.id;
    final second = (await tester.runAsync(
      () => _register(fixture, 'Second volume'),
    ))!.document.id;
    late BuildContext downloadContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => CNNoticeTheme(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              downloadContext = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    void enqueue(List<DocumentId> ids) {
      final results = ids.map(queue.enqueue).toList();
      expect(results, everyElement(DownloadEnqueueResult.added));
      finishDownloadEnqueue(downloadContext, queue, results);
      queue.stop();
    }

    enqueue([first]);
    await tester.pumpAndSettle();
    expect(find.text('已加入下载队列'), findsOneWidget);
    expect(find.textContaining('所选'), findsNothing);
    expect(find.textContaining('排队 1 个'), findsNothing);

    queue.remove(first);
    enqueue([first, second]);
    await tester.pumpAndSettle();
    expect(find.text('已将 2 个文件加入下载队列'), findsOneWidget);
    expect(find.text('已加入下载队列'), findsNothing);
    expect(find.textContaining('所选'), findsNothing);
    expect(find.textContaining('排队 2 个'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

class _Pause {
  final _entered = Completer<void>();
  final _released = Completer<void>();

  Future<void> get entered =>
      _entered.future.timeout(const Duration(seconds: 8));

  Future<void> wait() {
    if (!_entered.isCompleted) _entered.complete();
    return _released.future;
  }

  void release() {
    if (!_released.isCompleted) _released.complete();
  }
}

Widget _app(
  DownloadQueue queue,
  LibraryCatalog catalog, {
  int selectedTab = 1,
}) => MaterialApp(
  theme: CNTheme.light(),
  home: Scaffold(
    body: IndexedStack(
      index: selectedTab,
      children: [
        const Center(child: Text('书库')),
        DownloadQueuePanel(queue: queue, catalog: catalog),
      ],
    ),
  ),
);

Future<LibraryEntry> _register(OfflineFixture fixture, String title) async {
  final result =
      await AddRemotePublication(
        catalog: fixture.catalog,
        validateFirstPage: checkImage,
      ).register(
        binding: SourceBinding(
          fixture.registry,
          fixture.registry.require(fixture.remote.id),
        ),
        entry: SourceEntry(
          locator: SourceLocator(title),
          name: '$title.cbz',
          kind: SourceEntryKind.file,
        ),
        title: title,
        seriesId: fixture.entry.series.id,
        cancellation: CancellationController().token,
      );
  return result.entry;
}

class _SummaryOnlyCatalog extends MemoryLibraryCatalog
    implements LibrarySummaryQueries {
  _SummaryOnlyCatalog(this.delegate);

  final LibrarySummaryQueries delegate;
  final documentQueries = <DocumentId>[];
  final loadedPageCounts = <int>[];

  @override
  List<LibraryEntry> get entries =>
      throw StateError('Download queue must not load complete library entries');

  @override
  List<LibraryEntry> get summaryEntries =>
      throw StateError('Download queue must not scan the complete library');

  @override
  LibraryEntry? summaryForDocument(DocumentId id) {
    documentQueries.add(id);
    final entry = delegate.summaryForDocument(id);
    if (entry != null) loadedPageCounts.add(entry.documentPages.length);
    return entry;
  }

  @override
  List<DocumentPage> pagesForDocument(DocumentId id) =>
      throw StateError('Download queue must not load document page maps');
}
