import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_reader/src/reader_line_enhancement.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'line enhancement tiers preserve alpha and keep their recorded strength',
    () async {
      final painter = await ReaderLinePainter.load();
      expect(
        painter,
        isNotNull,
        reason: 'reader shader asset loads from its package',
      );
      final source = await _pixels([
        for (final gray in [0, 0, 64, 191, 255, 255]) ...[
          gray,
          gray,
          gray,
          255,
        ],
        15,
        52,
        94,
        128,
      ]);
      addTearDown(source.dispose);
      final replacement = await _pixels([240, 32, 16, 255]);
      addTearDown(replacement.dispose);

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      painter!.paint(
        canvas: canvas,
        image: source,
        source: const ui.Rect.fromLTWH(0, 0, 7, 1),
        destination: const ui.Rect.fromLTWH(2, 0, 7, 1),
      );
      painter.paint(
        canvas: canvas,
        image: source,
        source: const ui.Rect.fromLTWH(2, 0, 1, 1),
        destination: const ui.Rect.fromLTWH(0, 1, 1, 1),
      );
      painter.paint(
        canvas: canvas,
        image: replacement,
        source: const ui.Rect.fromLTWH(0, 0, 1, 1),
        destination: const ui.Rect.fromLTWH(1, 1, 1, 1),
      );
      painter.paint(
        canvas: canvas,
        image: source,
        source: const ui.Rect.fromLTWH(0, 0, 7, 1),
        destination: const ui.Rect.fromLTWH(2, 2, 7, 1),
        enhancement: ReaderLineEnhancement.strong,
      );
      painter.paint(
        canvas: canvas,
        image: source,
        source: const ui.Rect.fromLTWH(0, 0, 7, 1),
        destination: const ui.Rect.fromLTWH(2, 3, 7, 1),
        enhancement: ReaderLineEnhancement.off,
      );
      painter.dispose();
      painter.paint(
        canvas: canvas,
        image: source,
        source: const ui.Rect.fromLTWH(0, 0, 7, 1),
        destination: const ui.Rect.fromLTWH(2, 1, 7, 1),
      );
      final picture = recorder.endRecording();
      addTearDown(picture.dispose);
      final raster = await picture.toImage(9, 4);
      addTearDown(raster.dispose);
      final rgba = (await raster.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      List<int> pixel(int x, int y) {
        final offset = (y * raster.width + x) * 4;
        return rgba.sublist(offset, offset + 4);
      }

      for (final row in [0, 2, 3]) {
        expect(pixel(0, row), [0, 0, 0, 0]);
        expect(pixel(2, row), [0, 0, 0, 255]);
        expect(pixel(7, row), [255, 255, 255, 255]);
        expect(pixel(8, row), [15, 52, 94, 128]);
      }
      expect(pixel(4, 0), [56, 56, 56, 255]);
      expect(pixel(5, 0), [199, 199, 199, 255]);
      expect(64 - pixel(4, 2).first, greaterThanOrEqualTo(16));
      expect(pixel(5, 2).first - 191, greaterThanOrEqualTo(16));
      expect(pixel(4, 3), [64, 64, 64, 255]);
      expect(pixel(5, 3), [191, 191, 191, 255]);
      expect(pixel(0, 1), [64, 64, 64, 255]);
      expect(pixel(1, 1), [240, 32, 16, 255]);
      expect(pixel(4, 1), [64, 64, 64, 255]);
      expect(pixel(5, 1), [191, 191, 191, 255]);
    },
  );
}

Future<ui.Image> _pixels(List<int> rgba) {
  final result = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    Uint8List.fromList(rgba),
    rgba.length ~/ 4,
    1,
    ui.PixelFormat.rgba8888,
    result.complete,
  );
  return result.future;
}
