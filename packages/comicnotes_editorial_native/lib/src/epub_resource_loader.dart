import 'dart:async';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';

/// A single unpacked EPUB member. The application retains archive ownership.
class NativeEpubResource {
  const NativeEpubResource({required this.bytes, required this.mimeType});

  final Uint8List bytes;
  final String mimeType;
}

/// The only entry point from WebKit into the archive. Both native subresource
/// loads and EPUB.js' XML requests use this same allowlisted, bounded path.
class EpubResourceLoader {
  EpubResourceLoader({
    required this.session,
    required this.readResource,
    AssetBundle? assets,
  }) : _assets = assets ?? rootBundle;

  static const maximumResourceBytes = 32 * 1024 * 1024;
  static const maximumActiveReads = 4;
  static const maximumWaitingReads = 64;
  static const _assetRoot = 'packages/comicnotes_editorial_native/assets/epub/';
  static const _assetsByPath = <String, String>{
    'index.html': 'text/html',
    'reader.js': 'text/javascript',
    'reader_interactions.js': 'text/javascript',
    'epub-0.3.93.min.js': 'text/javascript',
  };

  final String session;
  Future<NativeEpubResource> Function(String path) readResource;
  final AssetBundle _assets;
  final Set<Future<void>> _active = {};
  final List<Completer<void>> _waiting = [];
  int _occupied = 0;
  bool _closed = false;

  Future<NativeEpubResource> readUrl(String value) async {
    if (_closed) throw StateError(tr('EPUB 阅读已关闭。'));
    final segments = resourceSegments(value, session);
    if (_occupied >= maximumActiveReads) {
      if (_waiting.length >= maximumWaitingReads) {
        throw FormatException(tr('EPUB 同时请求的资源过多。'));
      }
      final waiter = Completer<void>();
      _waiting.add(waiter);
      await waiter.future;
    } else {
      _occupied++;
    }
    if (_closed) throw StateError(tr('EPUB 阅读已关闭。'));
    final done = Completer<void>();
    _active.add(done.future);
    try {
      final NativeEpubResource resource;
      if (segments.first == 'reader') {
        if (segments.length != 2 || !_assetsByPath.containsKey(segments.last)) {
          throw FormatException(tr('未知的 EPUB 阅读器资源。'));
        }
        final data = await _assets.load('$_assetRoot${segments.last}');
        resource = NativeEpubResource(
          bytes: data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          ),
          mimeType: _assetsByPath[segments.last]!,
        );
      } else {
        resource = await readResource(segments.skip(1).join('/'));
      }
      if (_closed) throw StateError(tr('EPUB 阅读已关闭。'));
      if (resource.bytes.length > maximumResourceBytes ||
          resource.mimeType.isEmpty ||
          resource.mimeType.length > 128 ||
          resource.mimeType.contains(RegExp(r'[\r\n\x00]'))) {
        throw FormatException(tr('EPUB 资源过大或类型无效。'));
      }
      return resource;
    } finally {
      _active.remove(done.future);
      done.complete();
      if (!_closed && _waiting.isNotEmpty) {
        // Transfer the slot to the oldest waiter before it resumes; a fresh
        // request cannot take the same slot in the intervening microtask.
        _waiting.removeAt(0).complete();
      } else {
        _occupied--;
      }
    }
  }

  /// URI.pathSegments decodes once. A decoded separator or dot component is
  /// rejected before the archive sees it; a literal '%' is never decoded again.
  static List<String> resourceSegments(String value, String session) {
    if (value.length > 16384) throw FormatException(tr('EPUB 资源路径过长。'));
    final uri = Uri.parse(value);
    if (uri.scheme != 'manjian-epub' ||
        uri.host != session ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/')) {
      throw FormatException(tr('EPUB 资源不属于当前书籍。'));
    }
    final segments = uri.pathSegments;
    if (segments.length < 2 ||
        !{'reader', 'book'}.contains(segments.first) ||
        segments.any(
          (part) =>
              part.isEmpty ||
              part == '.' ||
              part == '..' ||
              part.contains('/') ||
              part.contains('\\') ||
              part.contains(RegExp(r'[\x00-\x1f\x7f]')),
        )) {
      throw FormatException(tr('EPUB 资源路径无效。'));
    }
    return segments;
  }

  /// Waits for all archive reads already in flight before the app closes its
  /// document lease. Queued requests never start after this call.
  Future<void> close() async {
    _closed = true;
    for (final waiter in _waiting) {
      waiter.completeError(StateError(tr('EPUB 阅读已关闭。')));
    }
    _waiting.clear();
    await Future.wait(_active.toList());
  }
}
