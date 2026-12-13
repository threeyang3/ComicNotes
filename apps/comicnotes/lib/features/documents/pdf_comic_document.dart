import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// The verification is usable only by this freshly written copy. Cache files
/// found on disk must keep using [PdfComicDocument.open].
final class VerifiedRemotePdfCopy {
  VerifiedRemotePdfCopy._(this._file, this._fingerprint);

  File? _file;
  final String _fingerprint;

  static Future<VerifiedRemotePdfCopy> write(
    File staging,
    RandomAccessDataSource source, {
    required int size,
    required String expectedFingerprint,
  }) async {
    Stream<List<int>> transfer() async* {
      final output = await staging.open(mode: FileMode.write);
      try {
        const chunkSize = 1024 * 1024;
        for (var offset = 0; offset < size; offset += chunkSize) {
          final remaining = size - offset;
          final bytes = await source.readExact(
            offset,
            remaining < chunkSize ? remaining : chunkSize,
          );
          await output.writeFrom(bytes);
          yield bytes;
        }
      } finally {
        await output.close();
      }
    }

    final fingerprint = 'pdf-sha256:${await sha256.bind(transfer()).first}';
    if (fingerprint != expectedFingerprint) {
      throw ComicDocumentException(tr('PDF 内容已改变，请重新导入。'));
    }
    return VerifiedRemotePdfCopy._(staging, fingerprint);
  }

  Future<void> publish(String path) async {
    _file = await _file!.rename(path);
  }

  Future<PdfComicDocument> open({
    required DocumentId id,
    required List<DocumentPage> pageMap,
  }) {
    final file = _file!;
    _file = null;
    return PdfComicDocument._openLocal(
      file.path,
      id: id,
      pageMap: pageMap,
      verifiedFingerprint: _fingerprint,
    );
  }
}

class PdfComicDocument extends ComicDocument
    implements ComicInfoDocument, ComicReadShutdown {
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
  Future<void>? _cancelPending;
  Future<void>? _closing;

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
    final tail = size - count < count ? size - count : count;
    // Join both reads before closing on failure. Hash in file order even
    // when the tail arrives first.
    final ranges = await Future.wait([
      source.readExact(0, count),
      if (tail > 0) source.readExact(size - tail, tail),
    ]);
    final builder = BytesBuilder()..add(utf8.encode('$size:'));
    for (final range in ranges) {
      builder.add(range);
    }
    final suffix = revision == null
        ? ''
        : ':${sha256.convert(utf8.encode(revision))}';
    return 'pdf-range-v1:${sha256.convert(builder.takeBytes())}$suffix';
  }

  static Stream<Uint8List> _fileChunks(RandomAccessDataSource source) async* {
    const chunkSize = 256 * 1024;
    final length = await source.length();
    for (var offset = 0; offset < length; offset += chunkSize) {
      final remaining = length - offset;
      yield await source.readExact(
        offset,
        remaining < chunkSize ? remaining : chunkSize,
      );
    }
  }

  /// Preflight reads share the parser's range cache. The optional preflight
  /// cancellation token owns only the validation step.
  /// A bookmarked local original uses the same full hash as its managed copy.
  static Future<PdfComicDocument> openRemote(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
    bool fingerprintWholeFile = false,
    ({
      Future<void> Function(RandomAccessDataSource) validate,
      CancellationToken? cancellation,
    })?
    preflight,
  }) async {
    // Small native parser reads share the existing bounded range cache.
    final preflightLifetime = preflight?.cancellation == null
        ? null
        : CancellationController();
    final cached = CachedRandomAccessDataSource(
      source,
      blockSize: 65536,
      ownerCancellation: preflightLifetime?.token,
    );
    final key = '${_nextSource++}';
    String? handle;
    try {
      if (preflight != null) {
        final stop = preflight.cancellation?.onCancel(
          preflightLifetime!.cancel,
        );
        try {
          await preflight.validate(cached);
        } finally {
          stop?.call();
        }
      }
      final fingerprint = fingerprintWholeFile
          ? 'pdf-sha256:${await sha256.bind(_fileChunks(source)).first}'
          : await _rangeFingerprint(cached);
      if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
        throw ComicDocumentException(tr('PDF 内容已改变，请重新导入。'));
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
        throw ComicDocumentException(error.message ?? tr('无法流式打开 PDF。'));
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
          name: trf('第 {index} 页', {'index': index + 1}),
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

  static Future<String> _sha256File(String path) => Isolate.run(
    () async => (await sha256.bind(File(path).openRead()).first).toString(),
    debugName: 'PDF SHA-256',
  );

  static Future<PdfComicDocument> open(
    LocalFileDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
    LocalFileFingerprintCache? localFingerprints,
  }) async {
    final String fingerprint;
    try {
      final String initial;
      if (expectedFingerprint?.startsWith('pdf-range-v1:') == true) {
        initial = await _rangeFingerprint(source);
      } else {
        Future<String> compute() => _sha256File(source.identifier);
        final digest =
            await (localFingerprints?.sha256For(source, compute) ?? compute());
        initial = 'pdf-sha256:$digest';
      }
      var computed = initial;
      if (expectedFingerprint != null &&
          computed.startsWith('pdf-range-v1:') &&
          expectedFingerprint.startsWith('$computed:')) {
        computed = expectedFingerprint;
      }
      if (expectedFingerprint != null && expectedFingerprint != computed) {
        throw ComicDocumentException(tr('PDF 内容已改变，请重新导入，以保留原有笔记的位置。'));
      }
      fingerprint = computed;
    } catch (_) {
      await source.close();
      rethrow;
    }
    return _openLocal(
      source.identifier,
      id: id,
      pageMap: pageMap,
      verifiedFingerprint: fingerprint,
      source: source,
    );
  }

  static Future<PdfComicDocument> _openLocal(
    String path, {
    required DocumentId id,
    required List<DocumentPage> pageMap,
    required String verifiedFingerprint,
    LocalFileDataSource? source,
  }) async {
    final input = source ?? await LocalFileDataSource.open(path);
    String? handle;
    try {
      final metadata = await _channel.invokeMapMethod<String, dynamic>('open', {
        'path': path,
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
                ComicChapter(
                  title: title,
                  pageIndex: page,
                  id: value['id'] as String?,
                  parentId: value['parent'] as String?,
                ),
      ];
      final raw = metadata['metadata'];
      String? field(String name) {
        final value = raw is Map ? raw[name] : null;
        return value is String && value.trim().isNotEmpty ? value : null;
      }

      return PdfComicDocument._(
        input,
        handle,
        id,
        verifiedFingerprint,
        List.unmodifiable(pages),
        chapters.isEmpty && (raw is! Map || raw.isEmpty)
            ? null
            : ComicInfo(
                title: field('title'),
                writer: field('author'),
                summary: field('description'),
                tags: field('tags'),
                languageIso: field('language'),
                publisher: field('publisher'),
                chapters: chapters,
              ),
      );
    } catch (error) {
      try {
        if (handle != null) {
          await _channel.invokeMethod<void>('close', {'handle': handle});
        }
      } finally {
        await input.close();
      }
      if (error is PlatformException) {
        throw ComicDocumentException(error.message ?? tr('无法打开 PDF。'));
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
        throw ComicDocumentException(error.message ?? tr('无法渲染 PDF 页面。'));
      }
      rethrow;
    }
  }

  @override
  void stopPendingReads() {
    if (_closed) return;
    _closed = true;
    _cache.clear();
    _cachedBytes = 0;
    if (_pending.isNotEmpty) {
      final cancelPending = _cancelPending = _cancelPendingRenders();
      cancelPending.ignore();
    }
  }

  Future<void> _cancelPendingRenders() async {
    try {
      await _channel.invokeMethod<void>('cancelPending', {'handle': _handle});
    } on MissingPluginException {
      // Older runners still drain all renders before closing.
    } on PlatformException {
      // Cancellation is optional; the native handle still needs releasing.
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    // Every owner awaits the same drain, native release and source close.
    stopPendingReads();
    final cancelPending = _cancelPending;
    try {
      if (cancelPending != null) await cancelPending;
    } finally {
      await _drainAndRelease();
    }
  }

  Future<void> _drainAndRelease() async {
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
