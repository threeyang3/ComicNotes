import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Copies the full excerpt as native image data, suitable for pasting into
/// other desktop apps. This does not copy a file path or a thumbnail.
class NoteImageClipboard {
  const NoteImageClipboard({
    MethodChannel channel = const MethodChannel('comicnotes/image-clipboard'),
  }) : _channel = channel;

  final MethodChannel _channel;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  Future<void> copy(Uint8List pngBytes) async {
    if (!supported) {
      throw UnsupportedError('当前平台尚不支持复制笔记图片');
    }
    if (pngBytes.isEmpty) {
      throw ArgumentError.value(pngBytes, 'pngBytes', '笔记图片为空');
    }
    await _channel.invokeMethod<void>('writeImage', {'png': pngBytes});
  }
}
