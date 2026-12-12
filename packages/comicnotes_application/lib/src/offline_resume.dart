import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';

/// A chunked SHA-256 conversion emits exactly one digest on close.
final class OfflineDigestSink implements Sink<Digest> {
  late final Digest value;

  @override
  void add(Digest digest) => value = digest;

  @override
  void close() {}
}

/// Disposable metadata for a flushed prefix of an owned staging file.
/// Source/account/locator values enter only the binding digest, never this file.
final class OfflineResumeCheckpoint {
  const OfflineResumeCheckpoint({
    required this.binding,
    required this.representation,
    required this.size,
    required this.blockSize,
    required this.written,
    required this.chain,
    required this.updatedAt,
  });

  static const maximumBlockSize = 4 * 1024 * 1024;
  static final initialChain = digest('manjian-offline-prefix-v1');
  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  final String binding, representation, chain;
  final int size, blockSize, written;
  final DateTime updatedAt;

  static String digest(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();

  factory OfflineResumeCheckpoint.decode(String text) {
    final value = jsonDecode(text);
    if (value is! Map ||
        value.length != 9 ||
        value['format'] != 'manjian-offline-prefix' ||
        value['version'] != 1 ||
        value['binding'] is! String ||
        !_digest.hasMatch(value['binding'] as String) ||
        value['representation'] is! String ||
        !_digest.hasMatch(value['representation'] as String) ||
        value['chain'] is! String ||
        !_digest.hasMatch(value['chain'] as String) ||
        value['size'] is! int ||
        (value['size'] as int) <= 0 ||
        value['blockSize'] is! int ||
        (value['blockSize'] as int) <= 0 ||
        (value['blockSize'] as int) > maximumBlockSize ||
        value['written'] is! int ||
        (value['written'] as int) <= 0 ||
        (value['written'] as int) > (value['size'] as int) ||
        ((value['written'] as int) != value['size'] &&
            (value['written'] as int) % (value['blockSize'] as int) != 0) ||
        value['updatedAt'] is! String) {
      throw const FormatException('Invalid offline checkpoint');
    }
    final time = DateTime.tryParse(value['updatedAt'] as String);
    if (time == null || !time.isUtc) {
      throw const FormatException('Invalid offline checkpoint time');
    }
    return OfflineResumeCheckpoint(
      binding: value['binding'] as String,
      representation: value['representation'] as String,
      size: value['size'] as int,
      blockSize: value['blockSize'] as int,
      written: value['written'] as int,
      chain: value['chain'] as String,
      updatedAt: time,
    );
  }

  String encode() => jsonEncode({
    'format': 'manjian-offline-prefix',
    'version': 1,
    'binding': binding,
    'representation': representation,
    'size': size,
    'blockSize': blockSize,
    'written': written,
    'chain': chain,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  });

  bool expired(DateTime now, Duration maximumAge) =>
      now.difference(updatedAt) > maximumAge ||
      updatedAt.difference(now) > const Duration(minutes: 5);

  OfflineResumeCheckpoint append(List<int> chunk, DateTime now) {
    final expected = size - written < blockSize ? size - written : blockSize;
    if (chunk.isEmpty || chunk.length != expected) {
      throw StateError('Checkpoint blocks must have exact bounds');
    }
    return OfflineResumeCheckpoint(
      binding: binding,
      representation: representation,
      size: size,
      blockSize: blockSize,
      written: written + chunk.length,
      chain: _nextChain(chain, chunk),
      updatedAt: now.toUtc(),
    );
  }

  Future<bool> verifyPrefix(
    OfflineFiles files,
    String staging, {
    required CancellationToken cancellation,
    required void Function(List<int>) onBytes,
  }) async {
    var actual = initialChain;
    var count = 0;
    await for (final chunk in files.readPrefix(
      staging,
      written,
      chunkSize: blockSize,
    )) {
      cancellation.throwIfCancelled();
      count += chunk.length;
      actual = _nextChain(actual, chunk);
      onBytes(chunk);
    }
    cancellation.throwIfCancelled();
    return count == written && actual == chain;
  }

  static String _nextChain(String previous, List<int> bytes) {
    // Preserve the v1 digest of UTF-8(previous) followed by the exact block,
    // without allocating a second copy of every downloaded or resumed block.
    final result = OfflineDigestSink();
    sha256.startChunkedConversion(result)
      ..add(utf8.encode(previous))
      ..add(bytes)
      ..close();
    return result.value.toString();
  }
}
