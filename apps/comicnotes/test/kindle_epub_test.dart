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
import 'package:comicnotes/features/kindle/kindle_windows_images.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows renderer retains RTL split order and composites alpha on white',
    () async {
      final spread = image.Image(width: 240, height: 160, numChannels: 4);
      for (final pixel in spread) {
        if (pixel.x >= 120) pixel.setRgba(230, 10, 20, 128);
      }
      final frames = await renderWindowsKindleImages(
        image.encodePng(spread),
        const KindleOptions(
          size: KindleSize.compact,
          spread: KindleSpread.split,
        ),
        true,
        isCover: false,
        quality: .85,
        scale: .15,
        enhanceContrast: false,
      );
      expect(frames, hasLength(2));
      expect(
        frames.every((frame) => frame.width <= 114 && frame.height <= 154),
        isTrue,
      );
      final right = image.decodeJpg(frames.first.bytes)!.getPixel(45, 45);
      expect(right.r, greaterThan(210));
      expect(right.g, inInclusiveRange(120, 145));
      final left = image.decodeJpg(frames.last.bytes)!.getPixel(45, 45);
      expect([left.r, left.g, left.b], everyElement(greaterThan(245)));
    },
  );

  test(
    'Windows renderer appends overview only for artwork crossing the seam',
    () async {
      final spread = image.Image(width: 384, height: 256);
      for (final pixel in spread) {
        final shade = (pixel.y ~/ 18).isEven ? 50 : 225;
        pixel.setRgb(shade, shade, shade);
      }
      Future<List<KindleImage>> render() => renderWindowsKindleImages(
        image.encodePng(spread),
        const KindleOptions(
          size: KindleSize.compact,
          spread: KindleSpread.both,
        ),
        true,
        isCover: false,
        quality: .85,
        scale: .2,
        enhanceContrast: false,
      );
      final continuous = await render();
      expect(continuous, hasLength(3));
      expect(continuous.last.height, lessThan(continuous.first.height));
      for (var y = 0; y < spread.height; y++) {
        for (var x = 168; x < 216; x++) {
          spread.setPixelRgb(x, y, 255, 255, 255);
        }
      }
      expect(await render(), hasLength(2));
    },
  );
  test(
    'Windows renderer uses presented JPEG orientation before layout',
    () async {
      final exifRotated = image.Image(width: 240, height: 160)
        ..clear(image.ColorRgb8(60, 80, 120));
      exifRotated.exif.imageIfd.orientation = 6;
      final output = await renderWindowsKindleImages(
        image.encodeJpg(exifRotated),
        const KindleOptions(
          size: KindleSize.compact,
          spread: KindleSpread.split,
        ),
        true,
        isCover: false,
        quality: .85,
        scale: .2,
        enhanceContrast: false,
      );
      expect(output, hasLength(1));
      expect(output.single.height, greaterThan(output.single.width));
    },
  );

  test('QQ settings allow a saved code only for the same sender', () {
    final fields = {
      'sender': 'user@qq.com',
      'recipient': 'device@kindle.com',
      'authorizationCode': 'abcd efgh ijkl mnop',
      'messageLimitMb': '25',
    };
    final settings = KindleMailSettings.fromFields(fields);
    expect(settings.authorizationCode, 'abcdefghijklmnop');
    expect(settings.options.size, KindleSize.kindle);
    expect(
      KindleMailSettings.fromFields({
        ...fields,
        'size': 'paperwhite',
      }).options.size,
      KindleSize.paperwhite,
    );
    expect(settings.options.background, isFalse);
    final changed = KindleMailSettings.fromFields({
      ...fields,
      ...const KindleOptions(
        size: KindleSize.scribe,
        spread: KindleSpread.both,
        cover: KindleCover.right,
        background: true,
      ).toFields(),
    });
    expect(changed.options.size, KindleSize.scribe);
    expect(changed.options.spread, KindleSpread.both);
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
        options: const KindleOptions(spread: KindleSpread.both),
        render:
            (
              raw,
              options,
              rtl, {
              required isCover,
              required quality,
              required scale,
              required enhanceContrast,
            }) async {
              final isSplit = identical(raw, large);
              if (isSplit) {
                expect(options.spread, KindleSpread.both);
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
              KindleImage page(image.ColorRgb8 color) {
                final bitmap = image.Image(width: 60, height: 100)
                  ..clear(color);
                return (bytes: image.encodeJpg(bitmap), width: 60, height: 100);
              }

              return [
                if (isSplit) ...[
                  page(image.ColorRgb8(200, 0, 0)),
                  page(image.ColorRgb8(0, 200, 0)),
                  page(image.ColorRgb8(200, 200, 0)),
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
        expect(reopened.pageCount, 5);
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
        final whole = image
            .decodeJpg(await reopened.readPage(3))!
            .getPixel(20, 20);
        expect(whole.r, greaterThan(whole.b));
        expect(whole.g, greaterThan(whole.b));
        expect(
          reopened.nativeChapters
              .singleWhere((chapter) => chapter.title == '第二话 & 扉页')
              .pageIndex,
          1,
        );
        expect(reopened.nativeChapters.last.pageIndex, 4);
        expect(reopened.nativeChapters.last.title, '后记');
      } finally {
        await reopened.close();
      }
    },
  );

  test(
    'attachment budget uses whole-book size before shrinking pages',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-kindle-budget-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final source = _Pages([
        for (var i = 0; i < 3; i++) Uint8List.fromList([i]),
      ]);
      addTearDown(source.close);
      for (final (limit, expectedScale, expectedAttempts, expectedEnhancement)
          in [
            (120000, 1.0, 1, true),
            (62000, 1.0, 4, true),
            (52000, 1.0, 5, false),
            (30000, 0.88, 6, false),
          ]) {
        final attempts = <(double, bool)>[];
        final file = File('${workspace.path}/budget.epub');
        final bytes = await writeKindleEpub(
          document: source,
          output: file,
          title: 'Budget test',
          byteLimit: limit,
          cancellation: CancellationController().token,
          onPage: (_, _) {},
          render:
              (
                data,
                options,
                rtl, {
                required isCover,
                required quality,
                required scale,
                required enhanceContrast,
              }) async {
                if (data.single == 1) attempts.add((scale, enhanceContrast));
                final size = isCover
                    ? 3500
                    : scale < 1
                    ? 8000
                    : quality <= 0.30
                    ? (enhanceContrast ? 27500 : 21000)
                    : data.single == 1
                    ? 70000
                    : 9000;
                return [
                  (
                    bytes: Uint8List(size),
                    width: (1000 * scale).round(),
                    height: (1400 * scale).round(),
                  ),
                ];
              },
        );
        expect(bytes, lessThanOrEqualTo(limit));
        expect(attempts, hasLength(expectedAttempts));
        expect(
          attempts.take(min(5, expectedAttempts)).map((a) => a.$1),
          everyElement(1.0),
        );
        expect(attempts.last, (expectedScale, expectedEnhancement));
        final zip = ZipDecoder().decodeBytes(await file.readAsBytes());
        expect(
          zip.files.where((file) => file.name.endsWith('.jpg')),
          hasLength(3),
        );
        expect(
          utf8.decode(zip.findFile('EPUB/pages/page-2.xhtml')!.content),
          contains('height=${(1400 * expectedScale).round()}'),
        );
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
