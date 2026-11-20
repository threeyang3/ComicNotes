import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/library/epub_import_title.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (title, series, number) in [
    ('合成小说 10', '合成小说', 10),
    ('合成小说　１０', '合成小说', 10),
    ('合成小说 第十卷', '合成小说', 10),
    ('合成小说 Vol. 11', '合成小说', 11),
    ('合成小说 999', '合成小说', 999),
    ('合成小说 10【電子特典付き】', '合成小说', 10),
    ('合成小说 10（台版）', '合成小说', 10),
    ('1984', '1984', null),
    ('86', '86', null),
    ('合成小说', '合成小说', null),
    ('合成小说10', '合成小说10', null),
    ('合成小说 1000', '合成小说 1000', null),
    ('合成小说 第1000卷', '合成小说 第1000卷', null),
    ('合成小说 0', '合成小说 0', null),
    ('合成小说 -1', '合成小说 -1', null),
    ('合成小说 1.5', '合成小说 1.5', null),
  ]) {
    test('EPUB metadata title inference: $title', () {
      final hint = epubMetadataImportTitle(
        ComicInfo(title: title),
        fallback: const ImportTitle(
          'unrelated filename',
          'unrelated filename',
          20,
        ),
      )!;
      expect(hint.series, series);
      expect(hint.number, number);
    });
  }

  test('source fields and matching explicit filename hints keep priority', () {
    final source = epubMetadataImportTitle(
      const ComicInfo(title: '另一名称 10', series: '明确系列', number: '4'),
      fallback: const ImportTitle('文件名系列', '第 20 卷', 20),
    )!;
    expect(source.series, '明确系列');
    expect(source.number, 4);
    expect(
      epubMetadataImportTitle(
        const ComicInfo(title: '合成小说'),
        fallback: const ImportTitle('合成小说', '第 3 卷', 3),
      )!.number,
      3,
    );
    expect(
      epubMetadataImportTitle(
        const ComicInfo(title: '1984'),
        fallback: const ImportTitle('1984', '第 1 卷', 1),
      )!.number,
      isNull,
    );
    expect(
      epubMetadataImportTitle(
        const ComicInfo(title: 'EPUB'),
        fallback: const ImportTitle('文件名', '文件名', null),
      ),
      isNull,
    );
    expect(
      epubMetadataImportTitle(
        const ComicInfo(title: '第十卷'),
        fallback: const ImportTitle('文件名', '文件名', null),
      ),
      isNull,
    );
  });

  test(
    'joined volume numbers need a known series or corroborating evidence',
    () {
      const fallback = ImportTitle('不相干的文件', '不相干的文件', null);
      const info = ComicInfo(title: '合成小说12', writer: '合成作者');
      final knownSeries = epubMetadataImportTitle(
        info,
        fallback: fallback,
        isKnownSeries: (name) => name == '合成小说',
      );
      expect(knownSeries?.series, '合成小说');
      expect(knownSeries?.number, 12);
      expect(
        epubMetadataImportTitle(
          info,
          fallback: fallback,
          isKnownSeries: (_) => true,
        )?.number,
        isNull,
      );
      expect(
        epubMetadataImportTitle(
          info,
          fallback: const ImportTitle('合成小说', '第 12 卷', 12),
        )?.number,
        12,
      );
      expect(
        epubMetadataImportTitle(
          const ComicInfo(title: '旅店2077', writer: '合成作者'),
          fallback: fallback,
        )?.number,
        isNull,
      );
      expect(
        epubMetadataImportTitle(
          const ComicInfo(title: 'Catch22', writer: 'Joseph Heller'),
          fallback: fallback,
        )?.number,
        isNull,
      );
      final unrelatedExtra = epubMetadataImportTitle(
        const ComicInfo(title: '合成小说 短篇'),
        fallback: fallback,
      );
      expect(unrelatedExtra?.series, '合成小说 短篇');
      expect(unrelatedExtra?.number, isNull);
    },
  );

  test(
    'text EPUBs group title variants with matching authors and keep a short story independent',
    () async {
      final workspace = await _workspace();
      final catalog = _catalog();
      Future<LibraryEntry> import(
        String filename,
        String title, {
        String author = '三河ごーすと',
        List<String> additionalAuthors = const [],
        String? opfSeries,
        String? opfPosition,
      }) async {
        final file = await _epub(
          p.join(workspace.path, 'source', filename),
          title: title,
          body: '试读正文 $filename',
          author: author,
          additionalAuthors: additionalAuthors,
          opfSeries: opfSeries,
          opfPosition: opfPosition,
        );
        final importer = LocalComicImporter(
          catalog: catalog,
          directory: p.join(workspace.path, 'managed'),
        );
        return (await importer.importFile(file.path)).entry;
      }

      final first = await import(
        '義妹生活 - 三河ごーすと.epub',
        '義妹生活',
        additionalAuthors: const ['Hiten'],
        opfSeries: '義妹生活',
        opfPosition: '1',
      );
      expect(first.series.title, '義妹生活');
      expect(first.series.author, '三河ごーすと、Hiten');
      expect(first.publication.number, 1);
      expect(first.publication.title, '第 1 卷');
      expect(first.document.title, '義妹生活');

      final last = await import('義妹生活12 - 三河ごーすと.epub', '义妹生活12');
      expect(last.series.id, first.series.id);
      expect(last.series.title, '義妹生活');
      expect(last.publication.number, 12);
      expect(last.publication.title, '第 12 卷');

      final extra = await import('義妹生活 短篇 - 三河ごーすと.epub', '义妹生活 短篇');
      expect(extra.series.id, last.series.id);
      expect(extra.publication.number, isNull);
      expect(extra.publication.title, '短篇');
      expect({
        first.publication.id,
        extra.publication.id,
        last.publication.id,
      }, hasLength(3));

      final other = await import(
        '义妹生活 03 - 另一作者.epub',
        '义妹生活 03',
        author: '另一作者',
      );
      expect(other.series.id, isNot(last.series.id));
      expect(other.series.title, '义妹生活');
      expect(other.publication.number, 3);
    },
  );

  test(
    'text EPUBs with identical series and volume names separate different authors',
    () async {
      final workspace = await _workspace();
      final catalog = _CountingBrowseCatalog();
      addTearDown(catalog.close);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'managed'),
      );
      Future<LibraryEntry> import(String file, String author) async {
        final source = await _epub(
          p.join(workspace.path, 'source', '$file.epub'),
          title: '同名作品 第1卷',
          author: author,
          body: '正文 $file',
        );
        return (await importer.importFile(source.path)).entry;
      }

      final first = await import('first', '作者甲');
      final second = await import('second', '作者乙');
      final otherEdition = await import('edition', '作者甲');
      final unsigned = await import('unsigned', '');

      expect(first.series.author, '作者甲');
      expect(second.series.author, '作者乙');
      expect(second.series.id, isNot(first.series.id));
      expect(second.publication.id, isNot(first.publication.id));
      expect(otherEdition.series.id, first.series.id);
      expect(otherEdition.publication.id, first.publication.id);
      expect(otherEdition.document.id, isNot(first.document.id));
      expect(
        unsigned.series.id,
        isNot(anyOf(first.series.id, second.series.id)),
      );
      // Initial path indexing is the only full browse in this import batch.
      expect(catalog.browseCalls, 1);
      expect(catalog.browseEntries, hasLength(4));
    },
  );

  test(
    'duplicate review keeps an identically named EPUB by a different author separate',
    () async {
      final workspace = await _workspace();
      final catalog = _CountingBrowseCatalog();
      addTearDown(catalog.close);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'managed'),
      );
      final first = await _epub(
        p.join(workspace.path, 'first', '同名作品 第1卷.epub'),
        title: '同名作品 第1卷',
        author: '作者甲',
      );
      final second = await _epub(
        p.join(workspace.path, 'second', '同名作品 第1卷.epub'),
        title: '同名作品 第1卷',
        author: '作者乙',
      );
      final original = (await importer.importFile(first.path)).entry;
      var reviewed = false;
      final imported = (await importer.importFile(
        second.path,
        reviewDuplicate: (review) async {
          reviewed = true;
          expect(review.matches.single.kind, LocalDuplicateKind.sameFilename);
          return const LocalDuplicateDecision.importAsNew();
        },
      )).entry;
      expect(reviewed, isTrue);
      expect(imported.series.author, '作者乙');
      expect(imported.series.id, isNot(original.series.id));
      expect(imported.publication.id, isNot(original.publication.id));
    },
  );

  for (final reverseBrowse in [false, true]) {
    test(
      'ambiguous identical series are not chosen (reverse: $reverseBrowse)',
      () async {
        final workspace = await _workspace();
        final catalog = _CountingBrowseCatalog(reverseBrowse: reverseBrowse);
        addTearDown(catalog.close);
        final firstPath = await _epub(
          p.join(workspace.path, 'older.epub'),
          title: '第一套 第1卷',
        );
        final secondPath = await _epub(
          p.join(workspace.path, 'newer.epub'),
          title: '第二套 第1卷',
          body: '另一套正文',
        );
        LocalComicImporter importer() => LocalComicImporter(
          catalog: catalog,
          directory: p.join(workspace.path, 'managed'),
        );
        final entries = {
          'older': (await importer().importFile(firstPath.path)).entry,
          'newer': (await importer().importFile(secondPath.path)).entry,
        };
        for (final entry in entries.values) {
          final series = entry.series;
          catalog.saveSeries(
            Series(
              id: series.id,
              title: '同名作品',
              author: series.author,
              createdAt: series.createdAt,
            ),
          );
        }

        final incoming = await _epub(
          p.join(workspace.path, 'incoming.epub'),
          title: '同名作品 第1卷',
          body: '第三套正文',
        );
        final imported = (await importer().importFile(incoming.path)).entry;
        expect(imported.series.title, '同名作品');
        expect(imported.publication.number, 1);
        expect({
          ...entries.values.map((entry) => entry.series.id),
          imported.series.id,
        }, hasLength(3));
        expect(catalog.browseEntries, hasLength(3));
      },
    );
  }

  test('manual EPUB series names use a unique exact match', () async {
    final workspace = await _workspace();
    final catalog = _catalog();
    final importer = LocalComicImporter(
      catalog: catalog,
      directory: p.join(workspace.path, 'managed'),
    );
    Future<LibraryEntry> import(
      String filename,
      String series, {
      ImportTitle? hint,
    }) async {
      final file = await _epub(
        p.join(workspace.path, filename),
        title: '$series 第1卷',
        author: hint == null ? '作者甲' : '作者乙',
        body: '正文 $filename',
      );
      final result = await importer.importFile(
        file.path,
        hint: hint,
        overrideTitles: hint != null,
      );
      return result.entry;
    }

    final original = await import('original.epub', '目标系列');
    final explicit = await import(
      'another.epub',
      '原始系列',
      hint: const ImportTitle('目标系列', '自定卷名', 2),
    );
    expect(explicit.series.id, original.series.id);
    expect(explicit.publication.title, '自定卷名');
    expect(explicit.publication.number, 2);
    final other = await import('other.epub', '另一个系列');
    catalog.saveSeries(
      Series(
        id: other.series.id,
        title: original.series.title,
        author: other.series.author,
        createdAt: other.series.createdAt,
      ),
    );
    final ambiguous = await import(
      'ambiguous.epub',
      '原始系列',
      hint: const ImportTitle('目标系列', '另一自定卷名', 3),
    );
    expect(
      ambiguous.series.id,
      isNot(anyOf(original.series.id, other.series.id)),
    );
    expect(ambiguous.series.title, '目标系列');
    expect(ambiguous.publication.title, '另一自定卷名');
  });

  test(
    'editing only volume fields does not manually assign an EPUB series',
    () async {
      final workspace = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'managed'),
      );
      final firstPath = await _epub(
        p.join(workspace.path, 'first.epub'),
        title: '同名系列 第1卷',
        author: '作者甲',
      );
      final original = (await importer.importFile(firstPath.path)).entry;
      final secondPath = await _epub(
        p.join(workspace.path, 'second.epub'),
        title: '同名系列 第1卷',
        author: '作者乙',
        body: '另一套正文',
      );
      final candidate = LocalImportCandidate(
        path: secondPath.path,
        title: const ImportTitle('同名系列', '第1卷', 1),
      )..applyTitleEdit(const ImportTitle('同名系列', '自定义卷名', 3));
      final imported = (await importer.importFile(
        candidate.path,
        hint: candidate.title,
        overrideTitles: candidate.manuallyEdited,
        overrideSeries: candidate.seriesManuallyEdited,
      )).entry;
      expect(imported.series.id, isNot(original.series.id));
      expect(imported.series.author, '作者乙');
      expect(imported.publication.title, '自定义卷名');
      expect(imported.publication.number, 3);
    },
  );

  for (final temporarySources in [false, true]) {
    test(
      'text EPUB ${temporarySources ? 'receive' : 'copy'} groups volumes and editions without sharing file identity',
      () async {
        final workspace = await _workspace();
        final catalog = _catalog();
        LocalComicImporter importer() => LocalComicImporter(
          catalog: catalog,
          directory: p.join(workspace.path, 'managed'),
          temporarySources: temporarySources,
        );
        Future<LibraryEntry> import(
          String name,
          String title,
          String body,
          String language,
        ) async {
          final file = await _epub(
            p.join(workspace.path, 'input', name),
            title: title,
            body: body,
            language: language,
          );
          final result = await importer().importFile(file.path);
          expect(result.existing, isFalse);
          expect(await file.exists(), !temporarySources);
          expect(await File(result.entry.replica!.location).exists(), isTrue);
          return result.entry;
        }

        final first = await import(
          '合成小说10【電子特典付き】 - 合成作者.epub',
          '合成小说 10',
          '第一译本正文',
          'zh-CN',
        );
        expect(first.series.title, '合成小说');
        expect(first.series.author, '合成作者');
        expect(first.publication.number, 10);
        expect(first.publication.title, '第 10 卷');
        expect(first.document.title, '合成小说 10');
        expect(first.document.originalFilename, '合成小说10【電子特典付き】 - 合成作者.epub');
        final second = await import(
          '合成小说11【電子特典付き】 - 合成作者.epub',
          '合成小说 11',
          '下一卷正文',
          'zh-CN',
        );
        expect(second.series.id, first.series.id);
        expect(second.publication.number, 11);
        expect(second.publication.id, isNot(first.publication.id));
        catalog.savePublicationTitles({
          first.publication.id: (
            title: '手动保留的卷名',
            expectedTitle: first.publication.title,
          ),
        }, useAsDisplayTitles: true);
        catalog.updateProgress(
          DocumentProgress(
            documentId: first.document.id,
            pageId: catalog.pagesForDocument(first.document.id).first.id,
            pageIndex: 0,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        final translated = await import(
          '另一译本.epub',
          '合成小说 第十卷',
          '另一译本正文',
          'zh-TW',
        );
        expect(translated.series.id, first.series.id);
        expect(translated.publication.id, first.publication.id);
        expect(translated.publication.title, '手动保留的卷名');
        expect(translated.edition, '台版');
        expect(first.edition, '简体版');
        expect(
          catalog.browseDocument(translated.document.id)!.progress,
          isNull,
        );
        expect(catalog.browseDocument(first.document.id)!.progress, isNotNull);
        final entries = catalog.browseEntries;
        expect(entries, hasLength(3));
        expect(entries.map((entry) => entry.series.id).toSet(), hasLength(1));
        expect(
          entries.map((entry) => entry.publication.id).toSet(),
          hasLength(2),
        );
        expect(entries.map((entry) => entry.document.id).toSet(), hasLength(3));
        expect(
          entries.map((entry) => entry.document.fingerprint).toSet(),
          hasLength(3),
        );
        expect(
          entries.map((entry) => entry.replica!.location).toSet(),
          hasLength(3),
        );
      },
    );
  }

  test(
    'text import honors source series/number and explicit user overrides',
    () async {
      final workspace = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'managed'),
      );
      Future<File> source(String name, String body) async {
        final file = await _epub(
          p.join(workspace.path, name),
          title: '合成小说 10',
          body: body,
        );
        await File('${file.path}$mangaTagSidecarSuffix').writeAsString(
          jsonEncode({
            'version': 1,
            'format': 'epub',
            'sha256': sha256.convert(await file.readAsBytes()).toString(),
            'metadata': {
              'series': '明确系列',
              'volume': '4',
              'title': '明确系列 第四卷',
              'author': '明确作者',
            },
          }),
        );
        return file;
      }

      final first = await source('猜测 第99卷.epub', '第一份正文');
      final embedded = (await importer.importFile(first.path)).entry;
      expect(embedded.series.title, '明确系列');
      expect(embedded.series.author, '合成作者');
      expect(embedded.publication.number, 4);
      final second = await source('另一文件.epub', '第二份正文');
      final manual = (await importer.importFile(
        second.path,
        hint: const ImportTitle('用户系列', '用户卷名', 6),
        overrideTitles: true,
      )).entry;
      expect(manual.series.title, '用户系列');
      expect(manual.publication.title, '用户卷名');
      expect(manual.publication.number, 6);
      expect(manual.series.author, '合成作者');
    },
  );

  test(
    'a numbered special is not reused for an ordinary text EPUB volume',
    () async {
      final workspace = await _workspace();
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(workspace.path, 'managed'),
      );
      final specialSource = await _epub(
        p.join(workspace.path, 'special.epub'),
        title: '合成小说 10',
        body: '特典正文',
      );
      final special = (await importer.importFile(specialSource.path)).entry;
      // Seed the existing-library edge independently of EPUB import: special
      // publications may legally carry the same number as an ordinary volume.
      database.execute('UPDATE publications SET type=? WHERE id=?', [
        PublicationType.special.name,
        special.publication.id.value,
      ]);
      expect(
        catalog.browseDocument(special.document.id)!.publication.type,
        PublicationType.special,
      );
      final volumeSource = await _epub(
        p.join(workspace.path, 'volume.epub'),
        title: '合成小说 10',
        body: '通常卷正文',
      );
      final volume = (await importer.importFile(volumeSource.path)).entry;
      expect(volume.series.id, special.series.id);
      expect(volume.publication.type, PublicationType.volume);
      expect(volume.publication.number, 10);
      expect(volume.publication.id, isNot(special.publication.id));
      expect(
        catalog.browseDocument(special.document.id)!.publication.type,
        PublicationType.special,
      );
    },
  );

  test('image EPUB import keeps the comic filename rules', () async {
    final workspace = await _workspace();
    final file = await _epub(
      p.join(workspace.path, '漫画 第1卷.epub'),
      title: '另一标题 10',
      imageComic: true,
    );
    final entry = (await LocalComicImporter(
      catalog: _catalog(),
      directory: p.join(workspace.path, 'managed'),
    ).importFile(file.path)).entry;
    expect(entry.series.title, '漫画');
    expect(entry.publication.number, 1);
    expect(entry.document.fingerprint, startsWith('epub-v1:'));
  });
}

Future<Directory> _workspace() async {
  final directory = await Directory.systemTemp.createTemp('epub-title-import-');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

SqliteLibraryCatalog _catalog() {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  addTearDown(catalog.close);
  return catalog;
}

class _CountingBrowseCatalog extends SqliteLibraryCatalog {
  _CountingBrowseCatalog({this.reverseBrowse = false})
    : super(sqlite3.openInMemory());

  final bool reverseBrowse;
  int browseCalls = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    browseCalls++;
    final entries = super.summaryEntries;
    return reverseBrowse ? entries.reversed.toList() : entries;
  }
}

Future<File> _epub(
  String path, {
  required String title,
  String body = '合成正文',
  String language = 'zh-CN',
  String author = '合成作者',
  List<String> additionalAuthors = const [],
  String? opfSeries,
  String? opfPosition,
  bool imageComic = false,
}) async {
  String xml(String value) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(value);
  final authors = [
    author,
    ...additionalAuthors,
  ].map((name) => '<dc:creator>${xml(name)}</dc:creator>').join();
  final files = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
    'book.opf':
        '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="${opfSeries == null ? '2.0' : '3.0'}">
    <metadata><dc:title>${xml(title)}</dc:title>$authors<dc:language>$language</dc:language>
    ${opfSeries == null ? '' : '<meta property="belongs-to-collection" id="series">${xml(opfSeries)}</meta><meta refines="#series" property="collection-type">series</meta><meta refines="#series" property="group-position">${xml(opfPosition ?? '')}</meta>'}</metadata>
    <manifest><item id="text" href="text.xhtml" media-type="application/xhtml+xml"/><item id="image" href="image.png" media-type="image/png"/></manifest>
    <spine><itemref idref="text"/></spine></package>''',
    'text.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body>${imageComic ? '<img src="image.png"/>' : '<p>${xml(body)}</p>'}</body></html>',
  };
  final archive = Archive();
  for (final item in files.entries) {
    archive.addFile(ArchiveFile.bytes(item.key, utf8.encode(item.value)));
  }
  archive.addFile(
    ArchiveFile.bytes(
      'image.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP4z8DA8J+BkYHh////DAAe9gT9Ce00PgAAAABJRU5ErkJggg==',
      ),
    ),
  );
  final file = File(path);
  await file.parent.create(recursive: true);
  return file.writeAsBytes(Uint8List.fromList(ZipEncoder().encode(archive)));
}
