import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android renders a local PDF and reads a remote PDF by ranges', (
    tester,
  ) async {
    expect(Platform.isAndroid, isTrue);
    final temp = await Directory.systemTemp.createTemp('manjian-android-pdf.');
    addTearDown(() => temp.delete(recursive: true));
    final bytes = _samplePdf();
    final file = await File('${temp.path}/sample.pdf').writeAsBytes(bytes);
    final local = await PdfComicDocument.open(
      await LocalFileDataSource.open(file.path),
      id: const DocumentId('android-local-pdf'),
    );
    addTearDown(local.close);
    expect(local.pages, hasLength(2));
    _expectRedPage(await local.readPage(1));
    await local.close();

    final source = _PdfRanges(bytes);
    final remote = await PdfComicDocument.openRemote(
      source,
      id: const DocumentId('android-remote-pdf'),
    );
    addTearDown(remote.close);
    expect(remote.pages, hasLength(2));
    _expectRedPage(await remote.readPage(1));
    expect(source.transferred, lessThan(bytes.length));
    await remote.close();
    expect(source.closed, isTrue);
  });

  testWidgets(
    'leaving a stalled PDF unblocks local rendering before its range returns',
    (tester) async {
      expect(Platform.isAndroid, isTrue);
      const timeout = Duration(seconds: 10);
      final temp = await Directory.systemTemp.createTemp(
        'manjian-android-pdf.',
      );
      addTearDown(() => temp.delete(recursive: true));
      final bytes = _samplePdf();
      final file = await File('${temp.path}/sample.pdf').writeAsBytes(bytes);
      final source = _PdfRanges(bytes);
      final remote = await PdfComicDocument.openRemote(
        source,
        id: const DocumentId('android-stalled-pdf'),
      );
      addTearDown(remote.close);

      final rangeEntered = Completer<void>();
      final releaseRange = Completer<void>();
      source.beforeRead = () async {
        if (!rangeEntered.isCompleted) rangeEntered.complete();
        await releaseRange.future;
      };
      final discarded = expectLater(
        remote.readPage(1),
        throwsA(
          isA<ComicDocumentException>().having(
            (error) => error.message,
            'message',
            contains('已取消'),
          ),
        ),
      );
      late final PdfComicDocument local;
      late final Future<void> closing;
      try {
        await rangeEntered.future.timeout(timeout);
        closing = remote.close();
        final opening = PdfComicDocument.open(
          await LocalFileDataSource.open(file.path),
          id: const DocumentId('android-pdf-after-stall'),
        );
        addTearDown(() async => (await opening).close());
        local = await opening.timeout(timeout);
        _expectRedPage(await local.readPage(1).timeout(timeout));
        expect(releaseRange.isCompleted, isFalse);
      } finally {
        releaseRange.complete();
      }
      await discarded;
      await closing;
      expect(source.closed, isTrue);
      final white = im.decodePng(await local.readPage(0))!.getPixel(1, 1);
      expect([white.r, white.g, white.b], [255, 255, 255]);
    },
  );

  testWidgets('Android recognizes a rotated Japanese page crop on device', (
    tester,
  ) async {
    expect(Platform.isAndroid, isTrue);
    final native = NativeEditorial();
    final caps = await native.capabilities();
    expect(caps.engine, 'ml-kit-text-recognition');
    expect(caps.languages, contains('ja-JP'));

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.translate(0, 900);
    canvas.rotate(-pi / 2);
    final painter = TextPainter(
      text: const TextSpan(
        text: '日本語の漫画',
        style: TextStyle(
          color: Colors.black,
          fontFamily: 'sans-serif',
          fontSize: 72,
          locale: Locale('ja', 'JP'),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, const Offset(180, 125));
    painter.dispose();
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(360, 900);
    addTearDown(image.dispose);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final result = await native.recognize(
      bytes: png.buffer.asUint8List(),
      language: 'ja-JP',
      quarterTurns: 1,
      region: const [0.1, 0.2, 0.8, 0.6],
    );
    expect(result.engine, caps.engine);
    expect((result.pixelWidth, result.pixelHeight), (900, 360));
    expect(result.text.replaceAll(RegExp(r'\s+'), ''), contains('日本語'));
    for (final line in result.lines) {
      expect(line.box[0], greaterThanOrEqualTo(0.1));
      expect(line.box[1], greaterThanOrEqualTo(0.2));
      expect(line.box[0] + line.box[2], lessThanOrEqualTo(0.900001));
      expect(line.box[1] + line.box[3], lessThanOrEqualTo(0.800001));
    }
  });

  testWidgets('Android reflows EPUB and navigates by archive path and CFI', (
    tester,
  ) async {
    expect(Platform.isAndroid, isTrue);
    final controller = NativeEpubController();
    addTearDown(controller.dispose);
    const first = 'OPS/one.xhtml';
    const second = 'OPS/第二章.xhtml';
    final resources = {
      'OPS/package.opf': _epubPackage,
      first: _chapter('初读漫笺', '第一页。'),
      second: _chapter('第二章', '在平板继续阅读。'),
    };
    final reads = <String>[];
    var ready = false;
    String? error;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NativeEpubView(
            controller: controller,
            packagePath: 'OPS/package.opf',
            readResource: (path) async {
              reads.add(path);
              return NativeEpubResource(
                bytes: Uint8List.fromList(utf8.encode(resources[path]!)),
                mimeType: path.endsWith('.opf')
                    ? 'application/oebps-package+xml'
                    : 'application/xhtml+xml',
              );
            },
            onReady: () => ready = true,
            onError: (value) => error = value,
          ),
        ),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!ready && error == null && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(error, isNull);
    expect(ready, isTrue);
    expect(reads, containsAll(['OPS/package.opf', first]));
    expect(reads, isNot(contains(second)));
    final start = (await controller.location())!;
    expect(start['href'], first);
    expect(start['cfi'], startsWith('epubcfi('));

    await controller.display('OPS/${Uri.encodeComponent('第二章.xhtml')}');
    final next = (await controller.location())!;
    expect(Uri.decodeComponent(next['href']! as String), second);
    expect(reads, contains(second));
    await controller.display(start['cfi']! as String);
    expect((await controller.location())!['href'], first);
    await controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _expectRedPage(Uint8List bytes) {
  final image = im.decodePng(bytes)!;
  expect((image.width, image.height), (1536, 2048));
  final pixel = image.getPixel(image.width ~/ 2, image.height ~/ 2);
  expect(pixel.r, greaterThan(230));
  expect(pixel.g, lessThan(30));
  expect(pixel.b, lessThan(30));
}

Uint8List _samplePdf() {
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  void addObject(String value) {
    offsets.add(pdf.length);
    pdf.writeln('${offsets.length - 1} 0 obj\n$value\nendobj');
  }

  addObject('<< /Type /Catalog /Pages 2 0 R >>');
  addObject('<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] >>');
  addObject('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] >>');
  addObject(
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Contents 5 0 R >>',
  );
  // Place unused bytes between objects to demonstrate that page rendering does
  // not read the entire publication through the seekable Android descriptor.
  final padding = '%${'x' * 1022}\n';
  for (var i = 0; i < 1024; i++) {
    pdf.write(padding);
  }
  const stream = '1 0 0 rg 0 0 300 400 re f\n';
  addObject('<< /Length ${stream.length} >>\nstream\n${stream}endstream');
  // Keep page content away from both ranges prefetched when opening a PDF.
  for (var i = 0; i < 1024; i++) {
    pdf.write(padding);
  }
  final xref = pdf.length;
  pdf.write('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    pdf.writeln('${offset.toString().padLeft(10, '0')} 00000 n ');
  }
  pdf.write(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(ascii.encode(pdf.toString()));
}

class _PdfRanges implements RandomAccessDataSource {
  _PdfRanges(this.bytes);
  final Uint8List bytes;
  int transferred = 0;
  bool closed = false;
  Future<void> Function()? beforeRead;

  @override
  String get identifier => 'android-smoke-range-fixture';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (closed) throw StateError('PDF fixture closed');
    await beforeRead?.call();
    final end = min(bytes.length, offset + maxLength);
    transferred += end - offset;
    return Uint8List.sublistView(bytes, offset, end);
  }

  @override
  Future<void> close() async => closed = true;
}

const _epubPackage = '''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="id">manjian-android-smoke</dc:identifier>
    <dc:title>漫笺平板文字验收</dc:title><dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    <item id="c1" href="one.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="第二章.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''';

String _chapter(String title, String body) =>
    '''<?xml version="1.0"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>$title</title></head><body><h1>$title</h1><p>$body</p></body>
</html>''';
