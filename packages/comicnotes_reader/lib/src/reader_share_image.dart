import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Encodes one original page or a left-to-right pair without screen overlays.
Future<Uint8List> encodeReaderShareImage(List<Uint8List> pages) async {
  final buffers = <ui.ImmutableBuffer>[];
  final descriptors = <ui.ImageDescriptor>[];
  final images = <ui.Image>[];
  try {
    for (final page in pages) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(page);
      buffers.add(buffer);
      descriptors.add(await ui.ImageDescriptor.encoded(buffer));
    }
    final width = descriptors.fold(0, (sum, page) => sum + page.width);
    final height = descriptors.map((page) => page.height).reduce(math.max);
    // Keep normal pages at their original size. Bound unusually large pages
    // before decoding and compositing to keep the reader responsive.
    final scale = math.min(
      1.0,
      math.min(
        8192 / math.max(width, height),
        math.sqrt(24000000 / (width * height)),
      ),
    );
    for (final descriptor in descriptors) {
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).floor()),
        targetHeight: math.max(1, (descriptor.height * scale).floor()),
      );
      try {
        images.add((await codec.getNextFrame()).image);
      } finally {
        codec.dispose();
      }
    }

    if (images.length == 1) return await _png(images.single);
    final mergedWidth = images.fold(0, (sum, page) => sum + page.width);
    final mergedHeight = images.map((page) => page.height).reduce(math.max);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    var x = 0.0;
    for (final page in images) {
      canvas.drawImage(
        page,
        ui.Offset(x, (mergedHeight - page.height) / 2),
        ui.Paint(),
      );
      x += page.width;
    }
    final picture = recorder.endRecording();
    try {
      final merged = await picture.toImage(mergedWidth, mergedHeight);
      try {
        return await _png(merged);
      } finally {
        merged.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    for (final image in images) {
      image.dispose();
    }
    for (final descriptor in descriptors) {
      descriptor.dispose();
    }
    for (final buffer in buffers) {
      buffer.dispose();
    }
  }
}

Future<Uint8List> _png(ui.Image image) async {
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  if (bytes == null) throw StateError('Could not encode reader image');
  return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
}
