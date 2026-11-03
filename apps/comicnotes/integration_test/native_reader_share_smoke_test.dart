import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/reader-share');

  testWidgets('native reader share rejects invalid image payloads', (
    tester,
  ) async {
    for (final method in ['shareImage', 'saveToPhotos']) {
      await expectLater(
        channel.invokeMethod<void>(method, {'png': Uint8List(8)}),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_image',
          ),
        ),
      );
    }
  });

  // macOS 12 uses a blocking native menu. Later versions show a popover.
  final major = int.tryParse(
    RegExp(
          r'^Version (\d+)',
        ).firstMatch(Platform.operatingSystemVersion)?.group(1) ??
        '',
  );
  testWidgets(
    'native reader share opens a system picker for image and text',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.pumpAndSettle();

      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(2, 2);
      picture.dispose();
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      await channel.invokeMethod<void>('shareImage', {
        'png': png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        'text': 'Synthetic reader share smoke test',
        'anchorX': 64.0,
        'anchorY': 60.0,
      });
      expect(tester.takeException(), isNull);
    },
    skip: major == null || major < 13,
  );
}
