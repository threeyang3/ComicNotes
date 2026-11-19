import 'package:comicnotes/features/search/content_search_store.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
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
}
