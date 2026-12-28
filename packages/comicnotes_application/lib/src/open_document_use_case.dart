import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'chapter_source_version.dart';
import 'deferred_remote_companion.dart';
import 'document_factory.dart';
import 'remote_document_cache.dart';
import 'remote_library.dart' show SourceBinding;
import 'replica_resolver.dart';
import 'source_registry.dart';
import 'session_document.dart';
import 'replica_usage.dart';

final class OpenDocumentUseCase {
  const OpenDocumentUseCase({
    required this.documents,
    required this.replicas,
    required this.pageMaps,
    required this.sources,
    this.resolver = const ReplicaResolver(),
    this.factory = const DefaultDocumentFactory(),
    this.remoteCacheBlockSize = defaultRemoteCacheBlockSize,
    this.remoteCacheMaxBytes = defaultRemoteCacheMaxBytes,
    this.persistentCache,
    this.usage,
    this.offline,
    this.offlineFiles,
  });

  final ReplicaUsage? usage;
  final OfflineStore? offline;
  final OfflineFiles? offlineFiles;
  final DocumentStore documents;
  final DocumentReplicaStore replicas;
  final LibraryCatalog pageMaps;
  final SourceRegistry sources;
  final ReplicaResolver resolver;
  final DocumentFactory factory;
  final int remoteCacheBlockSize;
  final int remoteCacheMaxBytes;
  final PersistentRangeCache? persistentCache;

  Future<ComicDocument> execute(
    DocumentId documentId, {
    CancellationToken? cancellation,
    bool includeSidecar = true,
  }) async => (await _execute(
    documentId,
    cancellation: cancellation,
    includeSidecar: includeSidecar,
  )).$1;

  /// Hands the reader its verified pages while a remote companion is loading.
  /// Explicit metadata/TOC callers continue to use [execute] or the strict
  /// snapshot methods below.
  Future<ComicDocument> openForReading(
    DocumentId id, {
    CancellationToken? cancellation,
  }) async => (await _execute(
    id,
    cancellation: cancellation,
    includeSidecar: true,
    deferCompanion: true,
  )).$1;

  /// Reads a same-name companion without requesting any remote comic bytes.
  Future<ComicInfo?> readMangaTagMetadata(
    DocumentId id, {
    CancellationToken? cancellation,
  }) async {
    final document = _document(id);
    final format = document.format;
    final candidates = _candidates(id);
    while (_hasAvailable(candidates)) {
      cancellation?.throwIfCancelled();
      final replica = resolver.resolve(candidates);
      candidates.remove(replica);
      if (!sources.contains(replica.sourceId)) continue;
      final source = _storage(replica);
      try {
        if (source is LocalStorageSource) {
          final locator = await _authorizedLocator(
            replica,
            offline?.latest(id),
          );
          final local = await source.withFilePath(locator, (path) async {
            for (final base in localMangaTagCompanionBases(
              path,
              format: format.name,
              origins: _origins(id, source),
            )) {
              final json = await readLocalMangaTagSidecar(
                base,
                requireRead: true,
              );
              if (json == null) continue;
              // Check original-location companions against the managed copy.
              final digest = await localCompanionDigest(
                path,
                json,
                requiredForOrigin: base != path,
              );
              final info = parseMangaTagMetadata(
                json,
                format: format.name,
                fileSha256: digest,
              );
              cancellation?.throwIfCancelled();
              if (info != null) return info;
            }
            return null;
          }, cancellation: cancellation);
          if (local != null) return local;
        } else {
          SourceLocator? companion;
          final stat = await source.stat(
            replica.locator,
            cancellation: cancellation,
          );
          final fingerprint = document.fingerprint;
          final parts = fingerprint?.split(':');
          if (parts != null &&
              parts.length == 3 &&
              parts.first == 'pdf-range-v1' &&
              stat.revision != null &&
              sha256.convert(utf8.encode(stat.revision!)).toString() !=
                  parts.last) {
            throw const SourceException(
              kind: SourceErrorKind.integrity,
              message: 'The registered remote PDF was replaced',
              retryable: false,
            );
          }
          final before = await chapterSourceVersionForReplica(
            source,
            replica.locator,
            format: format,
            comicStat: stat,
            cancellation: cancellation,
            onRemoteCompanionLocated: (locator) => companion = locator,
          );
          if (before == null || companion == null) continue;
          final json = await readRemoteMangaTagSidecar(
            source,
            replica.locator,
            cancellation: cancellation,
            requireRead: true,
            locatedCompanion: (locator: companion),
          );
          final after = await chapterSourceVersionForReplica(
            source,
            replica.locator,
            format: format,
            cancellation: cancellation,
          );
          _checkSource(source, cancellation);
          if (before != after) {
            throw const SourceException(
              kind: SourceErrorKind.integrity,
              message: 'Comic or companion changed while reading metadata',
              retryable: true,
            );
          }
          if (json != null)
            return parseMangaTagMetadata(json, format: format.name);
        }
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.notFound) rethrow;
      }
    }
    return null;
  }

  /// Stat the first readable replica without opening the comic or companion.
  Future<String?> chapterSourceVersion(
    DocumentId documentId, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final document = _document(documentId);
    final candidates = _candidates(documentId);
    while (true) {
      final replica = resolver.resolve(candidates);
      final storage = _storage(replica);
      try {
        final locator = await _authorizedLocator(
          replica,
          offline?.latest(documentId),
        );
        final version = await chapterSourceVersionForReplica(
          storage,
          locator,
          format: document.format,
          origins: _origins(documentId, storage),
          cancellation: cancellation,
        );
        _checkSource(storage, cancellation);
        return version;
      } on SourceException catch (error) {
        cancellation?.throwIfCancelled();
        if (error.kind != SourceErrorKind.notFound) rethrow;
        candidates.remove(replica);
        if (!_hasAvailable(candidates)) rethrow;
      }
    }
  }

  /// The TOC can describe a replacement file without changing the stored page
  /// map, reading progress, or the reader's expected fingerprint.
  Future<
    ({
      String? sourceVersion,
      String fingerprint,
      int pageCount,
      List<ComicChapter> chapters,
    })
  >
  readChapterSnapshot(
    DocumentId documentId, {
    CancellationToken? cancellation,
  }) async {
    final (document, sourceVersion) = await _execute(
      documentId,
      cancellation: cancellation,
      includeSidecar: true,
      chaptersOnly: true,
    );
    try {
      cancellation?.throwIfCancelled();
      return (
        sourceVersion: sourceVersion,
        fingerprint: document.fingerprint,
        pageCount: document.pageCount,
        chapters: List<ComicChapter>.unmodifiable(
          document.embeddedComicInfo?.chapters ?? const [],
        ),
      );
    } finally {
      await document.close();
    }
  }

  Document _document(DocumentId documentId) {
    final document = documents.documentById(documentId);
    if (document == null) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Document does not exist: ${documentId.value}',
        retryable: false,
      );
    }
    return document;
  }

  List<DocumentReplica> _candidates(DocumentId documentId) {
    final candidates = replicas.replicasForDocument(documentId).toList();
    final localState = offline?.latest(documentId);
    if (localState?.phase == OfflinePhase.cleanupRequired &&
        candidates.any((r) => r.id == localState!.replicaId)) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Local download requires removal or repair',
        retryable: false,
      );
    }
    return candidates;
  }

  bool _isExternalDownload(DocumentReplica replica, OfflineOperation? owned) =>
      owned?.locationId != null && owned?.replicaId == replica.id;

  Future<SourceLocator> _authorizedLocator(
    DocumentReplica replica,
    OfflineOperation? owned,
  ) async {
    if (!_isExternalDownload(replica, owned)) return replica.locator;
    try {
      final path = await offlineFiles?.path(owned!.target);
      if (path != replica.location) throw const OfflineLocationUnavailable();
      return SourceLocator(path!);
    } on OfflineLocationUnavailable {
      throw const SourceException(
        kind: SourceErrorKind.offline,
        message: 'The authorized download folder is unavailable',
        retryable: true,
      );
    }
  }

  StorageSource _storage(DocumentReplica replica) {
    if (replica.kind == DocumentReplicaKind.remote &&
        !sources.contains(replica.sourceId)) {
      throw const SourceException(
        kind: SourceErrorKind.unauthorized,
        message: 'Remote source is signed out; reconnect it to read this file',
        retryable: false,
      );
    }
    final storage = sources.require(replica.sourceId);
    if (!storage.capabilities.randomAccess) {
      throw const SourceException(
        kind: SourceErrorKind.rangeUnsupported,
        message: 'Source does not support random access',
        retryable: false,
      );
    }
    return storage;
  }

  Iterable<String> _origins(DocumentId id, StorageSource storage) =>
      storage is LocalStorageSource
      ? pageMaps.browseDocument(id)?.originLocations ?? const []
      : const [];

  void _checkSource(StorageSource storage, CancellationToken? cancellation) {
    SourceBinding(sources, storage).check(cancellation);
  }

  bool _hasAvailable(List<DocumentReplica> candidates) => candidates.any(
    (replica) => replica.availability == DocumentAvailability.available,
  );

  Future<(ComicDocument, String?)> _execute(
    DocumentId documentId, {
    required CancellationToken? cancellation,
    required bool includeSidecar,
    bool chaptersOnly = false,
    bool deferCompanion = false,
  }) async {
    cancellation?.throwIfCancelled();
    final document = _document(documentId);
    final candidates = _candidates(documentId);
    (SourceException, StackTrace)? firstMissingRemote;
    (SourceException, StackTrace)? deferredLocalFailure;
    bool registeredAvailable(DocumentReplica candidate) =>
        candidate.availability == DocumentAvailability.available &&
        sources.contains(candidate.sourceId);
    // Provider access can recover. Try already registered alternatives for
    // this open without recording that the external local replica was lost.
    bool tryAlternate(
      DocumentReplica replica,
      StorageSource storage,
      SourceException error,
      StackTrace stack,
    ) {
      if (error.kind != SourceErrorKind.unavailable) return false;
      if (deferredLocalFailure == null) {
        if (replica.kind != DocumentReplicaKind.local ||
            storage is! LocalStorageSource ||
            !error.retryable ||
            !candidates.any(
              (other) => other.id != replica.id && registeredAvailable(other),
            )) {
          return false;
        }
        deferredLocalFailure = (error, stack);
      }
      candidates.remove(replica);
      return true;
    }

    while (true) {
      cancellation?.throwIfCancelled();
      if (deferredLocalFailure case (final failure, final stack)) {
        candidates.removeWhere((candidate) => !registeredAvailable(candidate));
        if (candidates.isEmpty) Error.throwWithStackTrace(failure, stack);
      }
      final replica = resolver.resolve(candidates);
      final storage = _storage(replica);
      final origins = includeSidecar
          ? _origins(documentId, storage)
          : const <String>[];
      final release = usage?.acquire(replica.id) ?? () {};
      // Metadata/parent discovery does not depend on the archive's download
      // link. Start it before opening that link, not only before index parsing.
      final companion =
          includeSidecar &&
              !chaptersOnly &&
              !deferCompanion &&
              replica.kind == DocumentReplicaKind.remote &&
              (document.format == DocumentFormat.cbz ||
                  document.format == DocumentFormat.epub)
          ? _CompanionRead(storage, replica.locator, cancellation)
          : null;
      RandomAccessDataSource raw;
      String? before;
      final owned = offline?.latest(documentId);
      try {
        final locator = await _authorizedLocator(replica, owned);
        if (chaptersOnly) {
          before = await chapterSourceVersionForReplica(
            storage,
            locator,
            format: document.format,
            origins: origins,
            cancellation: cancellation,
          );
          _checkSource(storage, cancellation);
        }
        raw = await storage.openRandomAccess(
          locator,
          cancellation: cancellation,
        );
        if (chaptersOnly && replica.kind == DocumentReplicaKind.remote) {
          try {
            await refreshChapterReadSource(raw, cancellation: cancellation);
          } catch (_) {
            try {
              await raw.close();
            } catch (_) {}
            rethrow;
          }
        }
      } on SourceException catch (error, stackTrace) {
        companion?.dispose();
        release();
        cancellation?.throwIfCancelled();
        if (_isExternalDownload(replica, owned) &&
            (error.kind == SourceErrorKind.offline ||
                error.kind == SourceErrorKind.unavailable ||
                error.kind == SourceErrorKind.notFound)) {
          if (!chaptersOnly) offline!.locationUnavailable(owned!);
          candidates.remove(replica);
          if (!candidates.any(
            (candidate) =>
                candidate.availability == DocumentAvailability.available &&
                sources.contains(candidate.sourceId),
          )) {
            throw const SourceException(
              kind: SourceErrorKind.offline,
              message: 'The authorized download is unavailable',
              retryable: true,
            );
          }
          continue;
        }
        if (tryAlternate(replica, storage, error, stackTrace)) continue;
        if (error.kind != SourceErrorKind.notFound) rethrow;
        candidates.remove(replica);
        if (replica.kind == DocumentReplicaKind.remote) {
          firstMissingRemote ??= (error, stackTrace);
          if (!_hasAvailable(candidates)) {
            final (failure, stack) = deferredLocalFailure ?? firstMissingRemote;
            Error.throwWithStackTrace(failure, stack);
          }
        } else if (!chaptersOnly) {
          replicas.saveReplica(
            DocumentReplica(
              id: replica.id,
              documentId: replica.documentId,
              sourceId: replica.sourceId,
              locator: replica.locator,
              kind: replica.kind,
              availability: DocumentAvailability.missing,
              fingerprint: replica.fingerprint,
              cachedAt: replica.cachedAt,
            ),
          );
          if (owned?.replicaId == replica.id) offline!.missing(owned!);
        }
        if (candidates.isEmpty && deferredLocalFailure == null) rethrow;
        continue;
      } catch (_) {
        companion?.dispose();
        release();
        rethrow;
      }
      try {
        final opened = await _openReplica(
          document,
          replica,
          storage,
          raw,
          cancellation,
          includeSidecar: includeSidecar,
          chaptersOnly: chaptersOnly,
          deferCompanion: deferCompanion,
          chapterVersion: before,
          origins: origins,
          sidecar: companion?.future,
        );
        return (
          LeasedDocument(
            opened,
            release,
            replicaKind: replica.kind,
            replicaLocator: replica.locator,
            screenSource: switch (raw) {
              final ArchiveScreenDocument source
                  when replica.kind == DocumentReplicaKind.remote &&
                      (document.format == DocumentFormat.cbz ||
                          (document.format == DocumentFormat.epub &&
                              opened.epubPublication == null)) =>
                source.archiveScreenSource,
              _ => null,
            },
            readThroughput: switch (raw) {
              final RemoteReadThroughput meter
                  when replica.kind == DocumentReplicaKind.remote =>
                meter,
              _ => null,
            },
          ),
          before,
        );
      } on SourceException catch (error, stackTrace) {
        release();
        if (tryAlternate(replica, storage, error, stackTrace)) continue;
        rethrow;
      } catch (_) {
        release();
        rethrow;
      } finally {
        companion?.dispose();
      }
    }
  }

  Future<ComicDocument> _openReplica(
    Document document,
    DocumentReplica replica,
    StorageSource storage,
    RandomAccessDataSource raw,
    CancellationToken? cancellation, {
    required bool includeSidecar,
    required bool chaptersOnly,
    required bool deferCompanion,
    required String? chapterVersion,
    required Iterable<String> origins,
    required Future<String?>? sidecar,
  }) async {
    var input = raw;
    try {
      if (replica.kind == DocumentReplicaKind.remote) {
        var blockSize = remoteCacheBlockSize;
        if (blockSize == defaultRemoteCacheBlockSize &&
            (document.format == DocumentFormat.cbz ||
                document.format == DocumentFormat.epub) &&
            raw is RangeCacheBlockHint) {
          final hint = (raw as RangeCacheBlockHint).preferredBlockSize;
          if (hint > 0 && hint < blockSize) blockSize = hint;
        }
        input = cacheRemoteDocumentSource(
          raw,
          sourceId: storage.id,
          locator: replica.locator,
          blockSize: blockSize,
          maxCachedBytes: remoteCacheMaxBytes,
          cancellation: cancellation,
          persistentCache: persistentCache,
        );
      }
      cancellation?.throwIfCancelled();
    } catch (_) {
      try {
        await input.close();
      } catch (_) {}
      rethrow;
    }
    final session = storage is SessionBoundSource
        ? (storage as SessionBoundSource).session
        : null;
    // Still await the companion: dropping it would change metadata or chapters.
    // Strict table-of-contents refresh keeps its existing sequential checks.
    ComicDocument? opened;
    var factoryOwnsInput = false;
    try {
      final pages = chaptersOnly
          ? const <DocumentPage>[]
          : pageMaps.pagesForDocument(document.id);
      final readerFactory = factory;
      // The factory owns input after this call, including its failure cleanup.
      factoryOwnsInput = true;
      if (deferCompanion &&
          !chaptersOnly &&
          replica.kind == DocumentReplicaKind.remote &&
          document.format == DocumentFormat.mobi &&
          readerFactory is RemoteMobiReadingFactory) {
        opened = await (readerFactory as RemoteMobiReadingFactory)
            .openRemoteMobiForReading(
              document: document,
              source: input,
              pageMap: pages,
              storage: storage,
              readInitialRevision: raw is InitialSourceRevision
                  ? raw.initialContentRevision
                  : null,
              cancellation: cancellation,
            );
      } else {
        opened = await factory.open(
          document: chaptersOnly
              ? Document(id: document.id, format: document.format, pageCount: 0)
              : document,
          source: input,
          pageMap: pages,
        );
      }
      if (includeSidecar && !(cancellation?.isCancelled ?? false)) {
        if (sidecar != null) {
          final json = await sidecar;
          cancellation?.throwIfCancelled();
          session?.check();
          if (json != null) {
            opened = withMangaTagSidecar(
              opened,
              json,
              format: document.format.name,
            );
          }
        } else if (replica.kind == DocumentReplicaKind.remote &&
            !deferCompanion) {
          opened = await attachRemoteMangaTagSidecar(
            opened,
            storage,
            replica.locator,
            format: document.format,
            cancellation: cancellation,
            requireRead: chaptersOnly,
          );
        } else if (storage is LocalStorageSource) {
          // The open document still owns the file, including its native grant.
          opened = await attachLocalMangaTagSidecar(
            opened,
            raw.identifier,
            format: document.format.name,
            origins: origins,
            requireRead: chaptersOnly,
          );
        }
      }
      cancellation?.throwIfCancelled();
      if (chapterVersion != null) {
        final after = await chapterSourceVersionForReplica(
          storage,
          replica.locator,
          format: document.format,
          origins: origins,
          cancellation: cancellation,
        );
        _checkSource(storage, cancellation);
        if (after != chapterVersion) {
          throw const SourceException(
            kind: SourceErrorKind.integrity,
            message: 'Comic or companion changed while reading its chapters',
            retryable: true,
          );
        }
      }
      _checkSource(storage, cancellation);
      if (includeSidecar &&
          deferCompanion &&
          replica.kind == DocumentReplicaKind.remote &&
          storage is SiblingStorageSource) {
        final materialized =
            document.format == DocumentFormat.mobi ||
            (document.format == DocumentFormat.pdf &&
                document.fingerprint?.startsWith('pdf-sha256:') == true);
        opened = DeferredRemoteCompanion(
          opened,
          registry: sources,
          source: storage,
          locator: replica.locator,
          format: document.format,
          archive: materialized ? null : raw,
          cancellation: cancellation,
          isCurrent: () =>
              documents.documentById(document.id)?.fingerprint ==
                  document.fingerprint &&
              replicas
                  .replicasForDocument(document.id)
                  .any(
                    (row) =>
                        row.id == replica.id &&
                        row.sourceId == replica.sourceId &&
                        row.locator == replica.locator,
                  ),
        );
      }
      return session == null ? opened : SessionDocument(opened, session);
    } catch (_) {
      try {
        await opened?.close();
        if (!factoryOwnsInput) await input.close();
      } catch (_) {}
      rethrow;
    }
  }
}

final class _CompanionRead {
  _CompanionRead(
    StorageSource storage,
    SourceLocator locator,
    CancellationToken? cancellation,
  ) {
    _stopOnCancel = cancellation?.onCancel(_cancellation.cancel);
    if (storage is SessionBoundSource) {
      _stopOnDisconnect = (storage as SessionBoundSource).session.cancellation
          .onCancel(_cancellation.cancel);
    }
    future = readRemoteMangaTagSidecar(
      storage,
      locator,
      cancellation: _cancellation.token,
    );
    // Opening the archive can fail first. The companion retains ownership of
    // any late response and closes it in its own finally block after cancel.
    future.ignore();
  }

  final _cancellation = CancellationController();
  late final Future<String?> future;
  void Function()? _stopOnCancel;
  void Function()? _stopOnDisconnect;

  void dispose() {
    _cancellation.cancel();
    _stopOnCancel?.call();
    _stopOnDisconnect?.call();
  }
}
