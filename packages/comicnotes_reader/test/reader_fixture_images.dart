import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_reader/src/reader_image.dart';
import 'package:flutter/painting.dart';

// Widget tests pump a fake clock. Prepare the fixture's actual viewport keys
// so the engine's real-time decoder can settle independently of that clock.
Future<void> prepareReaderFixtureImages(
  Iterable<Uint8List> images,
  Size viewport, {
  double pixelRatio = 1,
  bool pairs = true,
  bool split = false,
  bool rotations = false,
  bool fitModes = false,
  bool continuous = false,
}) async {
  final targets = {
    for (final rotated in [false, if (rotations) true]) ...{
      for (final fit in [
        BoxFit.contain,
        if (fitModes) ...[BoxFit.fitWidth, BoxFit.fitHeight],
      ])
        for (final count in [1, if (pairs) 2])
          for (final splitWide in [false, if (count == 1 && split) true])
            readerViewportDecode(
              Size(viewport.width / count, viewport.height),
              devicePixelRatio: pixelRatio,
              fit: fit,
              rotated: rotated,
              splitWide: splitWide,
            ),
      if (continuous)
        readerViewportDecode(
          Size(viewport.width.clamp(0, 1100), 0),
          devicePixelRatio: pixelRatio,
          fit: BoxFit.fitWidth,
          rotated: rotated,
        ),
    },
  };
  for (final bytes in images.toSet()) {
    for (final target in targets) {
      final stream = readerViewportImageProvider(
        bytes,
        target,
      ).resolve(ImageConfiguration.empty);
      final decoded = Completer<void>();
      final listener = ImageStreamListener(
        (info, _) {
          info.dispose();
          if (!decoded.isCompleted) decoded.complete();
        },
        onError: (error, stack) {
          if (!decoded.isCompleted) decoded.completeError(error, stack);
        },
      );
      stream.addListener(listener);
      try {
        await decoded.future.timeout(const Duration(seconds: 5));
      } finally {
        stream.removeListener(listener);
      }
    }
  }
}
