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
      expect(document.embeddedComicInfo?.writer, '漫画家');
      expect(document.embeddedComicInfo?.publisher, '出版社');
      expect(document.embeddedComicInfo?.languageIso, 'zh-Hant-TW');
      expect(document.embeddedComicInfo?.series, '検証シリーズ');
      expect(document.embeddedComicInfo?.number, '01');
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

  test(
    'EPUB keeps its main title and supports edited bibliographic fields',
    () async {
      final files = _files();
      const opf = 'OPS/book.opf';
      files[opf] = utf8.encode(
        utf8
            .decode(files[opf]!)
            .replaceFirst('refines="#series">01', 'refines="#series">3.0')
            .replaceFirst('</metadata>', '''
      <dc:title>别名</dc:title>
      <dc:title id="work">作品名 3</dc:title>
      <meta property="title-type" refines="#work">main</meta>
      <meta name="calibre:series" content="次要系列"/>
      </metadata>'''),
      );
      final document = await _openFiles(temp, files, 'metadata');
      addTearDown(document.close);
      final info = document.embeddedComicInfo!;
      expect(info.title, '作品名 3');
      expect(info.series, '検証シリーズ');
      expect(info.number, '3');

      final edited = parseMangaTagSidecar(
        jsonEncode({
          'version': 1,
          'format': 'epub',
          'metadata': {'title': '人工卷名', 'series': '人工系列', 'volume': '4'},
        }),
        document,
        format: 'epub',
      )!;
      expect(edited.title, '人工卷名');
      expect(edited.series, '人工系列');
      expect(edited.number, '4');
    },
  );

  test(
    'EPUB 3 updates XHTML and NCX and links to a later image block',
    () async {
      final files = _files(sequence: true, withNav: true);
      final source = await _openFiles(temp, files, 'before');
      addTearDown(source.close);
      expect(source.nativeChapters.map((c) => c.pageIndex), [0]);
      const chapters = [
        ComicChapter(title: 'Start & cover', pageIndex: 0),
        ComicChapter(title: '第二张图', pageIndex: 1),
        ComicChapter(title: '同页附录', pageIndex: 1),
        ComicChapter(title: 'Last', pageIndex: 2),
      ];
      final plan = await source.planNavigation(chapters);
      expect(
        plan.updates.keys,
        unorderedEquals([
          'OPS/pages/two.xhtml',
          'OPS/nav.xhtml',
          'OPS/nav.ncx',
        ]),
      );
      expect(plan.anchors[1], (
        resource: 'OPS/pages/two.xhtml',
        fragment: 'manjian-page-2',
      ));
      expect(plan.anchors[2], plan.anchors[1]);
      final nav = utf8.decode(plan.updates['OPS/nav.xhtml']!);
      expect(nav, contains('pages/two.xhtml#manjian-page-2'));
      expect(nav, contains('epub:type="landmarks"'));
      final edited = await _openFiles(
        temp,
        {...files, ...plan.updates},
        'after',
        fingerprint: source.fingerprint,
      );
      addTearDown(edited.close);
      expect(edited.hasMatchingNativeNavigation(chapters), isTrue);
      expect(await edited.readPage(1), [10, 11]);
    },
  );

  test('EPUB 2 can add its NCX without changing the spine', () async {
    final files = _files(version: '2.0');
    final source = await _openFiles(temp, files, 'before');
    addTearDown(source.close);
    const chapters = [ComicChapter(title: 'First chapter', pageIndex: 1)];
    final plan = await source.planNavigation(chapters);
    expect(
      plan.updates.keys,
      unorderedEquals(['OPS/book.opf', 'OPS/manjian-toc.ncx']),
    );
    expect(
      utf8.decode(plan.updates['OPS/book.opf']!),
      contains('toc="manjian-ncx"'),
    );
    expect(
      utf8.decode(plan.updates['OPS/manjian-toc.ncx']!),
      contains('src="pages/one.xhtml"'),
    );
    final edited = await _openFiles(
      temp,
      {...files, ...plan.updates},
      'after',
      fingerprint: source.fingerprint,
    );
    addTearDown(edited.close);
    expect(edited.hasMatchingNativeNavigation(chapters), isTrue);
  });

  test('fast reopen preserves TOC chapters using fragment anchors', () async {
    final directory = await Directory.systemTemp.createTemp('comicnotes_epub');
    addTearDown(() => directory.delete(recursive: true));
    final files = _files(withNav: true);
    files['OPS/pages/two.xhtml'] = utf8.encode(
      '<html><body><div id="ch1"><img src="../images/z.jpg"/></div></body></html>',
    );
    files['OPS/pages/one.xhtml'] = utf8.encode(
      '<html><body><div id="ch2"><img src="../images/a.jpg"/></div></body></html>',
    );
    files['OPS/nav.xhtml'] = utf8.encode(
      '''<html xmlns="http://www.w3.org/1999/xhtml"
      xmlns:epub="http://www.idpf.org/2007/ops"><head><title>TOC</title></head><body>
      <nav epub:type="toc"><ol>
        <li><a href="pages/two.xhtml#ch1">Chapter 1</a></li>
        <li><a href="pages/one.xhtml#ch2">Chapter 2</a></li>
      </ol></nav></body></html>''',
    );
    final file = await File(
      '${directory.path}/fragment-toc.epub',
    ).writeAsBytes(_zip(files));

    final initial = await EpubComicDocument.openSource(
      await LocalFileDataSource.open(file.path),
      id: const DocumentId('epub-frag'),
    );
    addTearDown(initial.close);
    expect(
      initial.embeddedComicInfo?.chapters.map((c) => (c.title, c.pageIndex)),
      [('Chapter 1', 0), ('Chapter 2', 1)],
    );

    final reopened = await EpubComicDocument.openSource(
      await LocalFileDataSource.open(file.path),
      id: const DocumentId('epub-frag'),
      expectedFingerprint: initial.fingerprint,
      pageMap: initial.documentPages,
    );
    addTearDown(reopened.close);
    expect(
      reopened.embeddedComicInfo?.chapters.map((c) => (c.title, c.pageIndex)),
      [('Chapter 1', 0), ('Chapter 2', 1)],
    );
  });
}

Future<EpubComicDocument> _openFiles(
  Directory directory,
  Map<String, List<int>> files,
  String name, {
  String? fingerprint,
}) async {
  final file = await File(
    '${directory.path}/$name.epub',
  ).writeAsBytes(_zip(files));
  return EpubComicDocument.openSource(
    await LocalFileDataSource.open(file.path),
    id: const DocumentId('epub'),
    expectedFingerprint: fingerprint,
  );
}

List<int> _book({
  bool text = false,
  String? imagePath,
  bool sequence = false,
}) => _zip(_files(text: text, imagePath: imagePath, sequence: sequence));

Map<String, List<int>> _files({
  bool text = false,
  String? imagePath,
  bool sequence = false,
  String version = '3.0',
  bool withNav = false,
}) {
  final files = <String, List<int>>{};
  void add(String path, String value) => files[path] = utf8.encode(value);
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
  );
  add(
    'OPS/book.opf',
    '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="$version" unique-identifier="uid">
  <metadata><identifier id="uid">fixture</identifier><meta property="rendition:layout">pre-paginated</meta>
  <dc:creator id="translator">译者</dc:creator><meta refines="#translator" property="role">trl</meta>
  <dc:creator id="author">漫画家</dc:creator><meta refines="#author" property="role">aut</meta>
  <dc:publisher>出版社</dc:publisher><dc:language>zh-Hant-TW</dc:language>
  <meta property="group-position" refines="#series">01</meta>
  <meta property="belongs-to-collection" id="anthology">选集</meta>
  <meta property="collection-type" refines="#anthology">set</meta>
  <meta property="group-position" refines="#anthology">4</meta>
  <meta property="belongs-to-collection" id="series">検証シリーズ</meta>
  <meta property="collection-type" refines="#series">series</meta>
  </metadata>
  <manifest>
  <item id="one" href="pages/one.xhtml" media-type="application/xhtml+xml"/>
  <item id="two" href="pages/two.xhtml" media-type="application/xhtml+xml"/>
  <item id="img1" href="images/a.jpg" media-type="image/jpeg"/>
  <item id="img2" href="images/z.jpg" media-type="image/jpeg"/>
  <item id="cover" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
  ${withNav ? '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="ncx" href="nav.ncx" media-type="application/x-dtbncx+xml"/>' : ''}
  </manifest><spine page-progression-direction="rtl" ${withNav ? 'toc="ncx"' : ''}><itemref idref="two"/><itemref idref="one"/></spine></package>''',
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
  if (withNav) {
    add('OPS/nav.xhtml', '''<html xmlns="http://www.w3.org/1999/xhtml"
      xmlns:epub="http://www.idpf.org/2007/ops"><head><title>TOC</title></head><body>
      <nav epub:type="toc"><h1>Contents</h1><ol><li><a href="pages/two.xhtml">Old title</a></li></ol></nav>
      <nav epub:type="landmarks"><ol><li><a href="pages/two.xhtml">Start</a></li></ol></nav>
      </body></html>''');
    add(
      'OPS/nav.ncx',
      '''<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
      <navPoint id="old" playOrder="1"><navLabel><text>Old title</text></navLabel>
      <content src="pages/two.xhtml"/></navPoint></navMap></ncx>''',
    );
  }
  return files;
}

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encode(archive);
}
