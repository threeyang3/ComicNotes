import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/kindle/kindle_epub.dart';
import 'package:comicnotes/features/kindle/kindle_mail.dart';
import 'package:comicnotes/features/kindle/kindle_options.dart';
import 'package:comicnotes/features/kindle/kindle_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    expect(settings.options.size, KindleSize.paperwhite);
    expect(settings.options.background, isFalse);
    final changed = KindleMailSettings.fromFields({
      ...fields,
      ...const KindleOptions(
        size: KindleSize.scribe,
        spread: KindleSpread.rotate,
        cover: KindleCover.right,
        background: true,
      ).toFields(),
    });
    expect(changed.options.size, KindleSize.scribe);
    expect(changed.options.spread, KindleSpread.rotate);
    expect(changed.options.cover, KindleCover.right);
    expect(changed.options.background, isTrue);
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
      final source = _Pages([original, large, original]);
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
        render: (raw, options, limit, rtl, {required isCover}) async {
          final isSplit = identical(raw, large);
          if (isSplit) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          KindleImage page(image.ColorRgb8 color) {
            final bitmap = image.Image(width: 60, height: 100)..clear(color);
            return (bytes: image.encodeJpg(bitmap), width: 60, height: 100);
          }

          return [
            if (isSplit) ...[
              page(image.ColorRgb8(200, 0, 0)),
              page(image.ColorRgb8(0, 200, 0)),
            ] else
              page(image.ColorRgb8(20, 70, 130)),
          ];
        },
      );
      expect(bytes, lessThanOrEqualTo(budget));
      expect(progress, [0, 1, 2, 3]);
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
        expect(reopened.pageCount, 4);
        expect(reopened.rightToLeft, isTrue);
        expect(reopened.embeddedComicInfo?.writer, '甲 & 乙');
        expect(reopened.embeddedComicInfo?.languageIso, 'zh-TW');
        final cover = image.decodeJpg(await reopened.readPage(0))!;
        expect(cover.height, greaterThan(cover.width));
        final right = image
            .decodeJpg(await reopened.readPage(1))!
            .getPixel(20, 20);
        final left = image
            .decodeJpg(await reopened.readPage(2))!
            .getPixel(20, 20);
        expect(right.r, greaterThan(right.g));
        expect(left.g, greaterThan(left.r));
        expect(reopened.nativeChapters.last.pageIndex, 3);
        expect(reopened.nativeChapters.last.title, '后记');
      } finally {
        await reopened.close();
      }
    },
  );

  testWidgets('the send job finishes after the progress dialog closes', (
    tester,
  ) async {
    const channel = MethodChannel('comicnotes/kindle-images');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final page = image.encodeJpg(image.Image(width: 30, height: 50));
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {'bytes': page, 'width': 30, 'height': 50},
      ],
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final mail = _PausedMail();
    final job = KindleSendJob(
      title: '漫画 · 第 1 卷',
      mail: mail,
      settings: const KindleMailSettings(
        sender: 'user@qq.com',
        recipient: 'device@kindle.com',
        authorizationCode: 'fixture',
        messageLimitMb: 25,
      ),
      openDocument: (_) async => _Pages([page, page, page]),
    );
    addTearDown(job.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showKindleSendDialog(context, job, onSend: job.run),
              child: const Text('发送窗口'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('发送窗口'));
    await tester.pumpAndSettle();
    expect(find.text('页面尺寸'), findsOneWidget);
    expect(find.text('横向双页'), findsOneWidget);
    expect(find.text('封面'), findsOneWidget);
    late Future<void> task;
    await tester.runAsync(() async {
      task = job.run();
      await mail.started.future.timeout(const Duration(seconds: 4));
    });
    await tester.pump();
    expect(job.stage, KindleSendStage.sending);
    await tester.tap(find.text('在后台继续'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('发送到 Kindle'), findsNothing);
    await tester.runAsync(() async {
      mail.complete.complete();
      await task.timeout(const Duration(seconds: 4));
    });
    expect(job.stage, KindleSendStage.sent);
    await tester.tap(find.text('发送窗口'));
    await tester.pumpAndSettle();
    expect(find.text('QQ 邮箱已接受邮件'), findsOneWidget);
    expect(mail.sends, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _PausedMail extends KindleMail {
  final started = Completer<void>.sync();
  final complete = Completer<void>.sync();
  int sends = 0;

  @override
  Future<void> send(
    KindleMailSettings settings,
    File attachment,
    String title,
  ) async {
    sends++;
    expect(await attachment.length(), greaterThan(0));
    started.complete();
    await complete.future;
  }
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
    chapters: [
      ComicChapter(title: '第二话 & 扉页', pageIndex: 1),
      ComicChapter(title: '后记', pageIndex: 2),
    ],
  );
  @override
  Future<Uint8List> readPage(int index) async => data[index];
  @override
  Future<Uint8List> readCover() => readPage(0);
  @override
  void close() {}
}
