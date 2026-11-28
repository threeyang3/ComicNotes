import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import '../test/remote_fixture.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/acceptance_workspace.dart';
import 'support/windows_platform_semantics.dart';

class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'pdf-outline-acceptance';
}

void main() {
  stabilizeWindowsPlatformSemantics(
    IntegrationTestWidgetsFlutterBinding.ensureInitialized(),
  );
  testWidgets('PDF bookmark export preserves a Flate xref stream revision', (
    tester,
  ) async {
    final directory = await _exportWorkspace();
    final source = await File(
      '${directory.path}/revised.pdf',
    ).writeAsBytes(_withXrefStreamRevision(_pdf()));
    await _verifyOutlineExport(
      directory,
      source,
      titles: const ['首页', '第二页'],
      pages: const [0, 1],
    );
  });
  testWidgets('PDF accepts the free object zero generation sentinel', (
    tester,
  ) async {
    final directory = await _exportWorkspace();
    final pdf = latin1.decode(_pdf());
    const standard = '0000000000 65535 f';
    expect(pdf, contains(standard));
    final source = await File('${directory.path}/free-zero.pdf').writeAsBytes(
      latin1.encode(pdf.replaceFirst(standard, '0000000000 65536 f')),
    );
    await _verifyOutlineExport(
      directory,
      source,
      titles: const ['第二页'],
      pages: const [1],
    );
  });
  testWidgets(
    'Chainsaw Man volume 11 preserves all 183 pages when exporting bookmarks',
    (tester) async {
      final input = await acceptanceWorkspace();
      final directory = await _exportWorkspace();
      await _verifyOutlineExport(
        directory,
        File('${input.path}/电锯人 第11卷[台版].pdf'),
        expectedPageCount: 183,
        titles: const [
          '第89話 加油！鏈鋸人！',
          '第90話 超級帕瓦',
          '第91話 帕瓦・帕瓦・帕瓦',
          '第92話 香草天空',
          '第93話 你和爛電影',
          '第94話 鏈鋸人對武器人類們',
          '第95話 鏈鋸人VS支配惡魔',
          '第96話 這種味道',
          '第97話 愛、LOVE、鏈鋸',
        ],
        pages: const [7, 27, 49, 68, 91, 111, 131, 151, 170],
      );
    },
    skip: acceptanceWorkspacePath.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
  testWidgets('remote PDF reads the newest index without scanning image data', (
    tester,
  ) async {
    final bytes = Uint8List.fromList(
      _withXrefStreamRevision(
        _pdf(large: true, cropped: true),
        omitStreamEntry: true,
      ),
    );
    final remote = RemoteFixture(bytes);
    final doc = await const LocalDocumentFactory().inspect(
      id: const DocumentId('streamed-revised'),
      format: DocumentFormat.pdf,
      source: await remote.openRandomAccess(SourceLocator('pdf')),
    );
    addTearDown(doc.close);
    expect(doc.pageCount, 2);
    expect(remote.transferred, lessThan(512 * 1024));
    // The incremental revision put the landscape (rotated) page first.
    final landscape = img.decodePng(await doc.readPage(0))!;
    expect(landscape.width, greaterThan(landscape.height));
    // The full-bleed blue rectangle fills the offset CropBox after rotation.
    _expectPageFillsCanvas(landscape, (p) => p.b > 200 && p.r < 60);
    final portrait = img.decodePng(await doc.readPage(1))!;
    expect(portrait.height, greaterThan(portrait.width));
    _expectPageFillsCanvas(portrait, (p) => p.r > 200 && p.b < 60);
  });

  testWidgets('remote PDF opens and renders first page without full body', (
    tester,
  ) async {
    final remote = RemoteFixture(Uint8List.fromList(_pdf(large: true)));
    final streamed = await const LocalDocumentFactory().inspect(
      id: const DocumentId('streamed'),
      format: DocumentFormat.pdf,
      source: await remote.openRandomAccess(SourceLocator('pdf')),
    );
    expect(streamed.pageCount, 2);
    final first = img.decodePng(await streamed.readPage(0))!;
    _expectPageFillsCanvas(first, (p) => p.r > 200 && p.b < 60);
    debugPrint(
      'PDF range first-page bytes: ${remote.transferred}/${remote.bytes.length}',
    );
    expect(remote.transferred, lessThan(remote.bytes.length ~/ 4));
    final second = img.decodePng(await streamed.readPage(1))!;
    expect(second.width, greaterThan(second.height));
    _expectPageFillsCanvas(second, (p) => p.b > 200 && p.r < 60);
    final reads = remote.reads;
    await streamed.readPage(1);
    expect(remote.reads, reads);
    final fingerprint = streamed.fingerprint;
    final pages = streamed.documentPages;
    await streamed.close();
    final reopened = await const LocalDocumentFactory().inspect(
      id: const DocumentId('streamed'),
      format: DocumentFormat.pdf,
      source: await remote.openRandomAccess(SourceLocator('pdf')),
      pageMap: pages,
      expectedFingerprint: fingerprint,
    );
    expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
    remote.readError = StateError('network unavailable');
    await expectLater(
      reopened.readPage(1),
      throwsA(isA<ComicDocumentException>()),
    );
    await reopened.close();
    expect(remote.opens, remote.closes);
  });
  testWidgets(
    'Native PDF renders rotated pages and preserves identities on reopen',
    (tester) async {
      final directory = await Directory.systemTemp.createTemp(
        'manjian-native-pdf-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final pdf = _pdf();
      final source = await File(
        '${directory.path}/漫画 第2卷 #目录.pdf',
      ).writeAsBytes(pdf);
      final sidecar = jsonEncode({
        'version': 1,
        'format': 'pdf',
        'sha256': sha256.convert(pdf).toString(),
        'chapters': [
          {
            'title': '第二章',
            'start': {'index': 1},
          },
        ],
      });
      await File('${source.path}$mangaTagSidecarSuffix').writeAsString(sidecar);
      const id = DocumentId('native-pdf-fixture');
      final imported = await LocalDocumentFactory.importCopy(
        source.path,
        '${directory.path}/managed',
        id,
      );
      final document = imported.document;
      addTearDown(document.close);
      expect(document.pageCount, 2);
      expect(document.embeddedComicInfo!.chapters.single.pageIndex, 1);
      expect(
        await File(
          '${imported.replicaLocation}$mangaTagSidecarSuffix',
        ).readAsString(),
        sidecar,
      );
      final first = img.decodePng(await document.readPage(0))!;
      final second = img.decodePng(await document.readPage(1))!;
      expect(first.height, greaterThan(first.width));
      expect(second.width, greaterThan(second.height));
      final red = first.getPixel(first.width ~/ 2, first.height ~/ 2);
      final blue = second.getPixel(second.width ~/ 2, second.height ~/ 2);
      expect(red.r, greaterThan(200));
      expect(red.b, lessThan(50));
      expect(blue.b, greaterThan(200));
      expect(blue.r, lessThan(50));
      final pageMap = document.documentPages;
      final fingerprint = document.fingerprint;
      await document.close();
      final reopenedPdf = await const LocalDocumentFactory().open(
        document: Document(
          id: id,
          title: 'PDF fixture',
          format: DocumentFormat.pdf,
          fingerprint: fingerprint,
          pageCount: 2,
          createdAt: DateTime.utc(2026),
        ),
        source: await LocalFileDataSource.open(imported.replicaLocation),
        pageMap: pageMap,
      );
      final reopened = await attachLocalMangaTagSidecar(
        reopenedPdf,
        imported.replicaLocation,
        format: 'pdf',
      );
      addTearDown(reopened.close);
      expect(reopened.embeddedComicInfo!.chapters.single.title, '第二章');
      expect(
        reopened.pages.map((page) => page.id),
        pageMap.map((page) => page.id),
      );
      expect(img.decodePng(await reopened.readPage(1)), isNotNull);
      await reopened.close();
      expect(await source.readAsBytes(), _pdf());
      final remote = RemoteFixture(Uint8List.fromList(_pdf()));
      final factory = LocalDocumentFactory(
        pdfCacheDirectory: '${directory.path}/cache',
      );
      final streamed = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await remote.openRandomAccess(SourceLocator('pdf')),
        pageMap: pageMap,
        expectedFingerprint: fingerprint,
      );
      final remotePage = img.decodePng(await streamed.readPage(1))!;
      expect(remotePage.width, greaterThan(remotePage.height));
      expect(
        remotePage.getPixel(remotePage.width ~/ 2, remotePage.height ~/ 2).b,
        greaterThan(200),
      );
      await streamed.close();
      final reads = remote.reads;
      final cached = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await remote.openRandomAccess(SourceLocator('pdf')),
        pageMap: pageMap,
        expectedFingerprint: fingerprint,
      );
      expect(remote.reads, reads);
      await cached.close();
      expect(remote.opens, remote.closes);
    },
  );
}

Future<Directory> _exportWorkspace() async {
  final directory = await Directory.systemTemp.createTemp(
    'manjian-pdf-outline-',
  );
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

Future<String> _digest(File file, [int? end]) async =>
    (await sha256.bind(file.openRead(0, end)).first).toString();

Future<void> _verifyOutlineExport(
  Directory directory,
  File source, {
  required List<String> titles,
  required List<int> pages,
  int? expectedPageCount,
}) async {
  final sourceSize = await source.length();
  final sourceDigest = await _digest(source);
  final catalog = SqliteLibraryCatalog(
    sqlite3.open('${directory.path}/library.sqlite'),
  );
  addTearDown(catalog.close);
  final importer = LocalComicImporter(
    catalog: catalog,
    directory: '${directory.path}/books',
  );
  final entry = (await importer.importFile(source.path)).entry;
  final local = entry.replica!.location;
  final document = await const LocalDocumentFactory().open(
    document: entry.document,
    source: await LocalFileDataSource.open(local),
    pageMap: catalog.pagesForDocument(entry.document.id),
  );
  addTearDown(document.close);
  if (expectedPageCount != null) {
    expect(document.pageCount, expectedPageCount);
    expect(
      document.embeddedComicInfo!.chapters.map((chapter) => chapter.pageIndex),
      orderedEquals(pages),
    );
  }
  final session = EditorialSession(
    catalog: catalog,
    document: document,
    localPath: local,
    native: _AcceptanceEditorial(),
  );
  session.replaceChapters([
    for (final (index, page) in pages.indexed)
      EditorialChapter(
        id: 'confirmed-$index',
        title: titles[index],
        pageIndex: page,
        pageId: document.pageAt(page).id.value,
        resource: document.pageAt(page).sourceName,
      ),
  ]);
  await session.save();
  final path = await session.publishCopyPair(
    directory.path,
    name: 'with-bookmarks.pdf',
  );
  final output = File(path);
  expect(await output.length(), greaterThan(sourceSize));
  expect(await _digest(output, sourceSize), sourceDigest);
  expect(await _digest(File(local)), sourceDigest);
  expect(await _digest(source), sourceDigest);
  final reopened = await PdfComicDocument.open(
    await LocalFileDataSource.open(path),
    id: entry.document.id,
  );
  addTearDown(reopened.close);
  expect(reopened.pageCount, document.pageCount);
  final nativeChapters = reopened.embeddedComicInfo!.chapters;
  expect(nativeChapters.map((chapter) => chapter.title), orderedEquals(titles));
  expect(
    nativeChapters.map((chapter) => chapter.pageIndex),
    orderedEquals(pages),
  );
  for (final page in pages) {
    expect(
      sha256.convert(await reopened.readPage(page)),
      sha256.convert(await document.readPage(page)),
    );
  }
  final companion =
      jsonDecode(await File('$path.mangatag.json').readAsString()) as Map;
  expect(companion['format'], 'pdf');
  expect(companion['sha256'], await _digest(output));
  final chapters = (companion['chapters'] as List).cast<Map>();
  expect(chapters.map((chapter) => chapter['title']), orderedEquals(titles));
  expect(
    chapters.map((chapter) => chapter['start']['index']),
    orderedEquals(pages),
  );
  debugPrint(
    'PDF_OUTLINE verified ${reopened.pageCount} original pages, native and '
    'sidecar starts ${pages.map((page) => page + 1).join(', ')}',
  );
}

/// A later revision updates the page order through a Flate xref stream. This
/// also tests that the old table cannot shadow objects in the newer revision.
List<int> _withXrefStreamRevision(
  List<int> original, {
  bool omitStreamEntry = false,
}) {
  final previous = int.parse(
    RegExp(r'startxref\s+(\d+)').firstMatch(ascii.decode(original))![1]!,
  );
  final result = BytesBuilder()..add(original);
  void write(String text) => result.add(ascii.encode(text));
  final pages = result.length;
  write('2 0 obj\n<< /Type /Pages /Kids [5 0 R 3 0 R] /Count 2 >>\nendobj\n');
  final xref = result.length;
  final rows = BytesBuilder();
  for (final offset in [pages, if (!omitStreamEntry) xref]) {
    final data = ByteData(omitStreamEntry ? 6 : 7)
      ..setUint8(0, 1)
      ..setUint32(1, offset);
    rows.add(data.buffer.asUint8List());
  }
  final compressed = zlib.encode(rows.takeBytes());
  final layout = omitStreamEntry
      ? '/Index [2 1] /W [1 4 1]'
      : '/Index [2 1 7 1] /W [1 4 2]';
  write(
    '7 0 obj\n<< /Type /XRef /Size 8 /Root 1 0 R /Prev $previous '
    '$layout /Filter /FlateDecode '
    '/Length ${compressed.length} >>\nstream\n',
  );
  result.add(compressed);
  write('\nendstream\nendobj\nstartxref\n$xref\n%%EOF\n');
  return result.takeBytes();
}

void _expectPageFillsCanvas(img.Image page, bool Function(img.Pixel) matches) {
  for (final x in [page.width ~/ 10, page.width * 9 ~/ 10]) {
    for (final y in [page.height ~/ 10, page.height * 9 ~/ 10]) {
      expect(matches(page.getPixel(x, y)), isTrue, reason: 'Page pixel $x,$y');
    }
  }
}

List<int> _pdf({bool large = false, bool cropped = false}) {
  final crop = cropped ? '/CropBox [10 20 190 280] ' : '';
  const red = '1 0 0 rg 0 0 200 300 re f';
  final blue =
      '${large ? ' ' * (8 * 1024 * 1024) : ''}0 0 1 rg 0 0 200 300 re f';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] $crop/Resources << >> /Contents 4 0 R >>',
    '<< /Length ${red.length} >>\nstream\n$red\nendstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] $crop/Rotate 90 /Resources << >> /Contents 6 0 R >>',
    '<< /Length ${blue.length} >>\nstream\n$blue\nendstream',
  ];
  var text = '%PDF-1.4\n';
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(text.length);
    text += '${index + 1} 0 obj\n${objects[index]}\nendobj\n';
  }
  final xref = text.length;
  text += 'xref\n0 ${offsets.length}\n0000000000 65535 f \n';
  for (final offset in offsets.skip(1)) {
    text += '${offset.toString().padLeft(10, '0')} 00000 n \n';
  }
  text +=
      'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n';
  return ascii.encode(text);
}
