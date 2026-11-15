import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Copy the excerpt itself, never a local file path or display thumbnail.
class NoteImageClipboard {
  const NoteImageClipboard({
    MethodChannel channel = const MethodChannel('comicnotes/image-clipboard'),
  }) : _channel = channel;
  final MethodChannel _channel;

  static bool get supported =>
      !kIsWeb &&
      const {
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }.contains(defaultTargetPlatform);

  Future<void> copy(Uint8List pngBytes) async {
    if (!supported) throw UnsupportedError('当前平台尚不支持复制笔记图片');
    if (pngBytes.isEmpty) {
      throw ArgumentError.value(pngBytes.length, 'pngBytes', '笔记图片为空');
    }
    // The iPad bridge also checks the PNG dimensions before touching UIPasteboard.
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        pngBytes.length > 64 * 1024 * 1024) {
      throw const FormatException('图片超过 iPad 复制大小限制，请使用导出或较小的选区。');
    }
    await _channel.invokeMethod<void>('writeImage', {'png': pngBytes});
  }
}
