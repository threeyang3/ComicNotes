import 'dart:ffi';
import 'dart:convert';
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
        r')/)?(staging|objects)/([0-9a-f-]{36})\.(part|cbz|resume\.json|resume\.tmp)$',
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
    final full = p.joinAll([directory, ...location.relative.split('/')]);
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
    if (match == null ||
        match.end != relative.length ||
        (match[2] == 'objects') != (match[4] == 'cbz')) {
      throw StateError('unsafePath');
    }
    final locationId = match[1];
    final isStaging = match[2] == 'staging';
    return (
      locationId: locationId,
      relative: locationId == null
          ? relative
          : relative.substring('locations/$locationId/'.length),
      id: match[3]!,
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

  static String _checkpointPath(String staging, {bool temporary = false}) {
    if (!_parse(staging).staging || !staging.endsWith('.part')) {
      throw StateError('unsafePath');
    }
    return staging.replaceFirst(
      RegExp(r'\.part$'),
      temporary ? '.resume.tmp' : '.resume.json',
    );
  }

  /// Append only after the owner verified the durable prefix and its identity.
  /// A crash can leave uncheckpointed tail bytes, which are discarded here.
  Future<OfflineWriter> resume(String staging, int offset) async {
    _checkpointPath(staging);
    if (offset <= 0) throw ArgumentError.value(offset, 'offset');
    final full = await path(staging);
    final file = File(full);
    if (await file.length() < offset) {
      throw const FormatException('Offline prefix is incomplete');
    }
    final handle = await file.open(mode: FileMode.writeOnlyAppend);
    try {
      await handle.truncate(offset);
      await handle.setPosition(offset);
      return OfflineWriter(handle);
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  Stream<List<int>> readPrefix(
    String staging,
    int length, {
    required int chunkSize,
  }) async* {
    _checkpointPath(staging);
    if (length < 0 || chunkSize <= 0) throw ArgumentError('Invalid prefix');
    final handle = await File(await path(staging)).open();
    try {
      var offset = 0;
      while (offset < length) {
        final count = length - offset < chunkSize ? length - offset : chunkSize;
        final first = await handle.read(count);
        if (first.length == count) {
          offset += count;
          yield first;
          continue;
        }
        // Checkpoint hashes use exact block boundaries, including short reads.
        if (first.isEmpty) {
          throw const FormatException('Offline prefix is incomplete');
        }
        final block = Uint8List(count)..setRange(0, first.length, first);
        var read = first.length;
        while (read < count) {
          final received = await handle.readInto(block, read);
          if (received == 0) {
            throw const FormatException('Offline prefix is incomplete');
          }
          read += received;
        }
        offset += count;
        yield block;
      }
    } finally {
      await handle.close();
    }
  }

  static const maximumCheckpointBytes = 4096;

  Future<String?> readCheckpoint(String staging) async {
    final file = File(await path(_checkpointPath(staging)));
    RandomAccessFile? handle;
    try {
      handle = await file.open();
      final bytes = await handle.read(maximumCheckpointBytes + 1);
      if (bytes.length > maximumCheckpointBytes) {
        throw const FormatException('Offline checkpoint is too large');
      }
      return utf8.decode(bytes);
    } on FileSystemException catch (error) {
      if (!_missing(error)) rethrow;
      if (_parse(staging).locationId != null) await path(staging);
      return null;
    } finally {
      await handle?.close();
    }
  }

  /// The stage must be flushed before this small atomic metadata replacement.
  Future<void> writeCheckpoint(String staging, String text) async {
    final bytes = utf8.encode(text);
    if (bytes.length > maximumCheckpointBytes) {
      throw const FormatException('Offline checkpoint is too large');
    }
    final temporary = File(
      await _prepare(_checkpointPath(staging, temporary: true)),
    );
    final target = await _prepare(_checkpointPath(staging));
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(target);
  }

  Future<void> deleteCheckpoint(String staging) async {
    await delete(_checkpointPath(staging));
    await delete(_checkpointPath(staging, temporary: true));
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

  /// Selected drives can lack hard links. Record exclusive moves separately
  /// so recovery can recognize a committed file after a crash.
  bool movesStagingOnPublish(String target) =>
      _parse(target).locationId != null &&
      (Platform.isMacOS || Platform.isIOS || Platform.isWindows);

  Future<void> publish(String staging, String target) async {
    final stage = _parse(staging), object = _parse(target);
    if (!stage.staging ||
        !staging.endsWith('.part') ||
        object.staging ||
        stage.id != object.id ||
        stage.locationId != object.locationId) {
      throw StateError('unsafePath');
    }
    final to = await _prepare(target);
    final from = await path(staging);
    if (Platform.isWindows) {
      _publishWindows(from, to, move: movesStagingOnPublish(target));
      return;
    }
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
        if (!Platform.isMacOS &&
            !Platform.isIOS &&
            !Platform.isLinux &&
            !Platform.isAndroid) {
          throw UnsupportedError('POSIX offline publication');
        }
        if (_link(a, b) != 0) {
          throw const FileSystemException('Offline publication failed');
        }
      }
    } finally {
      malloc.free(a);
      malloc.free(b);
    }
  }

  static final _link =
      (Platform.isAndroid
              ? DynamicLibrary.open('libc.so')
              : DynamicLibrary.process())
          .lookupFunction<
            Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
            int Function(Pointer<Utf8>, Pointer<Utf8>)
          >('link');
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _moveFile = _kernel
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
        int Function(Pointer<Utf16>, Pointer<Utf16>, int)
      >('MoveFileExW');
  static final _createLink = _kernel
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>),
        int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>)
      >('CreateHardLinkW');
  static final _lastError = _kernel
      .lookupFunction<Uint32 Function(), int Function()>('GetLastError');

  static void _publishWindows(String from, String to, {required bool move}) {
    final error = _lastError;
    final source = from.toNativeUtf16();
    final target = to.toNativeUtf16();
    try {
      // Neither operation replaces a pre-existing file. MoveFileExW with
      // flags zero also refuses cross-volume copy-and-delete.
      final result = move
          ? _moveFile(source, target, 0)
          : _createLink(target, source, nullptr);
      if (result == 0) {
        throw FileSystemException(
          'Offline publication failed',
          to,
          OSError(
            move ? 'MoveFileExW failed' : 'CreateHardLinkW failed',
            error(),
          ),
        );
      }
    } finally {
      malloc.free(source);
      malloc.free(target);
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

  static bool _missing(FileSystemException error) {
    final code = error.osError?.errorCode;
    // Windows distinguishes a missing file (2) from a missing parent (3).
    return code == 2 || code == (Platform.isWindows ? 3 : 20);
  }
}
