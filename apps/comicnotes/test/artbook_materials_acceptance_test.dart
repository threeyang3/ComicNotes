import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/series_volume_count.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'published artbook preserves ISBN, release date and publisher',
    () async {
      final fixture = await _Fixture.create();
      const title = '日光档案插图画集';
      const isbn = '9780000000002';
      const publisher = '示例出版社';
      final source = await fixture.archive(
        '入库文件.cbz',
        comicInfo:
            '''
        <ComicInfo>
          <Format>Artbook</Format>
          <Series>日光档案</Series>
          <Title>$title</Title>
          <Number>1</Number>
          <Publisher>$publisher</Publisher>
          <GTIN>$isbn</GTIN>
          <Year>2024</Year><Month>4</Month><Day>12</Day>
        </ComicInfo>
      ''',
      );
      final imported = (await fixture.importer.importFile(source.path)).entry;
      final stored = fixture.catalog.browseDocument(imported.document.id)!;
      expect(stored.series.title, '日光档案');
      expect(stored.publication.type, PublicationType.artbook);
      expect(stored.publication.title, title);
      expect(stored.publication.number, isNull);
      expect(stored.publication.releaseDate, DateTime.utc(2024, 4, 12));
      expect(stored.editionPublisher, publisher);
      final metadata = fixture.catalog
          .editorialContent(stored.document.id)!
          .metadata;
      expect(metadata[EditorialField.publisher], publisher);
      expect(metadata[EditorialField.isbn], isbn);
      expect(metadata[EditorialField.releaseDate], '2024-04-12');
      final book = await _openManaged(stored);
      expect(book.embeddedComicInfo?.gtin, isbn);
      expect(image.decodePng(await book.readPage(0))?.width, 11);
    },
  );

  test(
    'an unpublished artbook can join a chosen series alongside its main volume',
    () async {
      final fixture = await _Fixture.create();
      final mainFile = await fixture.archive('星灯 第01卷.cbz');
      final main = (await fixture.importer.importFile(mainFile.path)).entry;
      final artFile = await fixture.archive(
        '未发表手绘.cbz',
        pages: const {'1.png': 15},
        comicInfo: '<ComicInfo><Format>Artbook</Format></ComicInfo>',
      );
      final artbook = (await fixture.importer.importFile(
        artFile.path,
        publicationType: PublicationType.artbook,
        hint: const ImportTitle('星灯', '潮声手绘画集', null),
        overrideTitles: true,
      )).entry;

      expect(artbook.series.id, main.series.id);
      expect(artbook.publication.id, isNot(main.publication.id));
      expect(artbook.publication.title, '潮声手绘画集');
      expect(artbook.publication.type, PublicationType.artbook);
      expect(artbook.publication.number, isNull);
      expect(artbook.publication.releaseDate, isNull);
      expect(artbook.editionPublisher, isNull);
      expect(
        fixture.catalog
            .editorialContent(artbook.document.id)
            ?.metadata[EditorialField.isbn],
        isNull,
      );
      final summary = fixture.catalog.seriesSummaries.single;
      expect(summary.publicationCount, 2);
      expect(seriesVolumeCount(summary, SeriesVolumeCountMode.allEditions), 1);
      final original = fixture.catalog.browseDocument(main.document.id)!;
      expect(original.publication.id, main.publication.id);
      expect(original.publication.type, PublicationType.volume);
      expect(original.publication.number, 1);
      final book = await _openManaged(artbook);
      expect(image.decodePng(await book.readPage(0))?.width, 15);
    },
  );

  test(
    'image-only CBZ opens in natural order without filling bibliographic fields',
    () async {
      final fixture = await _Fixture.create();
      final source = await fixture.archive(
        '沿河画集.cbz',
        pages: const {'10.png': 20, '1.png': 11, '2.png': 12},
      );
      final entry = (await fixture.importer.importFile(source.path)).entry;

      expect(entry.publication.type, PublicationType.artbook);
      expect(entry.publication.title, '沿河画集');
      expect(entry.publication.releaseDate, isNull);
      expect(entry.editionPublisher, isNull);
      expect(fixture.catalog.editorialContent(entry.document.id), isNull);
      expect(entry.document.pageCount, 3);
      final book = await _openManaged(entry);
      expect(book.embeddedComicInfo, isNull);
      expect(book.pages.map((page) => page.name), ['1.png', '2.png', '10.png']);
      expect(
        [
          for (var index = 0; index < book.pageCount; index++)
            image.decodePng(await book.readPage(index))?.width,
        ],
        [11, 12, 20],
      );
    },
  );
}

Future<ComicDocument> _openManaged(LibraryEntry entry) async {
  final book = await const LocalDocumentFactory().open(
    document: entry.document,
    source: await LocalFileDataSource.open(entry.replica!.location),
    pageMap: entry.documentPages,
  );
  addTearDown(book.close);
  return book;
}

final class _Fixture {
  _Fixture(this.root, this.catalog)
    : importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );

  static Future<_Fixture> create() async {
    final root = await Directory.systemTemp.createTemp('manjian-artbook-test-');
    addTearDown(() => root.delete(recursive: true));
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(catalog.close);
    return _Fixture(root, catalog);
  }

  final Directory root;
  final SqliteLibraryCatalog catalog;
  final LocalComicImporter importer;

  Future<File> archive(
    String name, {
    Map<String, int> pages = const {'1.png': 11},
    String? comicInfo,
  }) {
    final archive = Archive();
    for (final page in pages.entries) {
      archive.addFile(
        ArchiveFile.bytes(
          page.key,
          image.encodePng(image.Image(width: page.value, height: 16)),
        ),
      );
    }
    if (comicInfo != null) {
      archive.addFile(
        ArchiveFile.bytes('ComicInfo.xml', utf8.encode(comicInfo)),
      );
    }
    return File(
      p.join(root.path, name),
    ).writeAsBytes(ZipEncoder().encode(archive));
  }
}
