import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../platform/ipad_original_files.dart';
import '../../platform/local_file_access.dart';
import '../covers/cover_cache.dart';
import '../documents/document_capabilities.dart';
import '../documents/local_document_factory.dart';
import '../editorial/editorial_session.dart'
    show fillComicSourceMetadata, sourceVolumeTitle;
import 'edition_tags.dart'
    show editionDirectoriesForFilePath, editionWithDirectoryHints;
import 'epub_import_title.dart';
import 'import_title.dart';
import 'series_chapter_loader.dart' show chapterCacheEntry;

const localComicExtensions = {'cbz', 'epub', 'pdf', 'mobi'};

enum LocalImportMode { copy, reference }

bool isLocalComicPath(String path) {
  final extension = p.extension(path).toLowerCase();
  return extension.isNotEmpty &&
      localComicExtensions.contains(extension.substring(1));
}

String normalizedLocalComicPath(String path) => p.normalize(p.absolute(path));

String? _editionFromLanguage(String? language, DocumentFormat format) =>
    switch (language?.trim().replaceAll('_', '-').toLowerCase()) {
      'zh-tw' || 'zh-hant-tw' => '台版',
      'ja' || 'ja-jp' || 'jpn' when format == DocumentFormat.epub => '日版',
      'zh-hk' || 'zh-hant-hk' when format == DocumentFormat.epub => '港版',
      'zh-cn' || 'zh-hans-cn' when format == DocumentFormat.epub => '简体版',
      _ => null,
    };

class LocalImportCandidate {
  LocalImportCandidate({
    required this.path,
    required this.title,
    this.existing,
  });
  final String path;
  ImportTitle title;
  final DocumentId? existing;
  bool selected = true;
  bool manuallyEdited = false;
  bool seriesManuallyEdited = false;
  String get name => p.basename(path);

  void applyTitleEdit(ImportTitle value) {
    seriesManuallyEdited |=
        _seriesNameKey(title.series) != _seriesNameKey(value.series);
    title = value;
    manuallyEdited = true;
  }
}

String _seriesNameKey(String title) => title.trim().toLowerCase();

class LocalFolderScan {
  final files = <LocalImportCandidate>[];
  final issues = <String>[];
  int directories = 0;
  bool cancelled = false;
}

/// Enumeration reads names only. Archives are opened serially after review.
/// Symlinks are not followed, so a directory tree cannot recurse into itself.
Future<LocalFolderScan> scanLocalComicFolder(
  String root, {
  required Map<String, DocumentId> knownPaths,
  Future<DocumentId?> Function(String)? findKnownDocument,
  bool Function(String)? isKnownSeries,
  Future<bool> Function(DocumentId)? isReadable,
  Future<List<FileSystemEntity>> Function(String)? listDirectory,
  bool recursive = true,
  CancellationToken? cancellation,
  void Function(LocalFolderScan)? onProgress,
}) async {
  final result = LocalFolderScan();
  final pending = Queue<String>()..add(normalizedLocalComicPath(root));
  while (pending.isNotEmpty) {
    if (cancellation?.isCancelled == true) {
      result.cancelled = true;
      break;
    }
    final folder = pending.removeFirst();
    result.directories++;
    try {
      final listing = listDirectory == null
          ? Directory(folder).list(followLinks: false)
          : Stream<FileSystemEntity>.fromIterable(await listDirectory(folder));
      await for (final item in listing) {
        if (cancellation?.isCancelled == true) {
          result.cancelled = true;
          break;
        }
        final name = p.basename(item.path);
        if (name.startsWith('.') || name == '__MACOSX') continue;
        if (item is Directory) {
          if (recursive) pending.add(item.path);
        } else if (item is File && isLocalComicPath(item.path)) {
          final path = normalizedLocalComicPath(item.path);
          final known = knownPaths[path] ?? await findKnownDocument?.call(path);
          final existing =
              known != null && (isReadable == null || await isReadable(known))
              ? known
              : null;
          result.files.add(
            LocalImportCandidate(
              path: path,
              title: ImportTitle.forLocalPath(
                path,
                isKnownSeries: isKnownSeries,
              ),
              existing: existing,
            ),
          );
        }
      }
    } on Exception {
      result.issues.add('无法读取目录：${LocalFileAccess.displayLocation(folder)}');
    }
    onProgress?.call(result);
    await Future<void>.delayed(Duration.zero);
    if (result.cancelled) break;
  }
  result.files.sort((a, b) {
    final series = a.title.series.compareTo(b.title.series);
    if (series != 0) return series;
    final number = (a.title.number ?? 0).compareTo(b.title.number ?? 0);
    return number != 0 ? number : a.path.compareTo(b.path);
  });
  return result;
}

class LocalComicImportResult {
  const LocalComicImportResult(this.entry, {this.existing = false});
  final LibraryEntry entry;
  final bool existing;
}

typedef _ContentIdentity = (DocumentFormat, String, int);

/// A batch owns one importer, one path index, and at most one open document.
/// Failed/cancelled imports remove only the new managed copy they created.
class LocalComicImporter {
  LocalComicImporter({
    required this.catalog,
    required this.directory,
    this.covers,
    this.capabilities = DocumentCapabilities.all,
    this.importCopy,
    this.copyFile,
    this.readSidecar,
    this.androidDocumentIdentity,
    this.listDirectory,
    this.onMetadata,
    this.onImported,
    this.replicaStore,
    this.originalFiles = const IPadOriginalFiles(),
    this.temporarySources = false,
  }) {
    for (final entry in catalog.browseEntries) {
      for (final path in entry.originLocations) {
        if (entry.isSyncedOnly && LocalFileAccess.isAndroidSelection(path)) {
          continue;
        }
        if (p.isAbsolute(path)) {
          knownPaths[normalizedLocalComicPath(path)] = entry.document.id;
        }
        if (!entry.isSyncedOnly &&
            LocalFileAccess.isAndroidDocumentIdentity(path)) {
          _androidClaims.putIfAbsent(path, () => {}).add(entry.document.id);
        }
      }
      final replica = entry.replica;
      if (replica?.sourceId == const SourceId('local') &&
          p.isAbsolute(replica!.location)) {
        knownPaths[normalizedLocalComicPath(replica.location)] =
            entry.document.id;
      }
      _series[_seriesNameKey(entry.series.title)] = entry.series;
      final androidImport =
          androidDocumentIdentity != null &&
          !entry.isSyncedOnly &&
          entry.originLocations.any(
            (location) =>
                LocalFileAccess.isAndroidSelection(location) ||
                LocalFileAccess.isAndroidDocumentIdentity(location),
          );
      if (temporarySources || androidImport) _indexContent(entry.document);
    }
  }

  final LibraryCatalog catalog;
  final String directory;
  final CoverCache? covers;
  final DocumentCapabilities capabilities;
  final Future<ImportedComicDocument> Function(String, String, DocumentId)?
  importCopy;
  final Future<void> Function(String, String)? copyFile;
  final Future<String?> Function(String)? readSidecar;
  final Future<String?> Function(String)? androidDocumentIdentity;
  final Future<List<FileSystemEntity>> Function(String)? listDirectory;
  final void Function(DocumentId, String, ComicInfo?)? onMetadata;
  final void Function(LibraryEntry, String)? onImported;
  final DocumentReplicaStore? replicaStore;
  final IPadOriginalFiles originalFiles;
  final bool temporarySources;
  final knownPaths = <String, DocumentId>{};
  final importedOrigins = <String, String>{};
  final _series = <String, Series>{};
  final _content = <_ContentIdentity, Set<DocumentId>>{};
  final _androidClaims = <String, Set<DocumentId>>{};

  DocumentId? _knownAndroidDocument(String? identity) {
    final claims = _androidClaims[identity];
    return claims?.length == 1 ? claims!.single : null;
  }

  Future<DocumentId?> findKnownDocument(String path) async {
    final origin = normalizedLocalComicPath(path);
    return knownPaths[origin] ??
        _knownAndroidDocument(await androidDocumentIdentity?.call(origin));
  }

  void _rememberAndroidSelection(
    DocumentId id,
    String origin,
    String identity,
  ) {
    if (catalog case final SqliteLibraryCatalog database) {
      database.rememberImportLocations(id, [origin, identity]);
    }
    knownPaths[origin] = id;
    _androidClaims.putIfAbsent(identity, () => {}).add(id);
  }

  bool isKnownSeries(String title) =>
      _series.containsKey(_seriesNameKey(title));

  ImportTitle titleForPath(String path) => temporarySources
      ? ImportTitle.forScan(p.basename(path), '', isKnownSeries: isKnownSeries)
      : ImportTitle.forLocalPath(path, isKnownSeries: isKnownSeries);

  Iterable<Series> _epubImportCandidates({required bool manualSeries}) {
    if (catalog case final SqliteLibraryCatalog database) {
      return manualSeries
          ? database.readSeriesMetadata()
          : database.reflowableEpubSeries();
    }
    return catalog.browseEntries
        .where((entry) => manualSeries || entry.document.isReflowableEpub)
        .map((entry) => entry.series);
  }

  Series? Function(String) _epubSeriesResolver(
    String? author, {
    required bool manualSeries,
  }) {
    final authorCredits = _authorCredits(author);
    if (!manualSeries && authorCredits.isEmpty) return (_) => null;
    // Read immediately before importing so edits, moves and other imports
    // made while this batch awaited I/O are reflected in the candidates.
    final titleKey = manualSeries ? _seriesNameKey : epubSeriesMatchKey;
    final byTitle = <String, Map<SeriesId, Series>>{};
    for (final series in _epubImportCandidates(manualSeries: manualSeries)) {
      if (manualSeries ||
          _sameAuthorCredits(authorCredits, _authorCredits(series.author))) {
        byTitle.putIfAbsent(titleKey(series.title), () => {})[series.id] =
            series;
      }
    }
    return (title) => byTitle[titleKey(title)]?.values.singleOrNull;
  }

  List<String> _authorCredits(String? author) => (author ?? '')
      .split('、')
      .map((name) => name.trim().toLowerCase())
      .where((name) => name.isNotEmpty)
      .toList();

  bool _sameAuthorCredits(List<String> left, List<String> right) =>
      right.isNotEmpty &&
      left.first == right.first &&
      (left.length <= right.length
          ? left.every(right.contains)
          : right.every(left.contains));

  Publication? _existingTextPublication(SeriesId seriesId, int number) {
    if (catalog case final SqliteLibraryCatalog database) {
      return database.findReflowableEpubVolume(seriesId, number);
    }
    final candidates = <PublicationId, Publication>{};
    for (final entry in catalog.browseEntries) {
      if (entry.series.id == seriesId &&
          entry.publication.type == PublicationType.volume &&
          entry.publication.number == number &&
          entry.document.isReflowableEpub) {
        candidates[entry.publication.id] = entry.publication;
      }
    }
    // An already ambiguous catalog needs the user's organization decision.
    return candidates.length == 1 ? candidates.values.single : null;
  }

  void _indexContent(Document document) {
    final fingerprint = document.fingerprint;
    if (fingerprint == null) return;
    _content
        .putIfAbsent((
          document.format,
          fingerprint,
          document.pageCount,
        ), () => {})
        .add(document.id);
  }

  Future<LibraryEntry?> _identicalManagedCopy(
    _ContentIdentity identity,
    String importedPath,
    CancellationToken? cancellation, {
    bool requireUnique = false,
  }) async {
    final candidates = _content[identity];
    if (candidates == null) return null;
    final source = File(importedPath);
    final length = await source.length();
    Digest? digest;
    LibraryEntry? match;
    for (final id in candidates) {
      final entry = catalog.browseDocument(id);
      if (entry == null || entry.isSyncedOnly) continue;
      final replicas =
          replicaStore?.replicasForDocument(id) ?? [?entry.replica];
      for (final replica in replicas) {
        cancellation?.throwIfCancelled();
        if (replica.sourceId != const SourceId('local') ||
            replica.kind != DocumentReplicaKind.managedLocal ||
            replica.availability != DocumentAvailability.available) {
          continue;
        }
        final existing = File(replica.location);
        try {
          if (await existing.length() != length) continue;
        } on FileSystemException {
          continue;
        }
        // Page fingerprints can match archives with different embedded metadata.
        digest ??= await sha256.bind(source.openRead()).first;
        cancellation?.throwIfCancelled();
        try {
          if (await sha256.bind(existing.openRead()).first == digest) {
            if (!requireUnique) return entry;
            if (match != null) return null;
            match = entry;
            break;
          }
        } on FileSystemException {
          // An unreadable managed file cannot substitute for the received one.
        }
      }
    }
    return match;
  }

  Future<void> _discardStagedFile(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // The receive session also cleans up its staging directory on exit.
    }
  }

  Future<bool> isReadable(
    DocumentId id, {
    LocalImportMode? mode,
    bool verifyOriginal = true,
  }) async {
    final replicas =
        replicaStore?.replicasForDocument(id) ??
        [?catalog.browseDocument(id)?.replica];
    for (final replica in replicas) {
      if (replica.sourceId != const SourceId('local') ||
          replica.availability != DocumentAvailability.available) {
        continue;
      }
      final reference = IPadOriginalFiles.isReference(replica.location);
      if (mode != null && (mode == LocalImportMode.reference) != reference) {
        continue;
      }
      // A preflight listing must not make File Provider materialize books.
      if (reference && !verifyOriginal) continue;
      if (reference
          ? await originalFiles.isReadable(replica.location)
          : await File(replica.location).exists()) {
        return true;
      }
    }
    return false;
  }

  /// [overrideSeries] is false when the import form edited only volume fields.
  Future<LocalComicImportResult> importFile(
    String selectedPath, {
    ImportTitle? hint,
    bool overrideTitles = false,
    bool overrideSeries = true,
    DocumentId? reattachTo,
    CancellationToken? cancellation,
    LocalImportMode mode = LocalImportMode.copy,
    String? selectionLease,
  }) async {
    cancellation?.throwIfCancelled();
    final origin = normalizedLocalComicPath(selectedPath);
    final androidIdentity = await androidDocumentIdentity?.call(origin);
    cancellation?.throwIfCancelled();
    final known = knownPaths[origin] ?? _knownAndroidDocument(androidIdentity);
    if (reattachTo == null && known != null) {
      final existing = catalog.browseDocument(known);
      if (existing != null && await isReadable(known, mode: mode)) {
        if (androidIdentity != null) {
          _rememberAndroidSelection(known, origin, androidIdentity);
        }
        return LocalComicImportResult(existing, existing: true);
      }
      reattachTo = known;
    }
    final format = LocalDocumentFactory.formatForPath(origin);
    capabilities.requireSupported(format);
    final id = reattachTo ?? catalog.allocateDocumentId();
    ImportedComicDocument? imported;
    String? originalReference;
    var committed = false;
    var duplicate = false;
    try {
      String? chapterVersion;
      if (mode == LocalImportMode.reference) {
        if (temporarySources) {
          throw const ComicDocumentException('接收的文件需要复制到漫笺。');
        }
        if (selectionLease == null) {
          throw const ComicDocumentException('请从「文件」重新选择原文件，以保存访问授权。');
        }
        originalReference = await originalFiles.createReference(
          origin,
          selectionLease,
        );
        cancellation?.throwIfCancelled();
        imported = await LocalDocumentFactory.inspectOriginal(
          source: await originalFiles.openReference(
            originalReference,
            cancellation: cancellation,
          ),
          locator: originalReference,
          id: id,
          format: format,
          capabilities: capabilities,
        );
      } else {
        imported = importCopy == null
            ? await LocalDocumentFactory.importCopy(
                origin,
                directory,
                id,
                onChapterVersion: (value) => chapterVersion = value,
                copyFile: copyFile,
                readSidecar: readSidecar,
              )
            : await importCopy!(origin, directory, id);
      }
      final document = imported.document;
      late ComicInfo? info;
      late int pageCount;
      late String fingerprint;
      late List<DocumentPage> pages;
      late bool reflowableEpub;
      Uint8List? cover;
      final coverGeneration = covers?.generation;
      try {
        if (document.id != id) {
          throw StateError('Imported document identity mismatch');
        }
        cancellation?.throwIfCancelled();
        info = document.embeddedComicInfo;
        pageCount = document.pageCount;
        pages = document.documentPages;
        fingerprint = document.fingerprint;
        reflowableEpub =
            format == DocumentFormat.epub && document.epubPublication != null;
        if (covers != null) {
          try {
            cover = await document.coverBytes();
          } catch (_) {
            /* Optional thumbnail. */
          }
        }
      } finally {
        await document.close();
      }
      cancellation?.throwIfCancelled();
      if (reattachTo == null && (temporarySources || androidIdentity != null)) {
        final existing = await _identicalManagedCopy(
          (format, fingerprint, pageCount),
          imported.replicaLocation,
          cancellation,
          requireUnique: androidIdentity != null,
        );
        cancellation?.throwIfCancelled();
        if (existing != null) {
          duplicate = true;
          knownPaths[origin] = existing.document.id;
          if (androidIdentity != null) {
            _rememberAndroidSelection(
              existing.document.id,
              origin,
              androidIdentity,
            );
          }
          return LocalComicImportResult(existing, existing: true);
        }
      }
      final filenameGuess = hint ?? titleForPath(origin);
      final manualTitles = overrideTitles && hint != null;
      final manualSeries = manualTitles && (!reflowableEpub || overrideSeries);
      final author = info?.writer ?? info?.penciller;
      final resolveEpubSeries = reflowableEpub
          ? _epubSeriesResolver(author, manualSeries: manualSeries)
          : null;
      final fileName = p.basename(origin);
      final guessed = resolveEpubSeries != null && !manualSeries
          ? epubMetadataImportTitle(
                  info,
                  fallback: filenameGuess,
                  isKnownSeries: (title) => resolveEpubSeries(title) != null,
                ) ??
                filenameGuess
          : filenameGuess;
      final seriesTitle = manualSeries
          ? hint.series
          : info?.series?.trim().isNotEmpty == true
          ? info!.series!.trim()
          : guessed.series;
      final exactKey = _seriesNameKey(seriesTitle);
      final indexedComicSeries = _series[exactKey];
      final oldSeries = resolveEpubSeries != null
          ? resolveEpubSeries(seriesTitle)
          : indexedComicSeries == null
          ? null
          : catalog.findSeries(indexedComicSeries.id);
      final matchedTitleVariant =
          resolveEpubSeries != null &&
          oldSeries != null &&
          _seriesNameKey(oldSeries.title) != exactKey;
      final series =
          oldSeries ??
          Series(
            id: SeriesId(generateUuidV4()),
            title: seriesTitle,
            author: author,
            originalTitle: info?.originalTitle,
          );
      final embeddedNumber = int.tryParse(info?.number ?? '');
      final number = manualTitles
          ? hint.number
          : embeddedNumber != null && embeddedNumber >= 0
          ? embeddedNumber
          : guessed.number;
      final sourceEdition = info?.edition?.trim();
      final hasSourceEdition =
          sourceEdition != null &&
          sourceEdition.isNotEmpty &&
          sourceEdition.length <= 80;
      final hasSourcePublisher = info?.publisher?.trim().isNotEmpty == true;
      final fallback = number != guessed.number && number != null
          ? ImportTitle.volumeLabel(number)
          : hasSourceEdition || hasSourcePublisher
          ? guessed.withEdition(null).publication
          : guessed.publication;
      final title = manualTitles
          ? ImportTitle.publicationTitle(
              hint.publication,
              series: seriesTitle,
              number: number,
              fallback: fallback,
            )
          : sourceVolumeTitle(
              info,
              series: seriesTitle,
              guessed: guessed,
              number: number,
              fallback: fallback,
            );
      final now = DateTime.now().toUtc();
      final edition = editionWithDirectoryHints(
        hasSourceEdition ? sourceEdition : null,
        directories: temporarySources
            ? const []
            : editionDirectoriesForFilePath(origin),
        fileName: fileName,
        publisher: info?.publisher,
        translator: info?.translator,
      );
      final existingPublication =
          reflowableEpub && !manualTitles && number != null
          ? _existingTextPublication(series.id, number)
          : null;
      final entry = LibraryEntry(
        series: series,
        publication:
            existingPublication ??
            Publication(
              id: PublicationId(generateUuidV4()),
              seriesId: series.id,
              title: title,
              number: number,
              sortOrder: number ?? 0,
              hasDisplayTitle: overrideTitles,
              releaseDate: info?.releaseDate,
            ),
        originLocations: temporarySources
            ? const []
            : [origin, ?androidIdentity],
        edition:
            edition ??
            (!hasSourceEdition && !hasSourcePublisher
                ? guessed.edition
                : null) ??
            _editionFromLanguage(info?.languageIso, format),
        editionPublisher: info?.publisher,
        document: Document(
          id: id,
          format: format,
          title: info?.title ?? p.basenameWithoutExtension(origin),
          originalFilename: fileName,
          pageCount: pageCount,
          fingerprint: fingerprint,
          pages: pages,
          createdAt: now,
        ),
        documentPages: pages,
        replica: DocumentReplica(
          id: DocumentReplicaId(generateUuidV4()),
          documentId: id,
          sourceId: const SourceId('local'),
          locator: SourceLocator(imported.replicaLocation),
          kind: mode == LocalImportMode.reference
              ? DocumentReplicaKind.local
              : DocumentReplicaKind.managedLocal,
          updatedAt: now,
        ),
      );
      DocumentId? attached;
      if (catalog case final SqliteLibraryCatalog database) {
        database.commitOrganizationChanges(() {
          attached = database.attachSyncedLocalFile(entry, target: reattachTo);
          if (reattachTo != null && attached == null) {
            throw const ComicDocumentException('所选文件与书库记录的版本不一致，请选择同一版本的原文件。');
          }
          if (attached == null) database.add(entry);
          if (info != null) {
            fillComicSourceMetadata(
              database,
              attached ?? id,
              fingerprint,
              info,
              keepTitle:
                  overrideTitles ||
                  matchedTitleVariant ||
                  existingPublication?.hasDisplayTitle == true,
              keepNumber: overrideTitles,
            );
          }
        });
      } else if (reattachTo == null) {
        catalog.add(entry);
      } else {
        throw const ComicDocumentException('无法重新绑定该文件。');
      }
      committed = true;
      final actualId = attached ?? id;
      knownPaths[origin] = actualId;
      if (androidIdentity != null) {
        _androidClaims.putIfAbsent(androidIdentity, () => {}).add(actualId);
      }
      if (!temporarySources) importedOrigins[actualId.value] = origin;
      final actual = catalog.browseDocument(actualId) ?? entry;
      _series[_seriesNameKey(actual.series.title)] = actual.series;
      if (temporarySources || androidIdentity != null) {
        _indexContent(actual.document);
      }
      try {
        if (chapterVersion != null) {
          onMetadata?.call(actualId, chapterVersion!, info);
          if (catalog is DocumentChapterCacheStore) {
            (catalog as DocumentChapterCacheStore).saveChapterCache(
              actualId,
              chapterCacheEntry(
                chapterVersion!,
                info?.chapters ?? const [],
                fingerprint: fingerprint,
                pageCount: pageCount,
              ),
            );
          }
        }
      } catch (_) {
        /* Derived metadata can be rebuilt from the stored book. */
      }
      if (cover != null && covers != null) {
        try {
          await covers!.storePrepared(
            actual.document,
            cover,
            expectedGeneration: coverGeneration!,
          );
        } catch (_) {
          /* A cache failure does not roll back a committed book. */
        }
      }
      try {
        onImported?.call(actual, origin);
      } catch (_) {
        /* The import is already committed. */
      }
      return LocalComicImportResult(actual);
    } finally {
      if (!committed && originalReference != null) {
        try {
          await originalFiles.forgetReference(originalReference);
        } on Exception {
          // Preserve the import error if the native store cannot clean up.
        }
      }
      if (!committed &&
          mode == LocalImportMode.copy &&
          imported != null &&
          importCopy == null) {
        final owned = p.dirname(imported.replicaLocation);
        if (p.equals(p.dirname(owned), directory)) {
          try {
            await Directory(owned).delete(recursive: true);
          } on FileSystemException {
            /* Already removed. */
          }
        } else if (p.equals(owned, directory)) {
          for (final path in [
            imported.replicaLocation,
            '${imported.replicaLocation}$mangaTagSidecarSuffix',
          ]) {
            try {
              await File(path).delete();
            } on FileSystemException {
              /* Already removed. */
            }
          }
        }
      }
      if (temporarySources && (committed || duplicate)) {
        await _discardStagedFile(origin);
      }
    }
  }
}
