import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:path/path.dart' as p;

import 'local_import_mode.dart';

class LocalImportDirectory {
  const LocalImportDirectory({
    required this.path,
    required this.mode,
    required this.recursive,
    this.publicationType,
    this.bookmark,
  });

  final String path;
  final LocalImportMode mode;
  final bool recursive;
  final PublicationType? publicationType;
  final Uint8List? bookmark;

  static LocalImportDirectory? fromJson(Object? value) {
    if (value is! Map ||
        value['path'] is! String ||
        !p.isAbsolute(value['path'] as String)) {
      return null;
    }
    final mode = LocalImportMode.values
        .where((mode) => mode.name == value['mode'])
        .singleOrNull;
    if (mode == null) return null;
    final bookmark = value['bookmark'];
    return LocalImportDirectory(
      path: value['path'] as String,
      mode: mode,
      recursive: value['recursive'] != false,
      publicationType: PublicationType.values
          .where((type) => type.name == value['publicationType'])
          .singleOrNull,
      bookmark: bookmark is String ? base64Decode(bookmark) : null,
    );
  }

  Map<String, Object?> toJson() => {
    'path': path,
    'mode': mode.name,
    'recursive': recursive,
    if (publicationType case final value?) 'publicationType': value.name,
    if (bookmark case final value?) 'bookmark': base64Encode(value),
  };
}

/// Keep native directory access local to this installation, outside the
/// synchronized library records.
class LocalImportDirectoryStore {
  LocalImportDirectoryStore(this.file) : _last = _read(file);

  final File? file;
  LocalImportDirectory? _last;
  LocalImportDirectory? get last => _last;

  static LocalImportDirectory? _read(File? file) {
    try {
      if (file == null || !file.existsSync()) return null;
      return LocalImportDirectory.fromJson(jsonDecode(file.readAsStringSync()));
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> remember(LocalImportDirectory value) async {
    final file = this.file;
    if (file != null) {
      await file.parent.create(recursive: true);
      final staged = File('${file.path}.${generateUuidV4()}.tmp');
      try {
        await staged.writeAsString(jsonEncode(value.toJson()), flush: true);
        await staged.rename(file.path);
      } finally {
        if (await staged.exists()) await staged.delete();
      }
    }
    _last = value;
  }
}
