import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Encodes oriented full pages in physical left-to-right order, without screen
/// overlays. Rotation is composed directly into the export, never into an
/// extra full-size intermediate image.
Future<Uint8List> encodeReaderShareImage(
  List<Uint8List> pages, {
  List<int>? quarterTurns,
}) async {
  if (pages.isEmpty ||
      (quarterTurns != null && quarterTurns.length != pages.length)) {
    throw ArgumentError('Each shared page needs one orientation');
  }
  final turns =
      quarterTurns?.map((turn) => turn % 4).toList() ??
      List.filled(pages.length, 0);
  final buffers = <ui.ImmutableBuffer>[];
  final descriptors = <ui.ImageDescriptor>[];
  final images = <ui.Image>[];
  try {
    for (final page in pages) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(page);
      buffers.add(buffer);
      descriptors.add(await ui.ImageDescriptor.encoded(buffer));
    }
    final widths = [
      for (var index = 0; index < descriptors.length; index++)
        turns[index].isOdd
            ? descriptors[index].height
            : descriptors[index].width,
    ];
    final heights = [
      for (var index = 0; index < descriptors.length; index++)
        turns[index].isOdd
            ? descriptors[index].width
            : descriptors[index].height,
    ];
    final width = widths.reduce((a, b) => a + b);
    final height = heights.reduce(math.max);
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

    if (images.length == 1 && turns.single == 0)
      return await _png(images.single);
    final renderedWidths = [
      for (var index = 0; index < images.length; index++)
        turns[index].isOdd ? images[index].height : images[index].width,
    ];
    final renderedHeights = [
      for (var index = 0; index < images.length; index++)
        turns[index].isOdd ? images[index].width : images[index].height,
    ];
    final mergedWidth = renderedWidths.reduce((a, b) => a + b);
    final mergedHeight = renderedHeights.reduce(math.max);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    var x = 0.0;
    for (var index = 0; index < images.length; index++) {
      final page = images[index];
      canvas.save();
      canvas.translate(x, (mergedHeight - renderedHeights[index]) / 2);
      switch (turns[index]) {
        case 1:
          canvas.translate(page.height.toDouble(), 0);
          canvas.rotate(math.pi / 2);
        case 2:
          canvas.translate(page.width.toDouble(), page.height.toDouble());
          canvas.rotate(math.pi);
        case 3:
          canvas.translate(0, page.width.toDouble());
          canvas.rotate(-math.pi / 2);
      }
      canvas.drawImage(page, ui.Offset.zero, ui.Paint());
      canvas.restore();
      x += renderedWidths[index];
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
