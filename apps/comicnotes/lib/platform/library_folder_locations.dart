import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LibraryFolderLocation {
  const LibraryFolderLocation(this.id, this.name, this.path);
  final String id;
  final String name;

  /// A remembered folder may be disconnected or no longer authorized.
  final String? path;

  static LibraryFolderLocation? decode(Object? value) => switch (value) {
    {'id': final String id, 'name': final String name} => LibraryFolderLocation(
      id,
      name,
      value['path'] as String?,
    ),
    _ => null,
  };
}

enum LibraryFolderPurpose { downloads, notes }

class LibraryFolderLocations extends ChangeNotifier {
  LibraryFolderLocations({
    MethodChannel channel = const MethodChannel('comicnotes/library-folders'),
  }) : _channel = channel;

  final MethodChannel _channel;
  final _downloads = <String, LibraryFolderLocation>{};
  LibraryFolderLocation? _notes;
  String? _activeDownloadId;
  bool _busy = false;
  String? _message;

  bool get busy => _busy;
  String? get message => _message;
  String? get activeDownloadId => _activeDownloadId;
  LibraryFolderLocation? get downloads => _downloads[_activeDownloadId];
  LibraryFolderLocation? get notes => _notes;

  Future<void> restore() async {
    try {
      _read(await _channel.invokeMapMethod<String, Object?>('restore'));
    } on PlatformException {
      _message = '无法恢复自选文件夹授权。';
    } on MissingPluginException {
      return;
    }
    notifyListeners();
  }

  Future<String?> resolveDownload(String id) async {
    if (_downloads[id]?.path case final current?) {
      if (await Directory(current).exists()) return current;
    }
    try {
      final current = await _channel.invokeMapMethod<String, Object?>(
        'restore',
      );
      _read(current);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    return _downloads[id]?.path;
  }

  Future<bool> replaceNoteIfMatches(
    String locationId,
    List<String> path,
    Uint8List expected,
    Uint8List replacement,
  ) async =>
      await _channel.invokeMethod<bool>('replaceNoteIfMatches', {
        'locationId': locationId,
        'path': path,
        'expected': expected,
        'replacement': replacement,
      }) ??
      false;

  Future<void> choose(LibraryFolderPurpose purpose) => _change(
    'choose',
    purpose,
    acceptable: const {'folder_unavailable', 'folder_not_writable'},
  );

  Future<void> useDefault(LibraryFolderPurpose purpose) =>
      _change('useDefault', purpose);

  Future<void> _change(
    String method,
    LibraryFolderPurpose purpose, {
    Set<String> acceptable = const {},
  }) async {
    if (_busy) return;
    _busy = true;
    _message = null;
    notifyListeners();
    try {
      await _channel.invokeMethod<Object?>(method, purpose.name);
      _read(await _channel.invokeMapMethod<String, Object?>('restore'));
    } on PlatformException catch (error) {
      _message = acceptable.contains(error.code)
          ? '所选文件夹暂时不可写，请重新选择。'
          : '无法更新文件夹设置，请稍后重试。';
    } on MissingPluginException {
      _message = '当前平台无法使用自选文件夹。';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _read(Map<String, Object?>? result) {
    if (result == null) return;
    final downloads = result['downloads'];
    _downloads
      ..clear()
      ..addEntries([
        if (downloads is List<Object?>)
          for (final entry in downloads)
            if (LibraryFolderLocation.decode(entry) case final location?)
              MapEntry(location.id, location),
      ]);
    _activeDownloadId = result['activeDownloadId'] as String?;
    _notes = LibraryFolderLocation.decode(result['notes']);
  }
}
