import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

const editorialBook = DocumentId('editorial-book');
const editorialSeries = SeriesId('editorial-series');

class EditorialFixture {
  EditorialFixture({
    ComicDocument? document,
    DocumentFormat format = DocumentFormat.cbz,
    DocumentReplica? replica,
    List<String> originLocations = const [],
  }) : document = document ?? EditorialTestDocument() {
    catalog = SqliteLibraryCatalog(database);
    catalog.add(
      LibraryEntry(
        series: Series(id: editorialSeries, title: '测试系列', author: '手工作者'),
        publication: const Publication(
          id: PublicationId('editorial-volume'),
          seriesId: editorialSeries,
          title: '测试卷册',
          number: 1,
        ),
        document: Document(
          id: this.document.id,
          format: format,
          fingerprint: this.document.fingerprint,
          pageCount: this.document.pageCount,
          pages: this.document.documentPages,
        ),
        replica: replica,
        originLocations: originLocations,
      ),
    );
  }
  final Database database = sqlite3.openInMemory();
  final ComicDocument document;
  late final SqliteLibraryCatalog catalog;
  Future<void> close() async {
    await document.close();
    catalog.close();
    database.dispose();
  }
}

class EditorialTestDocument implements ComicDocument, ComicInfoDocument {
  @override
  final DocumentId id = editorialBook;
  @override
  String get fingerprint => 'a' * 64;
  @override
  int get pageCount => 3;
  @override
  late final List<DocumentPage> documentPages = [
    for (var index = 0; index < pageCount; index++)
      DocumentPage(
        id: PageId('page-$index'),
        pageIndex: index,
        sourceName: index < 2 ? 'Chapter 1/$index.png' : 'Chapter 2/$index.png',
        locator: SourcePageLocator(
          entryName: '$index.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: 80,
          crc32: index + 1,
        ),
      ),
  ];
  @override
  List<ComicPage> get pages => [
    for (final p in documentPages)
      ComicPage(
        id: p.id,
        index: p.pageIndex,
        locator: p.locator,
        sourceName: p.sourceName,
        size: 80,
      ),
  ];
  @override
  ComicPage pageAt(int index) => pages[index];
  @override
  Future<Uint8List> readPage(int index) async =>
      Uint8List.fromList(image.encodePng(image.Image(width: 100, height: 200)));
  @override
  void close() {}
  @override
  ComicInfo get embeddedComicInfo => const ComicInfo(
    writer: '文件作者',
    publisher: '文件出版社',
    title: '文件卷名',
    chapters: [ComicChapter(title: '原始章节', pageIndex: 0)],
  );
}

class EditorialTestNative extends NativeEditorial {
  Future<void> Function()? onIdentity;
  @override
  Future<String> installationId({String namespace = ''}) async {
    await onIdentity?.call();
    return 'test-device';
  }

  @override
  Future<NativeEditorialCapabilities> capabilities() async =>
      const NativeEditorialCapabilities.unavailable();
  @override
  Future<void> cancel([String? requestId]) async {}
}
