import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_download.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

class _Pages extends ComicDocument {
  _Pages(this.data);
  final List<Uint8List> data;
  final read = <int>[];
  bool closed = false;
  @override
  int get pageCount => data.length;
  @override
  Future<Uint8List> readPage(int index) async {
    expect(closed, isFalse);
    read.add(index);
    return data[index];
  }

  @override
  void close() => closed = true;
  @override
  DocumentId get id => const DocumentId('fixture');
  @override
  String get fingerprint => 'fixture';
  @override
  List<ComicPage> get pages => throw UnimplementedError();
  @override
  List<DocumentPage> get documentPages => throw UnimplementedError();
}

class _DownloadCatalog extends SqliteLibraryCatalog {
  _DownloadCatalog() : super(sqlite3.openInMemory());
  @override
  List<LibraryEntry> get summaryEntries =>
      throw StateError('A web download must not materialize the whole library');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, staging;
  late List<Uint8List> pages;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-web-download-test-');
    addTearDown(() => root.delete(recursive: true));
    staging = await Directory(p.join(root.path, 'staging')).create();
    pages = [
      for (var i = 0; i < 3; i++)
        img.encodePng(img.Image(width: 3 + i, height: 4)),
    ];
  });
  const chapters = [
    WebDownloadChapter('a', '第1话 & 上'),
    WebDownloadChapter('b', '第2话'),
  ];
  test('shared page discovery detaches only the cancelled reader', () async {
    final callers = <CancellationToken>[];
    final pending = <Completer<String>>[];
    final doc = WebComicDocument.website(
      's',
      'work',
      'ch',
      ['page-0'],
      publishedCount: 2,
      resolve: (_, token) {
        callers.add(token!);
        final url = Completer<String>();
        pending.add(url);
        return url.future;
      },
    );
    addTearDown(doc.close);
    final first = CancellationController(), second = CancellationController();
    final a = expectLater(
      doc.cancellablePageRead(1, first.token),
      throwsA(isA<SourceException>()),
    );
    final b = expectLater(
      doc.cancellablePageRead(1, second.token),
      throwsA(isA<SourceException>()),
    );
    expect(callers.length, 1);
    first.cancel();
    await a;
    expect(callers.single.isCancelled, isFalse);
    second.cancel();
    await b;
    expect(callers.single.isCancelled, isTrue);
    final retry = expectLater(doc.readPage(1), throwsFormatException);
    expect(callers.length, 2);
    expect(callers.last.isCancelled, isFalse);
    pending.first.complete('obsolete');
    pending.last.completeError(const FormatException('new request failed'));
    await retry;
  });
  test(
    'SQLite download import deduplicates exact archives and retains distinct bookmarks',
    () async {
      final catalog = _DownloadCatalog();
      addTearDown(catalog.close);
      final library = await Directory(p.join(root.path, 'library')).create();
      final results = <LocalComicImportResult>[];
      for (final bookmark in ['原章', '原章', '修订章']) {
        await downloadWebComic(
          series: '索引测试',
          title: '第一卷',
          chapters: [WebDownloadChapter('id', bookmark)],
          open: (_, _) async => _Pages(pages),
          importFile: (path, token, _) async {
            final importer = LocalComicImporter(
              catalog: catalog,
              directory: library.path,
              temporarySources: true,
              freshDownload: true,
            );
            results.add(await importer.importFile(path, cancellation: token));
          },
          token: CancellationController().token,
          onProgress: (_, _, _) {},
          temporaryParent: staging,
        );
      }
      expect(results.map((r) => r.existing), [false, true, false]);
      expect(results.map((r) => r.entry.document.id).toSet().length, 2);
      expect(results.map((r) => r.entry.series.id).toSet().length, 1);
      expect(await staging.list().toList(), isEmpty);
    },
  );
  test('follows both sides of a split chapter in publication order', () async {
    Uri part(int i) => Uri.https('example.org', '/0_1_$i.html');
    WebComicDocument section(int i, {Uri? previous, Uri? next}) =>
        WebComicDocument.website(
          'source',
          'comic',
          '$i',
          ['page-$i'],
          pagination: (url: part(i), previous: previous, next: next),
        );
    final middle = section(2, previous: part(1), next: part(3));
    addTearDown(middle.close);
    final calls = <Uri>[];
    final merged = await middle.completeWebsiteChapter(
      'source',
      CancellationController().token,
      (uri, _) async {
        calls.add(uri);
        return uri == part(1)
            ? section(1, next: part(2))
            : section(3, previous: part(2));
      },
    );
    addTearDown(merged.close);
    expect(calls, [part(1), part(3)]);
    expect(merged.images, ['page-1', 'page-2', 'page-3']);
    expect(
      merged.pageOrigins.map((part) => (part.episode, part.pages, part.url)),
      [('1', 1, part(1)), ('2', 1, part(2)), ('3', 1, part(3))],
    );
    expect(merged.pageOrigins[1].version, middle.fingerprint);
    await expectLater(
      middle.completeWebsiteChapter(
        'source',
        CancellationController().token,
        (_, _) async => section(1, previous: part(2)),
      ),
      throwsFormatException,
    );
  });
  test(
    'publishes one locally readable volume with ordered originals and chapter bookmarks',
    () async {
      final catalogPath = p.join(root.path, 'library.sqlite');
      final catalog = SqliteLibraryCatalog(sqlite3.open(catalogPath));
      addTearDown(catalog.close);
      final library = await Directory(p.join(root.path, 'library')).create();
      for (var attempt = 0; attempt < 2; attempt++) {
        final docs = [
          _Pages(pages.take(2).toList()),
          _Pages([pages.last]),
        ];
        await downloadWebComic(
          series: '漫画 <一>',
          title: '第一卷',
          chapters: chapters,
          open: (chapter, token) async => docs[chapters.indexOf(chapter)],
          importFile: (path, token, _) async {
            await LocalComicImporter(
              catalog: catalog,
              directory: library.path,
              temporarySources: true,
              freshDownload: true,
            ).importFile(path, cancellation: token);
          },
          token: CancellationController().token,
          onProgress: (_, _, _) {},
          temporaryParent: staging,
        );
        expect(docs.first.read, [0, 1]);
        expect(docs.last.read, [0]);
        expect(docs.every((d) => d.closed), isTrue);
        expect(await staging.list().toList(), isEmpty);
      }
      final reopened = SqliteLibraryCatalog(sqlite3.open(catalogPath));
      addTearDown(reopened.close);
      final entry = reopened.browseEntries.single;
      expect(entry.series.title, '漫画 <一>');
      final offline = await CbzDocument.open(
        entry.replica!.location,
        id: entry.document.id,
      );
      addTearDown(offline.close);
      expect(offline.embeddedComicInfo!.series, '漫画 <一>');
      expect(offline.embeddedComicInfo!.title, '第一卷');
      expect(
        offline.embeddedComicInfo!.chapters.map((c) => (c.title, c.pageIndex)),
        [('第1话 & 上', 0), ('第2话', 2)],
      );
      expect(offline.pageCount, 3);
      for (var i = 0; i < 3; i++) {
        expect(await offline.readPage(i), pages[i]);
      }
    },
  );
  for (final cancel in [true, false]) {
    test(
      cancel
          ? 'cancellation leaves the active reader usable and staging empty'
          : 'a failed chapter never publishes a partial volume',
      () async {
        final request = CancellationController();
        final doc = _Pages([pages.first, Uint8List(0)]);
        var imported = false;
        await expectLater(
          downloadWebComic(
            series: '示例',
            title: '本话',
            chapters: chapters.take(1).toList(),
            open: (_, _) async => doc,
            importFile: (_, _, _) async {
              imported = true;
            },
            closeDocuments: false,
            token: request.token,
            onProgress: (_, done, total) {
              if (cancel && done == 1) request.cancel();
            },
            temporaryParent: staging,
          ),
          cancel ? throwsA(isA<SourceException>()) : throwsFormatException,
        );
        expect(imported, isFalse);
        expect(doc.closed, isFalse);
        expect(await staging.list().toList(), isEmpty);
        expect(await doc.readPage(0), pages.first);
      },
    );
  }
}
