import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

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
