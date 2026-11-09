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

/// Only internal UUID paths, with every existing component checked without
/// following links. No directory scan or recursive cleanup is performed.
class OfflineFiles {
  OfflineFiles(String root) : root = p.normalize(p.absolute(root));
  final String root;
  Future<String> path(String relative) async {
    if (!RegExp(
      r'^(staging/[0-9a-f-]{36}\.part|objects/[0-9a-f-]{36}\.cbz)$',
    ).hasMatch(relative)) {
      throw StateError('unsafePath');
    }
    final full = p.join(root, relative);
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
    return full;
  }

  Future<OfflineWriter> create(String relative) async {
    final full = await path(relative);
    await Directory(p.dirname(full)).create(recursive: true);
    await path(relative);
    await File(full).create(exclusive: true);
    return OfflineWriter(await File(full).open(mode: FileMode.writeOnly));
  }

  Future<int?> length(String relative) async {
    final full = await path(relative);
    try {
      return await File(full).length();
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 2 || e.osError?.errorCode == 20) return null;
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

  /// Atomic non-overwriting publication on the same POSIX filesystem. Keep the
  /// staging hard link until the caller has durably recorded final ownership.
  Future<void> publish(String staging, String target) async {
    final from = await path(staging), to = await path(target);
    await Directory(p.dirname(to)).create(recursive: true);
    await path(target);
    if (!Platform.isMacOS && !Platform.isIOS && !Platform.isLinux)
      throw UnsupportedError('POSIX offline publication');
    final link = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
          int Function(Pointer<Utf8>, Pointer<Utf8>)
        >('link');
    final a = from.toNativeUtf8(), b = to.toNativeUtf8();
    try {
      if (link(a, b) != 0)
        throw const FileSystemException('Offline publication failed');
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
      if (e.osError?.errorCode != 2 && e.osError?.errorCode != 20) rethrow;
    }
  }
}
