import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../platform/ipad_original_files.dart';
import '../../platform/local_file_access.dart';
import '../covers/cover_cache.dart';
import '../discovery/series_metadata.dart' show SeriesMetadata;
import '../documents/document_capabilities.dart';
import '../documents/local_document_factory.dart';
import '../editorial/editorial_session.dart'
    show fillComicSourceMetadata, sourceVolumeTitle;
import 'edition_tags.dart'
    show
        editionDirectoriesForFilePath,
        editionDirectorySeriesName,
        editionWithDirectoryHints;
import 'epub_import_title.dart';
import 'import_title.dart';
import 'local_import_mode.dart';
import 'local_import_publication.dart';
import 'local_import_series.dart';
import 'publication_names.dart' show originalVolumeFilename;
import 'series_chapter_loader.dart' show chapterCacheEntry;
import 'volume_display_name.dart' show volumeNumber;

export 'local_import_mode.dart';

const localComicExtensions = {'cbz', 'epub', 'pdf', 'mobi'};

bool localImportTypeUsesNumber(PublicationType type) =>
    type == PublicationType.volume || type == PublicationType.chapter;

bool isLocalComicPath(String path) {
  final extension = p.extension(path).toLowerCase();
  return extension.isNotEmpty &&
      localComicExtensions.contains(extension.substring(1));
}

String normalizedLocalComicPath(String path) => p.normalize(p.absolute(path));

String? _editionFromLanguage(String? language, DocumentFormat format) =>
    switch (language?.trim().replaceAll('_', '-').toLowerCase()) {
      'zh-tw' || 'zh-hant-tw' => '台版', // l10n-ignore
      'ja' ||
      'ja-jp' ||
      'jpn' when format == DocumentFormat.epub => '日版', // l10n-ignore
      'zh-hk' ||
      'zh-hant-hk' when format == DocumentFormat.epub => '港版', // l10n-ignore
      'zh-cn' ||
      'zh-hans-cn' when format == DocumentFormat.epub => '简体版', // l10n-ignore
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
  PublicationType? publicationType;
  late final PublicationType inferredPublicationType = _publicationTypeForPath(
    path,
  );

  void applyTitleEdit(ImportTitle value) {
    seriesManuallyEdited |=
        _seriesNameKey(title.series) != _seriesNameKey(value.series);
    title = value;
    manuallyEdited = true;
  }
}

String _seriesNameKey(String title) => title.trim().toLowerCase();

PublicationType _publicationTypeForPath(String path) =>
    namedImportPublicationType(namedImportPublicationTitle(p.basename(path))) ??
    PublicationType.volume;

ImportTitle _localImportTitle(
  String path, {
  bool Function(String)? isKnownSeries,
  PublicationType? publicationType,
  bool temporary = false,
}) {
  final file = p.basename(path);
  final guessed = temporary
      ? ImportTitle.forScan(file, '', isKnownSeries: isKnownSeries)
      : ImportTitle.forLocalPath(path, isKnownSeries: isKnownSeries);
  if (localImportTypeUsesNumber(
    publicationType ?? _publicationTypeForPath(path),
  )) {
    return guessed;
  }
  final title = namedImportPublicationTitle(file);
  final known = isKnownSeries;
  final series = known == null
      ? null
      : namedImportSeriesPrefix(title, known) ??
            (temporary
                ? null
                : editionDirectoriesForFilePath(
                    path,
                  ).map(editionDirectorySeriesName).where(known).firstOrNull);
  return ImportTitle(series ?? guessed.series, title, null, guessed.edition);
}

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
              title: _localImportTitle(path, isKnownSeries: isKnownSeries),
              existing: existing,
            ),
          );
        }
      }
    } on Exception {
      result.issues.add(
        trf('无法读取目录：{location}', {
          'location': LocalFileAccess.displayLocation(folder),
        }),
      );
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

enum LocalDuplicateKind {
  identical,
  samePages,
  samePublication,
  sameVolume,
  sameFilename,
  sameSeries,
}

class LocalDuplicateMatch {
  const LocalDuplicateMatch({
    required this.entry,
    required this.kind,
    required this.canOpenExisting,
  });

  final LibraryEntry entry;
  final LocalDuplicateKind kind;
  final bool canOpenExisting;
}

class LocalDuplicateReview {
  const LocalDuplicateReview({
    required this.path,
    required this.title,
    required this.matches,
    this.publicationType = PublicationType.volume,
  });

  final String path;
  final ImportTitle title;
  final List<LocalDuplicateMatch> matches;
  final PublicationType publicationType;
}

class LocalDuplicateDecision {
  const LocalDuplicateDecision.openExisting(DocumentId id)
    : documentId = id,
      seriesId = null;

  const LocalDuplicateDecision.importInto(SeriesId id)
    : documentId = null,
      seriesId = id;

  const LocalDuplicateDecision.importAsNew()
    : documentId = null,
      seriesId = null;

  final DocumentId? documentId;
  final SeriesId? seriesId;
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
    this.allowPathReference = false,
    this.temporarySources = false,
    this.freshDownload = false,
    this.batchSeriesMetadata,
    SeriesMetadata? Function(SeriesId)? seriesMetadata,
    Future<List<SeriesMetadata>> Function(String)? lookupSeriesMetadata,
  }) : assert(!freshDownload || temporarySources),
       _series = LocalImportSeries(
         seriesMetadata: seriesMetadata,
         lookupSeriesMetadata: lookupSeriesMetadata,
       ) {
    if (freshDownload && catalog is SqliteLibraryCatalog) return;
    final seenSeries = <SeriesId>{};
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
      if (seenSeries.add(entry.series.id)) _series.remember(entry.series);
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
  final bool allowPathReference;
  final bool temporarySources;

  /// Website archives have a unique staging path and no prior path claims.
  final bool freshDownload;
  final Map<SeriesId, SeriesMetadata> Function(Iterable<SeriesId>)?
  batchSeriesMetadata;
  final knownPaths = <String, DocumentId>{};
  final importedOrigins = <String, String>{};
  final LocalImportSeries _series;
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

  bool isKnownSeries(String title) => _series.isKnown(title);

  Series? _findSeries(SeriesId? id) =>
      id == null ? null : catalog.findSeries(id);

  PublicationType publicationTypeForPath(String path) =>
      _publicationTypeForPath(path);

  ImportTitle titleForPath(String path, {PublicationType? publicationType}) =>
      _localImportTitle(
        path,
        isKnownSeries: isKnownSeries,
        publicationType: publicationType,
        temporary: temporarySources,
      );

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

  Publication? _existingNamedPublication(
    SeriesId seriesId,
    PublicationType type,
    String title,
    DocumentFormat format,
    String? edition,
  ) {
    final currentCatalog = catalog;
    final entries = currentCatalog is SqliteLibraryCatalog
        ? currentCatalog.summariesForSeries(seriesId)
        : currentCatalog.browseEntries.where(
            (entry) => entry.series.id == seriesId,
          );
    final key = namedImportPublicationKey(title);
    // A manual type change preserves the previous number and sort order.
    final matches = entries.where(
      (entry) =>
          entry.publication.type == type &&
          namedImportPublicationKey(entry.publication.title) == key,
    );
    final candidates = {
      for (final entry in matches) entry.publication.id: entry.publication,
    };
    if (candidates.length != 1) return null;
    // A new format or an explicitly different edition can represent the same
    // named publication. Two independent same-format copies with the same or
    // missing edition evidence may be different books that share a title.
    final editionKey = _seriesNameKey(edition ?? '');
    if (matches.any((entry) {
      if (entry.document.format != format) return false;
      final existingEdition = _seriesNameKey(entry.edition ?? '');
      return editionKey.isEmpty ||
          existingEdition.isEmpty ||
          editionKey == existingEdition;
    })) {
      return null;
    }
    return candidates.values.single;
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

  Iterable<DocumentReplica> _localReplicas(LibraryEntry entry) =>
      (replicaStore?.replicasForDocument(entry.document.id) ?? [?entry.replica])
          .where(
            (replica) =>
                replica.sourceId == const SourceId('local') &&
                replica.availability == DocumentAvailability.available,
          );

  Future<List<LocalDuplicateMatch>> _duplicateMatches({
    required String origin,
    required String incoming,
    required _ContentIdentity identity,
    required Set<SeriesId> series,
    required ImportTitle title,
    required PublicationType publicationType,
    required DocumentId? known,
    CancellationToken? cancellation,
  }) async {
    final (format, fingerprint, pageCount) = identity;
    final filename = p.basename(origin).toLowerCase();
    final distinctiveFilename = ImportTitle.hasSeriesName(filename);
    final matches = <LocalDuplicateMatch>[];
    final ambiguousSeries = <SeriesId, LibraryEntry>{};
    final representedSeries = <SeriesId>{};
    final comparison = _LocalArchiveComparison(
      incoming: incoming,
      originals: originalFiles,
      cancellation: cancellation,
    );
    for (final entry in catalog.browseEntries) {
      cancellation?.throwIfCancelled();
      final document = entry.document;
      final sameSeries = series.contains(entry.series.id);
      final samePages =
          document.format == format &&
          document.fingerprint == fingerprint &&
          document.pageCount == pageCount;
      final matchingFilename =
          originalVolumeFilename(entry)?.toLowerCase() == filename;
      final sameFilename =
          document.id == known ||
          (matchingFilename && (sameSeries || distinctiveFilename));
      final sameVolume =
          sameSeries &&
          localImportTypeUsesNumber(publicationType) &&
          publicationType == entry.publication.type &&
          switch ((title.number, volumeNumber(entry))) {
            (final int incomingNumber, final int existingNumber) =>
              incomingNumber == existingNumber,
            (null, null) =>
              title.publication.trim().toLowerCase() ==
                  entry.publication.title.trim().toLowerCase(),
            _ => false,
          };
      final samePublication =
          sameSeries &&
          !localImportTypeUsesNumber(publicationType) &&
          entry.publication.type == publicationType &&
          namedImportPublicationKey(title.publication) ==
              namedImportPublicationKey(entry.publication.title);
      final possibleLegacyCopy =
          matchingFilename && document.fingerprint == null;
      if (!samePages &&
          !sameFilename &&
          !sameVolume &&
          !samePublication &&
          !possibleLegacyCopy) {
        if (sameSeries && series.length > 1) {
          ambiguousSeries.putIfAbsent(entry.series.id, () => entry);
        }
        continue;
      }
      var identical =
          samePages && fingerprint.startsWith('${format.name}-sha256:');
      if (!identical &&
          document.format == format &&
          (samePages || possibleLegacyCopy)) {
        for (final replica in _localReplicas(entry)) {
          if (await comparison.matches(replica.locator)) {
            identical = true;
            break;
          }
        }
      }
      if (!identical &&
          !samePages &&
          !sameVolume &&
          !samePublication &&
          !sameFilename) {
        continue;
      }
      matches.add(
        LocalDuplicateMatch(
          entry: entry,
          kind: identical
              ? LocalDuplicateKind.identical
              : samePages
              ? LocalDuplicateKind.samePages
              : samePublication
              ? LocalDuplicateKind.samePublication
              : sameVolume
              ? LocalDuplicateKind.sameVolume
              : LocalDuplicateKind.sameFilename,
          canOpenExisting: await isReadable(document.id),
        ),
      );
      representedSeries.add(entry.series.id);
    }
    for (final entry in ambiguousSeries.values) {
      if (representedSeries.add(entry.series.id)) {
        matches.add(
          LocalDuplicateMatch(
            entry: entry,
            kind: LocalDuplicateKind.sameSeries,
            canOpenExisting: false,
          ),
        );
      }
    }
    matches.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return matches;
  }

  Future<LibraryEntry?> _identicalManagedCopy(
    _ContentIdentity identity,
    String importedPath,
    CancellationToken? cancellation, {
    bool requireUnique = false,
  }) async {
    final db = catalog;
    final candidates = freshDownload && db is SqliteLibraryCatalog
        ? db.documentsWithContent(identity.$1, identity.$2, identity.$3)
        : _content[identity];
    if (candidates == null) return null;
    final comparison = _LocalArchiveComparison(
      incoming: importedPath,
      originals: originalFiles,
      cancellation: cancellation,
    );
    LibraryEntry? match;
    for (final id in candidates) {
      final entry = catalog.browseDocument(id);
      if (entry == null || entry.isSyncedOnly) continue;
      for (final replica in _localReplicas(entry)) {
        // Page fingerprints can match archives with different embedded metadata.
        if (replica.kind == DocumentReplicaKind.managedLocal &&
            await comparison.matches(replica.locator)) {
          if (!requireUnique) return entry;
          if (match != null) return null;
          match = entry;
          break;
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
    bool keepRegisteredBookmarks = false,
  }) async {
    final replicas =
        replicaStore?.replicasForDocument(id) ??
        [?catalog.browseDocument(id)?.replica];
    for (final replica in replicas) {
      if (replica.sourceId != const SourceId('local') ||
          replica.availability != DocumentAvailability.available) {
        continue;
      }
      final reference = isReferencedLocalReplica(replica);
      final bookmarked = IPadOriginalFiles.isReference(replica.location);
      if (mode != null && (mode == LocalImportMode.reference) != reference) {
        continue;
      }
      // A preflight listing must not make File Provider materialize books.
      if (bookmarked && !verifyOriginal) {
        if (keepRegisteredBookmarks) return true;
        continue;
      }
      if (bookmarked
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
    PublicationType? publicationType,
    bool overrideTitles = false,
    bool overrideSeries = true,
    DocumentId? reattachTo,
    CancellationToken? cancellation,
    LocalImportMode mode = LocalImportMode.copy,
    String? selectionLease,
    Future<LocalDuplicateDecision?> Function(LocalDuplicateReview)?
    reviewDuplicate,
  }) async {
    cancellation?.throwIfCancelled();
    final origin = normalizedLocalComicPath(selectedPath);
    final androidIdentity = await androidDocumentIdentity?.call(origin);
    cancellation?.throwIfCancelled();
    final known = knownPaths[origin] ?? _knownAndroidDocument(androidIdentity);
    if (reattachTo == null && known != null) {
      final existing = catalog.browseDocument(known);
      if (reviewDuplicate == null ||
          temporarySources ||
          androidIdentity != null) {
        if (existing != null && await isReadable(known, mode: mode)) {
          if (androidIdentity != null) {
            _rememberAndroidSelection(known, origin, androidIdentity);
          }
          return LocalComicImportResult(existing, existing: true);
        }
        reattachTo = known;
      } else if (existing != null &&
          !await isReadable(known, mode: mode) &&
          await isReadable(known)) {
        // Changing how an imported file is stored keeps its library identity.
        reattachTo = known;
      }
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
          throw ComicDocumentException(tr('接收的文件需要复制到漫笺。'));
        }
        if (selectionLease != null) {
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
          if (!allowPathReference ||
              !p.isAbsolute(selectedPath) ||
              LocalFileAccess.isAndroidSelection(selectedPath)) {
            throw ComicDocumentException(tr('请从系统文件选择器重新选择原文件，以保存访问授权。'));
          }
          if (await FileSystemEntity.type(origin, followLinks: false) !=
              FileSystemEntityType.file) {
            throw ComicDocumentException(tr('找不到可引用的普通文件，请检查文件位置和访问权限。'));
          }
          cancellation?.throwIfCancelled();
          imported = await LocalDocumentFactory.inspectOriginal(
            source: await const LocalStorageSource().openRandomAccess(
              SourceLocator(origin),
              cancellation: cancellation,
            ),
            locator: origin,
            id: id,
            format: format,
            capabilities: capabilities,
          );
        }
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
      if (catalog case final SqliteLibraryCatalog database when freshDownload) {
        final series = database.importableSeries();
        final metadata = batchSeriesMetadata?.call(series.map((s) => s.id));
        for (final item in series) {
          _series.remember(
            item,
            metadataFor: metadata == null ? null : (id) => metadata[id],
          );
        }
      }
      final fileName = p.basename(origin);
      final embeddedTitle = info?.title;
      final namedTitle = namedImportPublicationTitle(fileName);
      final type =
          publicationType ??
          explicitImportPublicationType(info?.publicationFormat) ??
          namedImportPublicationType(embeddedTitle) ??
          namedImportPublicationType(namedTitle) ??
          PublicationType.volume;
      final numbered = localImportTypeUsesNumber(type);
      final manualTitles = overrideTitles && hint != null;
      final manualSeries =
          manualTitles && ((numbered && !reflowableEpub) || overrideSeries);
      final pathGuess = titleForPath(origin, publicationType: type);
      final filenameGuess = manualTitles || numbered
          ? hint ?? pathGuess
          : pathGuess;
      final author = info?.writer ?? info?.penciller;
      final resolveEpubSeries = reflowableEpub && numbered
          ? _epubSeriesResolver(author, manualSeries: manualSeries)
          : null;
      final guessed = resolveEpubSeries != null && !manualSeries
          ? epubMetadataImportTitle(
                  info,
                  fallback: filenameGuess,
                  isKnownSeries: (title) => resolveEpubSeries(title) != null,
                ) ??
                filenameGuess
          : filenameGuess;
      final embedded =
          numbered &&
              !reflowableEpub &&
              !manualSeries &&
              embeddedTitle != null &&
              ImportTitle.hasSeriesName(embeddedTitle)
          ? ImportTitle.parse(embeddedTitle, isKnownSeries: isKnownSeries)
          : null;
      final sourceSeries =
          !manualSeries && (info?.series?.trim().isNotEmpty ?? false)
          ? info!.series!.trim()
          : null;
      final seriesTitle = manualSeries
          ? filenameGuess.series
          : sourceSeries ??
                (embedded?.number == null ? null : embedded?.series) ??
                (numbered ||
                        embeddedTitle == null ||
                        isKnownSeries(pathGuess.series)
                    ? null
                    : namedImportSeriesPrefix(embeddedTitle, isKnownSeries)) ??
                (numbered ? guessed.series : pathGuess.series);
      final embeddedNumber = int.tryParse(info?.number ?? '');
      final number = !numbered
          ? null
          : manualTitles
          ? filenameGuess.number
          : embeddedNumber != null && embeddedNumber >= 0
          ? embeddedNumber
          : embedded?.number ?? guessed.number;
      final Set<SeriesId> seriesMatches;
      if (reattachTo != null) {
        seriesMatches = {};
      } else if (resolveEpubSeries != null) {
        // Text EPUB retains the unique same-author match from the library.
        seriesMatches = {?resolveEpubSeries(seriesTitle)?.id};
      } else {
        final candidates = numbered
            ? await _series.match(
                info: info,
                embeddedTitle: embedded,
                filename: guessed,
                manual: manualSeries,
              )
            : _series.namedPublicationMatches(
                seriesTitle,
                manual: manualSeries,
              );
        seriesMatches = {...candidates};
        final incomingAuthor = _authorCredits(author);
        final compareCreators =
            numbered ||
            (sourceSeries == null &&
                namedImportPublicationKey(seriesTitle) ==
                    namedImportPublicationKey(namedTitle));
        if (!manualSeries && compareCreators && incomingAuthor.isNotEmpty) {
          seriesMatches.removeWhere((id) {
            final existingAuthor = _authorCredits(
              catalog.findSeries(id)?.author,
            );
            return existingAuthor.isNotEmpty &&
                !_sameAuthorCredits(incomingAuthor, existingAuthor);
          });
        }
      }
      cancellation?.throwIfCancelled();
      var series = reattachTo == null
          ? _findSeries(seriesMatches.singleOrNull)
          : catalog.browseDocument(reattachTo)?.series;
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
      final now = DateTime.now().toUtc();
      final edition =
          editionWithDirectoryHints(
            hasSourceEdition ? sourceEdition : null,
            directories: temporarySources
                ? const []
                : editionDirectoriesForFilePath(origin),
            fileName: fileName,
            publisher: info?.publisher,
            translator: info?.translator,
          ) ??
          (!hasSourceEdition && !hasSourcePublisher ? guessed.edition : null) ??
          _editionFromLanguage(info?.languageIso, format);
      String volumeTitle(Series? target) {
        if (!numbered) {
          if (manualTitles && filenameGuess.publication.trim().isNotEmpty) {
            return filenameGuess.publication.trim();
          }
          final source = namedImportPublicationTitle(embeddedTitle ?? '');
          return source.isNotEmpty &&
                  namedImportPublicationKey(source) !=
                      namedImportPublicationKey(seriesTitle)
              ? source
              : namedTitle;
        }
        if (manualTitles) {
          return ImportTitle.publicationTitle(
            filenameGuess.publication,
            series: seriesTitle,
            number: number,
            fallback: fallback,
          );
        }
        if (reflowableEpub) {
          return sourceVolumeTitle(
            info,
            series: seriesTitle,
            guessed: guessed,
            number: number,
            fallback: fallback,
          );
        }
        final targetNames = target == null
            ? const <String>[]
            : _series.namesFor(target.id);
        final names = {
          ?sourceSeries,
          ...targetNames,
          seriesTitle,
          guessed.series,
        }.toList()..sort((a, b) => b.length.compareTo(a.length));
        final input = info?.title ?? fallback;
        final resolvedFallback =
            number == null &&
                target != null &&
                targetNames.any(
                  (name) =>
                      name.trim().toLowerCase() == input.trim().toLowerCase() ||
                      name.trim().toLowerCase() ==
                          fallback.trim().toLowerCase(),
                )
            ? target.title
            : fallback;
        final bareTitle = ImportTitle.publicationTitle(
          input,
          series: '',
          number: number,
          fallback: resolvedFallback,
        );
        final prefix = names
            .where(
              (name) =>
                  ImportTitle.publicationTitle(
                    input,
                    series: name,
                    number: number,
                    fallback: resolvedFallback,
                  ) !=
                  bareTitle,
            )
            .firstOrNull;
        return sourceVolumeTitle(
          info,
          series: prefix ?? seriesTitle,
          guessed: guessed,
          number: number,
          fallback: resolvedFallback,
        );
      }

      var reviewed = false;
      if (reviewDuplicate != null && reattachTo == null && !temporarySources) {
        final identity = (format, fingerprint, pageCount);
        final title = ImportTitle(
          series?.title ?? seriesTitle,
          volumeTitle(series),
          number,
          edition,
        );
        final matches = await _duplicateMatches(
          origin: origin,
          incoming: imported.replicaLocation,
          identity: identity,
          series: seriesMatches,
          title: title,
          publicationType: type,
          known: known,
          cancellation: cancellation,
        );
        if (matches.isNotEmpty) {
          final decision = await reviewDuplicate(
            LocalDuplicateReview(
              path: origin,
              title: title,
              matches: List.unmodifiable(matches),
              publicationType: type,
            ),
          );
          cancellation?.throwIfCancelled();
          if (decision == null) {
            throw const SourceException(
              kind: SourceErrorKind.cancelled,
              message: 'Operation cancelled',
              retryable: false,
            );
          }
          reviewed = true;
          if (decision.documentId case final documentId?) {
            if (!matches.any(
              (match) =>
                  match.entry.document.id == documentId &&
                  match.canOpenExisting,
            )) {
              throw StateError('Selected duplicate cannot be opened');
            }
            final existing = catalog.browseDocument(documentId);
            if (existing == null || !await isReadable(documentId)) {
              throw ComicDocumentException(tr('书库文件已不可读，请重新选择导入。'));
            }
            return LocalComicImportResult(existing, existing: true);
          }
          if (decision.seriesId case final seriesId?) {
            if (!matches.any((match) => match.entry.series.id == seriesId)) {
              throw StateError('Selected series was not offered for review');
            }
            series = _findSeries(seriesId);
            if (series == null) {
              throw ComicDocumentException(tr('书库系列已不存在，请重新导入。'));
            }
            if (catalog is SqliteLibraryCatalog) {
              final restorable = matches.where((match) {
                final document = match.entry.document;
                return match.entry.series.id == seriesId &&
                    !match.canOpenExisting &&
                    (match.kind == LocalDuplicateKind.identical ||
                        document.id == known) &&
                    (
                          document.format,
                          document.fingerprint,
                          document.pageCount,
                        ) ==
                        identity;
              }).singleOrNull;
              reattachTo = restorable?.entry.document.id;
            }
          }
        }
      }
      final standaloneMetadata = numbered || !manualSeries;
      final resolvedSeries =
          series ??
          Series(
            id: SeriesId(generateUuidV4()),
            title: seriesTitle,
            author: standaloneMetadata ? author : null,
            originalTitle: standaloneMetadata ? info?.originalTitle : null,
          );
      final matchedTitleVariant =
          resolveEpubSeries != null &&
          _seriesNameKey(resolvedSeries.title) != _seriesNameKey(seriesTitle);
      final title = volumeTitle(resolvedSeries);
      final existingPublication = !numbered && series != null
          ? _existingNamedPublication(
              resolvedSeries.id,
              type,
              title,
              format,
              edition,
            )
          : type == PublicationType.volume &&
                reflowableEpub &&
                !manualTitles &&
                number != null
          ? _existingTextPublication(resolvedSeries.id, number)
          : null;
      final entry = LibraryEntry(
        series: resolvedSeries,
        publication:
            existingPublication ??
            Publication(
              id: PublicationId(generateUuidV4()),
              seriesId: resolvedSeries.id,
              title: title,
              type: type,
              number: number,
              sortOrder: number ?? 0,
              hasDisplayTitle: overrideTitles,
              releaseDate: info?.releaseDate,
            ),
        originLocations: temporarySources
            ? const []
            : [origin, ?androidIdentity],
        edition: edition,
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
          if (!reviewed || reattachTo != null) {
            attached = database.attachSyncedLocalFile(
              entry,
              target: reattachTo,
            );
          }
          if (reattachTo != null && attached == null) {
            throw ComicDocumentException(tr('所选文件与书库记录的版本不一致，请选择同一版本的原文件。'));
          }
          if (attached == null) database.add(entry);
          if (info != null) {
            final stored = attached == null
                ? entry.publication
                : database.summaryForDocument(attached!)?.publication;
            final named =
                stored != null && !localImportTypeUsesNumber(stored.type);
            fillComicSourceMetadata(
              database,
              attached ?? id,
              fingerprint,
              info,
              keepTitle:
                  overrideTitles ||
                  named ||
                  matchedTitleVariant ||
                  existingPublication?.hasDisplayTitle == true,
              keepNumber: overrideTitles || named,
              keepSeriesMetadata: named,
              sourceTitle: attached == null ? entry.publication.title : null,
            );
          }
        });
      } else if (reattachTo == null) {
        catalog.add(entry);
      } else {
        throw ComicDocumentException(tr('无法重新绑定该文件。'));
      }
      committed = true;
      final actualId = attached ?? id;
      knownPaths[origin] = actualId;
      if (androidIdentity != null) {
        _androidClaims.putIfAbsent(androidIdentity, () => {}).add(actualId);
      }
      if (!temporarySources) importedOrigins[actualId.value] = origin;
      final actual = catalog.browseDocument(actualId) ?? entry;
      _series.remember(actual.series);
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

class _LocalArchiveComparison {
  _LocalArchiveComparison({
    required String incoming,
    required IPadOriginalFiles originals,
    required this.cancellation,
  }) : _incoming = SourceLocator(incoming),
       _source = IPadReferencedLocalSource(originals: originals);

  final SourceLocator _incoming;
  final IPadReferencedLocalSource _source;
  final CancellationToken? cancellation;
  Future<int>? _incomingSize;
  Future<Digest>? _incomingDigest;

  Future<bool> matches(SourceLocator existing) async {
    try {
      return await _source.withFilePath(existing, (path) async {
        final file = File(path);
        final size = await (_incomingSize ??= _source.withFilePath(
          _incoming,
          (incoming) => File(incoming).length(),
          cancellation: cancellation,
        ));
        if (await file.length() != size) return false;
        final digest = await (_incomingDigest ??= _source.withFilePath(
          _incoming,
          (incoming) => sha256.bind(File(incoming).openRead()).first,
          cancellation: cancellation,
        ));
        cancellation?.throwIfCancelled();
        return await sha256.bind(file.openRead()).first == digest;
      }, cancellation: cancellation);
    } on FileSystemException {
      return false;
    } on SourceException catch (error) {
      if (error.kind == SourceErrorKind.cancelled) rethrow;
      return false;
    }
  }
}
