import 'package:comicnotes/features/editorial/editorial_catalog_document.dart';
import 'package:comicnotes/features/editorial/editorial_quick_access.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'catalog metadata snapshot preserves identity without opening images',
    () async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final snapshot = editorialCatalogSnapshot(fixture.catalog, editorialBook);
      expect(snapshot.id, fixture.document.id);
      expect(snapshot.fingerprint, fixture.document.fingerprint);
      expect(snapshot.pageCount, fixture.document.pageCount);
      expect(
        snapshot.documentPages.map((page) => page.id),
        fixture.document.documentPages.map((page) => page.id),
      );
      await expectLater(snapshot.readPage(0), throwsStateError);
      await snapshot.close();
    },
  );

  for (final width in [390.0, 1000.0]) {
    testWidgets(
      'visible metadata entry opens no comic and saves only after confirmation at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        const other = SeriesId('other-series');
        fixture.catalog.add(
          LibraryEntry(
            series: Series(id: other, title: '其他作品'),
            publication: const Publication(
              id: PublicationId('other-volume'),
              seriesId: other,
              title: '其他作品第 1 卷',
            ),
            document: Document(
              id: const DocumentId('other-book'),
              format: DocumentFormat.cbz,
              pageCount: 3,
            ),
          ),
        );
        final search = _Search();
        var opens = 0;
        await _mount(
          tester,
          fixture,
          search,
          EditorialTestNative(),
          () => opens++,
        );
        expect(
          find.byKey(const ValueKey('series-metadata-entry')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('series-metadata-entry')));
        await tester.pumpAndSettle();
        expect(find.text('在线匹配本卷'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('metadata-volume-other-book')),
          findsNothing,
        );
        final searchField = find.byKey(
          const ValueKey('metadata-volume-search'),
        );
        await tester.enterText(searchField, '其他作品');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(find.text('没有找到卷册。'), findsOneWidget);
        await tester.enterText(searchField, '');
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(search.calls, 0);
        await tester.tap(
          find.byKey(const ValueKey('metadata-volume-editorial-book')),
        );
        await tester.pump();
        await tester.tap(find.text('在线匹配本卷'));
        await tester.pumpAndSettle();
        expect(opens, 0);
        expect(search.calls, 0);
        await tester.tap(find.text('检索'));
        await tester.pumpAndSettle();
        expect(search.calls, 1);
        await tester.tap(find.text('测试系列 第1卷'));
        await tester.pumpAndSettle();
        final adopt = find.textContaining('项到草稿');
        await tester.ensureVisible(adopt);
        await tester.tap(adopt);
        await tester.pumpAndSettle();
        expect(find.text('保存匹配的卷册资料'), findsOneWidget);
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
        await tester.tap(find.text('保存到书库'));
        await tester.pumpAndSettle();
        final content = fixture.catalog.editorialContent(editorialBook)!;
        expect(content.metadata[EditorialField.japaneseIsbn], '9780306406157');
        expect(content.metadata[EditorialField.japanesePublisher], '日本出版社');
        expect(
          fixture.catalog.browseDocument(editorialBook)!.series.author,
          '手工作者',
        );
        expect(
          fixture.catalog.browseDocument(editorialBook)!.document.pageCount,
          3,
        );
        expect(opens, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('failed save keeps the candidate draft available for retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = EditorialFixture();
    addTearDown(fixture.close);
    var rejectSave = true;
    final native = EditorialTestNative()
      ..onIdentity = () async {
        if (rejectSave) {
          throw StateError('Synthetic credential storage failure');
        }
      };
    await _mount(
      tester,
      fixture,
      _Search(),
      native,
      () => throw StateError('Unexpected comic file open'),
    );
    await tester.tap(find.byKey(const ValueKey('series-metadata-entry')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('metadata-volume-editorial-book')),
    );
    await tester.pump();
    await tester.tap(find.text('在线匹配本卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试系列 第1卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('项到草稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存到书库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存未完成'), findsOneWidget);
    expect(fixture.catalog.editorialContent(editorialBook), isNull);
    rejectSave = false;
    await tester.tap(find.text('保存到书库'));
    await tester.pumpAndSettle();
    expect(
      fixture.catalog
          .editorialContent(editorialBook)!
          .metadata[EditorialField.japaneseIsbn],
      '9780306406157',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _mount(
  WidgetTester tester,
  EditorialFixture fixture,
  _Search search,
  EditorialTestNative native,
  VoidCallback onOpen,
) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => EditorialAccessScope(
        catalog: fixture.catalog,
        native: native,
        searcher: search,
        onChanged: () {},
        openDocument: (_) async {
          onOpen();
          return fixture.document;
        },
        child: child!,
      ),
      home: LibraryScreen(
        catalog: fixture.catalog,
        openDocument: (_) async {
          onOpen();
          return fixture.document;
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  final action = find.byKey(const ValueKey('series-metadata-entry'));
  expect(action, findsNothing);
  await tester.tap(find.text('全部').first);
  await tester.pumpAndSettle();
  expect(action, findsNothing);
  await tester.tap(find.byKey(ValueKey(editorialSeries.value)));
  await tester.pumpAndSettle();
  expect(action.hitTestable(), findsOneWidget);
}

class _Search implements OnlineMetadataSearcher {
  int calls = 0;
  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) async {
    calls++;
    return const [
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.ndl,
        id: 'fixture',
        title: '测试系列 第1卷',
        volume: '1',
        language: 'ja',
        author: '其他作者',
        publisher: '日本出版社',
        isbn: '9780306406157',
        publicationDate: '2024-09-03',
        url: 'https://ndlsearch.ndl.go.jp/books/fixture',
      ),
    ];
  }

  @override
  void close() {}
}
