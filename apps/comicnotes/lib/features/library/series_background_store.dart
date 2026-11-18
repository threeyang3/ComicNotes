import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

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

  /// Missing or invalid local artwork falls back to the normal series cover.
  Future<Uri?> load(SeriesId id) => _serialize(() async {
    final directory = _seriesDirectory(id);
    if (!await _managedDirectoriesAreValid(directory)) return null;
    final asset = await _selectedAsset(directory);
    return asset?.uri;
  });

  /// Copy an external selection into managed storage before remembering it;
  /// the original file and its sandbox permission are never needed afterwards.
  Future<Uri> importFile(SeriesId id, File file) => _serialize(() async {
    if (await file.length() > maxInputBytes) {
      throw const FormatException('请选取不超过 40 MB 的背景图片');
    }
    return _import(id, await file.readAsBytes());
  });

  Future<Uri> importBytes(SeriesId id, Uint8List bytes) =>
      _serialize(() => _import(id, bytes));

  /// Remove the selection first. Only that series' previously selected managed
  /// file is then eligible for deletion; no library-wide cleanup is performed.
  Future<void> reset(SeriesId id) => _serialize(() async {
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    final old = await _selectedAsset(directory);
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
      return Future<T>.error(StateError('作品背景设置已关闭'));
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
      throw FileSystemException('作品背景目录不可用，无法保存或移除背景', directory.path);
    }
  }

  Future<Uri> _import(SeriesId id, Uint8List bytes) async {
    if (bytes.isEmpty) throw const FormatException('背景图片为空');
    if (bytes.length > maxInputBytes) {
      throw const FormatException('请选取不超过 40 MB 的背景图片');
    }
    final directory = _seriesDirectory(id);
    await _requireManagedDirectories(directory);
    // A bounded native decode retains the complete landscape/portrait image.
    // Re-encoding also freezes an animated input to one static frame.
    final encoded = await _encodeBackground(bytes);
    await _requireManagedDirectories(directory);
    await directory.create(recursive: true);
    await _requireManagedDirectories(directory);
    final old = await _selectedAsset(directory);
    final token = generateUuidV4();
    final assetName = '$token.png';
    final asset = File(p.join(directory.path, assetName));
    final pendingAsset = File('${asset.path}.pending');
    final manifest = File(p.join(directory.path, 'background.json'));
    final pendingManifest = File('${manifest.path}.$token.pending');
    var committed = false;
    try {
      await pendingAsset.writeAsBytes(encoded, flush: true);
      await pendingAsset.rename(asset.path);
      await pendingManifest.writeAsString(
        jsonEncode({'version': 1, 'asset': assetName}),
        flush: true,
      );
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

  Future<File?> _selectedAsset(Directory directory) async {
    final manifest = File(p.join(directory.path, 'background.json'));
    try {
      if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await manifest.length() > 4096) {
        return null;
      }
      final value = jsonDecode(await manifest.readAsString());
      if (value is! Map<String, dynamic> || value['version'] != 1) return null;
      final name = value['asset'];
      if (name is! String || !_assetName.hasMatch(name)) return null;
      final asset = File(p.join(directory.path, name));
      if (await FileSystemEntity.type(asset.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return asset;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

final _assetName = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.png$',
);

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
      throw const FormatException('图片尺寸过大，请先缩小后再设置背景');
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
    if (png == null) throw const FormatException('无法生成背景图片');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
