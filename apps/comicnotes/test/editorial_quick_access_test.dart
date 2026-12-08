import 'package:comicnotes/features/editorial/batch_chapter_review.dart';
import 'package:comicnotes/features/editorial/editorial_catalog_document.dart';
import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_quick_access.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

import 'fixtures/library_navigation.dart';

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
      'volume management opens no comic and saves only after confirmation at $width',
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
        await _openVolumeEditor(tester);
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
        expect(search.calls, 1);
        await tester.tap(find.text('测试系列 第1卷'));
        await tester.pumpAndSettle();
        final adopt = find.text('采用并保存到书库');
        await tester.ensureVisible(adopt);
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
        await tester.tap(adopt);
        await tester.pumpAndSettle();
        expect(find.text('保存匹配的卷册资料'), findsNothing);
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

  testWidgets('file metadata opens on the details tab from the volume list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = EditorialFixture();
    addTearDown(fixture.close);
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          catalog: fixture.catalog,
          openDocument: (_) async => fixture.document,
        ),
      ),
    );
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到单本'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑元数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑文件元数据…'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('editorial-tab-1')))
          .selected,
      isTrue,
    );
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑元数据').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the aggregate directory opens the chapter editor and batch review',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = EditorialFixture(document: _WithoutChapters());
      addTearDown(fixture.close);
      await _mount(tester, fixture, _Search(), EditorialTestNative(), () {});
      final chapters = find.byKey(const ValueKey('series-chapters-action'));
      await tester.ensureVisible(chapters.first);
      await tester.tap(chapters.first);
      await tester.pumpAndSettle();
      final add = find.byKey(
        const ValueKey('series-directory-add:editorial-book'),
      );
      await tester.tap(add);
      await tester.pumpAndSettle();
      final editor = tester.widget<EditorialDialog>(
        find.byType(EditorialDialog),
      );
      expect(editor.session.id, editorialBook);
      expect(editor.startInMetadata, isFalse);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(add, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('series-directory-batch')));
      await tester.pumpAndSettle();
      final review = tester.widget<BatchChapterReviewDialog>(
        find.byType(BatchChapterReviewDialog),
      );
      expect(review.ids, [editorialBook]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'iPad keeps work, link and volume commands in their own menus',
    (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      await _mount(
        tester,
        fixture,
        _Search(),
        EditorialTestNative(),
        () => fail('Opening a series must not open a comic.'),
      );
      final work = find.byTooltip('作品资料');
      final links = find.byTooltip('复制链接');
      final volumes = find.byTooltip('卷册管理');
      for (final action in [work, links, volumes]) {
        expect(action.hitTestable(), findsOneWidget);
        final size = tester.getSize(action);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
      }
      expect(tester.getCenter(work).dx, lessThan(tester.getCenter(links).dx));
      expect(
        tester.getTopLeft(volumes).dy,
        greaterThan(tester.getBottomLeft(work).dy),
      );
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('编辑系列…'), findsOneWidget);
      expect(find.text('卷册资料…'), findsNothing);
      expect(find.text('补齐全系列卷册封面'), findsNothing);
      expect(find.text('复制作品链接'), findsNothing);
      Navigator.of(tester.element(work)).pop();
      await tester.pumpAndSettle();

      await tester.tap(links);
      await tester.pumpAndSettle();
      expect(find.text('复制作品链接'), findsOneWidget);
      expect(find.text('复制 Markdown 链接'), findsOneWidget);
      expect(find.text('卷册资料…'), findsNothing);
      Navigator.of(tester.element(links)).pop();
      await tester.pumpAndSettle();

      await tester.tap(volumes);
      await tester.pumpAndSettle();
      final metadata = find.text('卷册资料…');
      final batchEditions = find.text('批量设置版本…');
      expect(metadata, findsOneWidget);
      expect(batchEditions, findsOneWidget);
      expect(
        tester.getTopLeft(metadata).dy,
        lessThan(tester.getTopLeft(batchEditions).dy),
      );
      expect(find.text('编辑系列…'), findsNothing);
      expect(find.text('复制作品链接'), findsNothing);
      Navigator.of(tester.element(volumes)).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('failed save keeps the selected candidate available for retry', (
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
    await _openVolumeEditor(tester);
    await tester.tap(
      find.byKey(const ValueKey('metadata-volume-editorial-book')),
    );
    await tester.pump();
    await tester.tap(find.text('在线匹配本卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试系列 第1卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('采用并保存到书库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存未完成'), findsOneWidget);
    expect(fixture.catalog.editorialContent(editorialBook), isNull);
    rejectSave = false;
    await tester.tap(find.text('采用并保存到书库'));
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

  testWidgets(
    'keep editing opens the metadata tab with cached Bangumi suggestions',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      const suggestion = MetadataSuggestion(
        EditorialField.originalTitle,
        '作品の原題',
        '已关联 Bangumi 资料',
      );
      await _mount(
        tester,
        fixture,
        _Search(),
        EditorialTestNative(),
        () => throw StateError('Unexpected comic file open'),
        editorialSuggestionsForSeries: (id) {
          expect(id, editorialSeries);
          return const [suggestion];
        },
      );
      await _openVolumeEditor(tester);
      await tester.tap(
        find.byKey(const ValueKey('metadata-volume-editorial-book')),
      );
      await tester.pump();
      await tester.tap(find.text('在线匹配本卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试系列 第1卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('采用到草稿继续编辑'));
      await tester.pumpAndSettle();
      final editor = tester.widget<EditorialDialog>(
        find.byType(EditorialDialog),
      );
      expect(editor.startInMetadata, isTrue);
      expect(editor.session.suggestions, [suggestion]);
      expect(
        editor.session.history.current.metadata[EditorialField.japaneseIsbn],
        '9780306406157',
      );
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _WithoutChapters extends EditorialTestDocument {
  @override
  ComicInfo get embeddedComicInfo => const ComicInfo();
}

Future<void> _mount(
  WidgetTester tester,
  EditorialFixture fixture,
  _Search search,
  EditorialTestNative native,
  VoidCallback onOpen, {
  List<MetadataSuggestion> Function(SeriesId)? editorialSuggestionsForSeries,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => EditorialAccessScope(
        catalog: fixture.catalog,
        native: native,
        searcher: search,
        editorialSuggestionsForSeries: editorialSuggestionsForSeries,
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
  final action = find.byKey(const ValueKey('series-volume-batch-tools'));
  expect(action, findsNothing);
  await tapLibraryManagement(tester);
  await tester.pumpAndSettle();
  expect(action, findsNothing);
  await tester.tap(find.byKey(ValueKey(editorialSeries.value)));
  await tester.pumpAndSettle();
  expect(action, findsOneWidget);
}

Future<void> _openVolumeEditor(WidgetTester tester) async {
  final management = find.byTooltip('卷册管理');
  await tester.ensureVisible(management);
  await tester.tap(management);
  await tester.pumpAndSettle();
  await tester.tap(find.text('卷册资料…'));
  await tester.pumpAndSettle();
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
