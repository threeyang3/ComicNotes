import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'package:comicnotes_database/comicnotes_database.dart';

/// Only application-owned cover files can be promoted into durable assets.
final class OrganizationCoverAssets {
  OrganizationCoverAssets(Directory applicationSupport)
    : _cache = p.normalize(p.join(applicationSupport.path, 'metadata-covers')),
      _assets = p.normalize(
        p.join(applicationSupport.path, 'organization-covers'),
      );

  final String _cache;
  final String _assets;
  static const _maximumBytes = 32 * 1024 * 1024;
  static final _digestName = RegExp(r'^([a-f0-9]{64})\.png$');

  String? encode(String value) => _encode(value, publish: true);

  String? forComparison(String value) => _encode(value, publish: false);

  String? _encode(String value, {required bool publish}) {
    if (organizationCoverDigest(value) != null) return value;
    final uri = Uri.tryParse(value);
    if (uri?.scheme == 'comicnotes-document') return value;
    if (uri?.scheme != 'file' || uri!.host.isNotEmpty) return null;
    final path = p.normalize(uri.toFilePath());
    if (p.dirname(path) == _assets) {
      final digest = _digestName.firstMatch(p.basename(path))?.group(1);
      if (digest != null) return 'manjian-cover:$digest';
    }
    if (p.dirname(path) != _cache) return null;
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.file ||
          FileSystemEntity.typeSync(_cache, followLinks: false) !=
              FileSystemEntityType.directory) {
        return null;
      }
      final file = File(path);
      if (p.dirname(file.resolveSymbolicLinksSync()) !=
              Directory(_cache).resolveSymbolicLinksSync() ||
          file.lengthSync() > _maximumBytes) {
        return null;
      }
      final bytes = file.readAsBytesSync();
      final digest = sha256.convert(bytes).toString();
      if (publish) write(digest, bytes);
      return 'manjian-cover:$digest';
    } on FileSystemException {
      return null;
    }
  }

  String decode(String value) {
    final digest = organizationCoverDigest(value);
    return digest == null ? value : _file(digest).uri.toString();
  }

  Future<Set<String>> findMissing(Set<String> digests) async {
    if (digests.isEmpty) return const {};
    return Isolate.run(
      () => {
        for (final digest in digests)
          if (read(digest) == null) digest,
      },
    );
  }

  Future<Uint8List?> readAsync(String digest) =>
      Isolate.run(() => read(digest));

  Uint8List? read(String digest) {
    try {
      final file = _file(digest);
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          file.lengthSync() > _maximumBytes ||
          FileSystemEntity.typeSync(_assets, followLinks: false) !=
              FileSystemEntityType.directory) {
        return null;
      }
      final bytes = file.readAsBytesSync();
      return sha256.convert(bytes).toString() == digest ? bytes : null;
    } on FileSystemException {
      return null;
    }
  }

  bool write(String digest, Uint8List bytes) {
    if (bytes.isEmpty ||
        bytes.length > _maximumBytes ||
        sha256.convert(bytes).toString() != digest) {
      return false;
    }
    if (read(digest) != null) return true;
    final file = _file(digest);
    file.parent.createSync(recursive: true);
    if (FileSystemEntity.typeSync(file.parent.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    final stage = File(
      '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      stage.writeAsBytesSync(bytes, flush: true);
      stage.renameSync(file.path);
      return true;
    } finally {
      try {
        if (stage.existsSync()) stage.deleteSync();
      } on FileSystemException {
        // Best-effort temporary cleanup.
      }
    }
  }

  File _file(String digest) => File(p.join(_assets, '$digest.png'));
}
