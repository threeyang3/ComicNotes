import 'dart:io';
import 'dart:typed_data';

import 'random_access_data_source.dart';

class LocalFileDataSource implements SynchronousRandomAccessDataSource {
  LocalFileDataSource._(this._file, this._handle, this._length);

  final File _file;
  final RandomAccessFile _handle;
  final int _length;
  bool _closed = false;
  bool _closing = false;
  Future<void> _readQueue = Future<void>.value();

  static Future<LocalFileDataSource> open(String path) async {
    final file = File(path);
    final handle = await file.open();
    try {
      final length = await handle.length();
      return LocalFileDataSource._(file, handle, length);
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
  Future<Uint8List> read(int offset, int length) {
    if (_closing || _closed) throw StateError('Data source is closed');
    _validateRange(offset, length);
    final operation = _readQueue.then((_) async {
      _ensureOpen();
      await _handle.setPosition(offset);
      return _handle.read(length);
    });
    _readQueue = operation.then<void>((_) {}, onError: (_) {});
    return operation;
  }

  @override
  Uint8List readSync(int offset, int length) {
    _ensureOpen();
    _validateRange(offset, length);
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
    if (offset < 0 ||
        length < 0 ||
        offset > _length ||
        length > _length - offset) {
      throw RangeError(
        'Read range [$offset, ${offset + length}) exceeds $_length bytes',
      );
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}
