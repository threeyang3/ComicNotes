import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('epub-test-');
  });
  tearDown(() => temp.delete(recursive: true));
  Future<EpubComicDocument> open({
    bool text = false,
    bool sequence = false,
    String? imagePath,
    List<DocumentPage> pages = const [],
    String? fingerprint,
  }) async {
    final file = File('${temp.path}/book.epub');
    await file.writeAsBytes(
      _book(text: text, imagePath: imagePath, sequence: sequence),
    );
    return EpubComicDocument.openSource(
      await LocalFileDataSource.open(file.path),
      id: const DocumentId('epub'),
      pageMap: pages,
      expectedFingerprint: fingerprint,
    );
  }

  test(
    'spine ordering beats filenames; explicit cover and RTL survive reopening',
    () async {
      final document = await open();
      expect(document.pageCount, 2);
      expect(document.prefersRightToLeft, isTrue);
      expect(await document.readPage(0), [20, 21]);
      expect(await document.readPage(1), [10, 11]);
      expect(await document.coverBytes(), [99, 98]);
      final pages = document.documentPages;
      final fingerprint = document.fingerprint;
      await document.close();
      final reopened = await open(pages: pages, fingerprint: fingerprint);
      expect(reopened.documentPages.map((p) => p.id), pages.map((p) => p.id));
      await reopened.close();
    },
  );
  test(
    'sequential image blocks retain DOM order within a spine item',
    () async {
      final document = await open(sequence: true);
      expect(document.pageCount, 3);
      expect(await document.readPage(0), [20, 21]);
      expect(await document.readPage(1), [10, 11]);
      expect(document.pageAt(1).id, isNot(document.pageAt(2).id));
      await document.close();
    },
  );
  test(
    'does not silently discard body text from a comic-looking EPUB',
    () async {
      await expectLater(
        open(text: true),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );
  test('external and escaping image paths are rejected', () async {
    for (final path in [
      'https://example.com/page.jpg',
      '../../../outside.jpg',
    ]) {
      await expectLater(
        open(imagePath: path),
        throwsA(isA<ComicDocumentException>()),
      );
    }
  });
}

List<int> _book({bool text = false, String? imagePath, bool sequence = false}) {
  final files = <String, List<int>>{};
  void add(String path, String value) => files[path] = utf8.encode(value);
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
  );
  add(
    'OPS/book.opf',
    '''<package><metadata><meta property="rendition:layout">pre-paginated</meta></metadata>
  <manifest>
  <item id="one" href="pages/one.xhtml" media-type="application/xhtml+xml"/>
  <item id="two" href="pages/two.xhtml" media-type="application/xhtml+xml"/>
  <item id="img1" href="images/a.jpg" media-type="image/jpeg"/>
  <item id="img2" href="images/z.jpg" media-type="image/jpeg"/>
  <item id="cover" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
  </manifest><spine page-progression-direction="rtl"><itemref idref="two"/><itemref idref="one"/></spine></package>''',
  );
  add(
    'OPS/pages/one.xhtml',
    '<html><body><img src="../images/a.jpg"/></body></html>',
  );
  add(
    'OPS/pages/two.xhtml',
    '<html><body>${text ? '<p>Do not lose this text</p>' : ''}<img src="${imagePath ?? '../images/z.jpg'}"/></body></html>',
  );
  if (sequence) {
    add(
      'OPS/pages/two.xhtml',
      '<html><body><p><img src="../images/z.jpg"/></p><p><img src="../images/a.jpg"/></p></body></html>',
    );
  }
  files['OPS/images/a.jpg'] = [10, 11];
  files['OPS/images/z.jpg'] = [20, 21];
  files['OPS/images/cover.jpg'] = [99, 98];
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encode(archive);
}
