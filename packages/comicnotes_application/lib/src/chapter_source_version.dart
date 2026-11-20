import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

/// A metadata-only stamp for the archive and every eligible MangaTag companion.
/// A source without version metadata cannot validate a saved table of contents.
/// [onRemoteCompanionLocated] reports a verified remote location, or verified
/// absence, only after constructing a usable version stamp. It can be reused
/// for the immediately following read, followed by an independent version check.
Future<String?> chapterSourceVersionForReplica(
  StorageSource source,
  SourceLocator locator, {
  required DocumentFormat format,
  Iterable<String> origins = const [],
  SourceStat? comicStat,
  CancellationToken? cancellation,
  void Function(SourceLocator? locator)? onRemoteCompanionLocated,
}) async {
  cancellation?.throwIfCancelled();
  if (source is LocalStorageSource) {
    return source.withFilePath(locator, (path) async {
      final archive = await FileStat.stat(path);
      if (archive.type != FileSystemEntityType.file) throw _missingComic;
      final companions = [
        for (final base in localMangaTagCompanionBases(
          path,
          format: format.name,
          origins: origins,
        ))
          await _localCompanionStamp(base),
      ];
      return jsonEncode([
        1,
        source.id.value,
        locator.value,
        format.name,
        _localFileStamp(archive),
        companions,
      ]);
    }, cancellation: cancellation);
  }
  if (!source.capabilities.stat) return null;
  final archive =
      comicStat ?? await source.stat(locator, cancellation: cancellation);
  if (archive.kind != SourceEntryKind.file) throw _missingComic;
  if (_remoteFileStamp(archive) == null) return null;

  final sibling = await _sibling(source, locator, cancellation);
  SourceStat? companion;
  SourceLocator? readableSibling;
  if (sibling != null) {
    final metadata = await _statSibling(source, sibling, cancellation);
    if (metadata?.kind == SourceEntryKind.file) {
      if (_remoteFileStamp(metadata!) == null) return null;
      companion = metadata;
      readableSibling = sibling;
    }
  }
  cancellation?.throwIfCancelled();
  onRemoteCompanionLocated?.call(readableSibling);
  return remoteChapterSourceVersion(
    source.id,
    locator,
    format,
    archive,
    companion,
  );
}

/// Records the identity of a verified archive and its discovered companion.
String? remoteChapterSourceVersion(
  SourceId source,
  SourceLocator locator,
  DocumentFormat format,
  SourceStat archive,
  SourceStat? companion,
) {
  final stamp = _remoteFileStamp(archive);
  if (stamp == null) return null;
  final companionStamp = companion == null ? null : _remoteFileStamp(companion);
  if (companion != null && companionStamp == null) return null;
  return jsonEncode([
    1,
    source.value,
    locator.value,
    format.name,
    stamp,
    companionStamp,
  ]);
}

const _missingComic = SourceException(
  kind: SourceErrorKind.notFound,
  message: 'Comic file does not exist',
  retryable: false,
);

Future<List<Object?>> _localCompanionStamp(String base) async {
  final path = '$base$mangaTagSidecarSuffix';
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type != FileSystemEntityType.file) return [path, null];
  final stat = await FileStat.stat(path);
  return [
    path,
    if (stat.type == FileSystemEntityType.file) _localFileStamp(stat) else null,
  ];
}

List<int> _localFileStamp(FileStat stat) => [
  stat.size,
  stat.modified.microsecondsSinceEpoch,
  stat.changed.microsecondsSinceEpoch,
];

List<Object?>? _remoteFileStamp(SourceStat stat) {
  final revision = stat.revision;
  final modified = stat.modifiedAt?.microsecondsSinceEpoch;
  if ((revision == null || revision.isEmpty) &&
      (modified == null || stat.size == null)) {
    return null;
  }
  return [stat.locator.value, stat.size, revision, modified];
}

Future<SourceLocator?> _sibling(
  StorageSource source,
  SourceLocator file,
  CancellationToken? cancellation,
) async {
  if (source is! SiblingStorageSource) return null;
  return (source as SiblingStorageSource).siblingWithSuffix(
    file,
    mangaTagSidecarSuffix,
    cancellation: cancellation,
  );
}

Future<SourceStat?> _statSibling(
  StorageSource source,
  SourceLocator locator,
  CancellationToken? cancellation,
) async {
  try {
    return await source.stat(locator, cancellation: cancellation);
  } on SourceException catch (error) {
    if (error.kind != SourceErrorKind.notFound) rethrow;
    return null;
  }
}

/// Pins a fresh version before parsing. Some providers otherwise reuse a
/// download link obtained before the current metadata was checked.
Future<void> refreshChapterReadSource(
  RandomAccessDataSource source, {
  CancellationToken? cancellation,
}) async {
  cancellation?.throwIfCancelled();
  if (source is VersionedRandomAccessDataSource) await source.contentRevision();
  cancellation?.throwIfCancelled();
}

/// Read an optional companion. Cache writers require transient failures to
/// surface so an unavailable companion is not recorded as an empty directory.
Future<ComicDocument> attachRemoteMangaTagSidecar(
  ComicDocument document,
  StorageSource source,
  SourceLocator locator, {
  required DocumentFormat format,
  CancellationToken? cancellation,
  bool requireRead = false,
  ({SourceLocator? locator})? locatedCompanion,
}) async {
  final json = await readRemoteMangaTagSidecar(
    source,
    locator,
    cancellation: cancellation,
    requireRead: requireRead,
    locatedCompanion: locatedCompanion,
  );
  return json == null
      ? document
      : withMangaTagSidecar(document, json, format: format.name);
}

/// Retrieves a companion independently of the archive's page index.
/// [locatedCompanion] is only for a verified discovery in this same operation;
/// a null locator records confirmed absence. The caller must recheck the source
/// version afterwards. Omit the record to perform normal fresh discovery.
Future<String?> readRemoteMangaTagSidecar(
  StorageSource source,
  SourceLocator locator, {
  CancellationToken? cancellation,
  bool requireRead = false,
  ({SourceLocator? locator})? locatedCompanion,
}) async {
  SourceLocator? sibling;
  RandomAccessDataSource? sidecar;
  try {
    cancellation?.throwIfCancelled();
    sibling = locatedCompanion == null
        ? await _sibling(source, locator, cancellation)
        : locatedCompanion.locator;
    cancellation?.throwIfCancelled();
    if (sibling == null) return null;
    sidecar = await source.openRandomAccess(
      sibling,
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    if (requireRead) {
      await refreshChapterReadSource(sidecar, cancellation: cancellation);
    }
    final length = await sidecar.length();
    if (length <= 0 || length > mangaTagSidecarMaxBytes) return null;
    final bytes = await sidecar.readExact(
      0,
      length,
      cancellation: cancellation,
    );
    return utf8.decode(bytes);
  } on SourceException catch (error) {
    if (requireRead &&
        (error.kind != SourceErrorKind.notFound ||
            sibling == null ||
            !source.capabilities.stat ||
            await _statSibling(source, sibling, cancellation) != null)) {
      rethrow;
    }
    return null;
  } on FormatException {
    return null;
  } finally {
    try {
      await sidecar?.close();
    } catch (_) {}
  }
}
