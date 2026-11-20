import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes/features/library/series_backdrop.dart';
import 'package:comicnotes/features/library/series_background_artwork.dart';
import 'package:comicnotes/features/library/series_background_selection.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets(
    'complete banner preview keeps both edges while fill crops them',
    (tester) async {
      final source = img.fill(
        img.Image(width: 840, height: 200),
        color: img.ColorRgb8(0, 0, 240),
      );
      img.fillRect(
        source,
        x1: 0,
        y1: 0,
        x2: 30,
        y2: 199,
        color: img.ColorRgb8(240, 0, 0),
      );
      img.fillRect(
        source,
        x1: 809,
        y1: 0,
        x2: 839,
        y2: 199,
        color: img.ColorRgb8(0, 240, 0),
      );
      final bytes = img.encodePng(source);
      const capture = ValueKey('banner-placement-capture');
      Widget preview(SeriesBackgroundFit fit) => MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: capture,
            child: SizedBox(
              width: 420,
              height: 300,
              child: SeriesBackgroundArtwork(
                bytes: bytes,
                settings: SeriesBackgroundSettings(fit: fit, focalY: -1),
              ),
            ),
          ),
        ),
      );
      Future<List<int>> edgeColors() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final pixels = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return [
              for (final x in [2, 417])
                for (var channel = 0; channel < 3; channel++)
                  pixels.getUint8((10 * image.width + x) * 4 + channel),
            ];
          } finally {
            image.dispose();
          }
        }))!;
      }

      await tester.pumpWidget(preview(SeriesBackgroundFit.contain));
      await _image(tester);
      await tester.pumpAndSettle();
      expect(await edgeColors(), [240, 0, 0, 0, 240, 0]);
      await tester.pumpWidget(preview(SeriesBackgroundFit.cover));
      await tester.pumpAndSettle();
      expect(await edgeColors(), [0, 0, 240, 0, 0, 240]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (label, sourceSize, alignment, zoom, points) in [
    (
      'top-aligned ultrawide banner',
      const Size(1900, 400),
      Alignment.topCenter,
      100,
      [
        (470, 5, greaterThan(230)),
        (470, 90, inInclusiveRange(50, 160)),
        (470, 100, lessThan(15)),
        (470, 102, 0),
      ],
    ),
    (
      'zoomed top-aligned ultrawide banner',
      const Size(1900, 400),
      Alignment.topCenter,
      125,
      [
        (2, 5, greaterThan(230)),
        (477, 5, greaterThan(230)),
        (470, 90, greaterThan(230)),
        (470, 115, inInclusiveRange(50, 160)),
        (470, 125, lessThan(25)),
        (470, 128, 0),
      ],
    ),
    (
      'offset portrait',
      const Size(240, 960),
      const Alignment(.5, 0),
      100,
      [
        (302, 150, 0),
        (305, 150, lessThan(45)),
        (313, 150, inInclusiveRange(60, 170)),
        (341, 2, greaterThan(230)),
        (370, 150, inInclusiveRange(50, 160)),
        (377, 150, lessThan(30)),
        (381, 150, 0),
      ],
    ),
  ]) {
    testWidgets('contain blends exposed artwork edges ($label)', (
      tester,
    ) async {
      const capture = ValueKey('banner-seam-capture');
      final bytes = img.encodePng(
        img.fill(
          img.Image(
            width: sourceSize.width.toInt(),
            height: sourceSize.height.toInt(),
          ),
          color: img.ColorRgb8(240, 0, 0),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: capture,
              child: SizedBox(
                width: 480,
                height: 300,
                child: ColoredBox(
                  color: Colors.black,
                  child: SeriesBackgroundArtwork(
                    bytes: bytes,
                    settings: SeriesBackgroundSettings(
                      fit: SeriesBackgroundFit.contain,
                      focalX: alignment.x,
                      focalY: alignment.y,
                      zoomPercent: zoom,
                    ),
                    blendExposedEdges: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _image(tester);
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(capture),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          for (final (x, y, expected) in points) {
            expect(
              pixels.getUint8((y * image.width + x) * 4),
              expected,
              reason: 'Artwork contribution at ($x, $y)',
            );
          }
        } finally {
          image.dispose();
        }
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('changing crop placement reuses one bounded preview frame', (
    tester,
  ) async {
    final bytes = _png(2400, 1200);
    await tester.pumpWidget(_host(bytes));
    final first = (await _image(tester)).clone();
    try {
      expect(first.width, 1024);
      expect(first.height, 512);
      await tester.pumpWidget(
        _host(
          bytes,
          settings: const SeriesBackgroundSettings(
            fit: SeriesBackgroundFit.contain,
            focalX: .8,
            focalY: -1,
            zoomPercent: 118,
          ),
        ),
      );
      await tester.pump();
      final render = tester.renderObject<RenderImage>(find.byType(RawImage));
      expect(render.image!.isCloneOf(first), isTrue);
      expect(render.fit, BoxFit.contain);
      expect(render.alignment, const Alignment(.8, -1));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      first.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'an animated candidate stays on its first frame without a ticker',
    (tester) async {
      final gif = img.GifEncoder();
      gif.addFrame(
        img.fill(
          img.Image(width: 24, height: 12),
          color: img.ColorRgb8(255, 0, 0),
        ),
        duration: 1,
      );
      gif.addFrame(
        img.fill(
          img.Image(width: 24, height: 12),
          color: img.ColorRgb8(0, 0, 255),
        ),
        duration: 1,
      );
      await tester.pumpWidget(_host(gif.finish()!));
      final first = (await _image(tester)).clone();
      try {
        final pixels = await tester.runAsync(
          () => first.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        expect(pixels!.getUint8(0), greaterThan(200));
        expect(pixels.getUint8(2), lessThan(50));
        await tester.pump(const Duration(seconds: 2));
        final current = tester.renderObject<RenderImage>(find.byType(RawImage));
        expect(current.image!.isCloneOf(first), isTrue);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      } finally {
        first.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('a newer candidate cannot be replaced by an earlier decode', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_png(2400, 1200)));
    await tester.pumpWidget(_host(_png(40, 120)));
    final current = await _image(tester);
    expect(current.width, 40);
    expect(current.height, 120);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    final settled = tester.renderObject<RenderImage>(find.byType(RawImage));
    expect(settled.image!.width, 40);
    expect(settled.image!.height, 120);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [(0, 0), (32769, 1)]) {
    testWidgets(
      'invalid preview ${size.$1}x${size.$2} uses the quiet fallback',
      (tester) async {
        final bytes = size.$1 == 0 ? Uint8List(0) : _png(size.$1, size.$2);
        await tester.pumpWidget(_host(bytes));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(RawImage), findsNothing);
        expect(
          find.byKey(const ValueKey('series-background-gradient')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

Widget _host(
  Uint8List bytes, {
  SeriesBackgroundSettings settings = const SeriesBackgroundSettings(),
}) => MaterialApp(
  theme: CNTheme.light(),
  home: Scaffold(
    body: SizedBox(
      width: 600,
      height: 300,
      child: SeriesBackdrop(
        textEdge: .65,
        selection: SeriesBackgroundSelection(
          mode: SeriesBackgroundMode.image,
          settings: settings,
        ),
        bytes: bytes,
      ),
    ),
  ),
);

Uint8List _png(int width, int height) => img.encodePng(
  img.fill(
    img.Image(width: width, height: height),
    color: img.ColorRgb8(120, 180, 220),
  ),
);

Future<ui.Image> _image(WidgetTester tester) async {
  ui.Image? image;
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
      if (find.byType(RawImage).evaluate().isNotEmpty) {
        image = tester.renderObject<RenderImage>(find.byType(RawImage)).image;
        if (image != null) return;
      }
    }
  });
  expect(image, isNotNull, reason: 'The bounded first frame should resolve');
  return image!;
}
