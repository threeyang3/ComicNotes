import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:file_selector/file_selector.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../features/sync/portable_file_folder.dart';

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
    File? desktopPreferences,
  }) : _channel = channel,
       _desktopPreferences = desktopPreferences;

  final MethodChannel _channel;
  final File? _desktopPreferences;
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
      final preferences = _desktopPreferences;
      if (preferences == null) {
        _read(await _channel.invokeMapMethod<String, Object?>('restore'));
      } else if (await preferences.exists()) {
        final value = jsonDecode(await preferences.readAsString());
        if (value is! Map<String, Object?>) throw const FormatException();
        _read(value);
      }
    } on PlatformException {
      _message = tr('无法恢复自选文件夹授权。');
    } on MissingPluginException {
      return;
    } on FormatException {
      _message = tr('无法读取自选文件夹设置。');
    } on FileSystemException {
      _message = tr('无法读取自选文件夹设置。');
    }
    notifyListeners();
  }

  Future<String?> resolveDownload(String id) async {
    if (_downloads[id]?.path case final current?) {
      if (await Directory(current).exists()) return current;
    }
    if (_desktopPreferences != null) return null;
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
  ) async {
    if (_desktopPreferences != null) {
      final location = _notes;
      if (location?.id != locationId || location?.path == null) return false;
      return PortableFileFolder(
        location!.path!,
      ).replaceIfMatches(path, expected, replacement);
    }
    return await _channel.invokeMethod<bool>('replaceNoteIfMatches', {
          'locationId': locationId,
          'path': path,
          'expected': expected,
          'replacement': replacement,
        }) ??
        false;
  }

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
      final preferences = _desktopPreferences;
      if (preferences == null) {
        await _channel.invokeMethod<Object?>(method, purpose.name);
        _read(await _channel.invokeMapMethod<String, Object?>('restore'));
      } else {
        await _changeDesktop(preferences, purpose, choose: method == 'choose');
      }
    } on PlatformException catch (error) {
      _message = acceptable.contains(error.code)
          ? tr('所选文件夹暂时不可写，请重新选择。')
          : tr('无法更新文件夹设置，请稍后重试。');
    } on FileSystemException {
      _message = tr('所选文件夹暂时不可写，请重新选择。');
    } on MissingPluginException {
      _message = tr('当前平台无法使用自选文件夹。');
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _changeDesktop(
    File preferences,
    LibraryFolderPurpose purpose, {
    required bool choose,
  }) async {
    final current = purpose == LibraryFolderPurpose.downloads
        ? downloads
        : _notes;
    LibraryFolderLocation? selected;
    if (choose) {
      final path = await getDirectoryPath(
        confirmButtonText: tr('选择文件夹'),
        initialDirectory: current?.path,
      );
      if (path == null) return;
      final directory = Directory(await Directory(path).resolveSymbolicLinks());
      final probe = await directory.createTemp('.manjian-check-');
      await probe.delete();
      final remembered = [..._downloads.values, ?_notes]
          .where(
            (entry) =>
                entry.path != null && p.equals(entry.path!, directory.path),
          )
          .firstOrNull;
      selected =
          remembered ??
          LibraryFolderLocation(
            generateUuidV4(),
            p.basename(directory.path),
            directory.path,
          );
    }
    final chooseDownloads = purpose == LibraryFolderPurpose.downloads;
    final nextDownloads = {..._downloads};
    if (chooseDownloads && selected != null) {
      nextDownloads[selected.id] = selected;
    }
    final state = <String, Object?>{
      'activeDownloadId': chooseDownloads ? selected?.id : _activeDownloadId,
      'downloads': nextDownloads.values.map(_encode).toList(),
      'notes': _encode(chooseDownloads ? _notes : selected),
    };
    final staged = File('${preferences.path}.tmp');
    try {
      await staged.writeAsString(jsonEncode(state), flush: true);
      await staged.rename(preferences.path);
    } finally {
      if (await staged.exists()) await staged.delete();
    }
    _read(state);
  }

  static Map<String, String?>? _encode(LibraryFolderLocation? location) =>
      location == null
      ? null
      : {'id': location.id, 'name': location.name, 'path': location.path};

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
