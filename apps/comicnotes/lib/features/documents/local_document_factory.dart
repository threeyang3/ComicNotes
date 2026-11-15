import 'dart:io';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../settings/local_storage_service.dart';
import 'document_capabilities.dart';

/// Remote PDFs use native random access; legacy full hashes retain validation.
class LocalDocumentFactory implements DocumentFactory, DocumentInspector {
  const LocalDocumentFactory({
    this.pdfCacheDirectory,
    this.remoteCacheActivity,
    this.cacheBudget,
    this.temporaryDirectory,
    this.capabilities = DocumentCapabilities.all,
  });
  final String? pdfCacheDirectory;
  final DiskCacheActivity? remoteCacheActivity;
  final DiskCacheBudget? cacheBudget;
  final Directory? temporaryDirectory;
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
    if (document.format != DocumentFormat.pdf &&
        document.format != DocumentFormat.epub &&
        document.format != DocumentFormat.mobi) {
      return const DefaultDocumentFactory().open(
        document: document,
        source: source,
        pageMap: pageMap,
      );
    }
    if (document.format == DocumentFormat.mobi) {
      return _openMobi(source, document, pageMap);
    }
    if (document.format == DocumentFormat.epub) {
      return EpubComicDocument.openSource(
        source,
        id: document.id,
        pageMap: pageMap,
        expectedFingerprint: document.fingerprint,
      );
    }
    return _openPdf(
      source,
      id: document.id,
      pageMap: pageMap,
      expectedFingerprint: document.fingerprint,
    );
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

  Future<ComicDocument> _openMobi(
    RandomAccessDataSource source,
    Document document,
    List<DocumentPage> pageMap,
  ) async {
    Future<MobiComicDocument> openLocal(RandomAccessDataSource input) =>
        MobiComicDocument.openSource(
          input,
          id: document.id,
          pageMap: pageMap,
          expectedFingerprint: document.fingerprint,
        );
    if (source is LocalFileDataSource) return openLocal(source);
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
      open: (file) async =>
          openLocal(await LocalFileDataSource.open(file.path)),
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
      );
    }
    if (expectedFingerprint == null ||
        expectedFingerprint.startsWith('pdf-range-v1:')) {
      return PdfComicDocument.openRemote(
        source,
        id: id,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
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
          await _copyRemote(source, file, size);
          if (extension == 'pdf') {
            final received = (await sha256.bind(file.openRead()).first)
                .toString();
            if (expectedFingerprint != '$prefix$received') {
              throw const ComicDocumentException('PDF 内容已改变，请重新导入。');
            }
          }
          final checked = await open(file);
          if (!cacheable) {
            document = checked;
            keepStaging = true;
          } else {
            final fingerprint = checked.fingerprint.substring(prefix.length);
            await checked.close();
            final target = File(p.join(cache.path, '$fingerprint.$extension'));
            releaseFile = await budget?.protect(target);
            if (releaseFile == null &&
                (budget != null || !await target.exists())) {
              await file.rename(target.path);
              releaseFile = await reservation?.finish(
                published: target,
                holdPublished: true,
              );
            }
            document = await open(target);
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
    final output = await file.open(mode: FileMode.write);
    try {
      for (var offset = 0; offset < size;) {
        final remaining = size - offset;
        final bytes = await source.readExact(
          offset,
          remaining < 1024 * 1024 ? remaining : 1024 * 1024,
        );
        await output.writeFrom(bytes);
        offset += bytes.length;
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

  static DocumentFormat formatForPath(String path) =>
      switch (p.extension(path).toLowerCase()) {
        '.cbz' => DocumentFormat.cbz,
        '.pdf' => DocumentFormat.pdf,
        '.epub' => DocumentFormat.epub,
        '.mobi' => DocumentFormat.mobi,
        _ => throw const ComicDocumentException(
          '目前可导入 CBZ、PDF、图片漫画 EPUB 和 MOBI 6 文件。',
        ),
      };

  static Future<ImportedComicDocument> importCopy(
    String selectedPath,
    String directory,
    DocumentId id, {
    void Function(String)? onChapterVersion,
    Future<void> Function(String, String)? copyFile,
  }) async {
    final format = formatForPath(selectedPath);
    if (format == DocumentFormat.cbz) {
      final imported = await CbzDocument.importCopy(
        selectedPath,
        directory,
        id: id,
        copyFile: copyFile,
      );
      return _importSidecar(imported, selectedPath, format, onChapterVersion);
    }
    await Directory(directory).create(recursive: true);
    // A new directory prevents accidental overwrite, even for concurrent imports.
    final owned = await Directory(directory).createTemp('${format.name}-');
    final target = p.join(owned.path, 'original.${format.name}');
    try {
      if (copyFile == null) {
        await File(selectedPath).copy(target);
      } else {
        await copyFile(selectedPath, target);
      }
      final source = await LocalFileDataSource.open(target);
      final ComicDocument document = format == DocumentFormat.pdf
          ? await PdfComicDocument.open(source, id: id)
          : format == DocumentFormat.epub
          ? await EpubComicDocument.openSource(source, id: id)
          : await MobiComicDocument.openSource(source, id: id);
      // Validate the first rendered page before adding anything to the catalog.
      await document.readPage(0).catchError((Object error) async {
        await document.close();
        throw error;
      });
      return await _importSidecar(
        ImportedComicDocument(document: document, replicaLocation: target),
        selectedPath,
        format,
        format == DocumentFormat.epub ? onChapterVersion : null,
      );
    } catch (_) {
      await owned.delete(recursive: true);
      rethrow;
    }
  }

  static Future<ImportedComicDocument> _importSidecar(
    ImportedComicDocument imported,
    String selectedPath,
    DocumentFormat format,
    void Function(String)? onChapterVersion,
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
      json = await readLocalMangaTagSidecar(path, requireRead: before != null);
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

class PdfComicDocument extends ComicDocument implements ComicInfoDocument {
  PdfComicDocument._(
    this._source,
    this._handle,
    this.id,
    this.fingerprint,
    this.pages, [
    this.embeddedComicInfo,
  ]);
  static const _channel = MethodChannel('comicnotes/pdf');
  final RandomAccessDataSource _source;
  String? _remoteKey;
  final String _handle;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final List<ComicPage> pages;
  @override
  final ComicInfo? embeddedComicInfo;
  final Map<int, Uint8List> _cache = {};
  final Map<int, Future<Uint8List>> _pending = {};
  int _cachedBytes = 0;
  bool _closed = false;

  static final Map<String, RandomAccessDataSource> _remoteSources = {};
  static int _nextSource = 0;

  // Portable index signature, deliberately not a full-content SHA256. Remote
  // revision checks additionally protect against replacements between sessions.
  static Future<String> _rangeFingerprint(RandomAccessDataSource source) async {
    final revision = source is VersionedRandomAccessDataSource
        ? await source.contentRevision()
        : null;
    final size = await source.length();
    final count = size < 65536 ? size : 65536;
    final builder = BytesBuilder()..add(utf8.encode('$size:'));
    builder.add(await source.readExact(0, count));
    if (size > count) {
      final tail = size - count < count ? size - count : count;
      builder.add(await source.readExact(size - tail, tail));
    }
    final suffix = revision == null
        ? ''
        : ':${sha256.convert(utf8.encode(revision))}';
    return 'pdf-range-v1:${sha256.convert(builder.takeBytes())}$suffix';
  }

  static Future<PdfComicDocument> openRemote(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    // Small native parser reads share the existing bounded range cache.
    final cached = CachedRandomAccessDataSource(source, blockSize: 65536);
    final key = '${_nextSource++}';
    String? handle;
    try {
      final fingerprint = await _rangeFingerprint(cached);
      if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
        throw const ComicDocumentException('PDF 内容已改变，请重新导入。');
      }
      _remoteSources[key] = cached;
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'readRange') throw MissingPluginException();
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final input = _remoteSources[args['source']];
        if (input == null) throw StateError('PDF source is closed');
        final offset = args['offset'] as int;
        final count = args['count'] as int;
        final size = await input.length();
        if (offset < 0 || count < 0 || offset > size || count > size - offset) {
          throw RangeError('Invalid PDF range');
        }
        return input.readExact(offset, count);
      });
      final metadata = (await _channel.invokeMapMethod<String, dynamic>(
        'openRemote',
        {'source': key, 'size': await cached.length()},
      ))!;
      handle = metadata['handle'] as String;
      final result = PdfComicDocument._(
        cached,
        handle,
        id,
        fingerprint,
        _pages(id, metadata['pageCount'] as int, pageMap),
      );
      result._remoteKey = key;
      return result;
    } catch (error) {
      try {
        if (handle != null) {
          await _channel.invokeMethod<void>('close', {'handle': handle});
        }
      } finally {
        _remoteSources.remove(key);
        await cached.close();
      }
      if (error is PlatformException) {
        throw ComicDocumentException(error.message ?? '无法流式打开 PDF。');
      }
      rethrow;
    }
  }

  static List<ComicPage> _pages(
    DocumentId id,
    int count,
    List<DocumentPage> pageMap,
  ) {
    final saved = {for (final page in pageMap) page.pageIndex: page};
    return List.unmodifiable(
      List<ComicPage>.generate(
        count,
        (index) => ComicPage(
          id: saved[index]?.id ?? PageId('${id.value}/pdf/$index'),
          index: index,
          name: '第 ${index + 1} 页',
          size: 0,
          locator: SourcePageLocator(
            entryName: 'pdf-page-$index',
            entryOccurrence: 0,
            archiveOrder: index,
            uncompressedSize: 0,
            crc32: 0,
          ),
        ),
      ),
    );
  }

  static Future<PdfComicDocument> open(
    LocalFileDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    String? handle;
    try {
      var fingerprint = expectedFingerprint?.startsWith('pdf-range-v1:') == true
          ? await _rangeFingerprint(source)
          : 'pdf-sha256:${await sha256.bind(File(source.identifier).openRead()).first}';
      if (expectedFingerprint != null &&
          fingerprint.startsWith('pdf-range-v1:') &&
          expectedFingerprint.startsWith('$fingerprint:')) {
        fingerprint = expectedFingerprint;
      }
      if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
        throw const ComicDocumentException('PDF 内容已改变，请重新导入，以保留原有笔记的位置。');
      }
      final metadata = await _channel.invokeMapMethod<String, dynamic>('open', {
        'path': source.identifier,
      });
      handle = metadata!['handle'] as String;
      final count = metadata['pageCount'] as int;
      final pages = _pages(id, count, pageMap);
      final chapters = [
        if (metadata['chapters'] case final List<dynamic> values)
          for (final value in values)
            if (value case {
              'title': final String title,
              'page': final int page,
            })
              if (title.trim().isNotEmpty && page >= 0 && page < count)
                ComicChapter(title: title, pageIndex: page),
      ];
      return PdfComicDocument._(
        source,
        handle,
        id,
        fingerprint,
        List.unmodifiable(pages),
        chapters.isEmpty ? null : ComicInfo(chapters: chapters),
      );
    } catch (error) {
      if (handle != null) {
        await _channel.invokeMethod<void>('close', {'handle': handle});
      }
      await source.close();
      if (error is PlatformException) {
        throw ComicDocumentException(error.message ?? '无法打开 PDF。');
      }
      rethrow;
    }
  }

  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
        fingerprint: fingerprint,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) {
    if (_closed) throw StateError('PDF is closed');
    RangeError.checkValidIndex(index, pages);
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(
      index,
      () => _render(index).whenComplete(() {
        _pending.remove(index);
      }),
    );
  }

  Future<Uint8List> _render(int index) async {
    try {
      final bytes = (await _channel.invokeMethod<Uint8List>('render', {
        'handle': _handle,
        'index': index,
      }))!;
      if (!_closed && bytes.length <= 32 * 1024 * 1024) {
        _cache[index] = bytes;
        _cachedBytes += bytes.length;
        while (_cache.length > 4 || _cachedBytes > 32 * 1024 * 1024) {
          _cachedBytes -= _cache.remove(_cache.keys.first)!.length;
        }
      }
      return bytes;
    } catch (error) {
      if (error is PlatformException) {
        throw ComicDocumentException(error.message ?? '无法渲染 PDF 页面。');
      }
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cache.clear();
    _cachedBytes = 0;
    await Future.wait(
      _pending.values.toList().map((future) async {
        try {
          await future;
        } catch (_) {}
      }),
    );
    try {
      await _channel.invokeMethod<void>('close', {'handle': _handle});
    } finally {
      _remoteSources.remove(_remoteKey);
      await _source.close();
    }
  }
}
