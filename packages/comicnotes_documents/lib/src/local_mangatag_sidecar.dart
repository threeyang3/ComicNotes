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

/// Prefer a replica's own companion. An original import location is a fallback
/// for old managed copies, and must identify the same archive by raw SHA-256.
Future<ComicDocument> attachLocalMangaTagSidecar(
  ComicDocument document,
  String path, {
  required String format,
  Iterable<String> origins = const [],
  bool requireRead = false,
}) async {
  String? hash;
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
    if (isOrigin) {
      try {
        hash ??= (await sha256.bind(File(path).openRead()).first).toString();
      } on FileSystemException {
        if (requireRead) rethrow;
        return document;
      }
    }
    final attached = withMangaTagSidecar(
      document,
      sidecar,
      format: format,
      fileSha256: isOrigin ? hash : null,
    );
    if (!identical(attached, document)) return attached;
  }
  return document;
}
