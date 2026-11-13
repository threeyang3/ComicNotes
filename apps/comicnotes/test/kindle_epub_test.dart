import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/kindle/kindle_epub.dart';
import 'package:comicnotes/features/kindle/kindle_mail.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:xml/xml.dart';

void main() {
  test('QQ settings allow a saved code only for the same sender', () {
    final fields = {
      'sender': 'user@qq.com',
      'recipient': 'device@kindle.com',
      'authorizationCode': 'abcd efgh ijkl mnop',
      'messageLimitMb': '25',
    };
    final settings = KindleMailSettings.fromFields(fields);
    expect(settings.authorizationCode, 'abcdefghijklmnop');
    expect(settings.attachmentBudget, lessThan(19000000));
    expect(
      KindleMailSettings.fromFields({
        ...fields,
        'authorizationCode': '',
      }, saved: settings).authorizationCode,
      settings.authorizationCode,
    );
    expect(
      () => KindleMailSettings.fromFields({
        ...fields,
        'sender': 'different@qq.com',
        'authorizationCode': '',
      }, saved: settings),
      throwsA(isA<KindleMailException>()),
    );
    expect(
      KindleMailSettings.fromFields({
        ...fields,
        'messageLimitMb': '100',
      }).attachmentBudget,
      lessThan(kindleAttachmentLimit),
    );
  });

  test(
    'fixed layout EPUB fits budget, retains page order and chapter targets',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-kindle-test-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final portrait = image.Image(width: 120, height: 200)
        ..clear(image.ColorRgb8(20, 70, 130));
      final original = image.encodePng(portrait);
      final noise = image.Image(width: 520, height: 780);
      final random = Random(170);
      for (final pixel in noise) {
        pixel.setRgb(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
      final large = image.encodePng(noise);
      final source = _Pages([original, large]);
      final progress = <int>[];
      final output = File('${workspace.path}/book.epub');
      const budget = 75000;
      final bytes = await writeKindleEpub(
        document: source,
        output: output,
        title: '海 & 星 <第 1 卷>',
        author: '甲 & 乙',
        byteLimit: budget,
        cancellation: CancellationController().token,
        onPage: (page, _) => progress.add(page),
      );
      expect(bytes, lessThanOrEqualTo(budget));
      expect(progress, [0, 1, 2]);
      final zip = await output.readAsBytes();
      final header = ByteData.sublistView(zip);
      expect(
        header.getUint16(8, Endian.little),
        0,
        reason: 'mimetype must be stored',
      );
      expect(
        header.getUint16(28, Endian.little),
        0,
        reason: 'no ZIP extra field',
      );
      final archive = ZipDecoder().decodeBytes(zip);
      expect(archive.files.first.name, 'mimetype');
      expect(archive.findFile('EPUB/images/page-2.jpg'), isNotNull);
      final opf = XmlDocument.parse(
        utf8.decode(archive.findFile('EPUB/book.opf')!.content),
      );
      expect(opf.findAllElements('dc:title').single.innerText, '海 & 星 <第 1 卷>');

      final reopened = await EpubComicDocument.openSource(
        await LocalFileDataSource.open(output.path),
        id: const DocumentId('kindle-output'),
      );
      try {
        expect(reopened.pageCount, 2);
        expect(reopened.rightToLeft, isTrue);
        expect(reopened.embeddedComicInfo?.writer, '甲 & 乙');
        expect(reopened.embeddedComicInfo?.languageIso, 'zh-TW');
        expect(await reopened.readPage(0), original);
        final second = image.decodeJpg(await reopened.readPage(1));
        expect(second, isNotNull);
        expect(second!.height, greaterThan(second.width));
        expect(reopened.nativeChapters.last.pageIndex, 1);
        expect(reopened.nativeChapters.last.title, '第二话 & 后记');
      } finally {
        await reopened.close();
      }
    },
  );
}

class _Pages extends ComicDocument
    implements ComicInfoDocument, ComicPresentation {
  _Pages(this.data);

  final List<Uint8List> data;

  @override
  DocumentId get id => const DocumentId('kindle-source');
  @override
  String get fingerprint => 'test';
  @override
  bool get rightToLeft => true;
  @override
  int get pageCount => data.length;
  @override
  List<ComicPage> get pages => const [];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  ComicInfo get embeddedComicInfo => const ComicInfo(
    languageIso: 'zh-TW',
    chapters: [ComicChapter(title: '第二话 & 后记', pageIndex: 1)],
  );
  @override
  Future<Uint8List> readPage(int index) async => data[index];
  @override
  Future<Uint8List> readCover() => readPage(0);
  @override
  void close() {}
}
