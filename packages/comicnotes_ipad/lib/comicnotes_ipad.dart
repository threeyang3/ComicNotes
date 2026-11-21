import 'package:flutter/services.dart';

/// Explicit Files transfers, not a pretend writable path into a File Provider.
/// Callers stage complete output and retain it until export finishes.
class IPadFileTransfer {
  const IPadFileTransfer({
    MethodChannel channel = const MethodChannel('comicnotes/ipad-files'),
  }) : _channel = channel;

  final MethodChannel _channel;

  Future<bool> exportDirectory(String path) async {
    if (!path.startsWith('/') || path.contains('\u0000')) {
      throw ArgumentError.value(
        path,
        'path',
        'Expected an absolute staged directory',
      );
    }
    return await _channel.invokeMethod<bool>('exportDirectory', path) ?? false;
  }

  Future<IPadImportedBackup?> importBackup({bool notesOnly = false}) async {
    final result = await _channel.invokeMapMethod<String, Object?>(
      notesOnly ? 'importNoteBackup' : 'importBackup',
    );
    if (result == null) return null;
    final path = result['path'];
    final token = result['token'];
    if (path is! String ||
        !path.startsWith('/') ||
        path.contains('\u0000') ||
        token is! String ||
        !RegExp(r'^[A-Za-z0-9-]{1,80}$').hasMatch(token)) {
      throw const FormatException('Invalid staged backup response');
    }
    return IPadImportedBackup._(path, token, _channel);
  }
}

/// A copy in the app's temporary area. Releasing it never deletes its source.
class IPadImportedBackup {
  IPadImportedBackup._(this.path, this._token, this._channel);
  final String path;
  final String _token;
  final MethodChannel _channel;
  bool _closed = false;
  Future<void>? _closing;

  Future<void> close() {
    if (_closed) return Future.value();
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await _channel.invokeMethod<void>('releaseImport', _token);
      _closed = true;
    } finally {
      _closing = null;
    }
  }
}
