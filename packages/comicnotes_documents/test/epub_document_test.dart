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
          'OPS/book.opf',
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

  test(
    'OPF and nested navigation round-trip without flattening anchors',
    () async {
      final files = _files(withNav: true);
      files['OPS/pages/two.xhtml'] = utf8.encode(
        '<html><body><div id="扉页"><img src="../images/z.jpg"/></div></body></html>',
      );
      files['OPS/nav.ncx'] = utf8.encode(
        utf8
            .decode(files['OPS/nav.ncx']!)
            .replaceFirst(
              '<navMap>',
              '<head><meta name="dtb:depth" content="1"/></head><navMap>',
            ),
      );
      final source = await _openFiles(temp, files, 'nested-source');
      addTearDown(source.close);
      const chapters = [
        ComicChapter(
          title: 'Preface',
          pageIndex: 0,
          id: 'b',
          parentId: 'a',
          fragment: '扉页',
        ),
        ComicChapter(title: 'Part 1', pageIndex: 0, id: 'a'),
        ComicChapter(title: 'Subsection', pageIndex: 1, id: 'c', parentId: 'b'),
        ComicChapter(title: 'Afterword', pageIndex: 1),
      ];
      const fields = {
        'title': 'Book <One> & Two',
        'seriesTitle': 'Series',
        'number': '2',
        'language': 'ja',
        'publisher': 'Press',
        'isbn': '978-4-04-912345-6',
        'writer': 'Alice、Bob',
        'translator': 'T',
        'penciller': 'Illustrator',
        'releaseDate': '2024-02-29',
        'summary': 'new & old',
      };
      final plan = await source.planNavigation(chapters, metadata: fields);
      expect(plan.anchors.first.fragment, '扉页');
      expect(plan.anchors[1].fragment, isNull);
      expect(
        plan.updates.keys,
        unorderedEquals(['OPS/book.opf', 'OPS/nav.xhtml', 'OPS/nav.ncx']),
      );
      final ncx = utf8.decode(plan.updates['OPS/nav.ncx']!);
      expect(ncx, contains('name="dtb:depth" content="3"'));
      final opf = utf8.decode(plan.updates['OPS/book.opf']!);
      expect(opf, contains('dcterms:modified'));
      expect(opf, contains('refines="#anthology">4'));
      expect(opf, contains('urn:isbn:9784049123456'));
      final result = await _openFiles(
        temp,
        {...files, ...plan.updates},
        'nested-result',
        fingerprint: source.fingerprint,
      );
      addTearDown(result.close);
      expect(
        result.hasMatchingNativeNavigation(
          chapters,
          metadata: fields,
          anchors: plan.anchors,
        ),
        isTrue,
      );
      final native = result.nativeChapters;
      expect(native.map((e) => e.title), [
        'Part 1',
        'Preface',
        'Subsection',
        'Afterword',
      ]);
      expect(native[1].parentId, native[0].id);
      expect(native[2].parentId, native[1].id);
      expect(native[3].parentId, isNull);
      expect(native[1].fragment, '扉页');
      expect(result.embeddedComicInfo?.translator, 'T');
      expect(result.embeddedComicInfo?.writer, 'Alice、Bob');
      expect(result.embeddedComicInfo?.summary, 'new & old');
      expect(
        result.hasMatchingNativeNavigation(
          chapters,
          metadata: {'publisher': 'Changed'},
        ),
        isFalse,
      );
      expect(
        result.hasMatchingNativeNavigation(
          chapters,
          anchors: plan.anchors.reversed.toList(),
        ),
        isFalse,
      );
      expect(
        result.hasMatchingNativeNavigation([
          for (final c in native)
            ComicChapter(title: c.title, pageIndex: c.pageIndex),
        ]),
        isFalse,
      );
      final badNcx = await _openFiles(temp, {
        ...files,
        ...plan.updates,
        'OPS/nav.ncx': utf8.encode(ncx.replaceFirst('Afterword', 'Wrong')),
      }, 'tampered-ncx');
      addTearDown(badNcx.close);
      expect(badNcx.hasMatchingNativeNavigation(chapters), isFalse);
    },
  );

  test('OPF-only edits preserve navigation and reject unsafe values', () async {
    final files = _files(withNav: true);
    final source = await _openFiles(temp, files, 'opf-only');
    addTearDown(source.close);
    const fields = <String, String?>{
      'publisher': null,
      'translator': null,
      'title': 'New',
      'number': null,
      'seriesTitle': null,
    };
    final plan = await source.planNavigation(null, metadata: fields);
    expect(plan.anchors, isEmpty);
    expect(plan.updates.keys, ['OPS/book.opf']);
    final result = await _openFiles(temp, {
      ...files,
      ...plan.updates,
    }, 'edited');
    addTearDown(result.close);
    expect(result.hasMatchingNativeNavigation(null, metadata: fields), isTrue);
    expect(result.nativeChapters.single.title, 'Old title');
    expect(result.embeddedComicInfo?.writer, '漫画家');
    final opf = utf8.decode(plan.updates['OPS/book.opf']!);
    expect(opf, isNot(contains('#translator')));
    expect(opf, contains('#anthology'));
    for (final invalid in <Map<String, String?>>[
      {'language': null},
      {'title': ''},
      {'unknown': 'x'},
      {'releaseDate': '2025-02-29'},
      {'summary': 'bad\u0000value'},
    ]) {
      await expectLater(
        source.planNavigation(null, metadata: invalid),
        throwsA(isA<ComicDocumentException>()),
      );
    }
    for (final bad in const [
      [ComicChapter(title: 'bad', pageIndex: 0, fragment: 'absent')],
      [ComicChapter(title: 'bad', pageIndex: 0, parentId: 'absent')],
      [ComicChapter(title: 'bad', pageIndex: 0, id: 'self', parentId: 'self')],
      [
        ComicChapter(title: 'a', pageIndex: 0, id: 'd'),
        ComicChapter(title: 'b', pageIndex: 1, id: 'd'),
      ],
    ]) {
      await expectLater(
        source.planNavigation(bad),
        throwsA(isA<ComicDocumentException>()),
      );
    }
  });

  for (final version in ['2.0', '3.0']) {
    test(
      'OPF $version metadata-only export retains version, UID, aliases and credits',
      () async {
        const opf = 'OPS/book.opf';
        final files = _files(version: version, withNav: true);
        final original = utf8.decode(files[opf]!);
        files[opf] = utf8.encode(
          original.replaceFirst(
            RegExp('<metadata>.*?</metadata>', dotAll: true),
            '''
        <metadata>
          <dc:identifier id="uid">urn:uuid:stable</dc:identifier>
          <dc:title>Old</dc:title><dc:title>Alternative title</dc:title>
          <dc:creator>Author 1</dc:creator><dc:creator>Author 2</dc:creator>
          <dc:contributor xmlns:opf="http://www.idpf.org/2007/opf" opf:role="trl">Translation</dc:contributor>
          <dc:language>en</dc:language>
        </metadata>''',
          ),
        );
        final source = await _openFiles(temp, files, 'multiple-authors');
        addTearDown(source.close);
        expect(source.embeddedComicInfo?.writer, 'Author 1、Author 2');
        const fields = {
          'title': 'Changed',
          'writer': 'A、B、C',
          'publisher': 'New publisher',
          'isbn': '9784049123456',
        };
        final plan = await source.planNavigation(null, metadata: fields);
        expect(plan.updates.keys, [opf]);
        final xml = utf8.decode(plan.updates[opf]!);
        expect(xml, contains('version="$version"'));
        expect(xml, contains('id="uid">urn:uuid:stable'));
        expect(xml, contains('Alternative title'));
        expect(xml.contains('dcterms:modified'), version == '3.0');
        final result = await _openFiles(
          temp,
          {...files, ...plan.updates},
          'multiple-authors-output',
          fingerprint: source.fingerprint,
        );
        addTearDown(result.close);
        expect(
          result.hasMatchingNativeNavigation(null, metadata: fields),
          isTrue,
        );
        expect(result.embeddedComicInfo?.translator, 'Translation');
        expect(result.nativeChapters.single.title, 'Old title');
        expect(await result.readPage(1), await source.readPage(1));
      },
    );

    test(
      'OPF $version with no bibliographic fields adds new credits in the same version',
      () async {
        const opf = 'OPS/book.opf';
        final files = _files(version: version);
        files[opf] = utf8.encode(
          utf8
              .decode(files[opf]!)
              .replaceFirst(
                RegExp('<metadata>.*?</metadata>', dotAll: true),
                '<metadata><dc:identifier id="uid">urn:uuid:id</dc:identifier></metadata>',
              )
              .replaceFirst(' xmlns:dc="http://purl.org/dc/elements/1.1/"', '')
              .replaceFirst(
                '<dc:identifier',
                '<dc:identifier xmlns:dc="http://purl.org/dc/elements/1.1/"',
              ),
        );
        final source = await _openFiles(temp, files, 'missing-fields');
        addTearDown(source.close);
        expect(source.embeddedComicInfo, isNull);
        const fields = {
          'writer': 'A、B',
          'translator': 'Translator',
          'title': 'Title',
          'language': 'ja',
        };
        final plan = await source.planNavigation(null, metadata: fields);
        final xml = utf8.decode(plan.updates[opf]!);
        expect(xml, contains('version="$version"'));
        expect(xml, contains('urn:uuid:id'));
        final result = await _openFiles(
          temp,
          {...files, ...plan.updates},
          'new-fields',
          fingerprint: source.fingerprint,
        );
        addTearDown(result.close);
        expect(
          result.hasMatchingNativeNavigation(null, metadata: fields),
          isTrue,
        );
        expect(result.nativeChapters, isEmpty);
      },
    );
  }

  test('EPUB 2 nested NCX and legacy metadata keep package identifier', () async {
    final files = _files(version: '2.0');
    files['OPS/book.opf'] = utf8.encode(
      utf8
          .decode(files['OPS/book.opf']!)
          .replaceFirst(
            RegExp('<metadata>.*?</metadata>', dotAll: true),
            '<metadata><dc:identifier id="uid">urn:isbn:9784049123456</dc:identifier>'
            '<dc:title>Old</dc:title><dc:language>ja</dc:language></metadata>',
          ),
    );
    final source = await _openFiles(temp, files, 'legacy');
    addTearDown(source.close);
    for (final isbn in [null, '9784049123457']) {
      await expectLater(
        source.planNavigation(null, metadata: {'isbn': isbn}),
        throwsA(isA<ComicDocumentException>()),
      );
    }
    const fields = {
      'seriesTitle': 'Series 2',
      'number': '3',
      'translator': 'Other',
      'writer': 'A',
    };
    const chapters = [
      ComicChapter(title: 'Part', pageIndex: 0, id: 'a'),
      ComicChapter(title: 'Chapter', pageIndex: 1, parentId: 'a'),
    ];
    final plan = await source.planNavigation(chapters, metadata: fields);
    expect(
      utf8.decode(plan.updates['OPS/manjian-toc.ncx']!),
      contains('name="dtb:depth" content="2"'),
    );
    expect(
      utf8.decode(plan.updates['OPS/book.opf']!),
      contains('calibre:series_index'),
    );
    final result = await _openFiles(temp, {
      ...files,
      ...plan.updates,
    }, 'legacy-result');
    addTearDown(result.close);
    expect(
      result.hasMatchingNativeNavigation(
        chapters,
        metadata: fields,
        anchors: plan.anchors,
      ),
      isTrue,
    );
    expect(result.embeddedComicInfo?.gtin, '9784049123456');
  });

  test(
    'MangaTag spine coordinates distinguish multiple images without changing native TOC',
    () async {
      final files = _files(sequence: true, withNav: true);
      const resource = 'OPS/pages/two.xhtml';
      files[resource] = utf8.encode(
        '<html><body><p id="front"><img src="../images/z.jpg"/></p>'
        '<p><img id="second" src="../images/a.jpg"/></p></body></html>',
      );
      final source = await _openFiles(temp, files, 'multiple-images');
      addTearDown(source.close);
      expect(source.pages.map((p) => p.epubSpineIndex), [0, 0, 1]);
      expect(source.pages.map((p) => p.epubImageIndex), [0, 1, null]);
      expect(source.pageAt(1).epubFragments, {'second'});
      expect(source.pageAt(1).epubSpineResource, resource);
      expect(source.pageAt(1).chapterResource, '$resource#image-1');

      ComicChapter read(int index, String path, String? fragment) {
        final sha = 'a' * 64;
        final json = jsonEncode({
          'version': 1,
          'format': 'epub',
          'sha256': sha,
          'chapters': [
            {
              'title': 'Reviewed',
              'start': {'index': index, 'resource': path, 'fragment': fragment},
            },
          ],
        });
        return parseMangaTagSidecar(
          json,
          source,
          format: 'epub',
          fileSha256: sha,
        )!.chapters.single;
      }

      expect(read(0, resource, null).pageIndex, 0);
      expect(read(0, resource, 'second').pageIndex, 1);
      expect(read(1, resource, 'second').pageIndex, 1);
      expect(read(1, resource, null).pageIndex, 1);
      expect(read(1, '$resource#image-1', null).pageIndex, 1);
      expect(read(1, 'OPS/pages/one.xhtml', null).pageIndex, 2);
      expect(read(2, 'OPS/pages/one.xhtml', null).pageIndex, 2);
      expect(read(0, resource, 'missing').title, 'Old title');
      expect(read(1, resource, 'front').title, 'Old title');
      expect(read(1, '$resource#image-1', 'front').title, 'Old title');
      expect(source.nativeChapters.single.title, 'Old title');

      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst(
              '<itemref idref="two"/>',
              '<itemref idref="cover" linear="no"/><itemref idref="two"/>',
            ),
      );
      final nonLinear = await _openFiles(temp, files, 'non-linear');
      addTearDown(nonLinear.close);
      expect(nonLinear.pages.map((p) => p.epubSpineIndex), [1, 1, 2]);
      expect(nonLinear.pageCount, source.pageCount);
    },
  );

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
    final plan = await reopened.planNavigation(reopened.nativeChapters);
    expect(plan.anchors.map((e) => e.fragment), ['ch1', 'ch2']);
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
