import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../platform/ipad_original_files.dart' show IPadOriginalDataSource;
import '../settings/local_storage_service.dart';
import 'document_capabilities.dart';
import 'mobi_content_versions.dart';
import 'pdf_comic_document.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'pdf_comic_document.dart' show PdfComicDocument;

/// Remote PDFs use native random access; legacy full hashes retain validation.
class LocalDocumentFactory
    implements DocumentFactory, DocumentInspector, RemoteMobiReadingFactory {
  const LocalDocumentFactory({
    this.pdfCacheDirectory,
    this.remoteCacheActivity,
    this.cacheBudget,
    this.temporaryDirectory,
    this.mobiContentVersions,
    this.localFingerprints,
    this.capabilities = DocumentCapabilities.all,
  });
  final String? pdfCacheDirectory;
  final DiskCacheActivity? remoteCacheActivity;
  final DiskCacheBudget? cacheBudget;
  final Directory? temporaryDirectory;
  final MobiContentVersions? mobiContentVersions;
  final LocalFileFingerprintCache? localFingerprints;
  final DocumentCapabilities capabilities;

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
    try {
      capabilities.requireSupported(document.format);
    } on DocumentCapabilityException {
      // Factory ownership includes rejecting a format before parsing it.
      try {
        await source.close();
      } catch (_) {}
      rethrow;
    }
    return switch (document.format) {
      DocumentFormat.pdf => _openPdf(
        source,
        id: document.id,
        pageMap: pageMap,
        expectedFingerprint: document.fingerprint,
      ),
      DocumentFormat.mobi when source is LocalFileDataSource =>
        MobiComicDocument.openSource(
          source,
          id: document.id,
          pageMap: pageMap,
          expectedFingerprint: document.fingerprint,
          localFingerprints: localFingerprints,
        ),
      DocumentFormat.mobi when source is! IPadOriginalDataSource =>
        _openRemoteMobi(source, document, pageMap),
      _ => const DefaultDocumentFactory().open(
        document: document,
        source: source,
        pageMap: pageMap,
      ),
    };
  }

  @override
  Future<ComicDocument> inspect({
    required DocumentId id,
    required DocumentFormat format,
    required RandomAccessDataSource source,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) => open(
    document: Document(
      id: id,
      format: format,
      pageCount: pageMap.length,
      fingerprint: expectedFingerprint,
    ),
    source: source,
    pageMap: pageMap,
  );

  @override
  Future<ComicDocument> openRemoteMobiForReading({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
    required StorageSource storage,
    required Future<String?> Function()? readInitialRevision,
    CancellationToken? cancellation,
  }) async {
    final provider = storage is SessionStorageSource ? storage.inner : storage;
    final fingerprint = document.fingerprint;
    var verified = false;
    try {
      capabilities.requireSupported(document.format);
      cancellation?.throwIfCancelled();
      if (document.format == DocumentFormat.mobi &&
          provider is BaiduNetdiskStorageSource &&
          readInitialRevision != null &&
          fingerprint != null &&
          pageMap.isNotEmpty &&
          pageMap.length == document.pageCount) {
        final recorded = await mobiContentVersions?.find(fingerprint);
        cancellation?.throwIfCancelled();
        if (recorded != null) {
          // Use the revision pinned to this handle before any content read.
          // The digest was computed from the same bytes as the saved SHA-256.
          final revision = await readInitialRevision();
          cancellation?.throwIfCancelled();
          if (revision != null) {
            final expected = 'md5:${recorded.md5}';
            if (revision != expected) {
              throw ComicDocumentFingerprintMismatch(
                expected: expected,
                actual: revision,
              );
            }
            if (await source.length() != recorded.size) {
              throw ComicDocumentException(tr('MOBI 文件大小已变化，请重新导入以保留原笔记的位置。'));
            }
            cancellation?.throwIfCancelled();
            verified = true;
          }
        }
      }
    } catch (_) {
      try {
        await source.close();
      } catch (_) {}
      rethrow;
    }
    return verified
        ? MobiComicDocument.openVerifiedRanges(
            source,
            id: document.id,
            registeredFingerprint: fingerprint!,
            pageMap: pageMap,
            cancellation: cancellation,
          )
        : open(document: document, source: source, pageMap: pageMap);
  }

  Future<ComicDocument> _openRemoteMobi(
    RandomAccessDataSource source,
    Document document,
    List<DocumentPage> pageMap,
  ) async {
    final cache = Directory(
      pdfCacheDirectory == null
          ? p.join(Directory.systemTemp.path, 'manjian-mobi-cache')
          : p.join(pdfCacheDirectory!, 'mobi'),
    );
    return _openCachedRemote(
      source,
      cache,
      extension: 'mobi',
      expectedFingerprint: document.fingerprint,
      open: (file) async {
        final versions = mobiContentVersions;
        final fingerprint = document.fingerprint;
        final computeMd5 =
            versions != null &&
            (fingerprint == null || await versions.find(fingerprint) == null);
        final book = await MobiComicDocument.openSource(
          await LocalFileDataSource.open(file.path),
          id: document.id,
          pageMap: pageMap,
          expectedFingerprint: fingerprint,
          computeContentMd5: computeMd5,
        );
        if (book.contentMd5 case final md5?) {
          await versions?.remember(
            book.fingerprint,
            md5: md5,
            size: book.contentLength,
          );
        }
        return book;
      },
    );
  }

  Future<ComicDocument> _openPdf(
    RandomAccessDataSource source, {
    required DocumentId id,
    required List<DocumentPage> pageMap,
    String? expectedFingerprint,
  }) async {
    if (source is LocalFileDataSource) {
      return PdfComicDocument.open(
        source,
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
        localFingerprints: localFingerprints,
      );
    }
    if (source is IPadOriginalDataSource ||
        expectedFingerprint == null ||
        expectedFingerprint.startsWith('pdf-range-v1:')) {
      return PdfComicDocument.openRemote(
        source,
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
        fingerprintWholeFile: source is IPadOriginalDataSource,
      );
    }
    if (id.value.startsWith('opds-')) {
      // A first offline download can establish a whole-file PDF hash. If that
      // local copy later disappears, verifying the same hash would copy the
      // entire remote file below. Catalog readers require explicit download
      // consent for that work, while older non-catalog PDFs keep this fallback.
      try {
        await source.close();
      } catch (_) {
        // Preserve the actionable download requirement after cleanup.
      }
      throw SourceException(
        kind: SourceErrorKind.rangeUnsupported,
        message: tr('此在线 PDF 需要完整文件校验，请明确下载后阅读。'),
        retryable: false,
      );
    }
    final cache = Directory(
      pdfCacheDirectory ??
          p.join(Directory.systemTemp.path, 'manjian-pdf-cache'),
    );
    return _openCachedRemote(
      source,
      cache,
      extension: 'pdf',
      expectedFingerprint: expectedFingerprint,
      copyPdf: (file, size) => VerifiedRemotePdfCopy.write(
        file,
        source,
        size: size,
        expectedFingerprint: expectedFingerprint,
      ),
      openPdfCopy: (copy) => copy.open(id: id, pageMap: pageMap),
      open: (file) async => PdfComicDocument.open(
        await LocalFileDataSource.open(file.path),
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
      ),
    );
  }

  Future<ComicDocument> _openCachedRemote(
    RandomAccessDataSource source,
    Directory cache, {
    required String extension,
    required String? expectedFingerprint,
    required Future<ComicDocument> Function(File) open,
    Future<VerifiedRemotePdfCopy> Function(File, int)? copyPdf,
    Future<ComicDocument> Function(VerifiedRemotePdfCopy)? openPdfCopy,
  }) async {
    void Function()? releaseActivity, releaseFile;
    Directory? staging;
    File? stagedFile;
    DiskCacheReservation? reservation;
    ComicDocument? document;
    var keepStaging = false;
    void release() {
      releaseFile?.call();
      releaseActivity?.call();
      if (keepStaging) _removeStaging(staging);
    }

    try {
      try {
        releaseActivity = await remoteCacheActivity?.acquire();
        final budget = cacheBudget;
        final prefix = '$extension-sha256:';
        final hash = expectedFingerprint?.startsWith(prefix) == true
            ? expectedFingerprint!.substring(prefix.length)
            : null;
        if (hash != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
          final cached = File(p.join(cache.path, '$hash.$extension'));
          releaseFile = await budget?.protect(cached);
          if ((budget == null || releaseFile != null) &&
              await cached.exists()) {
            document = await open(cached);
          } else {
            releaseFile?.call();
            releaseFile = null;
          }
        }
        if (document == null) {
          final size = await source.length();
          reservation = await budget?.reserve(cache, size);
          final cacheable = budget == null || reservation != null;
          if (cacheable) await cache.create(recursive: true);
          staging = cacheable
              ? await cache.createTemp('pending-')
              : await (temporaryDirectory ?? Directory.systemTemp).createTemp(
                  'manjian-remote-',
                );
          final file = stagedFile = File(
            p.join(staging.path, 'document.$extension'),
          );
          final verifiedPdf = await copyPdf?.call(file, size);
          if (verifiedPdf == null) await _copyRemote(source, file, size);
          if (!cacheable) {
            document = verifiedPdf == null
                ? await open(file)
                : await openPdfCopy!(verifiedPdf);
            keepStaging = true;
          } else {
            final String fingerprint;
            if (verifiedPdf != null) {
              fingerprint = hash!;
            } else {
              document = await open(file);
              fingerprint = document.fingerprint.substring(prefix.length);
            }
            final target = File(p.join(cache.path, '$fingerprint.$extension'));
            releaseFile = await budget?.protect(target);
            if (releaseFile == null &&
                (budget != null || !await target.exists())) {
              if (verifiedPdf == null) {
                // A rename keeps the verified open file readable on POSIX.
                // Windows may reject the rename while that handle is open.
                if (Platform.isWindows) {
                  await document!.close();
                  document = null;
                }
                await file.rename(target.path);
              } else {
                await verifiedPdf.publish(target.path);
              }
              releaseFile = await reservation?.finish(
                published: target,
                holdPublished: true,
              );
              document ??= verifiedPdf == null
                  ? await open(target)
                  : await openPdfCopy!(verifiedPdf);
            } else {
              // A contender's cached file has no proof from this transfer.
              await document?.close();
              document = null;
              document = await open(target);
            }
          }
        }
      } finally {
        try {
          await source.close();
        } finally {
          if (!keepStaging) {
            _removeStaging(staging);
            await reservation?.finish(staging: stagedFile);
          }
        }
      }
    } catch (_) {
      try {
        await document?.close();
      } catch (_) {
        // Preserve the failure that prevented returning the opened document.
      } finally {
        release();
      }
      rethrow;
    }
    return releaseActivity == null && releaseFile == null && !keepStaging
        ? document
        : LeasedDocument(document, release);
  }

  Future<void> _copyRemote(
    RandomAccessDataSource source,
    File file,
    int size,
  ) async {
    const chunkSize = 1024 * 1024;
    final output = await file.open(mode: FileMode.write);
    try {
      Future<List<int>> readChunk(int offset) {
        final remaining = size - offset;
        return source.readExact(
          offset,
          remaining < chunkSize ? remaining : chunkSize,
        );
      }

      // Keep the same bounded Range size while overlapping adjacent requests.
      // Wait for both to settle before closing the source on failure.
      for (var offset = 0; offset < size; offset += 2 * chunkSize) {
        final chunks = await Future.wait([
          readChunk(offset),
          if (offset + chunkSize < size) readChunk(offset + chunkSize),
        ]);
        for (final bytes in chunks) {
          await output.writeFrom(bytes);
        }
      }
    } finally {
      await output.close();
    }
  }

  static void _removeStaging(Directory? staging) {
    try {
      staging?.deleteSync(recursive: true);
    } on FileSystemException {
      // A staging cleanup failure does not invalidate an open document.
    }
  }

  static DocumentFormat formatForPath(String path) => switch (p
      .extension(path)
      .toLowerCase()) {
    '.cbz' => DocumentFormat.cbz,
    '.pdf' => DocumentFormat.pdf,
    '.epub' => DocumentFormat.epub,
    '.mobi' => DocumentFormat.mobi,
    _ => throw ComicDocumentException(tr('目前可导入 CBZ、PDF、EPUB 和 MOBI 6 文件。')),
  };

  static Future<void> _validateFirstContent(ComicDocument document) async {
    final publication = document.epubPublication;
    if (publication == null) {
      await document.readPage(0);
    } else {
      await document.readEpubResource(
        publication.spine.firstWhere((item) => item.linear).path,
      );
    }
  }

  /// Validate an authorized original without creating an archive or sidecar.
  static Future<ImportedComicDocument> inspectOriginal({
    required RandomAccessDataSource source,
    required String locator,
    required DocumentId id,
    required DocumentFormat format,
    required DocumentCapabilities capabilities,
  }) async {
    ComicDocument? opened;
    try {
      opened = await LocalDocumentFactory(
        capabilities: capabilities,
      ).inspect(id: id, format: format, source: source);
      await _validateFirstContent(opened);
      opened = await attachLocalMangaTagSidecar(
        opened,
        source.identifier,
        format: format.name,
      );
      return ImportedComicDocument(document: opened, replicaLocation: locator);
    } catch (_) {
      await opened?.close();
      rethrow;
    }
  }

  static Future<ImportedComicDocument> importCopy(
    String selectedPath,
    String directory,
    DocumentId id, {
    void Function(String)? onChapterVersion,
    Future<void> Function(String, String)? copyFile,
    Future<String?> Function(String)? readSidecar,
  }) async {
    final format = formatForPath(selectedPath);
    if (format == DocumentFormat.cbz) {
      final imported = await CbzDocument.importCopy(
        selectedPath,
        directory,
        id: id,
        copyFile: copyFile,
      );
      try {
        return await _importSidecar(
          imported,
          selectedPath,
          format,
          onChapterVersion,
          readSidecar,
        );
      } catch (_) {
        try {
          await imported.document.close();
        } catch (_) {}
        try {
          final ownedDir = File(imported.replicaLocation).parent;
          if (await ownedDir.exists()) await ownedDir.delete(recursive: true);
        } on FileSystemException {
          // Best-effort staging cleanup; preserve the original failure.
        }
        rethrow;
      }
    }
    await Directory(directory).create(recursive: true);
    // A new directory prevents accidental overwrite, even for concurrent imports.
    final owned = await Directory(directory).createTemp('${format.name}-');
    final target = p.join(owned.path, 'original.${format.name}');
    ComicDocument? opened;
    try {
      if (copyFile == null) {
        await File(selectedPath).copy(target);
      } else {
        await copyFile(selectedPath, target);
      }
      final source = await LocalFileDataSource.open(target);
      final document = opened = await const LocalDocumentFactory().inspect(
        id: id,
        format: format,
        source: source,
      );
      // Text publications validate their first chapter, never decode XHTML as
      // an image or extract every chapter before adding the book to the library.
      await _validateFirstContent(document);
      return await _importSidecar(
        ImportedComicDocument(document: document, replicaLocation: target),
        selectedPath,
        format,
        format == DocumentFormat.epub ? onChapterVersion : null,
        readSidecar,
      );
    } catch (_) {
      try {
        await opened?.close();
      } catch (_) {}
      try {
        if (await owned.exists()) await owned.delete(recursive: true);
      } on FileSystemException {
        // Best-effort staging cleanup; preserve the original failure.
      }
      rethrow;
    }
  }

  static Future<ImportedComicDocument> _importSidecar(
    ImportedComicDocument imported,
    String selectedPath,
    DocumentFormat format,
    void Function(String)? onChapterVersion,
    Future<String?> Function(String)? readSidecar,
  ) async {
    final path = p.normalize(p.absolute(selectedPath));
    Future<String?> version() async {
      if (onChapterVersion == null) return null;
      try {
        return await chapterSourceVersionForReplica(
          const LocalStorageSource(),
          SourceLocator(imported.replicaLocation),
          format: format,
          origins: [path],
        );
      } on SourceException {
        return null;
      } on FileSystemException {
        return null;
      }
    }

    final before = await version();
    final String? json;
    try {
      json = readSidecar == null
          ? await readLocalMangaTagSidecar(path, requireRead: before != null)
          : await readSidecar(path);
    } on FileSystemException {
      // A transient sidecar error must not be saved as a verified empty result.
      return imported;
    }
    final String? digest;
    try {
      digest = json == null
          ? null
          : (await sha256.bind(File(imported.replicaLocation).openRead()).first)
                .toString();
    } on FileSystemException {
      return imported;
    }
    final document = json == null
        ? imported.document
        : withMangaTagSidecar(
            imported.document,
            json,
            format: format.name,
            fileSha256: digest,
          );
    if (identical(document, imported.document)) {
      if (before != null && before == await version()) {
        onChapterVersion!(before);
      }
      return imported;
    }
    try {
      await File(
        '${imported.replicaLocation}$mangaTagSidecarSuffix',
      ).writeAsString(json!);
      // The cached metadata came from the exact JSON saved beside the copy.
      final copiedVersion = await version();
      if (copiedVersion != null) onChapterVersion!(copiedVersion);
    } on FileSystemException {
      // The original archive has already been copied and is still readable.
    }
    return ImportedComicDocument(
      document: document,
      replicaLocation: imported.replicaLocation,
    );
  }
}
