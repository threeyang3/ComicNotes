import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

// Offline synthetic RGB images: seeded pixel texture, no unrelated padding.
Uint8List fixturePage(int pageIndex) {
  final random = Random(pageIndex + 1);
  final image = img.Image(width: 256, height: 128);
  for (final pixel in image) {
    pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
  }
  return Uint8List.fromList(img.encodePng(image));
}
