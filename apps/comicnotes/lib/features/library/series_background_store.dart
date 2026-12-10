import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'series_background_selection.dart';

/// Local appearance only: a series background never changes its cover or its
/// shared metadata. Only the requested series' small manifest is read, and no
/// in-memory catalogue or decoded-image cache is maintained by this store.
class SeriesBackgroundStore {
  SeriesBackgroundStore(Directory applicationSupport)
    : _directory = Directory(
        p.join(applicationSupport.path, 'series_backgrounds'),
      );

  static const maxInputBytes = 40 * 1024 * 1024;
  static const maxImageEdge = 1600;
  static const maxSourceEdge = 32768;
  static const maxSourcePixels = 64 * 1024 * 1024;

  final Directory _directory;
  Future<void> _pending = Future<void>.value();
  bool _disposed = false;

  /// Legacy image-only accessor retained for existing callers.
  Future<Uri?> load(SeriesId id) async => (await loadSelection(id)).uri;

  /// Missing or invalid local artwork retains the existing automatic fallback.
  Future<SeriesBackgroundSelection> loadSelection(SeriesId id) =>
      _serialize(() async {
        final directory = _seriesDirectory(id);
        if (!await _managedDirectoriesAreValid(directory)) {
          return const SeriesBackgroundSelection();
        }
        return (await _readBackground(directory))?.selection ??
            const SeriesBackgroundSelection();
      });

  /// Copy an external selection into managed storage before remembering it;
  /// the original file and its sandbox permission are never needed afterwards.
  Future<Uri> importFile(
    SeriesId id,
    File file, {
    SeriesBackgroundSettings settings = const SeriesBackgroundSettings(),
    SeriesBackgroundSource? source,
  }) => _serialize(() async {
    if (await file.length() > maxInputBytes) {
      throw FormatException(tr('请选取不超过 40 MB 的背景图片'));
    }
    return _import(id, await file.readAsBytes(), settings, source);
  });

  Future<Uri> importBytes(
    SeriesId id,
    Uint8List bytes, {
    SeriesBackgroundSettings settings = const SeriesBackgroundSettings(),
    SeriesBackgroundSource? source,
  }) => _serialize(() => _import(id, bytes, settings, source));

  /// Change framing without decoding or rewriting the selected image.
  Future<SeriesBackgroundSelection> updateSettings(
    SeriesId id,
    SeriesBackgroundSettings settings,
  ) => _serialize(() async {
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    final old = await _readBackground(directory);
    if (old?.asset == null) throw StateError(tr('请先选取一张背景图片'));
    final manifest = SeriesBackgroundManifest(
      mode: SeriesBackgroundMode.image,
      asset: old!.manifest.asset,
      settings: settings,
      source: old.manifest.source,
    );
    await _writeManifest(directory, manifest);
    return _StoredBackground(manifest, old.asset).selection;
  });

  /// An explicit lightweight fallback, with no background image to load.
  Future<SeriesBackgroundSelection> useGradient(SeriesId id) =>
      _useImageFreeMode(id, SeriesBackgroundMode.gradient);

  /// Reuse the current cover so there is no separate background asset to save.
  Future<SeriesBackgroundSelection> useBlurredCover(SeriesId id) =>
      _useImageFreeMode(id, SeriesBackgroundMode.blurredCover);

  Future<SeriesBackgroundSelection> _useImageFreeMode(
    SeriesId id,
    SeriesBackgroundMode mode,
  ) => _serialize(() async {
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    final old = await _readBackground(directory);
    await _writeManifest(directory, SeriesBackgroundManifest(mode: mode));
    if (old?.asset case final asset?) await _deleteQuietly(asset);
    return SeriesBackgroundSelection(mode: mode);
  });

  /// Remove the selection first. Only that series' previously selected managed
  /// file is then eligible for deletion; no library-wide cleanup is performed.
  Future<void> reset(SeriesId id) => _serialize(() async {
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    final old = (await _readBackground(directory))?.asset;
    final manifest = File(p.join(directory.path, 'background.json'));
    if (await manifest.exists()) await manifest.delete();
    if (old != null) await _deleteQuietly(old);
  });

  /// Reject new work immediately, then wait for accepted writes to finish.
  Future<void> dispose() {
    _disposed = true;
    return _pending;
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    if (_disposed) {
      return Future<T>.error(StateError(tr('作品背景设置已关闭')));
    }
    final operation = _pending.then((_) => action());
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Directory _seriesDirectory(SeriesId id) => Directory(
    p.join(_directory.path, sha256.convert(utf8.encode(id.value)).toString()),
  );

  // Only inspect the two directories owned by this feature. The application
  // support location may itself be legitimately relocated by the user.
  Future<bool> _managedDirectoriesAreValid(Directory seriesDirectory) async {
    try {
      for (final directory in [_directory, seriesDirectory]) {
        final type = await FileSystemEntity.type(
          directory.path,
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.directory) {
          return false;
        }
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _requireManagedDirectories(Directory directory) async {
    if (!await _managedDirectoriesAreValid(directory)) {
      throw FileSystemException(tr('作品背景目录不可用，无法保存或移除背景'), directory.path);
    }
  }

  Future<Uri> _import(
    SeriesId id,
    Uint8List bytes,
    SeriesBackgroundSettings settings,
    SeriesBackgroundSource? source,
  ) async {
    if (bytes.isEmpty) throw FormatException(tr('背景图片为空'));
    if (bytes.length > maxInputBytes) {
      throw FormatException(tr('请选取不超过 40 MB 的背景图片'));
    }
    if (source != null && !source.isValid) {
      throw FormatException(tr('图片来源信息无效，请使用公开且不含凭据的 HTTPS 地址'));
    }
    final token = generateUuidV4();
    final assetName = '$token.png';
    final setting = SeriesBackgroundManifest(
      mode: SeriesBackgroundMode.image,
      asset: assetName,
      settings: settings,
      source: source,
    );
    // Reject oversized attribution before spending work on native decoding.
    final manifestBytes = _encodeManifest(setting);
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    // A bounded native decode retains the complete landscape/portrait image.
    // Re-encoding also freezes an animated input to one static frame.
    final encoded = await _encodeBackground(bytes);
    await _requireManagedDirectories(directory);
    await directory.create(recursive: true);
    await _requireManagedDirectories(directory);
    final old = (await _readBackground(directory))?.asset;
    final asset = File(p.join(directory.path, assetName));
    final pendingAsset = File('${asset.path}.pending');
    final manifest = File(p.join(directory.path, 'background.json'));
    final pendingManifest = File('${manifest.path}.$token.pending');
    var committed = false;
    try {
      await pendingAsset.writeAsBytes(encoded, flush: true);
      await pendingAsset.rename(asset.path);
      await pendingManifest.writeAsBytes(manifestBytes, flush: true);
      // Both files live beside their temporary files, so this is an atomic
      // replacement on the app's supported local filesystems.
      await pendingManifest.rename(manifest.path);
      committed = true;
      if (old != null) await _deleteQuietly(old);
      return asset.uri;
    } finally {
      await _deleteQuietly(pendingAsset);
      await _deleteQuietly(pendingManifest);
      if (!committed) await _deleteQuietly(asset);
    }
  }

  Future<void> _writeManifest(
    Directory directory,
    SeriesBackgroundManifest value,
  ) async {
    final bytes = _encodeManifest(value);
    await _requireManagedDirectories(directory);
    await directory.create(recursive: true);
    await _requireManagedDirectories(directory);
    final manifest = File(p.join(directory.path, 'background.json'));
    final pending = File('${manifest.path}.${generateUuidV4()}.pending');
    try {
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(manifest.path);
    } finally {
      await _deleteQuietly(pending);
    }
  }

  List<int> _encodeManifest(SeriesBackgroundManifest value) {
    final bytes = utf8.encode(jsonEncode(value.toJson()));
    if (bytes.length > SeriesBackgroundManifest.maxBytes) {
      throw FormatException(tr('图片来源信息过长，请缩短后重试'));
    }
    return bytes;
  }

  Future<_StoredBackground?> _readBackground(Directory directory) async {
    final manifest = File(p.join(directory.path, 'background.json'));
    try {
      if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await manifest.length() > SeriesBackgroundManifest.maxBytes) {
        return null;
      }
      final value = SeriesBackgroundManifest.fromJson(
        jsonDecode(await manifest.readAsString()),
      );
      if (value == null) return null;
      final name = value.asset;
      if (name == null) return _StoredBackground(value, null);
      final asset = File(p.join(directory.path, name));
      if (await FileSystemEntity.type(asset.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return _StoredBackground(value, asset);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

class _StoredBackground {
  const _StoredBackground(this.manifest, this.asset);

  final SeriesBackgroundManifest manifest;
  final File? asset;

  SeriesBackgroundSelection get selection => SeriesBackgroundSelection(
    mode: manifest.mode,
    uri: asset?.uri,
    settings: manifest.settings,
    source: manifest.source,
  );
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Artwork already committed remains usable if an old file is busy.
  }
}

Future<Uint8List> _encodeBackground(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 ||
        height <= 0 ||
        math.max(width, height) > SeriesBackgroundStore.maxSourceEdge ||
        width * height > SeriesBackgroundStore.maxSourcePixels) {
      throw FormatException(tr('图片尺寸过大，请先缩小后再设置背景'));
    }
    final scale = math.min(
      1.0,
      SeriesBackgroundStore.maxImageEdge / math.max(width, height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw FormatException(tr('无法生成背景图片'));
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
