import 'dart:io';
import 'dart:typed_data';

import 'cancellation.dart';
import 'random_access_data_source.dart';

class LocalFileDataSource
    implements
        SynchronousRandomAccessDataSource,
        CancellableRandomAccessDataSource {
  LocalFileDataSource._(
    this._file,
    this._handle,
    this._length,
    this.openingStat,
  );

  final File _file;
  final RandomAccessFile _handle;
  final int _length;

  /// Path metadata observed immediately before opening the file handle.
  /// Null reads as an unverified stamp if the path stat and handle disagree.
  final FileStat? openingStat;
  bool _closed = false;
  bool _closing = false;
  Future<void> _readQueue = Future<void>.value();

  static Future<LocalFileDataSource> open(String path) async {
    final file = File(path);
    final stat = await file.stat();
    final handle = await file.open();
    try {
      final length = await handle.length();
      return LocalFileDataSource._(
        file,
        handle,
        length,
        stat.type == FileSystemEntityType.file && stat.size == length
            ? stat
            : null,
      );
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  @override
  String get identifier => _file.path;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => lengthSync;

  @override
  int get lengthSync {
    _ensureOpen();
    return _length;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) {
    if (_closing || _closed) throw StateError('Data source is closed');
    cancellation?.throwIfCancelled();
    _validateRange(offset, maxLength);
    final operation = _readQueue.then((_) async {
      cancellation?.throwIfCancelled();
      _ensureOpen();
      if (offset == _length || maxLength == 0) return Uint8List(0);
      await _handle.setPosition(offset);
      final bytes = await _handle.read(maxLength);
      cancellation?.throwIfCancelled();
      return bytes;
    });
    _readQueue = operation.then<void>((_) {}, onError: (_) {});
    return operation;
  }

  @override
  Uint8List readSync(int offset, int length) {
    _ensureOpen();
    _validateRange(offset, length);
    if (offset == _length || length == 0) return Uint8List(0);
    _handle.setPositionSync(offset);
    return _handle.readSync(length);
  }

  @override
  Future<void> close() async {
    if (_closed || _closing) return;
    _closing = true;
    await _readQueue;
    _closed = true;
    await _handle.close();
  }

  void _validateRange(int offset, int length) {
    if (offset < 0 || length < 0 || offset > _length) {
      throw RangeError(
        'Read range [$offset, ${offset + length}) exceeds $_length bytes',
      );
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}
