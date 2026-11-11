import 'dart:typed_data';

import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EditorialFixture fixture;
  late EditorialSession online;

  setUp(() {
    fixture = EditorialFixture();
    addTearDown(fixture.close);
    online = EditorialSession(
      catalog: fixture.catalog,
      document: fixture.document,
      native: EditorialTestNative(),
      localPath: null,
    );
  });

  EditorialSession withoutPageMap(_OfflineEditorialDocument document) {
    fixture.database.execute('DELETE FROM document_pages WHERE document_id=?', [
      editorialBook.value,
    ]);
    return EditorialSession(
      catalog: fixture.catalog,
      document: document,
      native: EditorialTestNative(),
      localPath: null,
      readable: false,
    );
  }

  test(
    'offline metadata save retains a saved native chapter snapshot',
    () async {
      online.setField(EditorialField.publisher, '已核实出版社');
      await online.save();
      final before = fixture.catalog.editorialContent(editorialBook)!;
      expect(before.overridesChapters, isFalse);
      expect(before.chapters.single.source, 'native');

      final document = _OfflineEditorialDocument(fixture.document);
      final offline = withoutPageMap(document);
      expect(offline.canAnchorPages, isFalse);
      expect(
        offline.history.current.chapters.map((chapter) => chapter.toJson()),
        before.chapters.map((chapter) => chapter.toJson()),
      );
      offline.setField(EditorialField.isbn, '9780306406157');
      await offline.save();

      final after = fixture.catalog.editorialContent(editorialBook)!;
      expect(after.overridesChapters, isFalse);
      expect(
        after.chapters.map((chapter) => chapter.toJson()),
        before.chapters.map((chapter) => chapter.toJson()),
      );
      expect(after.metadata[EditorialField.publisher], '已核实出版社');
      expect(after.metadata[EditorialField.isbn], '9780306406157');
      expect(
        fixture.catalog
            .chapterCache(editorialBook, offline: true)!
            .chapters
            .map((chapter) => (chapter.title, chapter.pageIndex)),
        [('原始章节', 0)],
      );
      expect(fixture.catalog.pagesForDocument(editorialBook), isEmpty);
      expect(document.readRequests, 0);
      expect(offline.dirty, isFalse);
    },
  );

  test(
    'offline shared metadata save preserves every manual chapter field',
    () async {
      online.replaceChapters([
        EditorialChapter(
          id: 'manual-root',
          title: '卷首',
          pageIndex: 0,
          pageId: 'page-0',
          resource: 'Chapter 1/0.png',
        ),
        EditorialChapter(
          id: 'reviewed-child',
          title: '第二话',
          number: '2',
          pageIndex: 2,
          pageId: 'page-2',
          resource: 'Chapter 2/2.png',
          parentId: 'manual-root',
          source: 'ocr-title',
          evidence: '已人工核对的识别行',
        ),
      ]);
      await online.save();
      final before = fixture.catalog.editorialContent(editorialBook)!;

      final document = _OfflineEditorialDocument(fixture.document);
      final offline = withoutPageMap(document);
      expect(offline.canAnchorPages, isFalse);
      offline.setField(EditorialField.writer, '离线确认作者');
      await offline.save();

      final after = fixture.catalog.editorialContent(editorialBook)!;
      expect(after.overridesChapters, isTrue);
      expect(
        after.chapters.map((chapter) => chapter.toJson()),
        before.chapters.map((chapter) => chapter.toJson()),
      );
      expect(after.metadata[EditorialField.writer], '离线确认作者');
      expect(
        fixture.catalog.summaryForDocument(editorialBook)!.series.author,
        '离线确认作者',
      );
      expect(
        fixture.catalog
            .chapterCache(editorialBook, offline: true)!
            .chapters
            .map((chapter) => (chapter.title, chapter.pageIndex)),
        [('卷首', 0), ('2 · 第二话', 2)],
      );
      expect(fixture.document.embeddedComicInfo!.chapters.single.title, '原始章节');
      expect(fixture.catalog.pagesForDocument(editorialBook), isEmpty);
      expect(document.readRequests, 0);
      expect(offline.dirty, isFalse);
    },
  );
}

/// A verified catalog identity is available before downloading its page map.
class _OfflineEditorialDocument extends ComicDocument
    implements ComicInfoDocument {
  _OfflineEditorialDocument(this.source);
  final ComicDocument source;
  int readRequests = 0;

  @override
  DocumentId get id => source.id;
  @override
  String get fingerprint => source.fingerprint;
  @override
  int get pageCount => source.pageCount;
  @override
  List<ComicPage> get pages => const [];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  ComicInfo? get embeddedComicInfo => source.embeddedComicInfo;
  @override
  Future<Uint8List> readPage(int index) {
    readRequests++;
    throw StateError('The offline document has no readable replica.');
  }

  @override
  void close() {}
}
