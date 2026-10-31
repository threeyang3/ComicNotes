import 'dart:typed_data';

abstract interface class RandomAccessDataSource {
  String get identifier;
  bool get supportsRandomAccess;
  Future<int> length();
  Future<Uint8List> read(int offset, int length);
  Future<void> close();
}

/// Synchronous reads are needed by archive parsers that expose a synchronous
/// random-access stream. Async sources can provide this through a bounded cache.
abstract interface class SynchronousRandomAccessDataSource
    implements RandomAccessDataSource {
  int get lengthSync;
  Uint8List readSync(int offset, int length);
}
