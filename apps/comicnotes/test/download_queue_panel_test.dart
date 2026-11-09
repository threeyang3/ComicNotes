import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_panel.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart' show OfflineFixture, queueForFixture;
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
