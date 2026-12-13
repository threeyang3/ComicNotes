import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'comic_document.dart';
import 'mangatag_sidecar.dart';

/// Reads only the exact companion of a local comic. A missing or unreadable
/// companion is optional and leaves the comic usable.
Future<String?> readLocalMangaTagSidecar(
  String comicPath, {
  bool requireRead = false,
}) async {
  if (!p.isAbsolute(comicPath)) return null;
  final path = '$comicPath$mangaTagSidecarSuffix';
  try {
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final file = await File(path).open();
    try {
      final bytes = await file.read(mangaTagSidecarMaxBytes + 1);
      return bytes.length > mangaTagSidecarMaxBytes ? null : utf8.decode(bytes);
    } finally {
      await file.close();
    }
  } on FileSystemException {
    if (requireRead) rethrow;
    return null;
  } on FormatException {
    return null;
  }
}

/// Locations consulted by local MangaTag attachment, in precedence order.
Iterable<String> localMangaTagCompanionBases(
  String path, {
  required String format,
  Iterable<String> origins = const [],
}) sync* {
  if (p.isAbsolute(path)) yield path;
  for (final origin in origins.toSet()) {
    if (p.isAbsolute(origin) &&
        !p.equals(path, origin) &&
        p.extension(origin).toLowerCase() == '.$format') {
      yield origin;
    }
  }
}

// Avoid hashing a large local book on every chapter lookup. Reuse a digest
// only for an unchanged file, never for publication or a remote source.
final _recentDigests = <String, ({FileStat stat, String digest})>{};

Future<String?> localCompanionDigest(
  String path,
  String json, {
  bool requiredForOrigin = false,
}) async {
  if (!requiredForOrigin) {
    try {
      final data = jsonDecode(json);
      if (data is! Map || data['sha256'] == null) return null;
    } on FormatException {
      return null;
    }
  }
  final file = File(path);
  final stat = await file.stat();
  bool same(FileStat other) =>
      other.type == FileSystemEntityType.file &&
      stat.size == other.size &&
      stat.modified == other.modified &&
      stat.changed == other.changed;
  final known = _recentDigests[path];
  if (known != null && same(known.stat)) return known.digest;
  final digest = (await sha256.bind(file.openRead()).first).toString();
  if (!same(await file.stat())) throw FileSystemException('File changed', path);
  if (_recentDigests.length >= 64)
    _recentDigests.remove(_recentDigests.keys.first);
  _recentDigests[path] = (stat: stat, digest: digest);
  return digest;
}

/// Prefer a replica's own companion. An original import location is a fallback
/// for old managed copies, and must identify the same archive by raw SHA-256.
Future<ComicDocument> attachLocalMangaTagSidecar(
  ComicDocument document,
  String path, {
  required String format,
  Iterable<String> origins = const [],
  bool requireRead = false,
}) async {
  for (final base in localMangaTagCompanionBases(
    path,
    format: format,
    origins: origins,
  )) {
    final sidecar = await readLocalMangaTagSidecar(
      base,
      requireRead: requireRead,
    );
    if (sidecar == null) continue;
    final isOrigin = !p.equals(path, base);
    final String? hash;
    try {
      hash = await localCompanionDigest(
        path,
        sidecar,
        requiredForOrigin: isOrigin,
      );
    } on FileSystemException {
      if (requireRead) rethrow;
      return document;
    }
    final attached = withMangaTagSidecar(
      document,
      sidecar,
      format: format,
      fileSha256: hash,
    );
    if (!identical(attached, document)) return attached;
  }
  return document;
}
