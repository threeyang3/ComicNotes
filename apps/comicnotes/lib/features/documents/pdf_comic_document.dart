import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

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
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    // Every owner awaits the same drain, native release and source close.
    // Returning early to a second caller can release its usage/cache lease
    // while the first caller still has a render using the native handle.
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
