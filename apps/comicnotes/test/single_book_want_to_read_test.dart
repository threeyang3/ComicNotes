import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('single-book table previews a selection before opening it', (
    tester,
  ) async {
    _viewport(tester);
    final entries = _entries();
    final reads = <DocumentId>[];
    final openedDetails = <DocumentId>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleBookView(
            entries: entries,
            listView: true,
            coverWidth: 160,
            onRead: (entry) => reads.add(entry.document.id),
            onShelves: (_) {},
            onDetails: (entry) => openedDetails.add(entry.document.id),
          ),
        ),
      ),
    );
    expect(find.text('进度'), findsOneWidget);
    expect(find.byType(ComicCover), findsNothing);

    Finder rowTitle(LibraryEntry entry) => find
        .text(
          volumeDisplayName(
            entry,
            includeSeries: true,
            includeVolumeTitle: true,
          ),
        )
        .first;
    await tester.tap(rowTitle(entries.first));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(reads, isEmpty);
    expect(
      tester.widget<ComicCover>(find.byType(ComicCover)).document.id,
      entries.first.document.id,
    );

    await tester.tap(find.byType(ComicCover));
    await tester.pumpAndSettle();
    expect(openedDetails, [entries.first.document.id]);
    expect(reads, isEmpty);

    final next = tester.getCenter(rowTitle(entries.last));
    await tester.tapAt(next);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(next);
    await tester.pumpAndSettle();
    expect(reads, [entries.last.document.id]);
  });

  testWidgets('single-book grid cover opens series details', (tester) async {
    _viewport(tester);
    final entry = _entries().first;
    final openedDetails = <DocumentId>[];
    final reads = <DocumentId>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleBookView(
            entries: [entry],
            listView: false,
            coverWidth: 160,
            onRead: (book) => reads.add(book.document.id),
            onShelves: (_) {},
            onDetails: (book) => openedDetails.add(book.document.id),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(ComicCover));
    await tester.pumpAndSettle();
    expect(openedDetails, [entry.document.id]);
    expect(reads, isEmpty);
  });

  for (final listView in [false, true]) {
    testWidgets(
      'single-book wishlist applies to the series and keeps other actions (list=$listView)',
      (tester) async {
        _viewport(tester);
        final entries = _entries();
        final wanted = <SeriesId>{};
        final toggled = <DocumentId>[];
        final reads = <DocumentId>[];
        final shelves = <DocumentId>[];
        final downloads = <DocumentId>[];
        final imports = <DocumentId>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, refresh) => SingleBookView(
                  entries: entries,
                  listView: listView,
                  coverWidth: 160,
                  wantToRead: wanted,
                  onToggleWantToRead: (entry) => refresh(() {
                    toggled.add(entry.document.id);
                    if (!wanted.remove(entry.series.id)) {
                      wanted.add(entry.series.id);
                    }
                  }),
                  onRead: (entry) => reads.add(entry.document.id),
                  onShelves: (entry) => shelves.add(entry.document.id),
                  onDetails: (_) {},
                  downloaded: {entries.first.document.id},
                  imported: {entries.first.document.id},
                  onRemoveDownload: (entry) => downloads.add(entry.document.id),
                  onRemoveLocal: (entry) => imports.add(entry.document.id),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _menu(tester, 0);
        expect(find.text('加入欲读清单'), findsOneWidget);
        expect(find.text('加入书架…'), findsOneWidget);
        expect(find.text('移除下载…'), findsOneWidget);
        expect(find.text('删除本地文件…'), findsOneWidget);
        await tester.tap(find.text('加入欲读清单'));
        await tester.pumpAndSettle();
        expect(wanted, {entries.first.series.id});
        expect(toggled, [entries.first.document.id]);

        await _menu(tester, 1);
        expect(
          find.text('移出欲读清单'),
          findsOneWidget,
          reason:
              'Another volume of the same series shares its wishlist membership',
        );
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, '打开阅读'));
        await tester.pumpAndSettle();
        expect(reads, [entries.last.document.id]);
        expect(wanted, {entries.first.series.id});
        expect(
          toggled,
          hasLength(1),
          reason: 'Reading never removes a manual wishlist entry',
        );

        await _menu(tester, 1);
        await tester.tap(find.text('移出欲读清单'));
        await tester.pumpAndSettle();
        expect(wanted, isEmpty);
        expect(toggled, [entries.first.document.id, entries.last.document.id]);
        await _menu(tester, 0);
        expect(find.text('加入欲读清单'), findsOneWidget);
        await tester.tap(find.text('加入书架…'));
        await tester.pumpAndSettle();
        await _menu(tester, 0);
        await tester.tap(find.text('移除下载…'));
        await tester.pumpAndSettle();
        await _menu(tester, 0);
        await tester.tap(find.text('删除本地文件…'));
        await tester.pumpAndSettle();
        expect(shelves, [entries.first.document.id]);
        expect(downloads, [entries.first.document.id]);
        expect(imports, [entries.first.document.id]);
        expect(wanted, isEmpty);
        expect(toggled, hasLength(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'native single-book menu exposes and dispatches wishlist separately',
    (tester) async {
      _viewport(tester);
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copiedLink;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedLink = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        CNNativeGlass.available = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final entry = _entries().first;
      LibraryEntry? toggled;
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleBookView(
              entries: [entry],
              listView: true,
              coverWidth: 160,
              wantToRead: {entry.series.id},
              onToggleWantToRead: (value) => toggled = value,
              onRead: (_) => reads++,
              onShelves: (_) {},
              onDetails: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = tester.widget<AppKitView>(find.byType(AppKitView));
      final menu =
          ((view.creationParams as Map)['items'] as List).single as Map;
      final options = (menu['options'] as List).cast<Map>();
      expect(options.take(2).map((option) => option['label']), [
        '打开阅读',
        '移出欲读清单',
      ]);
      final wanted = options.singleWhere(
        (option) => option['label'] == '移出欲读清单',
      );
      final copy = options.singleWhere(
        (option) => option['label'] == '复制单本首页链接',
      );
      view.onPlatformViewCreated!(830);
      await messenger.handlePlatformMessage(
        'comicnotes/native-glass/830',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': wanted['id']}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(toggled, same(entry));
      await messenger.handlePlatformMessage(
        'comicnotes/native-glass/830',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('action', {'id': copy['id']}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(copiedLink, 'manjian://document?v=1&document=file-0&open=start');
      expect(reads, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _menu(WidgetTester tester, int index) async {
  final view = tester.widget<SingleBookView>(find.byType(SingleBookView));
  final id = view.entries[index].document.id;
  final key = view.listView ? ValueKey<Object>(id) : ValueKey(id);
  await tester.longPress(find.byKey(key));
  await tester.pumpAndSettle();
}

List<LibraryEntry> _entries() {
  final series = Series(id: const SeriesId('wishlist-series'), title: '想读的作品');
  return [
    for (var index = 0; index < 2; index++)
      LibraryEntry(
        series: series,
        publication: Publication(
          id: PublicationId('volume-$index'),
          seriesId: series.id,
          title: '卷册$index',
          number: index + 1,
        ),
        document: Document(
          id: DocumentId('file-$index'),
          format: DocumentFormat.cbz,
          pageCount: 3,
        ),
      ),
  ];
}
