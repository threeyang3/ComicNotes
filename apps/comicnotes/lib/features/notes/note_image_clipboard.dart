import 'dart:io';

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
      (Platform.isAndroid ||
          const {
            TargetPlatform.macOS,
            TargetPlatform.windows,
            TargetPlatform.iOS,
          }.contains(defaultTargetPlatform));

  Future<void> copy(Uint8List pngBytes) async {
    if (!supported) throw UnsupportedError('当前平台尚不支持复制笔记图片');
    if (pngBytes.isEmpty) {
      throw ArgumentError.value(pngBytes.length, 'pngBytes', '笔记图片为空');
    }
    if ((Platform.isAndroid || defaultTargetPlatform == TargetPlatform.iOS) &&
        pngBytes.length > 64 * 1024 * 1024) {
      throw const FormatException('图片超过复制大小限制，请使用导出或较小的选区。');
    }
    await _channel.invokeMethod<void>('writeImage', {'png': pngBytes});
  }
}
