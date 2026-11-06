import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

void main() {
  Future<CbzDocument> openBook(String comicInfo) async {
    final directory = await Directory.systemTemp.createTemp();
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/sample.cbz');
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('10.png', [10]))
      ..addFile(ArchiveFile.bytes('2.png', [2]))
      ..addFile(ArchiveFile.bytes('1.png', [1]))
      ..addFile(ArchiveFile.bytes('ComicInfo.xml', utf8.encode(comicInfo)));
    await file.writeAsBytes(ZipEncoder().encode(archive));
    final document = await CbzDocument.open(
      file.path,
      id: const DocumentId('sidecar'),
    );
    addTearDown(document.close);
    return document;
  }

  test(
    'fills missing ComicInfo and anchors chapters to their resource',
    () async {
      final book = await openBook(
        '<ComicInfo><Title>Embedded</Title></ComicInfo>',
      );
      final wrapped = withMangaTagSidecar(
        book,
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'metadata': {
            'title': 'Sidecar',
            'original_language': 'ja',
            'publication_date': '2022-08-04',
          },
          'fields': {
            'series': {'source': 'file', 'value': 'Series'},
          },
          'chapters': [
            {
              'title': 'Resource beats stale index',
              'start': {'index': 0, 'resource': '2.png'},
            },
            {
              'title': 'No resource',
              'start': {'index': 2},
            },
            {
              'title': 'Missing resource',
              'start': {'index': 0, 'resource': 'other.png'},
            },
            {
              'title': 'Invalid index',
              'start': {'index': 99},
            },
          ],
        }),
        format: 'cbz',
      );

      final info = wrapped.embeddedComicInfo!;
      expect(info.title, 'Embedded');
      expect(info.series, 'Series');
      expect(info.originalLanguageIso, 'ja');
      expect(info.releaseDate, DateTime.utc(2022, 8, 4));
      expect(
        info.chapters.map((chapter) => (chapter.title, chapter.pageIndex)),
        [('Resource beats stale index', 1), ('No resource', 2)],
      );
      expect(wrapped.id, book.id);
      expect(wrapped.fingerprint, book.fingerprint);
      expect(wrapped.pages, same(book.pages));
      expect(await wrapped.readPage(1), [2]);
    },
  );

  test(
    'retains embedded chapters and ignores a malformed or mismatched sidecar',
    () async {
      final book = await openBook(
        '<ComicInfo><Pages><Page Image="1" Bookmark="Embedded"/></Pages></ComicInfo>',
      );
      const json = '''
      {"version":1,"format":"cbz","sha256":"expected","metadata":{},
       "chapters":[{"title":"Sidecar","start":{"index":0}}]}
    ''';
      expect(
        parseMangaTagSidecar(
          json,
          book,
          format: 'cbz',
          fileSha256: 'expected',
        )!.chapters.single.title,
        'Embedded',
      );
      expect(withMangaTagSidecar(book, '{', format: 'cbz'), same(book));
      expect(withMangaTagSidecar(book, json, format: 'epub'), same(book));
      expect(
        withMangaTagSidecar(book, json, format: 'cbz', fileSha256: 'other'),
        same(book),
      );
    },
  );
}
