import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:unorm_dart/unorm_dart.dart' as unicode;

/// Change the container only. libarchive sees one input descriptor and a
/// private ZIP file. Member names are never used as filesystem paths.
Future<void> convertCbrToCbz(String sourcePath, String outputPath) async {
  if (!Platform.isMacOS) {
    throw UnsupportedError(tr('CBR 转换目前仅支持 macOS。'));
  }
  if (!p.isAbsolute(sourcePath) ||
      !p.isAbsolute(outputPath) ||
      p.extension(sourcePath).toLowerCase() != '.cbr' ||
      p.extension(outputPath).toLowerCase() != '.cbz' ||
      sourcePath.contains('\x00') ||
      outputPath.contains('\x00') ||
      await FileSystemEntity.type(sourcePath, followLinks: false) !=
          FileSystemEntityType.file) {
    throw FormatException(tr('请选择本机 CBR 原件和新的 CBZ 路径。'));
  }
  if (await FileSystemEntity.type(outputPath, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException(tr('目标文件已存在，不会覆盖。'), outputPath);
  }
  final source = File(sourcePath);
  final before = await source.stat();
  if (before.size <= 0 || before.size > 0xffffffff) {
    throw FormatException(tr('CBR 为空或超过 4 GiB。'));
  }
  final workspace = await File(outputPath).parent.createTemp('.manjian-cbr-');
  try {
    final candidate = p.join(workspace.path, 'checked.cbz');
    try {
      await Isolate.run(() {
        final archive = _SystemArchive();
        try {
          archive.convertAndVerify(sourcePath, candidate, before.size);
        } finally {
          archive._lib.close();
        }
      }, debugName: 'CBR to CBZ');
    } on FormatException {
      // The app locale belongs to the main isolate.
      throw FormatException(tr('CBR 损坏、加密、包含链接或不安全路径、超出限制，或系统不支持此压缩方式。'));
    }
    final book = await CbzDocument.open(
      candidate,
      id: const DocumentId('cbr-conversion'),
    );
    try {
      if (book.pageCount == 0) throw FormatException(tr('CBR 中没有支持的漫画页面。'));
    } finally {
      await book.close();
    }
    final after = await source.stat();
    if (before.size != after.size ||
        before.modified != after.modified ||
        before.changed != after.changed ||
        await FileSystemEntity.type(sourcePath, followLinks: false) !=
            FileSystemEntityType.file) {
      throw StateError(tr('转换期间原件发生变化，未导出。'));
    }
    // link(2) refuses an existing target atomically, including dangling links.
    final link = DynamicLibrary.process()
        .lookupFunction<
          Int Function(Pointer<Utf8>, Pointer<Utf8>),
          int Function(Pointer<Utf8>, Pointer<Utf8>)
        >('link');
    final status = using(
      (arena) => link(
        candidate.toNativeUtf8(allocator: arena),
        outputPath.toNativeUtf8(allocator: arena),
      ),
    );
    if (status != 0) {
      throw FileSystemException(tr('无法创建新文件，请检查文件名、目录写权限和硬链接支持。'), outputPath);
    }
  } finally {
    await workspace.delete(recursive: true);
  }
}

typedef _Handle = Pointer<Void>;
typedef _TransferNative = IntPtr Function(_Handle, Pointer<Uint8>, Size);
typedef _Transfer = int Function(_Handle, Pointer<Uint8>, int);
typedef _Resource = ({String name, int size, Digest digest});

final class _DigestSink implements Sink<Digest> {
  late Digest digest;
  @override
  void add(Digest data) => digest = data;
  @override
  void close() {}
}

const _block = 256 * 1024;
const _regular = 0x8000;
const _directory = 0x4000;
final _illegal = RegExp(r'[\\:\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]');

Never _reject() =>
    throw const FormatException('Unsupported CBR entry or archive');

/// Only the two RAR codecs are enabled for input. ZIP is enabled separately
/// during verification, so a renamed ZIP or another format is never accepted.
final class _SystemArchive {
  final _lib = DynamicLibrary.open('/usr/lib/libarchive.2.dylib');
  final _system = DynamicLibrary.process();

  int Function(_Handle) _action(String name) =>
      _lib.lookupFunction<Int Function(_Handle), int Function(_Handle)>(name);
  _Handle Function(_Handle) _pointer(String name) =>
      _lib.lookupFunction<_Handle Function(_Handle), _Handle Function(_Handle)>(
        name,
      );
  _Handle _new(String name) {
    final value = _lib.lookupFunction<_Handle Function(), _Handle Function()>(
      name,
    )();
    if (value == nullptr) _reject();
    return value;
  }

  late final _readOpen = _lib
      .lookupFunction<
        Int Function(_Handle, Int, Size),
        int Function(_Handle, int, int)
      >('archive_read_open_fd');
  late final _next = _lib
      .lookupFunction<
        Int Function(_Handle, Pointer<_Handle>),
        int Function(_Handle, Pointer<_Handle>)
      >('archive_read_next_header');
  late final _size = _lib
      .lookupFunction<Int64 Function(_Handle), int Function(_Handle)>(
        'archive_entry_size',
      );
  late final _name = _lib
      .lookupFunction<
        Pointer<Utf8> Function(_Handle),
        Pointer<Utf8> Function(_Handle)
      >('archive_entry_pathname_utf8');
  late final _type = _lib
      .lookupFunction<Uint16 Function(_Handle), int Function(_Handle)>(
        'archive_entry_filetype',
      );
  late final _hasSize = _action('archive_entry_size_is_set');
  late final _encrypted = _action('archive_entry_is_encrypted');
  late final _sparse = _action('archive_entry_sparse_count');
  late final _symlink = _pointer('archive_entry_symlink');
  late final _hardlink = _pointer('archive_entry_hardlink');
  late final _readData = _lib.lookupFunction<_TransferNative, _Transfer>(
    'archive_read_data',
  );
  late final _writeData = _lib.lookupFunction<_TransferNative, _Transfer>(
    'archive_write_data',
  );
  late final _finish = _action('archive_write_finish_entry');
  late final _writeOpen = _lib
      .lookupFunction<
        Int Function(_Handle, Pointer<Utf8>),
        int Function(_Handle, Pointer<Utf8>)
      >('archive_write_open_filename');
  late final _header = _lib
      .lookupFunction<
        Int Function(_Handle, _Handle),
        int Function(_Handle, _Handle)
      >('archive_write_header');
  late final _setPath = _lib
      .lookupFunction<
        Void Function(_Handle, Pointer<Utf8>),
        void Function(_Handle, Pointer<Utf8>)
      >('archive_entry_set_pathname_utf8');
  late final _setSize = _lib
      .lookupFunction<
        Void Function(_Handle, Int64),
        void Function(_Handle, int)
      >('archive_entry_set_size');
  late final _setMode = _lib
      .lookupFunction<
        Void Function(_Handle, Uint16),
        void Function(_Handle, int)
      >('archive_entry_set_mode');
  late final _freeEntry = _lib
      .lookupFunction<Void Function(_Handle), void Function(_Handle)>(
        'archive_entry_free',
      );

  void _check(int status) {
    if (status != 0) _reject();
  }

  void convertAndVerify(String input, String output, int size) {
    final limit = (size * 200).clamp(64 << 20, 0xffffffff - (128 << 20));
    final records = <_Resource>[];
    final writer = _new('archive_write_new');
    try {
      _check(_action('archive_write_set_format_zip')(writer));
      _check(_action('archive_write_zip_set_compression_store')(writer));
      _check(
        using(
          (arena) => _writeOpen(writer, output.toNativeUtf8(allocator: arena)),
        ),
      );
      _scan(input, writer: writer, limit: limit, records: records);
      _check(_action('archive_write_close')(writer));
    } finally {
      _action('archive_write_free')(writer);
    }
    if (records.isEmpty || File(output).lengthSync() > 0xffffffff) _reject();
    _scan(output, limit: limit, records: records);
  }

  void _scan(
    String path, {
    required int limit,
    required List<_Resource> records,
    _Handle? writer,
  }) {
    final open = _system
        .lookupFunction<
          Int Function(Pointer<Utf8>, Int),
          int Function(Pointer<Utf8>, int)
        >('open');
    final close = _system.lookupFunction<Int Function(Int), int Function(int)>(
      'close',
    );
    // macOS O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC.
    final fd = using(
      (arena) => open(path.toNativeUtf8(allocator: arena), 0x01000104),
    );
    if (fd < 0) _reject();
    try {
      final reader = _new('archive_read_new');
      try {
        if (writer == null) {
          _check(_action('archive_read_support_format_zip')(reader));
        } else {
          _check(_action('archive_read_support_format_rar')(reader));
          _check(_action('archive_read_support_format_rar5')(reader));
        }
        _check(_readOpen(reader, fd, _block));
        using((arena) {
          final entry = arena<_Handle>();
          final buffer = arena<Uint8>(_block);
          final names = <String>{};
          final files = <String>{};
          var count = 0, total = 0, nameBytes = 0;
          while (true) {
            final status = _next(reader, entry);
            if (status == 1) break; // ARCHIVE_EOF
            _check(status);
            final item = entry.value;
            if (item == nullptr ||
                names.length >= 32768 ||
                _encrypted(item) != 0 ||
                _sparse(item) != 0 ||
                _symlink(item) != nullptr ||
                _hardlink(item) != nullptr) {
              _reject();
            }
            final kind = _type(item);
            final size = _size(item);
            final raw = _name(item);
            if ((kind != _regular && kind != _directory) ||
                _hasSize(item) == 0 ||
                size < 0 ||
                size > (256 << 20) ||
                size > limit - total ||
                raw == nullptr ||
                raw.length > 4096) {
              _reject();
            }
            nameBytes += raw.length;
            if (nameBytes > (8 << 20)) _reject();
            final name = raw.toDartString();
            final key = unicode
                .nfc(
                  kind == _directory && name.endsWith('/')
                      ? name.substring(0, name.length - 1)
                      : name,
                )
                .toLowerCase();
            final parts = key.split('/');
            if (_illegal.hasMatch(key) ||
                parts.length > 32 ||
                parts.any(
                  (s) =>
                      s.isEmpty ||
                      s == '..' ||
                      s == '.' ||
                      s.endsWith('.') ||
                      s.endsWith(' '),
                ) ||
                !names.add(key)) {
              _reject();
            }
            if (kind == _directory) {
              if (size != 0) _reject();
              continue;
            }
            total += size;
            files.add(key);
            if (writer != null) {
              // New regular entry only. No links, ownership or archive ACLs.
              final outputEntry = _new('archive_entry_new');
              try {
                _setPath(outputEntry, raw);
                _setMode(outputEntry, _regular | 0x1a4);
                _setSize(outputEntry, size);
                _check(_header(writer, outputEntry));
              } finally {
                _freeEntry(outputEntry);
              }
            }
            final sink = _DigestSink();
            final hash = sha256.startChunkedConversion(sink);
            var remaining = size;
            while (true) {
              final n = _readData(reader, buffer, _block);
              if (n == 0) break;
              if (n < 0 || n > _block || n > remaining) _reject();
              remaining -= n;
              hash.add(buffer.asTypedList(n));
              if (writer != null && _writeData(writer, buffer, n) != n) {
                _reject();
              }
            }
            hash.close();
            if (remaining != 0) _reject();
            final observed = (name: name, size: size, digest: sink.digest);
            if (writer != null) {
              _check(_finish(writer));
              records.add(observed);
            } else if (count >= records.length || observed != records[count]) {
              _reject();
            }
            count++;
          }
          // A file may never also be a parent directory. Validate both
          // encounter orders without retaining every path prefix in memory.
          for (final key in names) {
            for (
              var i = key.indexOf('/');
              i != -1;
              i = key.indexOf('/', i + 1)
            ) {
              if (files.contains(key.substring(0, i))) _reject();
            }
          }
          if (count != records.length ||
              _action('archive_read_has_encrypted_entries')(reader) > 0) {
            _reject();
          }
        });
        _check(_action('archive_read_close')(reader));
      } finally {
        _action('archive_read_free')(reader);
      }
    } finally {
      close(fd);
    }
  }
}
