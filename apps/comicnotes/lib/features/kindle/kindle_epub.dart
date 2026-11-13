import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;
import 'package:xml/xml.dart' show XmlText;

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
}) async {
  final count = document.pageCount;
  if (count == 0) throw const KindleEpubException('这本漫画没有可转换的页面。');
  if (byteLimit <= 0 || byteLimit >= kindleAttachmentLimit) {
    throw ArgumentError.value(byteLimit, 'byteLimit');
  }
  // Reserve room for the manifest, navigation, XHTML and both ZIP headers.
  var remaining = byteLimit - (16000 + count * 1100);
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

    for (var index = 0; index < count; index++) {
      cancellation.throwIfCancelled();
      onPage(index, count);
      final raw = await document.readPage(index);
      cancellation.throwIfCancelled();
      final budget = remaining ~/ (count - index);
      var converted = await compute(_encodePage, (bytes: raw, budget: budget));
      if (converted == null && image.findDecoderForData(raw) == null) {
        final raster = await _rasterizePage(raw);
        if (raster != null) {
          converted = await compute(_encodePage, (
            bytes: raster,
            budget: budget,
          ));
        }
      }
      cancellation.throwIfCancelled();
      if (converted == null) {
        throw KindleEpubException(
          '第 ${index + 1} 页无法转换为 Kindle 支持的图片，或无法压缩到当前邮件大小上限。',
        );
      }
      remaining -= converted.bytes.length;
      final number = index + 1;
      final picture = 'images/page-$number.${converted.extension}';
      final page = 'pages/page-$number.xhtml';
      final cover = index == 0 ? ' properties="cover-image"' : '';
      final mime = converted.extension == 'png' ? 'image/png' : 'image/jpeg';
      encoder.addArchiveFile(
        ArchiveFile.noCompress(
          'EPUB/$picture',
          converted.bytes.length,
          converted.bytes,
        ),
      );
      manifest.writeln(
        '<item id="image-$number" href="$picture" media-type="$mime"$cover/>',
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

    chapters.putIfAbsent(0, () => '封面');
    final destinations = chapters.keys.toList()..sort();
    final navigation = destinations
        .map(
          (i) =>
              '<li><a href="pages/page-${i + 1}.xhtml">${XmlText(chapters[i]!).toXmlString()}</a></li>',
        )
        .join('\n');
    final bookTitle = XmlText(title).toXmlString();
    final creator = author ?? info?.writer;
    final creatorElement = creator == null || creator.trim().isEmpty
        ? ''
        : '<dc:creator>${XmlText(creator).toXmlString()}</dc:creator>';
    final modified = DateTime.now().toUtc().toIso8601String().split('.').first;
    final direction = document.prefersRightToLeft ? 'rtl' : 'ltr';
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
<meta name="book-type" content="comic"/>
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
  onPage(count, count);
  return length;
}

// The platform decoder supports formats such as AVIF when package:image
// cannot decode them. Resizing and JPEG encoding still run off the UI isolate.
Future<Uint8List?> _rasterizePage(Uint8List bytes) async {
  ui.Codec? codec;
  ui.Image? frame;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    frame = (await codec.getNextFrame()).image;
    final png = await frame.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } on Exception {
    return null;
  } finally {
    frame?.dispose();
    codec?.dispose();
  }
}

typedef _EncodedPage = ({
  Uint8List bytes,
  int width,
  int height,
  String extension,
});

_EncodedPage? _encodePage(({Uint8List bytes, int budget}) request) {
  final (bytes: bytes, budget: budget) = request;
  final decoder = image.findDecoderForData(bytes);
  if (decoder == null) return null;

  if (bytes.length <= budget &&
      (decoder is image.JpegDecoder || decoder is image.PngDecoder)) {
    final dimensions = decoder.startDecode(bytes);
    if (dimensions == null || dimensions.width <= 0 || dimensions.height <= 0) {
      return null;
    }
    return (
      bytes: bytes,
      width: dimensions.width,
      height: dimensions.height,
      extension: decoder is image.PngDecoder ? 'png' : 'jpg',
    );
  }

  final decoded = decoder.decode(bytes, frame: 0);
  if (decoded == null) return null;
  final oriented = image.bakeOrientation(decoded);
  final opaque = image.Image(width: oriented.width, height: oriented.height)
    ..clear(image.ColorRgb8(255, 255, 255));
  image.compositeImage(opaque, oriented);
  final longest = math.max(opaque.width, opaque.height);
  for (final (pixels, quality) in const [
    (1920, 85),
    (1600, 78),
    (1400, 72),
    (1200, 65),
    (1050, 59),
    (900, 52),
    (760, 48),
    (640, 44),
    (520, 42),
    (420, 40),
  ]) {
    final resized = longest <= pixels
        ? opaque
        : image.copyResize(
            opaque,
            width: opaque.width >= opaque.height ? pixels : null,
            height: opaque.height > opaque.width ? pixels : null,
            interpolation: image.Interpolation.average,
          );
    final jpeg = image.encodeJpg(resized, quality: quality);
    if (jpeg.length <= budget) {
      return (
        bytes: jpeg,
        width: resized.width,
        height: resized.height,
        extension: 'jpg',
      );
    }
  }
  return null;
}
