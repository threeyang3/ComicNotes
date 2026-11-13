import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:xml/xml.dart' show XmlText;

import 'kindle_options.dart';

const kindleAttachmentLimit = 50000000;

class KindleEpubException implements Exception {
  const KindleEpubException(this.message);
  final String message;
}

Future<int> writeKindleEpub({
  required ComicDocument document,
  required File output,
  required String title,
  String? author,
  required int byteLimit,
  required CancellationToken cancellation,
  required void Function(int, int) onPage,
  KindleOptions options = const KindleOptions(),
  Uint8List? coverOverride,
  KindleImageRenderer render = renderKindleImage,
}) async {
  final count = document.pageCount;
  if (count == 0) throw const KindleEpubException('这本漫画没有可转换的页面。');
  if (byteLimit <= 0 || byteLimit >= kindleAttachmentLimit) {
    throw ArgumentError.value(byteLimit, 'byteLimit');
  }
  // Reserve room for the manifest, navigation, XHTML and both ZIP headers.
  var remaining = byteLimit - (16000 + (2 * count + 1) * 1300);
  if (remaining < count * 2500) {
    throw const KindleEpubException('此卷页数太多，当前邮件大小上限不足。');
  }

  final info = document.embeddedComicInfo;
  final metadataLanguage = info?.languageIso?.trim().replaceAll('_', '-');
  final language =
      metadataLanguage != null &&
          RegExp(
            r'^[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*$',
          ).hasMatch(metadataLanguage)
      ? metadataLanguage
      : 'und';
  final chapters = <int, String>{
    for (final chapter in info?.chapters ?? const <ComicChapter>[])
      if (chapter.pageIndex >= 0 &&
          chapter.pageIndex < count &&
          chapter.title.trim().isNotEmpty)
        chapter.pageIndex: chapter.title,
  };
  final rtl = document.prefersRightToLeft;
  final pageStarts = <int, int>{};
  var number = 0;
  final manifest = StringBuffer();
  final spine = StringBuffer();
  final encoder = ZipFileEncoder()..create(output.path);
  try {
    encoder.addArchiveFile(
      ArchiveFile.noCompress(
        'mimetype',
        20,
        ascii.encode('application/epub+zip'),
      ),
    );
    void addText(String path, String text) {
      encoder.addArchiveFile(ArchiveFile.string(path, text));
    }

    addText('META-INF/container.xml', '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="EPUB/book.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''');

    void addPage(KindleImage converted) {
      number++;
      final picture = 'images/page-$number.jpg';
      final page = 'pages/page-$number.xhtml';
      final cover = number == 1 ? ' properties="cover-image"' : '';
      encoder.addArchiveFile(
        ArchiveFile.noCompress(
          'EPUB/$picture',
          converted.bytes.length,
          converted.bytes,
        ),
      );
      manifest.writeln(
        '<item id="image-$number" href="$picture" media-type="image/jpeg"$cover/>',
      );
      manifest.writeln(
        '<item id="page-$number" href="$page" media-type="application/xhtml+xml"/>',
      );
      spine.writeln('<itemref idref="page-$number"/>');
      addText('EPUB/$page', '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" lang="$language" xml:lang="$language">
<head><title>第 $number 页</title>
<meta name="viewport" content="width=${converted.width}, height=${converted.height}"/>
<style>html,body{margin:0;padding:0}img{display:block;width:100%;height:auto}</style></head>
<body><img src="../$picture" alt="第 $number 页" width="${converted.width}" height="${converted.height}"/></body>
</html>''');
    }

    cancellation.throwIfCancelled();
    onPage(0, count);
    final first = await document.readPage(0);
    final embeddedCover = document is ComicPresentation
        ? await (document as ComicPresentation).readCover()
        : first;
    final cover = coverOverride ?? embeddedCover;
    cancellation.throwIfCancelled();
    final coverImages = await render(
      cover,
      options,
      math.min(remaining ~/ count, 350000),
      rtl,
      isCover: true,
    );
    final distinctCover =
        !identical(first, embeddedCover) && !listEquals(first, embeddedCover);
    for (final page in coverImages) {
      remaining -= page.bytes.length;
      addPage(page);
    }
    if (!distinctCover) {
      pageStarts[0] = 1;
      onPage(1, count);
    }

    // Source reads stay in order while several native image jobs overlap.
    // Joining each small batch preserves spine order and bounds memory.
    final workers = Platform.numberOfProcessors.clamp(1, 4);
    var next = distinctCover ? 0 : 1;
    while (next < count) {
      cancellation.throwIfCancelled();
      final end = math.min(next + workers, count);
      final budget = math.min(
        remaining ~/ (count - next),
        (options.size.width * options.size.height * .09).round(),
      );
      final pending = <Future<List<KindleImage>>>[];
      try {
        for (var i = next; i < end; i++) {
          cancellation.throwIfCancelled();
          final raw = i == 0 ? first : await document.readPage(i);
          cancellation.throwIfCancelled();
          final work = render(raw, options, budget, rtl, isCover: false);
          // Observe failure immediately while the next source read is pending.
          pending.add(work);
          work.ignore();
        }
        final batch = await Future.wait(pending);
        cancellation.throwIfCancelled();
        for (final (offset, pages) in batch.indexed) {
          pageStarts[next + offset] = number + 1;
          for (final page in pages) {
            remaining -= page.bytes.length;
            addPage(page);
          }
          onPage(next + offset + 1, count);
        }
      } catch (_) {
        await Future.wait(pending).then<void>((_) {}, onError: (Object _) {});
        rethrow;
      }
      next = end;
    }

    final destinations = {
      1: '封面',
      for (final entry in chapters.entries) pageStarts[entry.key]!: entry.value,
    };
    final targets = destinations.keys.toList()..sort();
    final navigation = targets
        .map(
          (i) =>
              '<li><a href="pages/page-$i.xhtml">${XmlText(destinations[i]!).toXmlString()}</a></li>',
        )
        .join('\n');
    final bookTitle = XmlText(title).toXmlString();
    final creator = author ?? info?.writer;
    final creatorElement = creator == null || creator.trim().isEmpty
        ? ''
        : '<dc:creator>${XmlText(creator).toXmlString()}</dc:creator>';
    final modified = DateTime.now().toUtc().toIso8601String().split('.').first;
    final direction = rtl ? 'rtl' : 'ltr';
    addText('EPUB/nav.xhtml', '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="$language" xml:lang="$language">
<head><title>$bookTitle</title></head>
<body><nav epub:type="toc" id="toc"><h1>目录</h1><ol>$navigation</ol></nav></body>
</html>''');
    addText('EPUB/book.opf', '''
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="id">urn:uuid:${generateUuidV4()}</dc:identifier>
<dc:title>$bookTitle</dc:title><dc:language>$language</dc:language>$creatorElement
<meta property="dcterms:modified">${modified}Z</meta>
<meta property="rendition:layout">pre-paginated</meta>
<meta property="rendition:spread">none</meta>
<meta name="cover" content="image-1"/>
<meta name="book-type" content="comic"/>
<meta name="fixed-layout" content="true"/>
<meta name="zero-gutter" content="true"/>
<meta name="zero-margin" content="true"/>
</metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
$manifest</manifest>
<spine page-progression-direction="$direction">$spine</spine>
</package>''');
  } finally {
    await encoder.close();
  }

  final length = await output.length();
  if (length > byteLimit) {
    throw const KindleEpubException('转换后的 EPUB 仍超过当前邮件大小上限。');
  }
  return length;
}

typedef KindleImage = ({Uint8List bytes, int width, int height});

typedef KindleImageRenderer =
    Future<List<KindleImage>> Function(
      Uint8List bytes,
      KindleOptions options,
      int limit,
      bool rtl, {
      required bool isCover,
    });

Future<List<KindleImage>> renderKindleImage(
  Uint8List bytes,
  KindleOptions options,
  int limit,
  bool rtl, {
  required bool isCover,
}) async {
  try {
    final result = await const MethodChannel('comicnotes/kindle-images')
        .invokeListMethod<Map<dynamic, dynamic>>('render', {
          'bytes': bytes,
          'width': options.size.width,
          'height': options.size.height,
          'limit': limit,
          'rtl': rtl,
          'spread': options.spread.name,
          if (isCover) 'cover': options.cover.name,
        });
    if (result == null || result.isEmpty) {
      throw const KindleEpubException('没有生成可用的漫画页面。');
    }
    return [
      for (final item in result)
        (
          bytes: item['bytes'] as Uint8List,
          width: item['width'] as int,
          height: item['height'] as int,
        ),
    ];
  } on PlatformException catch (error) {
    throw KindleEpubException(
      error.code == 'byte_limit'
          ? '图片无法压缩到当前邮件大小上限。可选择较小尺寸，或检查发件限制。'
          : '原始图片无法解码，请检查漫画文件。',
    );
  }
}
