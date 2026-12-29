import 'dart:async';

import 'package:comicnotes/features/search/content_search_store.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('index errors never masquerade as empty search results', (
    tester,
  ) async {
    final index = _CountingIndex(sqlite3.openInMemory())..fail = true;
    addTearDown(index.dispose);
    final controller = GlobalSearchController()..field.text = '原文';
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlobalSearchPage(
            catalog: MemoryLibraryCatalog(),
            store: MemoryAnnotationStore(),
            controller: controller,
            contentSearch: index,
            onOpenBook: (_) async {},
            onOpenNote: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final warning = find.textContaining('本机正文索引暂不可用');
    expect(warning, findsOneWidget);
    expect(find.text('没有找到匹配的内容'), findsNothing);
    controller.setScope(GlobalSearchScope.content);
    await tester.pumpAndSettle();
    expect(warning, findsOneWidget);
    expect(find.textContaining('已收录范围内没有匹配'), findsNothing);
    index.fail = false;
    index.setEnabled(true);
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(find.textContaining('已收录范围内没有匹配'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'content tab exposes opt-in and honest coverage, opens exact result, then clears',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final index = ContentSearchStore(
        sqlite3.openInMemory(),
        ownsDatabase: true,
      );
      final controller = GlobalSearchController();
      final opened = <ContentSearchHit>[];
      var bookOpens = 0;
      final entry = LibraryEntry(
        series: Series(id: const SeriesId('series'), title: '测试作品'),
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: const SeriesId('series'),
          title: '第一卷',
        ),
        document: Document(
          id: const DocumentId('book'),
          title: '原文件',
          format: DocumentFormat.cbz,
          fingerprint: 'version-one',
          pageCount: 2,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: GlobalSearchPage(
              controller: controller,
              catalog: MemoryLibraryCatalog([entry]),
              store: MemoryAnnotationStore(),
              contentSearch: index,
              onOpenBook: (_) async {
                bookOpens++;
              },
              onOpenNote: (_) async {},
              onOpenContent: (hit) async {
                opened.add(hit);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('正文'));
      await tester.pumpAndSettle();
      expect(find.text('收录已打开内容'), findsOneWidget);
      expect(index.enabled, isFalse);
      expect(find.textContaining('0 章正文 · 0 页识别文字'), findsOneWidget);
      expect(find.textContaining('OCR 仅包含已识别区域'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('content-search-enabled')));
      await tester.pumpAndSettle();
      expect(index.enabled, isTrue);
      expect(index.coverage({'book': 'version-one'}).units, 0);
      expect(
        bookOpens,
        0,
        reason: 'Opt-in has no document opening side effects',
      );
      index.captureOcr(
        documentId: 'book',
        fingerprint: 'version-one',
        pageId: 'original-page',
        pageIndex: 1,
        pageDigest: 'a' * 64,
        selection: NormalizedRect(0, 0, 1, 1),
        blocks: [
          TranslationBlock(
            id: 'original-block',
            text: '雨夜的原文',
            region: NormalizedRect(.1, .2, .3, .4),
          ),
        ],
      );
      controller.field.text = '雨夜';
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.textContaining('0 章正文 · 1 页识别文字'), findsOneWidget);
      expect(find.text('1 处结果'), findsOneWidget);
      expect(find.textContaining('OCR 原文 · 原文件版本 version-one'), findsOneWidget);
      final hit = index
          .search('雨夜', validDocuments: {'book': 'version-one'})
          .hits
          .single;
      await tester.tap(find.byKey(ValueKey('search-content-${hit.id}')));
      await tester.pumpAndSettle();
      expect(opened.single.documentId, 'book');
      expect(opened.single.pageId, 'original-page');
      expect(opened.single.pageIndex, 1);
      expect(opened.single.fingerprint, 'version-one');
      expect(bookOpens, 0);
      await tester.tap(find.byKey(const ValueKey('content-search-clear')));
      await tester.pumpAndSettle();
      expect(find.text('清空本机正文索引？'), findsOneWidget);
      await tester.tap(find.text('清空索引'));
      await tester.pumpAndSettle();
      expect(index.enabled, isTrue);
      expect(find.text('已收录范围内没有匹配；未收录内容尚未搜索。'), findsOneWidget);
      expect(find.textContaining('0 章正文 · 0 页识别文字'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      index.dispose();
    },
  );

  test(
    'content pagination belongs to the search session and resets on a new query',
    () {
      final controller = GlobalSearchController();
      addTearDown(controller.dispose);
      controller.setScope(GlobalSearchScope.content);
      controller.field.text = '原文';
      controller.setContentPage(2);
      controller.setScope(GlobalSearchScope.all);
      expect(controller.contentPage, 2);
      controller.field.text = '另一句';
      expect(controller.contentPage, 0);
      expect(controller.scope, GlobalSearchScope.all);
    },
  );

  testWidgets(
    'search loads only the selected scope and refreshes committed identities',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = GlobalSearchController();
      addTearDown(controller.dispose);
      final catalogDb = sqlite3.openInMemory();
      final catalog = _CountingCatalog(catalogDb);
      addTearDown(catalog.close);
      const book = DocumentId('book');
      const series = SeriesId('series');
      catalog.add(
        LibraryEntry(
          series: Series(id: series, title: '原文系列'),
          publication: Publication(
            id: const PublicationId('volume'),
            seriesId: series,
            title: '第一卷',
          ),
          document: Document(
            id: book,
            format: DocumentFormat.cbz,
            fingerprint: 'version-one',
            pageCount: 1,
          ),
        ),
      );
      final notes = _CountingNotes();
      final index = _CountingIndex(sqlite3.openInMemory())..setEnabled(true);
      addTearDown(index.dispose);
      void capture(String version) => index.captureOcr(
        documentId: book.value,
        fingerprint: version,
        pageId: 'page',
        pageIndex: 0,
        pageDigest: 'b' * 64,
        selection: NormalizedRect(0, 0, 1, 1),
        blocks: [
          TranslationBlock(
            id: 'block',
            text: '雨夜的原文',
            region: NormalizedRect(0, 0, 1, 1),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: GlobalSearchPage(
              controller: controller,
              catalog: catalog,
              store: notes,
              contentSearch: index,
              onOpenBook: (_) async {},
              onOpenNote: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(catalog.reads, 0, reason: 'The empty all scope needs no data');

      controller
        ..setScope(GlobalSearchScope.library)
        ..field.text = '原文';
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text('1 本漫画'), findsOneWidget);
      expect(catalog.reads, 1);
      expect(notes.counts, 0);
      expect(index.searches + index.coverages, 0);

      controller.setScope(GlobalSearchScope.notes);
      await tester.pumpAndSettle();
      expect(notes.counts, 1);
      expect(index.searches + index.coverages, 0);

      controller.setScope(GlobalSearchScope.content);
      await tester.pumpAndSettle();
      expect(index.coverages, 1);
      expect(find.text('0 处结果'), findsOneWidget);
      capture('version-one');
      await tester.pumpAndSettle();
      expect(index.coverages, 2);
      expect(find.text('1 处结果'), findsOneWidget);
      expect(find.textContaining('1 页识别文字'), findsOneWidget);

      controller.field.text = '雨夜';
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(catalog.reads, 1);
      expect(index.coverages, 2, reason: 'Typing reuses current coverage');
      expect(notes.counts, 1);

      void replaceVersion() => catalogDb.execute(
        'UPDATE documents SET fingerprint=? WHERE id=?',
        ['version-two', book.value],
      );
      catalogDb.execute('BEGIN');
      replaceVersion();
      controller.field.text = '雨夜的';
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(catalog.reads, 1);
      expect(find.text('1 处结果'), findsOneWidget);
      catalogDb.execute('ROLLBACK');
      await tester.pumpAndSettle();
      expect(find.text('1 处结果'), findsOneWidget);
      expect(index.coverages, 2, reason: 'The rollback changed no identities');

      final navigator = Navigator.of(
        tester.element(find.byType(GlobalSearchPage)),
      );
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => const Scaffold(body: Text('设置'))),
        ),
      );
      await tester.pumpAndSettle();
      final readsBefore = catalog.reads;
      final searchesBefore = index.searches;
      replaceVersion();
      await tester.pumpAndSettle();
      expect(catalog.reads, readsBefore);
      expect(index.searches, searchesBefore);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(catalog.reads, readsBefore + 1);
      expect(index.coverages, 3);
      expect(find.text('0 处结果'), findsOneWidget);
      expect(find.textContaining('0 页识别文字'), findsOneWidget);

      capture('version-two');
      await tester.pumpAndSettle();
      expect(find.text('1 处结果'), findsOneWidget);
      catalogDb.execute('DELETE FROM documents WHERE id=?', [book.value]);
      await tester.pumpAndSettle();
      expect(find.text('0 处结果'), findsOneWidget);
      expect(find.textContaining('0 页识别文字'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog(super.database);
  int reads = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    reads++;
    return super.summaryEntries;
  }
}

class _CountingNotes extends MemoryAnnotationStore {
  int counts = 0;

  @override
  int count(AnnotationQuery query) {
    counts++;
    return super.count(query);
  }
}

class _CountingIndex extends ContentSearchStore {
  _CountingIndex(super.database) : super(ownsDatabase: true);
  bool fail = false;
  int searches = 0, coverages = 0;

  @override
  ContentSearchCoverage coverage(Map<String, String> validDocuments) {
    coverages++;
    return super.coverage(validDocuments);
  }

  @override
  ContentSearchResults search(
    String query, {
    required Map<String, String> validDocuments,
    int limit = 30,
    int offset = 0,
  }) {
    searches++;
    if (fail) throw StateError('Index unavailable');
    return super.search(
      query,
      validDocuments: validDocuments,
      limit: limit,
      offset: offset,
    );
  }
}
