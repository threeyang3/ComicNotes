import 'dart:convert';
import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'comic_document.dart';
import 'kindle_metadata.dart' show kindleComicInfo;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Unencrypted MOBI 6 image comics. Reads the classic HTML rendition in a
/// dual-format file; KF8-only, HUFF/CDIC and flowing text are explicitly rejected.
class MobiComicDocument extends ComicDocument
    implements ComicPresentation, ComicInfoDocument {
  MobiComicDocument._(
    this._source,
    this.id,
    this.fingerprint,
    this._offsets,
    this._records,
    this._coverRecord,
    this.rightToLeft, {
    this.contentMd5,
    this.embeddedComicInfo,
    List<DocumentPage>? registeredPageMap,
  }) : _registeredPageMap = registeredPageMap {
    pages = List.unmodifiable(
      List.generate(_records.length, (index) {
        final record = _records[index];
        return ComicPage(
          id: PageId('${id.value}/mobi/$index'),
          index: index,
          name: trf('第 {index} 页', {'index': index + 1}),
          size: _offsets[record + 1] - _offsets[record],
          locator: SourcePageLocator(
            entryName: 'mobi-record-$record',
            entryOccurrence: 0,
            archiveOrder: record,
            uncompressedSize: _offsets[record + 1] - _offsets[record],
            crc32: 0,
          ),
        );
      }),
    );
  }
  final RandomAccessDataSource _source;
  @override
  final DocumentId id;
  @override
  final String fingerprint;

  /// MD5 of all source bytes when requested through [openSource].
  final String? contentMd5;
  @override
  final ComicInfo? embeddedComicInfo;
  int get contentLength => _offsets.last;
  final List<int> _offsets;
  final List<int> _records;
  final int? _coverRecord;
  final List<DocumentPage>? _registeredPageMap;
  @override
  final bool rightToLeft;
  @override
  late final List<ComicPage> pages;
  bool _closed = false;

  static Future<MobiComicDocument> openSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
    bool computeContentMd5 = false,
    LocalFileFingerprintCache? localFingerprints,
  }) => _open(
    source,
    id: id,
    pageMap: pageMap,
    expectedFingerprint: expectedFingerprint,
    computeContentMd5: computeContentMd5,
    localFingerprints: localFingerprints,
  );

  /// Indexes a supported image MOBI and fetches image records on demand.
  ///
  /// Its index fingerprint is only for a transient reading session. Use
  /// [openSource] for the full-file fingerprint required by library entries.
  static Future<MobiComicDocument> openSparseSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    CancellationToken? cancellation,
  }) => _open(source, id: id, sparse: true, cancellation: cancellation);

  /// Opens an indexed reading session against a source whose exact bytes the
  /// caller has independently verified against the registered file.
  ///
  /// Only the index and requested images are read. The caller must pin the
  /// verified version for all later reads on [source].
  static Future<MobiComicDocument> openVerifiedRanges(
    RandomAccessDataSource source, {
    required DocumentId id,
    required String registeredFingerprint,
    required List<DocumentPage> pageMap,
    CancellationToken? cancellation,
  }) => _open(
    source,
    id: id,
    pageMap: pageMap,
    registeredFingerprint: registeredFingerprint,
    cancellation: cancellation,
  );

  static final _fullFingerprint = RegExp(r'mobi-sha256:[0-9a-f]{64}');

  static Future<MobiComicDocument> _open(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
    bool computeContentMd5 = false,
    LocalFileFingerprintCache? localFingerprints,
    bool sparse = false,
    String? registeredFingerprint,
    CancellationToken? cancellation,
  }) async {
    try {
      cancellation?.throwIfCancelled();
      final List<DocumentPage>? registeredPageMap;
      if (registeredFingerprint != null) {
        if (_fullFingerprint.matchAsPrefix(registeredFingerprint)?.end !=
            registeredFingerprint.length) {
          throw ComicDocumentException(tr('MOBI 缺少已验证的文件指纹。'));
        }
        if (pageMap.isEmpty) throw _pageMapMismatch();
        registeredPageMap = List.unmodifiable(pageMap);
      } else {
        registeredPageMap = null;
      }
      final sourceLength = source.length();
      final length = await (cancellation?.wait(sourceLength) ?? sourceLength);
      Future<Uint8List> read(int offset, int count) =>
          _read(source, offset, count, cancellation: cancellation);
      final header = await read(0, 78);
      if (ascii.decode(header.sublist(60, 68)) != 'BOOKMOBI') throw _invalid();
      final count = _u16(header, 76);
      if (count < 2 || 78 + count * 8 > length) throw _invalid();
      final table = await read(78, count * 8);
      final offsets = [
        for (var i = 0; i < count; i++) _u32(table, i * 8),
        length,
      ];
      for (var i = 0; i < count; i++) {
        if (offsets[i] < 78 + count * 8 || offsets[i + 1] <= offsets[i])
          throw _invalid();
      }
      Future<Uint8List> record(int i) {
        if (i < 0 || i >= count) throw _invalid();
        return read(offsets[i], offsets[i + 1] - offsets[i]);
      }

      final first = await record(0);
      if (first.length < 132 || ascii.decode(first.sublist(16, 20)) != 'MOBI')
        throw _invalid();
      final headerLength = _u32(first, 20);
      if (headerLength < 116 || headerLength + 16 > first.length)
        throw _invalid();
      if (_u16(first, 12) != 0)
        throw ComicDocumentException(tr('暂不支持加密 MOBI，请使用未加密文件。'));
      if (_u32(first, 36) != 6)
        throw ComicDocumentException(
          tr('目前支持 MOBI 6 图片漫画，暂不支持 KF8-only / AZW3。'),
        );
      final compression = _u16(first, 0);
      if (compression != 1 && compression != 2)
        throw ComicDocumentException(tr('暂不支持此 MOBI 压缩方式（HUFF/CDIC）。'));
      final encoding = _u32(first, 28);
      if (encoding != 65001 && encoding != 1252)
        throw ComicDocumentException(tr('暂不支持此 MOBI 文本编码。'));
      final textLength = _u32(first, 4);
      final textCount = _u16(first, 8);
      final firstImage = _u32(first, 108);
      if (textLength > 32 * 1024 * 1024 ||
          textCount == 0 ||
          textCount >= count ||
          firstImage <= textCount ||
          firstImage >= count)
        throw _invalid();
      final flags = headerLength >= 228 ? _u16(first, 242) : 0;
      final text = BytesBuilder(copy: false);
      for (var i = 1; i <= textCount; i++) {
        final raw = _stripExtras(await record(i), flags);
        final decoded = compression == 1 ? raw : decodePalmDoc(raw);
        if (text.length + decoded.length > 32 * 1024 * 1024) throw _invalid();
        text.add(decoded);
      }
      final bytes = text.takeBytes();
      if (bytes.length != textLength) throw _invalid();
      final markup = encoding == 65001
          ? utf8.decode(bytes)
          : latin1.decode(bytes);
      final dom = html.parse(markup);
      final body = dom.body;
      if (body == null ||
          body.text.trim().isNotEmpty ||
          body.querySelector('script,svg,canvas,video,audio,table') != null) {
        throw ComicDocumentException(tr('此 MOBI 含正文或复合版面，当前仅支持图片漫画。'));
      }
      final images = body.querySelectorAll('img');
      if (images.isEmpty) throw ComicDocumentException(tr('MOBI 中没有漫画图片。'));
      final records = <int>[];
      for (final image in images) {
        final reference = int.tryParse(image.attributes['recindex'] ?? '');
        if (reference == null ||
            reference <= 0 ||
            firstImage + reference - 1 >= count)
          throw _invalid();
        records.add(firstImage + reference - 1);
      }
      int? cover;
      if (_u32(first, 128) & 0x40 != 0) {
        final start = 16 + headerLength;
        if (start + 12 > first.length ||
            ascii.decode(first.sublist(start, start + 4)) != 'EXTH')
          throw _invalid();
        final end = start + _u32(first, start + 4);
        if (end > first.length) throw _invalid();
        var position = start + 12;
        for (var i = 0; i < _u32(first, start + 8); i++) {
          if (position + 8 > end) throw _invalid();
          final type = _u32(first, position);
          final size = _u32(first, position + 4);
          if (size < 8 || position + size > end) throw _invalid();
          if (type == 201 && size == 12) {
            final candidate = firstImage + _u32(first, position + 8);
            if (candidate >= firstImage && candidate < count) cover = candidate;
          }
          position += size;
        }
      }
      final String fingerprint;
      String? contentMd5;
      if (registeredFingerprint != null) {
        fingerprint = registeredFingerprint;
      } else if (sparse) {
        final index = Stream<List<int>>.fromIterable([
          utf8.encode('$length:'),
          header,
          table,
          first,
          bytes,
        ]);
        fingerprint = 'mobi-index-v1:${await sha256.bind(index).first}';
      } else if (localFingerprints != null &&
          source is LocalFileDataSource &&
          !computeContentMd5) {
        final digest = await localFingerprints.sha256For(
          source,
          () async =>
              (await _hashSource(source, length, computeMd5: false)).sha256,
        );
        fingerprint = 'mobi-sha256:$digest';
      } else {
        final hashes = await _hashSource(
          source,
          length,
          computeMd5: computeContentMd5,
        );
        fingerprint = 'mobi-sha256:${hashes.sha256}';
        contentMd5 = hashes.md5;
      }
      cancellation?.throwIfCancelled();
      if (expectedFingerprint != null && expectedFingerprint != fingerprint)
        throw ComicDocumentException(tr('MOBI 内容已改变，请重新导入以保留原笔记的位置。'));
      final book = MobiComicDocument._(
        source,
        id,
        fingerprint,
        offsets,
        records,
        cover,
        body.attributes['dir'] == 'rtl' ||
            dom.documentElement?.attributes['dir'] == 'rtl',
        contentMd5: contentMd5,
        embeddedComicInfo: kindleComicInfo(first),
        registeredPageMap: registeredPageMap,
      );
      // This version uses deterministic document/page identities. Refuse an
      // incompatible persisted mapping instead of silently moving annotations.
      if (registeredPageMap != null) {
        if (registeredPageMap.length != book.pageCount)
          throw _pageMapMismatch();
        for (final (index, page) in registeredPageMap.indexed) {
          if (page.pageIndex != index || page.id != book.pageAt(index).id) {
            throw _pageMapMismatch();
          }
        }
      } else if (pageMap.isNotEmpty &&
          (pageMap.length != book.pageCount ||
              pageMap.any(
                (p) =>
                    p.pageIndex < 0 ||
                    p.pageIndex >= book.pageCount ||
                    p.id != book.pageAt(p.pageIndex).id,
              ))) {
        throw _pageMapMismatch();
      }
      return book;
    } catch (error) {
      try {
        await source.close();
      } catch (_) {
        // Preserve the error that prevented the document from opening.
      }
      if (error is ComicDocumentException || error is SourceException) rethrow;
      throw ComicDocumentException(tr('无法解析 MOBI，文件可能损坏或不受支持。'));
    }
  }

  @override
  List<DocumentPage> get documentPages =>
      _registeredPageMap ??
      [
        for (final page in pages)
          DocumentPage(
            id: page.id,
            pageIndex: page.index,
            sourceName: page.name,
            locator: page.locator,
            fingerprint: fingerprint,
          ),
      ];
  Future<Uint8List> _image(int record) async {
    if (_closed) throw StateError('MOBI is closed');
    final bytes = await _read(
      _source,
      _offsets[record],
      _offsets[record + 1] - _offsets[record],
    );
    final jpeg =
        bytes.length >= 3 &&
        bytes[0] == 255 &&
        bytes[1] == 216 &&
        bytes[2] == 255;
    final png =
        bytes.length >= 8 &&
        bytes[0] == 137 &&
        ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG';
    final gif =
        bytes.length >= 6 &&
        ascii.decode(bytes.sublist(0, 3), allowInvalid: true) == 'GIF';
    if (!jpeg && !png && !gif)
      throw ComicDocumentException(tr('MOBI 引用的图片格式暂不支持或已损坏。'));
    return bytes;
  }

  @override
  Future<Uint8List> readPage(int index) => _image(_records[index]);
  @override
  Future<Uint8List> readCover() => _image(_coverRecord ?? _records.first);
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _source.close();
  }

  static ComicDocumentException _invalid() =>
      ComicDocumentException(tr('MOBI 结构无效或不完整。'));
  static ComicDocumentException _pageMapMismatch() =>
      ComicDocumentException(tr('MOBI 页映射不一致，原有笔记已保留。'));
  static int _u16(Uint8List b, int p) => ByteData.sublistView(b).getUint16(p);
  static int _u32(Uint8List b, int p) => ByteData.sublistView(b).getUint32(p);
  static Future<Uint8List> _read(
    RandomAccessDataSource s,
    int offset,
    int length, {
    CancellationToken? cancellation,
  }) async {
    if (length < 0 || length > 256 * 1024 * 1024) throw _invalid();
    final bytes = await s.readExact(offset, length, cancellation: cancellation);
    if (bytes.length != length) throw _invalid();
    return bytes;
  }

  static Future<({String sha256, String? md5})> _hashSource(
    RandomAccessDataSource source,
    int length, {
    required bool computeMd5,
  }) async {
    late Digest shaDigest;
    Digest? md5Digest;
    final shaSink = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback(
        (digests) => shaDigest = digests.single,
      ),
    );
    final md5Sink = computeMd5
        ? md5.startChunkedConversion(
            ChunkedConversionSink.withCallback(
              (digests) => md5Digest = digests.single,
            ),
          )
        : null;
    for (var offset = 0; offset < length; offset += 1024 * 1024) {
      final remaining = length - offset;
      final bytes = await _read(
        source,
        offset,
        remaining < 1024 * 1024 ? remaining : 1024 * 1024,
      );
      shaSink.add(bytes);
      md5Sink?.add(bytes);
    }
    shaSink.close();
    md5Sink?.close();
    return (sha256: shaDigest.toString(), md5: md5Digest?.toString());
  }

  static Uint8List _stripExtras(Uint8List bytes, int flags) {
    var end = bytes.length;
    for (var bit = 1; bit < 16; bit++) {
      if (flags & (1 << bit) == 0) continue;
      var size = 0;
      var shift = 0;
      var cursor = end - 1;
      while (true) {
        if (cursor < 0 || shift > 28) throw _invalid();
        final value = bytes[cursor--];
        size |= (value & 127) << shift;
        shift += 7;
        if (value & 128 != 0) break;
      }
      if (size < end - cursor - 1 || size > end) throw _invalid();
      end -= size;
    }
    if (flags & 1 != 0) {
      if (end == 0) throw _invalid();
      end -= (bytes[end - 1] & 3) + 1;
    }
    if (end < 0) throw _invalid();
    return Uint8List.sublistView(bytes, 0, end);
  }
}

/// PalmDOC's byte/literal-run/back-reference encoding (not HUFF/CDIC).
Uint8List decodePalmDoc(Uint8List input) {
  final output = <int>[];
  var cursor = 0;
  while (cursor < input.length) {
    final value = input[cursor++];
    if (value >= 192) {
      output.addAll([32, value ^ 128]);
    } else if (value >= 128) {
      if (cursor >= input.length) throw MobiComicDocument._invalid();
      final pair = (value << 8) | input[cursor++];
      final distance = (pair & 0x3fff) >> 3;
      if (distance == 0 || distance > output.length)
        throw MobiComicDocument._invalid();
      for (var count = (pair & 7) + 3; count > 0; count--) {
        output.add(output[output.length - distance]);
      }
    } else if (value >= 1 && value <= 8) {
      if (cursor + value > input.length) throw MobiComicDocument._invalid();
      output.addAll(input.sublist(cursor, cursor + value));
      cursor += value;
    } else {
      output.add(value);
    }
    if (output.length > 65536) throw MobiComicDocument._invalid();
  }
  return Uint8List.fromList(output);
}
