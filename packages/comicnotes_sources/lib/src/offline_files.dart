import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

class OfflineWriter {
  OfflineWriter(this.handle);
  final RandomAccessFile handle;
  Future<void> write(Uint8List bytes) async {
    await handle.writeFrom(bytes);
  }

  Future<void> flush() async {
    await handle.flush();
  }

  Future<void> close() => handle.close();
}

typedef OfflineLocationResolver = Future<String?> Function(String locationId);

/// The selected directory or its authorization is temporarily unavailable.
final class OfflineLocationUnavailable implements Exception {
  const OfflineLocationUnavailable();
}

/// Opens only internal artifact paths. The resolver returns an authorized,
/// canonical directory for each selected location, including previous ones.
class OfflineFiles {
  OfflineFiles(String root, {this.resolveLocation})
    : root = p.normalize(p.absolute(root));

  final String root;
  final OfflineLocationResolver? resolveLocation;

  static const _uuid =
      r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
  static final _relativePattern = RegExp(
    r'^(?:locations/(' +
        _uuid +
        r')/)?(?:(staging)/([0-9a-f-]{36})\.part|(objects)/([0-9a-f-]{36})\.cbz)$',
  );

  Future<String> path(String relative) async => (await _resolve(relative)).path;

  Future<({String path, String? authorizedRoot})> _resolve(
    String relative,
  ) async {
    final location = _parse(relative);
    final id = location.locationId;
    final String? authorizedRoot;
    if (id == null) {
      authorizedRoot = null;
    } else {
      final folder = await resolveLocation?.call(id);
      if (folder == null ||
          !p.isAbsolute(folder) ||
          await FileSystemEntity.type(folder, followLinks: false) !=
              FileSystemEntityType.directory) {
        throw const OfflineLocationUnavailable();
      }
      authorizedRoot = p.normalize(folder);
    }
    final directory = authorizedRoot == null
        ? root
        : p.join(authorizedRoot, 'Manjian Downloads', id);
    final full = p.join(directory, location.relative);
    var current = p.rootPrefix(full);
    final pieces = p.split(full).skip(1).toList();
    for (var i = 0; i < pieces.length; i++) {
      current = p.join(current, pieces[i]);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      if (type !=
          (i == pieces.length - 1
              ? FileSystemEntityType.file
              : FileSystemEntityType.directory)) {
        throw StateError('unsafePath');
      }
    }
    return (path: full, authorizedRoot: authorizedRoot);
  }

  static ({String? locationId, String relative, String id, bool staging})
  _parse(String relative) {
    final match = _relativePattern.firstMatch(relative);
    if (match == null || match.end != relative.length) {
      throw StateError('unsafePath');
    }
    final locationId = match[1];
    final isStaging = match[2] != null;
    return (
      locationId: locationId,
      relative: locationId == null
          ? relative
          : relative.substring('locations/$locationId/'.length),
      id: (isStaging ? match[3] : match[5])!,
      staging: isStaging,
    );
  }

  Future<String> _prepare(String relative) async {
    final resolved = await _resolve(relative);
    final authorizedRoot = resolved.authorizedRoot;
    final parent = p.dirname(resolved.path);
    if (authorizedRoot == null) {
      await Directory(parent).create(recursive: true);
    } else {
      // An absent provider/mount must not be recreated as a local path.
      var current = authorizedRoot;
      for (final segment in p.split(p.relative(parent, from: authorizedRoot))) {
        current = p.join(current, segment);
        final type = await FileSystemEntity.type(current, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          await Directory(current).create();
        }
        if (await FileSystemEntity.type(current, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw StateError('unsafePath');
        }
      }
    }
    return path(relative);
  }

  Future<OfflineWriter> create(String relative) async {
    final full = await _prepare(relative);
    await File(full).create(exclusive: true);
    return OfflineWriter(await File(full).open(mode: FileMode.writeOnly));
  }

  Future<int?> length(String relative) async {
    final full = await path(relative);
    try {
      return await File(full).length();
    } on FileSystemException catch (e) {
      if (_missing(e)) {
        if (_parse(relative).locationId != null) await path(relative);
        return null;
      }
      rethrow;
    }
  }

  Stream<List<int>> read(
    String relative, {
    int chunkSize = 1024 * 1024,
  }) async* {
    final handle = await File(await path(relative)).open();
    try {
      while (true) {
        final b = await handle.read(chunkSize);
        if (b.isEmpty) break;
        yield b;
      }
    } finally {
      await handle.close();
    }
  }

  /// Darwin's exclusive rename works across the supported Apple filesystems
  /// even when a selected filesystem declines to create hard links.
  bool movesStagingOnPublish(String target) =>
      _parse(target).locationId != null && (Platform.isMacOS || Platform.isIOS);

  Future<void> publish(String staging, String target) async {
    final stage = _parse(staging), object = _parse(target);
    if (!stage.staging ||
        object.staging ||
        stage.id != object.id ||
        stage.locationId != object.locationId) {
      throw StateError('unsafePath');
    }
    final to = await _prepare(target);
    final from = await path(staging);
    final a = from.toNativeUtf8(), b = to.toNativeUtf8();
    try {
      if (movesStagingOnPublish(target)) {
        final rename = DynamicLibrary.process()
            .lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
              int Function(Pointer<Utf8>, Pointer<Utf8>, int)
            >('renamex_np');
        final errno = DynamicLibrary.process()
            .lookupFunction<
              Pointer<Int32> Function(),
              Pointer<Int32> Function()
            >('__error');
        const renameExclusive = 0x00000004;
        if (rename(a, b, renameExclusive) != 0) {
          throw FileSystemException(
            'Offline publication failed',
            to,
            OSError('Exclusive rename failed', errno().value),
          );
        }
      } else {
        // Keep the default staging hard link until final ownership is stored.
        if (!Platform.isMacOS && !Platform.isIOS && !Platform.isLinux) {
          throw UnsupportedError('POSIX offline publication');
        }
        final link = DynamicLibrary.process()
            .lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
              int Function(Pointer<Utf8>, Pointer<Utf8>)
            >('link');
        if (link(a, b) != 0) {
          throw const FileSystemException('Offline publication failed');
        }
      }
    } finally {
      malloc.free(a);
      malloc.free(b);
    }
  }

  Future<void> delete(String relative) async {
    final full = await path(relative);
    try {
      await File(full).delete();
    } on FileSystemException catch (e) {
      if (!_missing(e)) rethrow;
      if (_parse(relative).locationId != null) await path(relative);
    }
  }

  static bool _missing(FileSystemException error) =>
      error.osError?.errorCode == 2 || error.osError?.errorCode == 20;
}
