import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// Uses an already-authorized directory. Existing symbolic links are rejected
/// on every operation so the file writer remains inside the selected tree.
final class PortableFileFolder implements SyncFolderAccess {
  PortableFileFolder(String root) : _root = p.normalize(p.absolute(root));
  final String _root;

  String _path(List<String> parts) {
    var current = _root;
    for (final part in parts) {
      if (part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.contains('/') ||
          part.contains('\\') ||
          part.contains('\u0000') ||
          (Platform.isWindows && part.contains(':'))) {
        throw const FormatException('Invalid portable file path');
      }
      current = p.join(current, part);
      if (FileSystemEntity.typeSync(current, followLinks: false) ==
          FileSystemEntityType.link) {
        throw FileSystemException('Symbolic link in portable data', current);
      }
    }
    return current;
  }

  @override
  Future<List<SyncFolderEntry>?> list(List<String> path) async {
    final directory = Directory(_path(path));
    if (!await directory.exists()) return null;
    return [
      await for (final entry in directory.list(followLinks: false))
        if (entry is File || entry is Directory)
          SyncFolderEntry(
            p.basename(entry.path),
            directory: entry is Directory,
            size: entry is File ? await entry.length() : null,
          ),
    ];
  }

  @override
  Future<Uint8List?> read(List<String> path, {required int maxBytes}) async {
    final file = File(_path(path));
    if (!await file.exists()) return null;
    final handle = await file.open();
    try {
      final bytes = await handle.read(maxBytes + 1);
      if (bytes.length > maxBytes) {
        throw FileSystemException(
          'Portable file exceeds read bound',
          file.path,
        );
      }
      return bytes;
    } finally {
      await handle.close();
    }
  }

  @override
  Future<bool> createDirectory(List<String> path) async {
    final directory = Directory(_path(path));
    if (await directory.exists()) return false;
    await directory.create();
    return true;
  }

  @override
  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  }) => _publish(path, bytes, createOnly: createOnly);

  Future<bool> replaceIfMatches(
    List<String> path,
    Uint8List expected,
    Uint8List replacement,
  ) => _publish(path, replacement, expected: expected);

  Future<bool> _publish(
    List<String> path,
    Uint8List bytes, {
    bool createOnly = false,
    Uint8List? expected,
  }) async {
    final target = File(_path(path));
    final temporary = await target.parent.createTemp('.manjian-write-');
    try {
      final staged = await File(
        p.join(temporary.path, 'file'),
      ).writeAsBytes(bytes, flush: true);
      _path(path);
      if (expected != null) {
        if (!await target.exists() ||
            await target.length() != expected.length) {
          return false;
        }
        final actual = await read(path, maxBytes: expected.length);
        if (actual == null || !_equal(actual, expected)) return false;
      }
      if (createOnly) return _publishExclusive(staged, target);
      await staged.rename(target.path);
      return true;
    } finally {
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // Staging cleanup must not mask a committed publish.
      }
    }
  }

  @override
  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  }) async {
    final source = File(_path(from));
    final target = File(_path(to));
    if (overwrite) {
      await source.rename(target.path);
      return true;
    }
    if (!await _publishExclusive(source, target)) return false;
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isIOS) {
      await source.delete();
    }
    return true;
  }

  /// Darwin's exclusive rename supports both native and removable
  /// filesystems. On Linux a hard link has the same non-replacing guarantee.
  Future<bool> _publishExclusive(File source, File target) async {
    if (Platform.isWindows) return _moveOnWindows(source, target);
    final darwin = Platform.isMacOS || Platform.isIOS;
    final library = DynamicLibrary.process();
    final a = source.path.toNativeUtf8();
    final b = target.path.toNativeUtf8();
    try {
      final result = darwin
          ? library.lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
              int Function(Pointer<Utf8>, Pointer<Utf8>, int)
            >('renamex_np')(a, b, 0x00000004)
          : library.lookupFunction<
              Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
              int Function(Pointer<Utf8>, Pointer<Utf8>)
            >('link')(a, b);
      if (result == 0) return true;
      if (await target.exists()) return false;
      throw FileSystemException('Cannot publish portable file', target.path);
    } finally {
      malloc.free(a);
      malloc.free(b);
    }
  }

  Future<bool> _moveOnWindows(File source, File target) async {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final move = kernel
        .lookupFunction<
          Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
          int Function(Pointer<Utf16>, Pointer<Utf16>, int)
        >('MoveFileExW');
    final getError = kernel.lookupFunction<Uint32 Function(), int Function()>(
      'GetLastError',
    );
    final from = source.path.toNativeUtf16();
    final to = target.path.toNativeUtf16();
    try {
      if (move(from, to, 0) != 0) return true;
      final code = getError();
      if (code == 80 || code == 183) return false;
      throw FileSystemException(
        'Cannot publish portable file',
        target.path,
        OSError('MoveFileExW failed', code),
      );
    } finally {
      malloc.free(from);
      malloc.free(to);
    }
  }

  @override
  Future<bool> delete(List<String> path) async {
    final file = File(_path(path));
    if (!await file.exists()) return false;
    await file.delete();
    return true;
  }

  static bool _equal(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
