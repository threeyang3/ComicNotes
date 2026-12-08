import 'dart:typed_data';

import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'launcher prefers opened file chapters unless a reviewed overlay exists',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final document = _ReaderDocument();
      catalog.add(
        LibraryEntry(
          series: Series(id: const SeriesId('series'), title: '测试系列'),
          publication: const Publication(
            id: PublicationId('volume'),
            seriesId: SeriesId('series'),
            title: '第一卷',
          ),
          document: Document(
            id: document.id,
            format: DocumentFormat.cbz,
            pageCount: document.pageCount,
            fingerprint: document.fingerprint,
            pages: document.documentPages,
          ),
        ),
      );
      catalog.saveChapterCache(
        document.id,
        DocumentChapterCacheEntry(
          sourceVersion: 'previous-import',
          fingerprint: document.fingerprint,
          pageCount: document.pageCount,
          chapters: const [(title: '旧导入目录', pageIndex: 0)],
        ),
      );
      var opens = 0;
      const bangumi = MetadataSuggestion(
        EditorialField.originalTitle,
        '作品の原題',
        '已关联 Bangumi 资料',
      );
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async {
          opens++;
          return document;
        },
        editorialSuggestionsForSeries: (id) {
          expect(id, const SeriesId('series'));
          return const [bangumi];
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => launcher.open(context, document.id),
                child: const Text('打开阅读器'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开阅读器'));
      await tester.pumpAndSettle();
      List<ComicChapter> current() => tester
          .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
          .chapterProvider!();
      expect(current().single.title, '文件新目录');

      void save(EditorialContent content) => catalog.saveEditorial(
        document.id,
        content,
        actor: 'launcher-test-device',
        expectedRevision: catalog.editorialState(document.id).revision,
      );
      save(
        EditorialContent(
          overridesChapters: true,
          chapters: [
            EditorialChapter(
              id: 'manual',
              title: '人工目录',
              pageIndex: 2,
              pageId: document.pageAt(2).id.value,
              resource: '2.png',
            ),
          ],
        ),
      );
      expect(current().single.title, '人工目录');
      expect(current().single.pageIndex, 2);
      save(EditorialContent(overridesChapters: true));
      expect(current(), isEmpty);
      save(EditorialContent());
      expect(current().single.title, '文件新目录');
      expect(opens, 1);
      expect(document.closes, 0);
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('章节与资料…'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditorialDialog>(find.byType(EditorialDialog))
            .session
            .suggestions,
        [bangumi],
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(document.closes, 1);
    },
  );
}

class _ReaderDocument implements ComicDocument, ComicInfoDocument {
  static final bytes = Uint8List.fromList(
    image.encodePng(image.Image(width: 8, height: 12)),
  );
  int closes = 0;
  @override
  DocumentId get id => const DocumentId('editorial-launcher');
  @override
  String get fingerprint => 'a' * 64;
  @override
  int get pageCount => 3;
  @override
  ComicInfo get embeddedComicInfo =>
      const ComicInfo(chapters: [ComicChapter(title: '文件新目录', pageIndex: 1)]);
  @override
  List<ComicPage> get pages => [for (var i = 0; i < pageCount; i++) pageAt(i)];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('page-$index'),
    index: index,
    name: '$index.png',
    size: bytes.length,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes.length,
      crc32: 0,
    ),
  );
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => bytes;
  @override
  void close() => closes++;
}
