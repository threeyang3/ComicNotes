import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  Future<ComicDocument> open(
    Map<String, List<int>> files, {
    String? fingerprint,
    List<DocumentPage> pages = const [],
  }) async {
    final document = await EpubDocument.openSource(
      MemoryEpubSource(zipEpub(files)),
      id: const DocumentId('text-book'),
      expectedFingerprint: fingerprint,
      pageMap: pages,
    );
    addTearDown(document.close);
    return document;
  }

  test(
    'text EPUB keeps EPUB spine indices, navigation, metadata and stable IDs',
    () async {
      final files = textEpubFiles();
      final document = await open(files);
      final publication = document.epubPublication!;
      expect(document, isA<EpubTextDocument>());
      expect(publication.title, '文字与插图');
      expect(publication.language, 'zh-CN');
      expect(publication.firstReadingPath, 'OPS/cover.xhtml');
      expect(publication.spine.map((item) => item.path), [
        'OPS/notes.xhtml',
        'OPS/cover.xhtml',
        'OPS/text.xhtml',
        'OPS/later.xhtml',
      ]);
      expect(publication.spine.first.linear, isFalse);
      expect(publication.navigation.map((item) => item.spineIndex), [2, 3]);
      expect(publication.navigation.last.depth, 1);
      expect(publication.navigation.first.href, 'OPS/text.xhtml#start');
      expect(document.embeddedComicInfo?.writer, '作者');
      expect(document.embeddedComicInfo?.chapters.first.pageIndex, 2);
      expect(document.documentPages.length, publication.spine.length);
      final reopened = await open(
        files,
        fingerprint: document.fingerprint,
        pages: document.documentPages,
      );
      expect(
        reopened.documentPages.map((page) => page.id),
        document.documentPages.map((page) => page.id),
      );
      await expectLater(
        document.readPage(2),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );

  test('text OPF edits leave all text and fragment links intact', () async {
    final files = textEpubFiles();
    final source = await open(files) as EpubTextDocument;
    final chapters = source.embeddedComicInfo.chapters;
    expect(chapters.first.fragment, 'start');
    expect(chapters.last.parentId, chapters.first.id);
    const fields = {
      'title': '书名',
      'writer': '作者 A、作者 B',
      'penciller': '画家',
      'translator': '翻译',
      'summary': '正文介绍',
      'publisher': '出版者',
      'language': 'zh-Hans',
      'releaseDate': '2020-01-01',
      'isbn': '9784049123456',
      'seriesTitle': '书系名',
      'number': '2',
    };
    final plan = await source.planMetadata(fields);
    expect(plan.updates.keys, ['OPS/book.opf']);
    final result = await open({...files, ...plan.updates}) as EpubTextDocument;
    expect(source.matchesMetadataCopy(result, fields), isTrue);
    expect(source.fingerprint, isNot(result.fingerprint));
    expect(
      result.epubPublication.navigation.first.href,
      'OPS/text.xhtml#start',
    );
    expect(result.embeddedComicInfo.penciller, '画家');
    final changed =
        await open({
              ...files,
              ...plan.updates,
              'OPS/later.xhtml': utf8.encode(
                '<html><body>changed</body></html>',
              ),
            })
            as EpubTextDocument;
    expect(source.matchesMetadataCopy(changed, fields), isFalse);
  });

  test(
    'text EPUB 3 updates nested TOC and NCX with existing same-section anchors',
    () async {
      final files = textEpubFiles();
      const opf = 'OPS/book.opf';
      const text = 'OPS/text.xhtml';
      const ncx = 'OPS/book.ncx';
      files[opf] = utf8.encode(
        utf8
            .decode(files[opf]!)
            .replaceFirst(
              '</manifest>',
              '<item id="ncx" href="book.ncx" media-type="application/x-dtbncx+xml"/></manifest>',
            )
            .replaceFirst('<spine>', '<spine toc="ncx">'),
      );
      files[ncx] = utf8.encode(
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><head/>'
        '<navMap><navPoint id="old" playOrder="1"><navLabel><text>Chapter</text>'
        '</navLabel><content src="text.xhtml"/></navPoint></navMap></ncx>',
      );
      files[text] = utf8.encode(
        utf8
            .decode(files[text]!)
            .replaceFirst('</body>', '<p id="後半">More</p></body>'),
      );
      final source = await open(files) as EpubTextDocument;
      const chapters = [
        ComicChapter(title: 'Notes', pageIndex: 0, id: 'notes'),
        ComicChapter(
          title: 'Introduction',
          pageIndex: 2,
          id: 'intro',
          fragment: 'start',
        ),
        ComicChapter(
          title: 'Part B',
          pageIndex: 2,
          parentId: 'intro',
          fragment: '後半',
        ),
        ComicChapter(title: 'End', pageIndex: 3),
      ];
      const fields = {'publisher': 'Book press', 'title': 'A title'};
      final plan = await source.planNavigation(chapters, metadata: fields);
      expect(plan.updates.keys, unorderedEquals([opf, 'OPS/nav.xhtml', ncx]));
      expect(plan.anchors[2], (resource: text, fragment: '後半'));
      final xml = XmlDocument.parse(utf8.decode(plan.updates[ncx]!));
      expect(
        xml.findAllElements('navPoint').map((e) => e.getAttribute('playOrder')),
        ['1', '2', '3', '4'],
      );
      final result =
          await open({...files, ...plan.updates}) as EpubTextDocument;
      expect(
        await source.matchesNavigationCopy(
          result,
          chapters,
          metadata: fields,
          anchors: plan.anchors,
        ),
        isTrue,
      );
      expect(result.epubPublication.navigation.map((item) => item.spineIndex), [
        0,
        2,
        2,
        3,
      ]);
      expect(result.epubPublication.navigation[2].depth, 1);
      expect(result.embeddedComicInfo.chapters[2].fragment, '後半');
      expect(result.epubPublication.spine.first.linear, isFalse);
      expect(
        await source.matchesNavigationCopy(
          result,
          chapters,
          metadata: fields,
          anchors: plan.anchors.reversed.toList(),
        ),
        isFalse,
      );
      for (final entry in {
        text: utf8.encode('<html><body>Corrupted</body></html>'),
        'OPS/picture.jpg': [3, 2, 1],
        ncx: utf8.encode(
          utf8
              .decode(plan.updates[ncx]!)
              .replaceFirst('Introduction', 'Incorrect'),
        ),
        'OPS/nav.xhtml': files['OPS/nav.xhtml']!,
        opf: utf8.encode(
          utf8
              .decode(plan.updates[opf]!)
              .replaceFirst('linear="no"', 'linear="yes"'),
        ),
      }.entries) {
        final changed =
            await open({...files, ...plan.updates, entry.key: entry.value})
                as EpubTextDocument;
        expect(
          await source.matchesNavigationCopy(
            changed,
            chapters,
            metadata: fields,
          ),
          isFalse,
          reason: entry.key,
        );
      }
    },
  );

  test(
    'text EPUB 2 exports only NCX while preserving notes and fonts',
    () async {
      final files = legacyNovelFiles();
      final source = await open(files) as EpubTextDocument;
      const chapters = [
        ComicChapter(title: 'Book', pageIndex: 0, id: 'book'),
        ComicChapter(title: '正文', pageIndex: 2, parentId: 'book'),
      ];
      final plan = await source.planNavigation(chapters);
      expect(plan.updates.keys, ['OEBPS/toc.ncx']);
      final result =
          await open({...files, ...plan.updates}) as EpubTextDocument;
      expect(await source.matchesNavigationCopy(result, chapters), isTrue);
      expect(result.epubPublication.navigation.last.depth, 1);
      await expectLater(
        source.planNavigation(const [
          ComicChapter(title: 'Ambiguous', pageIndex: 2, fragment: 'note1'),
        ]),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );

  test(
    'text EPUB 3 creates missing navigation and rejects ambiguous targets',
    () async {
      final files = textEpubFiles();
      const opf = 'OPS/book.opf';
      final base = utf8.decode(files[opf]!);
      files[opf] = utf8.encode(
        base.replaceFirst(RegExp('<item id="nav"[^>]*/>'), ''),
      );
      files.remove('OPS/nav.xhtml');
      final source = await open(files) as EpubTextDocument;
      const chapters = [
        ComicChapter(title: 'New', pageIndex: 2, fragment: 'start'),
      ];
      final plan = await source.planNavigation(chapters);
      expect(
        plan.updates.keys,
        unorderedEquals([opf, 'OPS/manjian-nav.xhtml']),
      );
      final result =
          await open({...files, ...plan.updates}) as EpubTextDocument;
      expect(await source.matchesNavigationCopy(result, chapters), isTrue);
      await expectLater(
        source.planNavigation(const [
          ComicChapter(title: 'Missing', pageIndex: 3, fragment: 'start'),
        ]),
        throwsA(isA<ComicDocumentException>()),
      );
      final unsafe = textEpubFiles();
      unsafe[opf] = utf8.encode(
        base.replaceFirst('</spine>', '<itemref idref="nav"/></spine>'),
      );
      final outlineInBody = await open(unsafe) as EpubTextDocument;
      await expectLater(
        outlineInBody.planNavigation(chapters),
        throwsA(isA<ComicDocumentException>()),
      );
      const fields = {'title': 'OPF only'};
      final metadata = await outlineInBody.planNavigation(
        null,
        metadata: fields,
      );
      final copy =
          await open({...unsafe, ...metadata.updates}) as EpubTextDocument;
      expect(metadata.updates.keys, [opf]);
      expect(
        await outlineInBody.matchesNavigationCopy(copy, null, metadata: fields),
        isTrue,
      );
    },
  );

  test(
    'automatic image route preserves the old comic fingerprint and pages',
    () async {
      final files = imageEpubFiles();
      final previous = await EpubComicDocument.openSource(
        MemoryEpubSource(zipEpub(files)),
        id: const DocumentId('text-book'),
      );
      addTearDown(previous.close);
      final routed = await open(files);
      expect(routed, isA<EpubComicDocument>());
      expect(routed.epubPublication, isNull);
      expect(routed.fingerprint, previous.fingerprint);
      expect(
        routed.documentPages.map((page) => page.id),
        previous.documentPages.map((page) => page.id),
      );
      expect(await routed.readPage(0), [1, 2, 3]);
    },
  );

  test(
    'text EPUB uses its main title and legacy Calibre series fields',
    () async {
      final files = textEpubFiles();
      const opf = 'OPS/book.opf';
      final bibliographicFields = utf8.decode(files[opf]!).replaceFirst(
        '</metadata>',
        '''
      <dc:title id="main">主书名</dc:title>
      <meta property="title-type" refines="#main">main</meta>
      <meta name="calibre:series" content="系列名"/>
      <meta name="calibre:series_index" content="4.0"/>
      </metadata>''',
      );
      files[opf] = utf8.encode(bibliographicFields);
      final document = await open(files);
      expect(document.epubPublication?.title, '主书名');
      expect(document.embeddedComicInfo?.title, '主书名');
      expect(document.embeddedComicInfo?.series, '系列名');
      expect(document.embeddedComicInfo?.number, '4');

      files[opf] = utf8.encode(
        bibliographicFields.replaceFirst('</metadata>', '''
      <meta property="belongs-to-collection" id="a">系列 A</meta>
      <meta property="collection-type" refines="#a">series</meta>
      <meta property="belongs-to-collection" id="b">系列 B</meta>
      <meta property="collection-type" refines="#b">series</meta>
      </metadata>'''),
      );
      final ambiguous = await open(files);
      expect(ambiguous.embeddedComicInfo?.series, isNull);
      expect(ambiguous.embeddedComicInfo?.number, isNull);
    },
  );

  test(
    'an image-only linear spine does not discard its text appendix',
    () async {
      final files = imageEpubFiles();
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst('pre-paginated', 'reflowable')
            .replaceFirst(
              '</spine>',
              '<itemref idref="notes" linear="no"/></spine>',
            ),
      );
      final document = await open(files);
      expect(document, isA<EpubTextDocument>());
      expect(document.epubPublication!.spine.last.path, 'OPS/notes.xhtml');
      expect(document.epubPublication!.spine.last.linear, isFalse);
      expect(
        utf8.decode((await document.readEpubResource('OPS/notes.xhtml')).bytes),
        contains('注释内容'),
      );
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst('reflowable', 'pre-paginated'),
      );
      await expectLater(
        open(files),
        throwsA(
          isA<ComicDocumentException>().having(
            (error) => error.message,
            'message',
            contains('固定版式'),
          ),
        ),
      );
    },
  );

  test(
    'legacy imported image EPUB still uses its established parser',
    () async {
      final files = imageEpubFiles();
      files['OPS/book.opf'] = utf8.encode(
        utf8.decode(files['OPS/book.opf']!).replaceAll('version="3.0"', ''),
      );
      final previous = await EpubComicDocument.openSource(
        MemoryEpubSource(zipEpub(files)),
        id: const DocumentId('text-book'),
      );
      addTearDown(previous.close);
      final routed = await open(
        files,
        fingerprint: previous.fingerprint,
        pages: previous.documentPages,
      );
      expect(routed.fingerprint, previous.fingerprint);
    },
  );

  test(
    'opening text only reads package, optional navigation and leading sections',
    () async {
      final files = textEpubFiles();
      final reordered = <String, List<int>>{
        for (final name in [
          'mimetype',
          'META-INF/container.xml',
          'OPS/book.opf',
          'OPS/nav.xhtml',
          'OPS/cover.xhtml',
          'OPS/text.xhtml',
        ])
          name: files[name]!,
        'padding-before.bin': List.filled(128 * 1024, 1),
        'OPS/later.xhtml': utf8.encode('<html>Not parsed during open'),
        'padding-after.bin': List.filled(128 * 1024, 2),
        'OPS/notes.xhtml': files['OPS/notes.xhtml']!,
        'OPS/picture.jpg': files['OPS/picture.jpg']!,
      };
      final bytes = zipEpub(reordered);
      final source = MemoryEpubSource(bytes);
      final document = await EpubDocument.openSource(
        source,
        id: const DocumentId('lazy'),
      );
      addTearDown(document.close);
      final laterOffset = localPayloadOffset(bytes, 'OPS/later.xhtml');
      expect(
        source.ranges.any(
          (range) =>
              range.$1 <= laterOffset && range.$1 + range.$2 > laterOffset,
        ),
        isFalse,
      );
      expect(source.bytesRead, lessThan(bytes.length ~/ 2));
      await expectLater(
        document.readEpubResource('OPS/later.xhtml'),
        throwsA(anything),
      );
    },
  );

  test(
    'explicit fixed-layout prose is rejected and closes the source once',
    () async {
      final files = textEpubFiles(layout: 'pre-paginated');
      final source = MemoryEpubSource(zipEpub(files));
      await expectLater(
        EpubDocument.openSource(source, id: const DocumentId('fixed')),
        throwsA(
          isA<ComicDocumentException>().having(
            (e) => e.message,
            'message',
            contains('固定版式'),
          ),
        ),
      );
      expect(source.closed, isTrue);
      expect(source.closeCount, 1);
    },
  );

  test(
    'per-spine fixed layout cannot be silently treated as reflowable',
    () async {
      final files = textEpubFiles();
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst(
              '<itemref idref="later"/>',
              '<itemref idref="later" properties="rendition:layout-pre-paginated"/>',
            ),
      );
      await expectLater(open(files), throwsA(isA<ComicDocumentException>()));
    },
  );

  test(
    'manifest-only access blocks path aliases and executable resources',
    () async {
      final files = textEpubFiles();
      files['secret.txt'] = utf8.encode('private archive sidecar');
      final document = await open(files);
      for (final path in [
        '../secret.txt',
        '/OPS/text.xhtml',
        'OPS/../secret.txt',
        'OPS//text.xhtml',
        'secret.txt',
        'OPS/text.xhtml?x=1',
        'OPS/text.xhtml#start',
        'OPS\\text.xhtml',
        'OPS/text.xhtml\u0000',
      ]) {
        await expectLater(
          document.readEpubResource(path),
          throwsA(isA<ComicDocumentException>()),
          reason: path,
        );
      }
      expect(
        (await document.readEpubResource('OPS/book.opf')).mediaType,
        'application/oebps-package+xml',
      );
      expect((await document.readEpubResource('OPS/picture.jpg')).bytes, [
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'book scripts, remote URLs and refreshes are removed without losing prose',
    () async {
      final files = textEpubFiles();
      files['OPS/text.xhtml'] = utf8.encode(
        '''<html xmlns="http://www.w3.org/1999/xhtml"><head>
      <base href="https://example.test/"/><meta http-equiv="refresh" content="0;url=https://example.test/"/>
      <script>window.evil = true</script><link rel="stylesheet" href="https://example.test/style.css"/>
      </head><body onload="evil()"><p id="start">保留这段文字</p>
      <img src="picture.jpg" onerror="evil()"/><img src="https://example.test/tracker"/>
      <a href="javascript:evil()">恶意链接</a><iframe srcdoc="bad"/>
      <svg xmlns="http://www.w3.org/2000/svg"><foreignObject><p>active</p></foreignObject></svg>
      </body></html>''',
      );
      final document = await open(files);
      final resource = await document.readEpubResource('OPS/text.xhtml');
      final text = utf8.decode(resource.bytes);
      expect(text, contains('保留这段文字'));
      expect(text, contains('src="picture.jpg"'));
      expect(text, contains('Content-Security-Policy'));
      expect(text, contains("script-src 'none'"));
      for (final forbidden in [
        '<script',
        'onload=',
        'onerror=',
        '<base',
        'https://example.test',
        'javascript:',
        '<iframe',
        'foreignObject',
        'refresh',
      ]) {
        expect(text, isNot(contains(forbidden)), reason: forbidden);
      }
    },
  );

  test(
    'resource names are percent decoded once and Unicode navigation stays valid',
    () async {
      final files = textEpubFiles();
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceAll(
              'href="text.xhtml"',
              'href="%E7%AC%AC%20%E4%B8%80.xhtml"',
            ),
      );
      files['OPS/nav.xhtml'] = utf8.encode(
        utf8
            .decode(files['OPS/nav.xhtml']!)
            .replaceAll('text.xhtml', '%E7%AC%AC%20%E4%B8%80.xhtml'),
      );
      files['OPS/第 一.xhtml'] = files.remove('OPS/text.xhtml')!;
      final document = await open(files);
      expect(document.epubPublication!.spine[2].path, 'OPS/第 一.xhtml');
      expect(
        document.epubPublication!.navigation.first.href,
        'OPS/%E7%AC%AC%20%E4%B8%80.xhtml#start',
      );
      expect(
        utf8.decode((await document.readEpubResource('OPS/第 一.xhtml')).bytes),
        contains('正文'),
      );
      await expectLater(
        document.readEpubResource('OPS/%E7%AC%AC%20%E4%B8%80.xhtml'),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );

  test('EPUB 2 reads nested NCX and standard XHTML entities offline', () async {
    final files = textEpubFiles();
    files['OPS/book.opf'] = utf8.encode(
      utf8
          .decode(files['OPS/book.opf']!)
          .replaceFirst('version="3.0"', 'version="2.0"')
          .replaceFirst(
            'href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"',
            'href="toc.ncx" media-type="application/x-dtbncx+xml"',
          )
          .replaceFirst('<spine>', '<spine toc="nav">'),
    );
    files.remove('OPS/nav.xhtml');
    files['OPS/toc.ncx'] = utf8.encode(
      '''<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
      <navPoint id="one"><navLabel><text>第一章</text></navLabel><content src="text.xhtml#start"/>
      <navPoint id="two"><navLabel><text>下一节</text></navLabel><content src="later.xhtml"/></navPoint>
      </navPoint></navMap></ncx>''',
    );
    files['OPS/text.xhtml'] = utf8.encode(
      '''<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">
      <html xmlns="http://www.w3.org/1999/xhtml"><body><p>文字&nbsp;&mdash;&hellip;</p></body></html>''',
    );
    final document = await open(files);
    expect(document.epubPublication!.navigation.map((item) => item.depth), [
      0,
      1,
    ]);
    final chapter = utf8.decode(
      (await document.readEpubResource('OPS/text.xhtml')).bytes,
    );
    expect(chapter, contains('文字\u00a0—…'));
    expect(chapter, isNot(contains('DOCTYPE')));
    expect(
      (await document.readEpubResource('OPS/toc.ncx')).mediaType,
      'application/x-dtbncx+xml',
    );
  });

  test('EPUB 2 keeps distinct IDs for one stylesheet resource', () async {
    final files = legacyNovelFiles();
    files['OEBPS/content.opf'] = utf8.encode(
      utf8
          .decode(files['OEBPS/content.opf']!)
          .replaceFirst(
            '<item id="css" href="Styles/book.css" media-type="text/css"/>',
            '<item id="main-css" href="css/main.css" media-type="text/css"/>'
                '<item id="css" href="css/main.css" media-type="text/css"/>',
          ),
    );
    files['OEBPS/css/main.css'] = files.remove('OEBPS/Styles/book.css')!;
    files['OEBPS/Text/chapter.xhtml'] = utf8.encode(
      utf8
          .decode(files['OEBPS/Text/chapter.xhtml']!)
          .replaceFirst('../Styles/book.css', '../css/main.css'),
    );

    final document = await open(files);
    expect(document, isA<EpubTextDocument>());
    expect(document.epubPublication!.spine, hasLength(3));
    final package = await document.readEpubResource('OEBPS/content.opf');
    final items = XmlDocument.parse(
      utf8.decode(package.bytes),
    ).findAllElements('item');
    expect(
      items
          .where((item) => item.getAttribute('href') == 'css/main.css')
          .map((item) => item.getAttribute('id')),
      ['main-css', 'css'],
    );
    final stylesheet = await document.readEpubResource('OEBPS/css/main.css');
    expect(stylesheet.mediaType, 'text/css');
    expect(stylesheet.bytes, files['OEBPS/css/main.css']);
    expect(
      utf8.decode(
        (await document.readEpubResource('OEBPS/Text/chapter.xhtml')).bytes,
      ),
      contains('href="../css/main.css"'),
    );
  });

  final invalidManifestItems = {
    'duplicate ID':
        '<item id="css" href="Styles/book.css" media-type="text/css"/>',
    'conflicting MIME':
        '<item id="alias" href="./Styles/book.css" media-type="application/xhtml+xml"/>',
    'conflicting properties':
        '<item id="alias" href="Styles/book.css" media-type="text/css" properties="nav"/>',
    'conflicting fallback':
        '<item id="alias" href="Styles/book.css" media-type="text/css" fallback="chapter"/>',
    'non-stylesheet aliases':
        '<item id="alias" href="Text/chapter.xhtml" media-type="application/xhtml+xml"/>',
    'stylesheet path outside the archive':
        '<item id="alias" href="../../OEBPS/Styles/book.css" media-type="text/css"/>',
  };
  for (final entry in invalidManifestItems.entries) {
    test('rejects manifest item with ${entry.key}', () async {
      final files = legacyNovelFiles();
      files['OEBPS/content.opf'] = utf8.encode(
        utf8
            .decode(files['OEBPS/content.opf']!)
            .replaceFirst('</manifest>', '${entry.value}</manifest>'),
      );
      await expectLater(open(files), throwsA(isA<ComicDocumentException>()));
    });
  }

  test('EPUB manifest limit counts stylesheet aliases', () async {
    final files = legacyNovelFiles();
    final aliases = StringBuffer();
    for (var index = 0; index < 50000; index++) {
      aliases.write(
        '<item id="css$index" href="Styles/book.css" media-type="text/css"/>',
      );
    }
    files['OEBPS/content.opf'] = utf8.encode(
      utf8
          .decode(files['OEBPS/content.opf']!)
          .replaceFirst('</manifest>', '$aliases</manifest>'),
    );
    await expectLater(
      open(files),
      throwsA(
        isA<ComicDocumentException>().having(
          (error) => error.message,
          'message',
          'EPUB 资源目录无效或过大。',
        ),
      ),
    );
  });

  test('custom XML entities are rejected rather than resolved', () async {
    final files = textEpubFiles();
    files['OPS/text.xhtml'] = utf8.encode(
      '''<!DOCTYPE html [<!ENTITY malicious SYSTEM "file:///etc/passwd">]>
      <html><body><p>&malicious;</p></body></html>''',
    );
    final source = MemoryEpubSource(zipEpub(files));
    await expectLater(
      EpubDocument.openSource(source, id: const DocumentId('entities')),
      throwsA(isA<ComicDocumentException>()),
    );
    expect(source.closeCount, 1);
  });

  test(
    'legacy font MIME aliases serve registered types without changing bytes',
    () async {
      const aliases = [
        ('application/x-font-ttf', 'font/ttf'),
        ('application/x-font-truetype', 'font/ttf'),
        ('application/font-ttf', 'font/ttf'),
        ('font/truetype', 'font/ttf'),
        (' Application/X-Font-TTF; charset=binary ', 'font/ttf'),
        ('application/x-font-otf', 'font/otf'),
        ('application/x-font-opentype', 'font/otf'),
        ('application/font-otf', 'font/otf'),
        ('application/vnd.ms-opentype', 'font/otf'),
        ('font/opentype', 'font/otf'),
        ('application/font-woff', 'font/woff'),
        ('application/x-font-woff', 'font/woff'),
        ('application/font-woff2', 'font/woff2'),
        ('application/x-font-woff2', 'font/woff2'),
        ('application/font-sfnt', 'font/ttf'),
        ('font/sfnt', 'font/ttf'),
      ];
      final files = textEpubFiles();
      final extra = StringBuffer();
      for (final (index, alias) in aliases.indexed) {
        extra.write(
          '<item id="font$index" href="font$index.bin" media-type="${alias.$1}"/>',
        );
        files['OPS/font$index.bin'] = syntheticTtfBytes();
      }
      extra.write(
        '<item id="unknown" href="unknown.ttf" media-type="application/x-custom-font"/>',
      );
      files['OPS/unknown.ttf'] = syntheticTtfBytes();
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst('</manifest>', '$extra</manifest>'),
      );
      final document = await open(files);
      for (final (index, alias) in aliases.indexed) {
        final resource = await document.readEpubResource('OPS/font$index.bin');
        expect(resource.mediaType, alias.$2, reason: alias.$1);
        expect(resource.bytes, files['OPS/font$index.bin']);
      }
      await expectLater(
        document.readEpubResource('OPS/unknown.ttf'),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );

  test(
    'EPUB 2 illustrated prose preserves Duokan notes, fonts and real WebP resources',
    () async {
      final files = legacyNovelFiles();
      final document = await open(files);
      final publication = document.epubPublication!;
      expect(publication.spine.length, 3);
      expect(publication.navigation.map((item) => item.spineIndex), [0, 1, 2]);
      expect(publication.firstReadingPath, 'OEBPS/Text/cover.xhtml');
      for (final path in files.keys.where(
        (path) => path != 'mimetype' && path != 'META-INF/container.xml',
      )) {
        expect(
          (await document.readEpubResource(path)).bytes,
          isNotEmpty,
          reason: path,
        );
      }
      final font = await document.readEpubResource('OEBPS/Fonts/title.ttf');
      expect(font.mediaType, 'font/ttf');
      expect(font.bytes, syntheticTtfBytes());
      final picture = await document.readEpubResource(
        'OEBPS/Images/color.webp',
      );
      expect(picture.mediaType, 'image/webp');
      expect(picture.bytes, syntheticWebpBytes());
      expect(ascii.decode(picture.bytes.sublist(0, 4)), 'RIFF');
      expect(ascii.decode(picture.bytes.sublist(8, 12)), 'WEBP');
      expect(await document.coverBytes(), syntheticWebpBytes());
      final illustration = XmlDocument.parse(
        utf8.decode(
          (await document.readEpubResource(
            'OEBPS/Text/illustration.xhtml',
          )).bytes,
        ),
      );
      expect(
        illustration.findAllElements('div').single.getAttribute('class'),
        'illus duokan-image-single',
      );
      expect(
        illustration.findAllElements('img').single.getAttribute('src'),
        '../Images/color.webp',
      );
      final chapter = XmlDocument.parse(
        utf8.decode(
          (await document.readEpubResource('OEBPS/Text/chapter.xhtml')).bytes,
        ),
      );
      final link = chapter.findAllElements('a').first;
      expect(
        link.getAttribute('type', namespace: 'http://www.idpf.org/2007/ops'),
        'noteref',
      );
      expect(link.getAttribute('class'), 'duokan-footnote');
      expect(link.getAttribute('href'), '#note1');
      expect(link.getAttribute('id'), 'note_ref1');
      expect(link.getAttribute('onclick'), isNull);
      final note = chapter.findAllElements('aside').single;
      expect(
        note.getAttribute('type', namespace: 'http://www.idpf.org/2007/ops'),
        'footnote',
      );
      expect(note.getAttribute('id'), 'note1');
      expect(
        note.findAllElements('a').single.getAttribute('href'),
        '#note_ref1',
      );
      expect(note.findAllElements('li').single.getAttribute('id'), 'note1');
      expect(note.innerText, contains('这是一条合成注释。'));
      expect(chapter.findAllElements('script'), isEmpty);
      expect(
        (await document.readEpubResource('OEBPS/Styles/book.css')).mediaType,
        'text/css',
      );
    },
  );

  test('legacy TTF media type also supports IDPF font obfuscation', () async {
    final files = legacyNovelFiles();
    final original = syntheticTtfBytes();
    final key = sha1.convert(utf8.encode('urn:uuid:synthetic-font-book')).bytes;
    final encrypted = [...original];
    for (var index = 0; index < encrypted.length && index < 1040; index++) {
      encrypted[index] ^= key[index % key.length];
    }
    files['OEBPS/Fonts/title.ttf'] = encrypted;
    files['META-INF/encryption.xml'] = utf8.encode(
      '''<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><EncryptedData>
      <EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
      <CipherData><CipherReference URI="OEBPS/Fonts/title.ttf"/></CipherData></EncryptedData></encryption>''',
    );
    final document = await open(files);
    final resource = await document.readEpubResource('OEBPS/Fonts/title.ttf');
    expect(resource.mediaType, 'font/ttf');
    expect(resource.bytes, original);
  });

  test('oversized chapter is rejected before reading its body', () async {
    final files = textEpubFiles();
    files['OPS/text.xhtml'] = List.filled(8 * 1024 * 1024 + 1, 32);
    final source = MemoryEpubSource(zipEpub(files));
    await expectLater(
      EpubDocument.openSource(source, id: const DocumentId('oversized')),
      throwsA(isA<ComicDocumentException>()),
    );
    expect(source.bytesRead, lessThan(256 * 1024));
    expect(source.closeCount, 1);
  });

  test(
    'IDPF font obfuscation decodes only the first 1040 bytes on demand',
    () async {
      final files = textEpubFiles();
      final font = List.generate(1400, (index) => index % 251);
      final key = sha1.convert(utf8.encode('urn:uuid:test-book')).bytes;
      final obfuscated = [...font];
      for (var index = 0; index < 1040; index++)
        obfuscated[index] ^= key[index % key.length];
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceFirst(
              '</manifest>',
              '<item id="font" href="font.otf" media-type="font/otf"/></manifest>',
            ),
      );
      files['META-INF/encryption.xml'] = utf8.encode(
        '''<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><EncryptedData>
      <EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
      <CipherData><CipherReference URI="OPS/font.otf"/></CipherData></EncryptedData></encryption>''',
      );
      files['OPS/font.otf'] = obfuscated;
      final document = await open(files);
      expect((await document.readEpubResource('OPS/font.otf')).bytes, font);
    },
  );

  test(
    'unread changed chapter still invalidates stored fingerprint via ZIP metadata',
    () async {
      final files = textEpubFiles();
      final first = await open(files);
      files['OPS/later.xhtml'] = utf8.encode(
        '<html><body><p>已变更</p></body></html>',
      );
      await expectLater(
        open(files, fingerprint: first.fingerprint, pages: first.documentPages),
        throwsA(isA<ComicDocumentException>()),
      );
    },
  );

  test(
    'missing cover is optional, and closed text resources cannot be read',
    () async {
      final files = textEpubFiles();
      files['OPS/book.opf'] = utf8.encode(
        utf8
            .decode(files['OPS/book.opf']!)
            .replaceAll('properties="cover-image"', ''),
      );
      final document = await open(files);
      expect(await document.coverBytes(), isEmpty);
      await document.close();
      await expectLater(
        document.readEpubResource('OPS/text.xhtml'),
        throwsStateError,
      );
    },
  );

  test(
    'UTF-16 chapter XML is served as UTF-8 without stale encoding declarations',
    () async {
      final files = textEpubFiles();
      final text =
          '<?xml version="1.0" encoding="UTF-16"?><html><body><p>正文漢字</p></body></html>';
      files['OPS/text.xhtml'] = [
        0xff,
        0xfe,
        for (final code in text.codeUnits) ...[code & 255, code >> 8],
      ];
      final document = await open(files);
      final served = utf8.decode(
        (await document.readEpubResource('OPS/text.xhtml')).bytes,
      );
      expect(served, contains('正文漢字'));
      expect(served, isNot(contains('UTF-16')));
    },
  );
}

Map<String, List<int>> textEpubFiles({String layout = 'reflowable'}) {
  final text = <String, String>{
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    'OPS/book.opf':
        '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0" unique-identifier="uid">
      <metadata><dc:identifier id="uid">urn:uuid:test-book</dc:identifier><dc:title>文字与插图</dc:title>
      <dc:creator>作者</dc:creator><dc:language>zh-CN</dc:language><meta property="rendition:layout">$layout</meta></metadata>
      <manifest><item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
      <item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/>
      <item id="text" href="text.xhtml" media-type="application/xhtml+xml"/>
      <item id="later" href="later.xhtml" media-type="application/xhtml+xml"/>
      <item id="picture" href="picture.jpg" media-type="image/jpeg" properties="cover-image"/>
      <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/></manifest>
      <spine><itemref idref="notes" linear="no"/><itemref idref="cover"/><itemref idref="text"/><itemref idref="later"/></spine></package>''',
    'OPS/nav.xhtml':
        '''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
      <nav epub:type="toc"><ol><li><a href="text.xhtml#start">正文</a><ol><li><a href="later.xhtml">续篇</a></li></ol></li></ol></nav></body></html>''',
    'OPS/notes.xhtml': '<html><body><p>注释内容</p></body></html>',
    'OPS/cover.xhtml': '<html><body><img src="picture.jpg"/></body></html>',
    'OPS/text.xhtml':
        '<html><head/><body><p id="start">正文内容</p><img src="picture.jpg"/></body></html>',
    'OPS/later.xhtml': '<html><body><p>后续内容</p></body></html>',
  };
  return {
    for (final entry in text.entries) entry.key: utf8.encode(entry.value),
    'OPS/picture.jpg': [1, 2, 3],
  };
}

Map<String, List<int>> imageEpubFiles() {
  final files = textEpubFiles(layout: 'pre-paginated');
  files['OPS/book.opf'] = utf8.encode(
    utf8
        .decode(files['OPS/book.opf']!)
        .replaceAll('<itemref idref="notes" linear="no"/>', '')
        .replaceAll('<itemref idref="text"/>', '')
        .replaceAll('<itemref idref="later"/>', ''),
  );
  return files;
}

// Structural fixture only: all prose, font outlines and pixels are generated
// for this test. It contains no chapter, illustration or font from a real book.
Map<String, List<int>> legacyNovelFiles() {
  final text = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>',
    'OEBPS/content.opf':
        '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0" unique-identifier="uid">
      <metadata><dc:title>合成图文小说</dc:title><dc:identifier id="uid">urn:uuid:synthetic-font-book</dc:identifier>
      <meta name="cover" content="cover-image"/></metadata><manifest>
      <item id="cover" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>
      <item id="illustration" href="Text/illustration.xhtml" media-type="application/xhtml+xml"/>
      <item id="chapter" href="Text/chapter.xhtml" media-type="application/xhtml+xml"/>
      <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
      <item id="css" href="Styles/book.css" media-type="text/css"/>
      <item id="title-font" href="Fonts/title.ttf" media-type="application/x-font-ttf"/>
      <item id="illustration-font" href="Fonts/illustration.ttf" media-type="application/x-font-ttf"/>
      <item id="cover-image" href="Images/cover.webp" media-type="image/webp"/>
      <item id="color-image" href="Images/color.webp" media-type="image/webp"/>
      <item id="note-image" href="Images/note.png" media-type="image/png"/>
      </manifest><spine toc="ncx"><itemref idref="cover"/><itemref idref="illustration"/><itemref idref="chapter"/></spine></package>''',
    'OEBPS/toc.ncx':
        '''<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
      <navPoint id="a"><navLabel><text>封面</text></navLabel><content src="Text/cover.xhtml"/></navPoint>
      <navPoint id="b"><navLabel><text>彩插</text></navLabel><content src="Text/illustration.xhtml"/></navPoint>
      <navPoint id="c"><navLabel><text>正文</text></navLabel><content src="Text/chapter.xhtml"/></navPoint>
      </navMap></ncx>''',
    'OEBPS/Text/cover.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="../Images/cover.webp"/></body></html>',
    'OEBPS/Text/illustration.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><div class="illus duokan-image-single"><img src="../Images/color.webp"/></div></body></html>',
    'OEBPS/Text/chapter.xhtml':
        '''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head>
      <link rel="stylesheet" href="../Styles/book.css"/><script>forbidden()</script></head><body><p>这是一段合成正文。
      <a class="duokan-footnote" epub:type="noteref" href="#note1" id="note_ref1" onclick="forbidden()"><sup><img alt="note" class="footnote" src="../Images/note.png"/></sup></a></p>
      <aside epub:type="footnote" id="note1"><a href="#note_ref1"/><ol class="duokan-footnote-content" style="list-style:none">
      <li class="duokan-footnote-item" id="note1" value="1">这是一条合成注释。</li></ol></aside></body></html>''',
    'OEBPS/Styles/book.css':
        "@font-face { font-family: Title; src: url('../Fonts/title.ttf'); } .illus { text-align: center; }",
  };
  return {
    for (final entry in text.entries) entry.key: utf8.encode(entry.value),
    'OEBPS/Fonts/title.ttf': syntheticTtfBytes(),
    'OEBPS/Fonts/illustration.ttf': syntheticTtfBytes(),
    'OEBPS/Images/cover.webp': syntheticWebpBytes(),
    'OEBPS/Images/color.webp': syntheticWebpBytes(),
    'OEBPS/Images/note.png': base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aBWQAAAAASUVORK5CYII=',
    ),
  };
}

// A complete lossless 2 x 2 WebP, generated from red/green/blue/white pixels.
Uint8List syntheticWebpBytes() => base64Decode(
  'UklGRiwAAABXRUJQVlA4TB8AAAAvAUAAAB8gEEjeHzqN+RcQFPwf3fxHZA/gBgwR/Q8BAA==',
);

// A valid TrueType font generated for this test: one triangular "A" glyph.
Uint8List syntheticTtfBytes() => base64Decode(
  'AAEAAAAKAIAAAwAgT1MvMkUhRJkAAAEoAAAAYGNtYXAADACUAAABkAAAADRnbHlmGN8uDwAAAcwAAAAYaGVhZFobpJwAAACsAAAANmhoZWEFFgK+AAAA5AAAACRobXR4ArwAAAAAAYgAAAAGbG9jYQAMAAAAAAHEAAAABm1heHAABAAFAAABCAAAACBuYW1lGzW/5AAAAeQAAAGDcG9zdAAoAAAAAANoAAAAJgABAAAAAQAA7sjlnl8PPPUAAQPoAAAAAHwlsIAAAAAAfCWwgABkAAACWAK8AAAAAwACAAAAAAAAAAEAAAMg/zgAAAK8AAAAyAH0AAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAMAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwK8AZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAAEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACvAAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAABAAAAQf//AAAAQf///8AAAQAAAAAAAAAAAAwAAAABAGQAAAJYArwAAgAAMxMTZPr6Arz9RAAAAAoAfgABAAAAAAABABYAAAABAAAAAAACAAcAFgABAAAAAAADABwAHQABAAAAAAAEAB4AOQABAAAAAAAGABwAHQADAAEECQABACwAVwADAAEECQACAA4AgwADAAEECQADADgAkQADAAEECQAEADwAyQADAAEECQAGADgAkU1hbmppYW4gU3ludGhldGljIFRlc3RSZWd1bGFyTWFuamlhblN5bnRoZXRpY1Rlc3QtUmVndWxhck1hbmppYW4gU3ludGhldGljIFRlc3QgUmVndWxhcgBNAGEAbgBqAGkAYQBuACAAUwB5AG4AdABoAGUAdABpAGMAIABUAGUAcwB0AFIAZQBnAHUAbABhAHIATQBhAG4AagBpAGEAbgBTAHkAbgB0AGgAZQB0AGkAYwBUAGUAcwB0AC0AUgBlAGcAdQBsAGEAcgBNAGEAbgBqAGkAYQBuACAAUwB5AG4AdABoAGUAdABpAGMAIABUAGUAcwB0ACAAUgBlAGcAdQBsAGEAcgAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAJAAA',
);

Uint8List zipEpub(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(
      ArchiveFile.bytes(entry.key, entry.value)
        ..compression = CompressionType.none,
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

int localPayloadOffset(Uint8List bytes, String target) {
  final data = ByteData.sublistView(bytes);
  var offset = 0;
  while (data.getUint32(offset, Endian.little) == 0x04034b50) {
    final nameLength = data.getUint16(offset + 26, Endian.little);
    final extraLength = data.getUint16(offset + 28, Endian.little);
    final length = data.getUint32(offset + 18, Endian.little);
    final name = utf8.decode(
      bytes.sublist(offset + 30, offset + 30 + nameLength),
    );
    final payload = offset + 30 + nameLength + extraLength;
    if (name == target) return payload;
    offset = payload + length;
  }
  throw StateError('No local member: $target');
}

class MemoryEpubSource implements RandomAccessDataSource {
  MemoryEpubSource(this.bytes);
  final Uint8List bytes;
  final ranges = <(int, int)>[];
  bool closed = false;
  int closeCount = 0, bytesRead = 0;
  @override
  String get identifier => 'memory.epub';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (closed) throw StateError('closed');
    final length = math.min(maxLength, bytes.length - offset);
    ranges.add((offset, length));
    bytesRead += length;
    return Uint8List.sublistView(bytes, offset, offset + length);
  }

  @override
  Future<void> close() async {
    closed = true;
    closeCount++;
  }
}
