import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:path/path.dart' as p;

import '../sync/portable_file_folder.dart';
import 'companion_model.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String companionSourceStamp(SourceStat stat) => companionCanonical([
  stat.locator.value,
  stat.size,
  stat.revision,
  stat.modifiedAt?.toUtc().toIso8601String(),
  stat.name,
  stat.path,
]);

final class CompanionTarget {
  const CompanionTarget({
    required this.source,
    required this.locator,
    required this.label,
    this.origin = false,
  });
  final StorageSource source;
  final SourceLocator locator;
  final String label;
  final bool origin;
  String get key => '${source.id.value}\n${locator.value}';

  BaiduNetdiskStorageSource? get baidu {
    final inner = source is SessionStorageSource
        ? (source as SessionStorageSource).inner
        : source;
    return inner is BaiduNetdiskStorageSource ? inner : null;
  }

  bool get local => source is LocalStorageSource;
  bool get writable => local
      ? (Platform.isMacOS ||
            Platform.isLinux ||
            Platform.isIOS ||
            Platform.isWindows)
      : baidu?.allowUpload == true;
}

final class CompanionLocation {
  const CompanionLocation(this.target, this.bookStat, this.path);
  final CompanionTarget target;
  final SourceStat bookStat;

  /// From the selected comic's provider metadata, NEVER from a JSON payload.
  final String path;
  p.Context get _paths => target.local ? p.context : p.posix;
  String get name => _paths.basename(path);
  String get directory => _paths.dirname(path);
  String get stamp => companionSourceStamp(bookStat);
}

abstract interface class CompanionStorage {
  bool supports(CompanionTarget target);
  Future<CompanionLocation> locate(
    CompanionTarget target,
    CancellationToken cancellation,
  );
  Future<CompanionBundle> read(
    CompanionLocation location,
    CancellationToken cancellation,
  );
  Future<void> create(
    CompanionLocation location,
    String name,
    String payload,
    CancellationToken cancellation,
  );
}

/// Local POSIX and Baidu are the first writable adapters. Other sources remain
/// read-only; a read permission is not treated as a write permission.
class DefaultCompanionStorage implements CompanionStorage {
  const DefaultCompanionStorage();

  @override
  bool supports(CompanionTarget target) => target.local || target.baidu != null;

  @override
  Future<CompanionLocation> locate(
    CompanionTarget target,
    CancellationToken cancellation,
  ) async {
    cancellation.throwIfCancelled();
    var stat = await target.source.stat(
      target.locator,
      cancellation: cancellation,
    );
    if (stat.kind != SourceEntryKind.file ||
        stat.size == null ||
        stat.size! <= 0 ||
        stat.locator != target.locator) {
      throw StateError(tr('无法确认漫画文件位置与版本。'));
    }
    String path;
    if (target.local) {
      path = target.locator.value;
      if (!p.isAbsolute(path) ||
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw StateError(tr('本地目标必须是已授权的普通漫画文件，不能为符号链接。'));
      }
      // Resolve the trusted, user-selected parent (e.g. /var on Darwin).
      path = p.join(
        await Directory(p.dirname(path)).resolveSymbolicLinks(),
        p.basename(path),
      );
      final checked = await File(path).stat();
      if (checked.type != FileSystemEntityType.file ||
          checked.size != stat.size ||
          checked.modified.toUtc() != stat.modifiedAt?.toUtc()) {
        throw StateError(tr('本地漫画在定位期间发生变化。'));
      }
      stat = SourceStat(
        locator: stat.locator,
        kind: stat.kind,
        size: checked.size,
        modifiedAt: checked.modified.toUtc(),
        path: path,
        name: p.basename(path),
        revision: '${checked.changed.microsecondsSinceEpoch}:${checked.mode}',
      );
    } else if (target.baidu != null) {
      if ((stat.revision == null || stat.revision!.isEmpty) &&
          stat.modifiedAt == null) {
        throw StateError(tr('百度网盘没有返回可核实的文件版本，暂不写入外挂资料。'));
      }
      path = stat.path ?? '';
      if (!path.startsWith('/') ||
          path.endsWith('/') ||
          path.contains('\u0000') ||
          path.contains('\\') ||
          p.posix.normalize(path) != path ||
          path.startsWith('//')) {
        throw StateError(tr('百度网盘未返回明确的漫画路径，未猜测写入目录。'));
      }
    } else {
      throw StateError(tr('此来源暂不支持外挂资料定点读写。'));
    }
    cancellation.throwIfCancelled();
    return CompanionLocation(target, stat, path);
  }

  Future<void> _recheck(
    CompanionLocation location,
    CancellationToken cancellation,
  ) async {
    final fresh = await locate(location.target, cancellation);
    if (fresh.path != location.path || fresh.stamp != location.stamp) {
      throw StateError(tr('漫画在操作期间移动或发生变化，请重新核对。'));
    }
  }

  @override
  Future<CompanionBundle> read(
    CompanionLocation location,
    CancellationToken cancellation,
  ) async {
    await _recheck(location, cancellation);
    final texts = <String, String>{};
    var total = 0;
    Future<void> add(String name, Future<String> Function() load) async {
      if (!isCompanionName(name, location.name)) return;
      if (texts.containsKey(name) || texts.length >= companionMaxRevisions) {
        throw StateError(tr('同目录外挂资料重复或修订过多，未忽略文件。'));
      }
      final text = await load();
      total += utf8.encode(text).length;
      if (total > companionBundleMaxBytes) {
        throw StateError(tr('此漫画的外挂修订总量超过 32 MiB。'));
      }
      texts[name] = text;
    }

    if (location.target.local) {
      await for (final entry in Directory(
        location.directory,
      ).list(followLinks: false)) {
        cancellation.throwIfCancelled();
        final name = p.basename(entry.path);
        if (!isCompanionName(name, location.name)) continue;
        await add(name, () => _readLocal(entry.path, cancellation));
      }
    } else {
      final files = await location.target.source.list(
        BaiduLocator.directory(location.directory),
        cancellation: cancellation,
      );
      for (final file in files) {
        if (!isCompanionName(file.name, location.name)) continue;
        if (file.kind != SourceEntryKind.file ||
            file.path != p.posix.join(location.directory, file.name)) {
          throw StateError(tr('同名外挂资料不是可核实的同目录文件。'));
        }
        await add(
          file.name,
          () => _readRemote(location.target.source, file.locator, cancellation),
        );
      }
    }
    final records = <ManjianCompanion>[];
    final names = <String, String>{};
    for (final entry in texts.entries) {
      final record = ManjianCompanion.decode(entry.value);
      if (entry.key != '${location.name}$companionSuffix' &&
          entry.key != companionRevisionName(location.name, record.revision)) {
        throw StateError(tr('外挂修订文件名与内容摘要不一致。'));
      }
      records.add(record);
      names[record.revision] = entry.key;
    }
    await _recheck(location, cancellation);
    return CompanionBundle(records, names: names);
  }

  @override
  Future<void> create(
    CompanionLocation location,
    String name,
    String payload,
    CancellationToken cancellation,
  ) async {
    if (!location.target.writable ||
        !isCompanionName(name, location.name) ||
        utf8.encode(payload).length > companionMaxBytes) {
      throw StateError(tr('目标只读或外挂资料名称无效。'));
    }
    if (location.target.local && utf8.encode(name).length > 255) {
      throw StateError(tr('原文件名过长，追加外挂修订名会超过本地文件系统限制。未截断名称或改写原件。'));
    }
    final snapshot = ManjianCompanion.decode(payload);
    if (name != '${location.name}$companionSuffix' &&
        name != companionRevisionName(location.name, snapshot.revision)) {
      throw StateError(tr('外挂发布名称与修订不匹配。'));
    }
    await _recheck(location, cancellation);
    if (location.target.local) {
      final finalPath = p.join(location.directory, name);
      final kind = await FileSystemEntity.type(finalPath, followLinks: false);
      if (kind != FileSystemEntityType.notFound) {
        if (await _readLocal(finalPath, cancellation) != payload) {
          throw StateError(tr('已有同名文件，未覆盖；请重新读取修订。'));
        }
        return;
      }
      final stage = await Directory(
        location.directory,
      ).createTemp('.manjian-companion-');
      try {
        final file = File(p.join(stage.path, 'payload.partial'));
        await file.writeAsString(payload, flush: true);
        if (await _readLocal(file.path, cancellation) != payload) {
          throw StateError(tr('本地外挂暂存文件回读失败。'));
        }
        await _recheck(location, cancellation);
        cancellation.throwIfCancelled();
        // Exclusive publication never replaces an existing sidecar.
        final published = Platform.isWindows
            ? await PortableFileFolder(location.directory).move(
                [p.basename(stage.path), p.basename(file.path)],
                [name],
                overwrite: false,
              )
            : _linkExclusive(file.path, finalPath);
        if (!published) {
          final existing = await FileSystemEntity.type(
            finalPath,
            followLinks: false,
          );
          if (existing != FileSystemEntityType.file ||
              await _readLocal(finalPath, cancellation) != payload) {
            throw StateError(tr('无法安全发布外挂资料：目标已存在或无法写入。'));
          }
        }
        if (await _readLocal(finalPath, cancellation) != payload) {
          throw StateError(tr('外挂文件已生成，但回读未通过；请核对，未删除任何目标。'));
        }
      } finally {
        // This operation owns this unique staging directory, never old data.
        try {
          await stage.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup must not hide a successfully published sidecar.
        }
      }
    } else {
      final temp = await Directory.systemTemp.createTemp('manjian-companion-');
      try {
        final file = File(p.join(temp.path, 'payload.json'));
        await file.writeAsString(payload, flush: true);
        final destination = p.posix.join(location.directory, name);
        final uploaded = await location.target.baidu!.uploadFile(
          localPath: file.path,
          remotePath: destination,
          cancellation: cancellation,
        );
        if (uploaded.path != destination ||
            uploaded.size != await file.length()) {
          throw StateError(tr('百度网盘未确认目标文件；状态待核对。'));
        }
        final text = await _readRemote(
          location.target.source,
          BaiduLocator.file(uploaded.fsid),
          cancellation,
        );
        if (text != payload) {
          throw StateError(tr('云端外挂资料回读不一致；未覆盖或删除远端文件。'));
        }
      } finally {
        try {
          await temp.delete(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup must not hide a verified remote upload.
        }
      }
    }
    await _recheck(location, cancellation);
  }
}

Future<String> _readLocal(String path, CancellationToken token) async {
  token.throwIfCancelled();
  if (await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw StateError(tr('外挂位置不是普通文件，未跟随符号链接。'));
  }
  final file = File(path);
  final before = await file.stat();
  if (before.size <= 0 || before.size > companionMaxBytes) {
    throw FormatException(tr('外挂文件为空或超过 8 MiB。'));
  }
  final input = await file.open();
  late Uint8List bytes;
  try {
    bytes = await input.read(companionMaxBytes + 1);
  } finally {
    await input.close();
  }
  final after = await file.stat();
  token.throwIfCancelled();
  if (bytes.length != before.size ||
      after.size != before.size ||
      before.modified != after.modified ||
      before.changed != after.changed) {
    throw StateError(tr('外挂文件在读取期间发生变化。'));
  }
  return utf8.decode(bytes);
}

Future<String> _readRemote(
  StorageSource source,
  SourceLocator locator,
  CancellationToken token,
) async {
  final before = await source.stat(locator, cancellation: token);
  if (before.kind != SourceEntryKind.file ||
      before.size == null ||
      before.size! <= 0 ||
      before.size! > companionMaxBytes) {
    throw FormatException(tr('云端外挂资料不是受支持的普通小文件。'));
  }
  final input = await source.openRandomAccess(locator, cancellation: token);
  try {
    if (input is VersionedRandomAccessDataSource) await input.contentRevision();
    if (await input.length() != before.size) {
      throw StateError(tr('云端外挂文件长度发生变化。'));
    }
    final bytes = await input.readExact(0, before.size!, cancellation: token);
    final after = await source.stat(locator, cancellation: token);
    token.throwIfCancelled();
    if (companionSourceStamp(before) != companionSourceStamp(after)) {
      throw StateError(tr('云端外挂资料在读取期间发生变化。'));
    }
    return utf8.decode(bytes);
  } finally {
    await input.close();
  }
}

// POSIX only; no external program and no runtime/model dependency. UTF-8
// buffers are tiny and always freed. Failure never falls back to overwrite.
bool _linkExclusive(String from, String to) {
  final lib = DynamicLibrary.process();
  final allocate = lib
      .lookupFunction<
        Pointer<Void> Function(IntPtr),
        Pointer<Void> Function(int)
      >('malloc');
  final release = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final link = lib
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
        int Function(Pointer<Uint8>, Pointer<Uint8>)
      >('link');
  Pointer<Uint8> string(String value) {
    final data = utf8.encode(value);
    final memory = allocate(data.length + 1).cast<Uint8>();
    if (memory == nullptr) throw StateError(tr('无法分配路径缓冲区。'));
    memory.asTypedList(data.length + 1)
      ..setAll(0, data)
      ..[data.length] = 0;
    return memory;
  }

  final a = string(from);
  Pointer<Uint8>? b;
  try {
    b = string(to);
    return link(a, b) == 0;
  } finally {
    release(a.cast<Void>());
    if (b != null) release(b.cast<Void>());
  }
}
