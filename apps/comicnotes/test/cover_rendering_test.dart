import 'dart:io';

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory root;
  final document = Document(
    id: const DocumentId('bounded-cover'),
    format: DocumentFormat.cbz,
    pageCount: 1,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-cover-render-');
  });
  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await root.delete(recursive: true);
  });

  for (final sourceWidth in [1, 200]) {
    testWidgets('long custom cover stays bounded ($sourceWidth px wide)', (
      tester,
    ) async {
      _display(tester);
      late File file;
      await tester.runAsync(() async {
        file = await File('${root.path}/strip.png').writeAsBytes(
          img.encodePng(img.Image(width: sourceWidth, height: 10000)),
        );
      });
      Widget cover(double width) => _host(
        width: width,
        child: ComicCover(
          document: document,
          title: '长条封面',
          seriesCover: file.uri,
        ),
      );
      await tester.pumpWidget(cover(100));
      await _resolve(tester);
      final raw = tester.renderObject<RenderImage>(find.byType(RawImage));
      final first = raw.image!.clone();
      try {
        expect(first.width, inInclusiveRange(1, 128));
        expect(first.height, inInclusiveRange(150, 192));
        expect(first.width * first.height, lessThanOrEqualTo(128 * 192));
        await tester.pumpWidget(cover(101));
        await _resolve(tester);
        final next = tester.renderObject<RenderImage>(find.byType(RawImage));
        expect(next.image!.isCloneOf(first), isTrue);
        expect(next.fit, BoxFit.contain);
        expect(tester.takeException(), isNull);
      } finally {
        first.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  testWidgets('oversized cover slots still have a fixed decode ceiling', (
    tester,
  ) async {
    _display(tester);
    tester.view.physicalSize = const Size(6000, 9000);
    addTearDown(tester.view.resetPhysicalSize);
    late File file;
    await tester.runAsync(() async {
      file = await File(
        '${root.path}/poster.png',
      ).writeAsBytes(img.encodePng(img.Image(width: 1200, height: 1800)));
    });
    await tester.pumpWidget(
      _host(
        width: 3000,
        child: ComicCover(
          document: document,
          title: '大尺寸封面',
          seriesCover: file.uri,
        ),
      ),
    );
    await _resolve(tester);
    final decoded = tester
        .renderObject<RenderImage>(find.byType(RawImage))
        .image!;
    expect(decoded.width, 1024);
    expect(decoded.height, 1536);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final failure in ['missing', 'corrupt', 'removed']) {
    testWidgets('chosen cover $failure falls back once to the cached book', (
      tester,
    ) async {
      _display(tester);
      late CoverCache covers;
      late File chosen;
      late File thumbnail;
      var opens = 0;
      await tester.runAsync(() async {
        covers = CoverCache(
          directory: '${root.path}/covers',
          openDocument: (_) async {
            opens++;
            throw StateError('cached fallback must not open the book');
          },
        );
        addTearDown(covers.dispose);
        final png = img.encodePng(img.Image(width: 200, height: 300));
        thumbnail = (await covers.storePrepared(
          document,
          png,
          expectedGeneration: covers.generation,
        ))!;
        chosen = File('${root.path}/chosen.png');
        if (failure != 'missing') {
          await chosen.writeAsBytes(failure == 'corrupt' ? [1, 2, 3] : png);
        }
      });
      Widget cover(double width) => _host(
        width: width,
        child: ComicCover(
          document: document,
          title: '回退封面',
          cache: covers,
          seriesCover: chosen.uri,
        ),
      );
      await tester.pumpWidget(cover(100));
      await _resolve(tester);
      if (failure == 'removed') {
        await tester.runAsync(() => chosen.delete());
        // A different decode bucket reopens the file. Its failure must not
        // leave a permanently broken chosen cover or repeat the source load.
        await tester.pumpWidget(cover(180));
        await _resolve(tester);
      }
      final provider = tester.widget<Image>(find.byType(Image)).image;
      expect((provider as FileImage).file.path, thumbnail.path);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(opens, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

Widget _host({required double width, required Widget child}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, height: width * 1.5, child: child),
    ),
  ),
);

Future<void> _resolve(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      final raw = find.byType(RawImage);
      if (raw.evaluate().isNotEmpty &&
          tester.renderObject<RenderImage>(raw).image != null) {
        return;
      }
    }
    fail('Cover did not finish loading');
  });
}

void _display(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
}
