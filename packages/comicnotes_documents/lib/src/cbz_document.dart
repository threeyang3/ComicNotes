import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'comic_document.dart';

/// A CBZ reader backed by the ZIP central directory.
///
/// Only directory metadata is retained while the document is open. Compressed
/// page data is read from disk when [readPage] is called, which keeps large
/// archives from occupying memory merely because they are displayed in the
/// library.
class CbzDocument
    implements ComicDocument, ComicPresentation, ComicInfoDocument {
  CbzDocument._({
    required RandomAccessDataSource source,
    required this.id,
    required this.fingerprint,
    required this.rightToLeft,
    required this.embeddedComicInfo,
    required int coverIndex,
    required List<_ZipEntry> pageEntries,
    required List<PageId> pageIds,
  }) : _source = source,
       _coverIndex = coverIndex,
       _pageEntries = List.unmodifiable(pageEntries),
       _pages = List.unmodifiable([
         for (var index = 0; index < pageEntries.length; index++)
           ComicPage(
             id: pageIds[index],
             index: index,
             name: pageEntries[index].name,
             size: pageEntries[index].uncompressedSize,
             locator: pageEntries[index].locator,
           ),
       ]);

  final RandomAccessDataSource _source;
  final int _coverIndex;
  @override
  final bool rightToLeft;
  @override
  final ComicInfo? embeddedComicInfo;
  @override
  Future<Uint8List> readCover() => readPage(_coverIndex);
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  final List<_ZipEntry> _pageEntries;
  final List<ComicPage> _pages;
  bool _closed = false;
  final Map<int, Future<Uint8List>> _pendingPages = {};

  static Future<CbzDocument> open(
    String path, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    if (!await File(path).exists()) {
      throw ComicDocumentException('File does not exist: $path');
    }
    if (p.extension(path).toLowerCase() != '.cbz') {
      throw const ComicDocumentException(
        'Only .cbz files are supported in this milestone',
      );
    }

    final source = await LocalFileDataSource.open(path);
    return openSource(
      source,
      id: id,
      pageMap: pageMap,
      expectedFingerprint: expectedFingerprint,
    );
  }

  static Future<CbzDocument> openSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    try {
      final entries = await _readEntries(source);
      final occurrences = <String, int>{};
      for (final entry in entries) {
        final occurrence = occurrences.update(
          entry.name,
          (value) => value + 1,
          ifAbsent: () => 0,
        );
        entry.locator = SourcePageLocator(
          entryName: entry.name,
          entryOccurrence: occurrence,
          archiveOrder: entry.archiveOrder,
          uncompressedSize: entry.uncompressedSize,
          crc32: entry.crc32,
        );
      }
      final pages =
          entries
              .where((entry) => !entry.isDirectory && !entry.isSymbolicLink)
              .where(
                (entry) => _imageExtensions.contains(
                  p.extension(entry.name).toLowerCase(),
                ),
              )
              .toList()
            ..sort((a, b) {
              final compared = _naturalCompare(a.name, b.name);
              return compared == 0
                  ? a.archiveOrder.compareTo(b.archiveOrder)
                  : compared;
            });
      if (pages.isEmpty) {
        throw const ComicDocumentException(
          'The CBZ archive contains no comic pages',
        );
      }
      final actualFingerprint = _fingerprint(pages);
      if (expectedFingerprint != null &&
          expectedFingerprint != actualFingerprint) {
        throw ComicDocumentFingerprintMismatch(
          expected: expectedFingerprint,
          actual: actualFingerprint,
        );
      }
      final persisted = _pageIdsByMatchSignature(pageMap);
      final matchOccurrences = <String, int>{};
      final pageIds = <PageId>[];
      for (final page in pages) {
        final duplicateOccurrence = matchOccurrences.update(
          page.locator.matchBaseKey,
          (value) => value + 1,
          ifAbsent: () => 0,
        );
        final key = _pageMatchSignature(page.locator, duplicateOccurrence).key;
        pageIds.add(persisted[key] ?? PageId(generateUuidV4()));
      }
      final comicInfo = await _readComicInfo(source, entries, pages.length);
      return CbzDocument._(
        source: source,
        id: id,
        fingerprint: actualFingerprint,
        coverIndex: comicInfo.coverIndex,
        rightToLeft: comicInfo.rightToLeft,
        embeddedComicInfo: comicInfo.metadata,
        pageEntries: pages,
        pageIds: pageIds,
      );
    } catch (error) {
      try {
        await source.close();
      } catch (_) {}
      if (error is SourceException || error is ComicDocumentException) rethrow;
      throw ComicDocumentException('Could not read CBZ archive: $error');
    }
  }

  // ComicInfo is independent of the page identities and fingerprint.
  static Future<({int coverIndex, bool rightToLeft, ComicInfo? metadata})>
  _readComicInfo(
    RandomAccessDataSource source,
    List<_ZipEntry> entries,
    int count,
  ) async {
    const fallback = (coverIndex: 0, rightToLeft: false, metadata: null);
    final candidates = entries
        .where(
          (entry) =>
              !entry.isDirectory &&
              !entry.isSymbolicLink &&
              entry.name.toLowerCase() == 'comicinfo.xml' &&
              entry.uncompressedSize <= 1024 * 1024,
        )
        .toList();
    if (candidates.length != 1) return fallback;
    try {
      final xml = XmlDocument.parse(
        utf8.decode(await _readZipEntry(source, candidates.single)),
      );
      final root = xml.rootElement;
      if (root.name.local != 'ComicInfo') return fallback;

      String? field(String name) {
        final value = root.getElement(name)?.innerText.trim();
        return value == null || value.isEmpty ? null : value;
      }

      int? cover;
      final chapters = <ComicChapter>[];
      for (final page in root.findAllElements('Page')) {
        final index = int.tryParse(
          page.getAttribute('Image')?.trim() ?? '',
          radix: 10,
        );
        if (index == null || index < 0 || index >= count) continue;
        if (cover == null && page.getAttribute('Type') == 'FrontCover') {
          cover = index;
        }
        final bookmark = page.getAttribute('Bookmark')?.trim();
        if (bookmark != null && bookmark.isNotEmpty) {
          chapters.add(ComicChapter(title: bookmark, pageIndex: index));
        }
      }
      chapters.sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
      final manga = field('Manga');
      return (
        coverIndex: cover ?? 0,
        rightToLeft: manga == 'YesAndRightToLeft',
        metadata: ComicInfo(
          title: field('Title'),
          series: field('Series'),
          number: field('Number'),
          writer: field('Writer'),
          penciller: field('Penciller'),
          translator: field('Translator'),
          publisher: field('Publisher'),
          imprint: field('Imprint'),
          summary: field('Summary'),
          gtin: field('GTIN'),
          web: field('Web'),
          languageIso: field('LanguageISO'),
          isManga: manga == 'Yes' || manga == 'YesAndRightToLeft',
          releaseDate: _comicInfoDate(
            field('Year'),
            field('Month'),
            field('Day'),
          ),
          chapters: List.unmodifiable(chapters),
        ),
      );
    } on SourceException {
      rethrow;
    } catch (_) {
      return fallback;
    }
  }

  static DateTime? _comicInfoDate(String? year, String? month, String? day) {
    final y = int.tryParse(year ?? '', radix: 10);
    final m = int.tryParse(month ?? '', radix: 10);
    final d = int.tryParse(day ?? '', radix: 10);
    if (y == null ||
        y < 1 ||
        y > 9999 ||
        m == null ||
        m < 1 ||
        m > 12 ||
        d == null ||
        d < 1 ||
        d > 31) {
      return null;
    }
    final date = DateTime.utc(y, m, d);
    return date.year == y && date.month == m && date.day == d ? date : null;
  }

  static Future<ImportedComicDocument> importCopy(
    String sourcePath,
    String managedDirectory, {
    required DocumentId id,
    Future<void> Function(String, String)? copyFile,
  }) async {
    if (p.extension(sourcePath).toLowerCase() != '.cbz') {
      throw const ComicDocumentException('Choose a .cbz comic archive');
    }
    final source = File(sourcePath);
    // Native coordinated reads may materialize a FileProvider placeholder that
    // is not yet visible to Dart's filesystem APIs.
    if (copyFile == null && !await source.exists()) {
      throw ComicDocumentException('File does not exist: $sourcePath');
    }
    await Directory(managedDirectory).create(recursive: true);
    // Each import owns its directory, including concurrent imports of the same
    // filename. A failed native copy must never delete another book's target.
    final owned = await Directory(managedDirectory).createTemp('cbz-');
    final copyPath = p.join(owned.path, 'original.cbz');
    try {
      if (copyFile == null) {
        await source.copy(copyPath);
      } else {
        await copyFile(sourcePath, copyPath);
      }
      return ImportedComicDocument(
        document: await open(copyPath, id: id),
        replicaLocation: copyPath,
      );
    } catch (_) {
      try {
        await owned.delete(recursive: true);
      } on FileSystemException {
        // Preserve the original import error if cleanup is no longer possible.
      }
      rethrow;
    }
  }

  @override
  int get pageCount => _pages.length;

  @override
  ComicPage pageAt(int index) => _pages[index];

  @override
  List<ComicPage> get pages => _pages;

  @override
  List<DocumentPage> get documentPages => [
    for (final page in _pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    if (index < 0 || index >= _pageEntries.length) {
      throw RangeError.index(index, _pages, null, 'Page index out of range');
    }
    if (_closed)
      throw const ComicDocumentException('The CBZ document is closed');
    // Sources serialize their own seek/read operations when necessary. Keeping
    // a document-wide queue makes foreground reads wait behind speculation.
    return _pendingPages.putIfAbsent(
      index,
      () => _readPage(index).whenComplete(() {
        _pendingPages.remove(index);
      }),
    );
  }

  Future<Uint8List> _readPage(int index) async {
    return _readZipEntry(_source, _pageEntries[index]);
  }

  static Future<Uint8List> _readZipEntry(
    RandomAccessDataSource source,
    _ZipEntry entry,
  ) async {
    try {
      if ((entry.flags & 1) != 0) {
        throw const ComicDocumentException(
          'Encrypted CBZ entries are unsupported',
        );
      }
      final Uint8List? prefix;
      if (source is CachedRandomAccessDataSource) {
        // The central filename length is only a hint. The actual local header
        // decides the payload offset, and local extra fields may differ.
        final hint = 30 + entry.nameByteLength + entry.compressedSize;
        // Coalesce the header and up to 2 MiB of known entry data. Typical
        // high-resolution pages can fit here without a second network read.
        final batchBlocks = math.min(
          _maxEntryPrefixRead ~/ source.blockSize,
          source.maxCachedBytes ~/ source.blockSize,
        );
        final batchLength =
            batchBlocks * source.blockSize -
            entry.localHeaderOffset % source.blockSize;
        prefix = await source.readCancellable(
          entry.localHeaderOffset,
          math.min(hint, math.max(30, batchLength)),
          maxBlocksPerBatch: math.max(1, batchBlocks),
        );
      } else {
        prefix = null;
      }
      final localHeader =
          prefix ?? await _readExact(source, entry.localHeaderOffset, 30);
      if (localHeader.length < 30) {
        throw const ComicDocumentException('Unexpected end of CBZ file');
      }
      if (_u32(localHeader, 0) != _localFileHeaderSignature) {
        throw const ComicDocumentException('Invalid CBZ local file header');
      }
      final nameLength = _u16(localHeader, 26);
      final extraLength = _u16(localHeader, 28);
      final compressed = await _readEntryPayload(
        source,
        entry,
        30 + nameLength + extraLength,
        prefix,
      );
      final bytes = switch (entry.compressionMethod) {
        // The payload is already an owned range buffer. JPEG/PNG pages are
        // commonly stored without ZIP compression; do not copy them again.
        0 => compressed,
        8 => _inflateZipEntry(compressed, entry.uncompressedSize),
        _ => throw ComicDocumentException(
          'Unsupported ZIP compression method ${entry.compressionMethod}',
        ),
      };
      if (bytes.isEmpty) {
        throw ComicDocumentException('Page ${entry.name} is empty');
      }
      if (entry.uncompressedSize <= _maxPageSize &&
          bytes.length != entry.uncompressedSize) {
        throw ComicDocumentException('Page ${entry.name} has an invalid size');
      }
      if (getCrc32(bytes) != entry.crc32) {
        throw ComicDocumentException(
          'Page ${entry.name} failed CRC validation',
        );
      }
      return bytes;
    } on SourceException {
      rethrow;
    } on ComicDocumentException {
      rethrow;
    } catch (error) {
      throw ComicDocumentException('Could not read page ${entry.name}: $error');
    }
  }

  static Uint8List _inflateZipEntry(Uint8List compressed, int size) {
    // Decode into one bounded destination using the platform zlib. Checking
    // every output chunk preserves the ZIP-size limit without growing an
    // intermediate output stream or copying its completed page buffer.
    final output = _ZipInflateOutput(size);
    ZLibDecoder(raw: true).startChunkedConversion(output)
      ..add(compressed)
      ..close();
    return output.bytes;
  }

  static Future<Uint8List> _readEntryPayload(
    RandomAccessDataSource source,
    _ZipEntry entry,
    int payloadOffset,
    Uint8List? prefix,
  ) async {
    if (prefix == null || payloadOffset >= prefix.length) {
      return _readExact(
        source,
        entry.localHeaderOffset + payloadOffset,
        entry.compressedSize,
      );
    }
    final end = payloadOffset + entry.compressedSize;
    if (end <= prefix.length) {
      return Uint8List.sublistView(prefix, payloadOffset, end);
    }

    final available = prefix.length - payloadOffset;
    final result = Uint8List(entry.compressedSize)
      ..setRange(0, available, prefix, payloadOffset);
    var written = available;
    while (written < entry.compressedSize) {
      // Do not retain an entire large suffix beside the assembled page. Each
      // temporary buffer remains at most one existing default cache batch.
      final count = math.min(
        _maxEntrySuffixRead,
        entry.compressedSize - written,
      );
      final suffix = await _readExact(
        source,
        entry.localHeaderOffset + payloadOffset + written,
        count,
      );
      result.setRange(written, written + count, suffix);
      written += count;
    }
    return result;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await Future.wait(
      _pendingPages.values.toList().map((future) async {
        try {
          await future;
        } catch (_) {
          /* Preserve the original read error. */
        }
      }),
    );
    await _source.close();
  }

  static const _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.avif',
  };
  static const _endOfCentralDirectorySignature = 0x06054b50;
  static const _zip64EndOfCentralDirectorySignature = 0x06064b50;
  static const _zip64LocatorSignature = 0x07064b50;
  static const _centralDirectorySignature = 0x02014b50;
  static const _localFileHeaderSignature = 0x04034b50;
  static const _maxDirectorySize = 256 * 1024 * 1024;
  static const _maxEntries = 1_000_000;
  static const _maxPageSize = 256 * 1024 * 1024;
  static const _maxEntryPrefixRead = 2 * 1024 * 1024;
  static const _maxEntrySuffixRead = 1024 * 1024;

  static Future<List<_ZipEntry>> _readEntries(
    RandomAccessDataSource source,
  ) async {
    final length = await source.length();
    if (length < 22) throw const ComicDocumentException('Invalid CBZ archive');
    final (tailOffset, tail, eocd) = await _readZipTail(source, length);
    Future<Uint8List> readDirectoryRange(int offset, int count) async {
      // The directory and ZIP64 end records commonly fit in the EOCD tail.
      // Reuse those bytes even when the source has no block cache (for example,
      // bounded identity verification); do not repeat overlapping HTTP ranges.
      if (offset >= tailOffset &&
          offset <= length &&
          count >= 0 &&
          count <= length - offset) {
        return Uint8List.sublistView(
          tail,
          offset - tailOffset,
          offset - tailOffset + count,
        );
      }
      return _readExact(source, offset, count);
    }

    if (eocd < 0)
      throw const ComicDocumentException('ZIP end record not found');

    var entryCount = _u16(tail, eocd + 10);
    var directorySize = _u32(tail, eocd + 12);
    var directoryOffset = _u32(tail, eocd + 16);
    if (entryCount == 0xffff ||
        directorySize == 0xffffffff ||
        directoryOffset == 0xffffffff) {
      final locatorOffset = tailOffset + eocd - 20;
      if (locatorOffset < 0) {
        throw const ComicDocumentException('Invalid ZIP64 locator position');
      }
      final locator = await readDirectoryRange(locatorOffset, 20);
      if (_u32(locator, 0) != _zip64LocatorSignature) {
        throw const ComicDocumentException('ZIP64 locator not found');
      }
      final zip64Offset = _u64(locator, 8);
      final header = await readDirectoryRange(zip64Offset, 56);
      if (_u32(header, 0) != _zip64EndOfCentralDirectorySignature) {
        throw const ComicDocumentException('ZIP64 end record not found');
      }
      entryCount = _u64(header, 32);
      directorySize = _u64(header, 40);
      directoryOffset = _u64(header, 48);
    }
    if (entryCount > _maxEntries ||
        directorySize > _maxDirectorySize ||
        directoryOffset > length ||
        directorySize > length - directoryOffset) {
      throw const ComicDocumentException('CBZ central directory is too large');
    }
    final directory = await readDirectoryRange(directoryOffset, directorySize);
    final entries = <_ZipEntry>[];
    var offset = 0;
    for (var i = 0; i < entryCount; i++) {
      if (offset + 46 > directory.length ||
          _u32(directory, offset) != _centralDirectorySignature) {
        throw const ComicDocumentException('Invalid CBZ central directory');
      }
      final flags = _u16(directory, offset + 8);
      final method = _u16(directory, offset + 10);
      var compressedSize = _u32(directory, offset + 20);
      var uncompressedSize = _u32(directory, offset + 24);
      final nameLength = _u16(directory, offset + 28);
      final extraLength = _u16(directory, offset + 30);
      final commentLength = _u16(directory, offset + 32);
      final externalAttributes = _u32(directory, offset + 38);
      var localHeaderOffset = _u32(directory, offset + 42);
      final dataStart = offset + 46;
      final end = dataStart + nameLength + extraLength + commentLength;
      if (end > directory.length)
        throw const ComicDocumentException('Invalid CBZ entry');
      final nameBytes = directory.sublist(dataStart, dataStart + nameLength);
      final extra = directory.sublist(
        dataStart + nameLength,
        dataStart + nameLength + extraLength,
      );
      if (compressedSize == 0xffffffff ||
          uncompressedSize == 0xffffffff ||
          localHeaderOffset == 0xffffffff) {
        final zip64 = _readZip64Extra(
          extra,
          needUncompressed: uncompressedSize == 0xffffffff,
          needCompressed: compressedSize == 0xffffffff,
          needOffset: localHeaderOffset == 0xffffffff,
        );
        if (uncompressedSize == 0xffffffff)
          uncompressedSize = zip64.uncompressedSize;
        if (compressedSize == 0xffffffff) compressedSize = zip64.compressedSize;
        if (localHeaderOffset == 0xffffffff)
          localHeaderOffset = zip64.localHeaderOffset;
      }
      if (compressedSize > _maxPageSize || uncompressedSize > _maxPageSize) {
        throw const ComicDocumentException('CBZ entry is too large');
      }
      entries.add(
        _ZipEntry(
          name: _decodeName(nameBytes, flags),
          nameByteLength: nameLength,
          archiveOrder: i,
          flags: flags,
          compressionMethod: method,
          crc32: _u32(directory, offset + 16),
          compressedSize: compressedSize,
          uncompressedSize: uncompressedSize,
          localHeaderOffset: localHeaderOffset,
          externalAttributes: externalAttributes,
        ),
      );
      offset = end;
    }
    return entries;
  }

  static Future<(int, Uint8List, int)> _readZipTail(
    RandomAccessDataSource source,
    int length,
  ) async {
    final tailLength = math.min(length, 22 + 65535);
    final tailOffset = length - tailLength;
    if (source is CachedRandomAccessDataSource &&
        source.blockSize >= tailLength &&
        length > 2 * source.blockSize) {
      final lastBlockLength = length % source.blockSize;
      if (lastBlockLength >= 22 && lastBlockLength < tailLength) {
        final lastBlockOffset = length - lastBlockLength;
        final last = await _readExact(source, lastBlockOffset, lastBlockLength);
        final end = _findEndOfCentralDirectory(last);
        if (end >= 0 && _directoryFits(last, end, lastBlockOffset, length)) {
          return (lastBlockOffset, last, end);
        }
        // Preserve the full ZIP search window for long comments, split
        // directories and ZIP64 without reading the final block again.
        final prefix = await _readExact(
          source,
          tailOffset,
          tailLength - lastBlockLength,
        );
        final tail = Uint8List(tailLength)
          ..setAll(0, prefix)
          ..setAll(prefix.length, last);
        return (tailOffset, tail, _findEndOfCentralDirectory(tail));
      }
    }
    final tail = await _readExact(source, tailOffset, tailLength);
    return (tailOffset, tail, _findEndOfCentralDirectory(tail));
  }

  static int _findEndOfCentralDirectory(Uint8List tail) {
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) == _endOfCentralDirectorySignature &&
          i + 22 + _u16(tail, i + 20) <= tail.length) {
        return i;
      }
    }
    return -1;
  }

  static bool _directoryFits(Uint8List last, int end, int offset, int length) {
    final directorySize = _u32(last, end + 12);
    final directoryOffset = _u32(last, end + 16);
    return _u16(last, end + 10) != 0xffff &&
        directorySize != 0xffffffff &&
        directoryOffset != 0xffffffff &&
        directoryOffset >= offset &&
        directoryOffset <= length &&
        directorySize <= length - directoryOffset;
  }

  static _Zip64Values _readZip64Extra(
    List<int> extra, {
    required bool needUncompressed,
    required bool needCompressed,
    required bool needOffset,
  }) {
    var offset = 0;
    while (offset + 4 <= extra.length) {
      final id = _u16(extra, offset);
      final size = _u16(extra, offset + 2);
      final dataStart = offset + 4;
      final end = dataStart + size;
      if (end > extra.length) break;
      if (id == 0x0001) {
        var cursor = dataStart;
        int? read() {
          if (cursor + 8 > end) return null;
          final value = _u64(extra, cursor);
          cursor += 8;
          return value;
        }

        final uncompressed = needUncompressed ? read() : null;
        final compressed = needCompressed ? read() : null;
        final localOffset = needOffset ? read() : null;
        if ((needUncompressed && uncompressed == null) ||
            (needCompressed && compressed == null) ||
            (needOffset && localOffset == null)) {
          throw const ComicDocumentException('Incomplete ZIP64 entry metadata');
        }
        return _Zip64Values(
          uncompressedSize: uncompressed ?? 0,
          compressedSize: compressed ?? 0,
          localHeaderOffset: localOffset ?? 0,
        );
      }
      offset = end;
    }
    throw const ComicDocumentException('ZIP64 entry metadata not found');
  }

  static String _decodeName(List<int> bytes, int flags) {
    if ((flags & 0x800) != 0) return utf8.decode(bytes, allowMalformed: true);
    return latin1.decode(bytes);
  }

  static Future<Uint8List> _readExact(
    RandomAccessDataSource source,
    int offset,
    int length,
  ) async {
    if (length < 0) throw const ComicDocumentException('Invalid ZIP length');
    if (offset < 0) throw const ComicDocumentException('Invalid ZIP offset');
    if (length == 0) return Uint8List(0);
    final first = await source.read(offset, length);
    if (first.length == length) return first;
    if (first.isEmpty || first.length > length) {
      throw const ComicDocumentException('Unexpected CBZ range length');
    }
    final result = Uint8List(length);
    result.setRange(0, first.length, first);
    var cursor = first.length;
    while (cursor < length) {
      final chunk = await source.read(offset + cursor, length - cursor);
      if (chunk.isEmpty || chunk.length > length - cursor)
        throw const ComicDocumentException('Unexpected end of CBZ file');
      result.setRange(cursor, cursor + chunk.length, chunk);
      cursor += chunk.length;
    }
    return result;
  }

  static int _u16(List<int> bytes, int offset) =>
      bytes[offset] | (bytes[offset + 1] << 8);

  static int _u32(List<int> bytes, int offset) =>
      _u16(bytes, offset) | (_u16(bytes, offset + 2) << 16);

  static int _u64(List<int> bytes, int offset) {
    var value = 0;
    for (var i = 7; i >= 0; i--) value = (value << 8) | bytes[offset + i];
    return value;
  }

  static int _naturalCompare(String left, String right) {
    final leftParts = _parts(left);
    final rightParts = _parts(right);
    for (var i = 0; i < leftParts.length && i < rightParts.length; i++) {
      final a = leftParts[i];
      final b = rightParts[i];
      final result = a is int && b is int
          ? a.compareTo(b)
          : a.toString().compareTo(b.toString());
      if (result != 0) return result;
    }
    return leftParts.length.compareTo(rightParts.length);
  }

  static List<Object> _parts(String value) => RegExp(r'\d+|\D+')
      .allMatches(value.toLowerCase())
      .map((match) => int.tryParse(match.group(0)!) ?? match.group(0)!)
      .toList();

  static String _fingerprint(List<_ZipEntry> entries) {
    final metadata = BytesBuilder(copy: false);
    for (final entry in entries) {
      metadata
        ..add(utf8.encode(entry.name))
        ..addByte(0)
        ..add(_littleEndian32(entry.uncompressedSize))
        ..add(_littleEndian32(entry.crc32));
    }
    return crypto.sha256.convert(metadata.takeBytes()).toString();
  }

  static Map<String, PageId> _pageIdsByMatchSignature(
    List<DocumentPage> pages,
  ) {
    final result = <String, PageId>{};
    final occurrences = <String, int>{};
    final orderedPages = [...pages]
      ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
    for (final page in orderedPages) {
      final locator = page.locator;
      final duplicateOccurrence = occurrences.update(
        locator.matchBaseKey,
        (value) => value + 1,
        ifAbsent: () => 0,
      );
      result[_pageMatchSignature(locator, duplicateOccurrence).key] = page.id;
    }
    return result;
  }

  static PageMatchSignature _pageMatchSignature(
    SourcePageLocator locator,
    int duplicateOccurrence,
  ) => PageMatchSignature(
    entryName: locator.entryName,
    uncompressedSize: locator.uncompressedSize,
    crc32: locator.crc32,
    duplicateOccurrence: duplicateOccurrence,
  );

  static List<int> _littleEndian32(int value) => [
    value & 0xff,
    (value >> 8) & 0xff,
    (value >> 16) & 0xff,
    (value >> 24) & 0xff,
  ];
}

class _ZipInflateOutput extends ByteConversionSink {
  _ZipInflateOutput(int size) : bytes = Uint8List(size);

  final Uint8List bytes;
  int _written = 0;

  @override
  void add(List<int> chunk) {
    if (chunk.length > bytes.length - _written) {
      throw const ComicDocumentException('ZIP page exceeds its declared size');
    }
    bytes.setRange(_written, _written + chunk.length, chunk);
    _written += chunk.length;
  }

  @override
  void close() {
    if (_written != bytes.length) {
      throw const ComicDocumentException('ZIP page has an invalid size');
    }
  }
}

class _ZipEntry {
  _ZipEntry({
    required this.name,
    required this.nameByteLength,
    required this.archiveOrder,
    required this.flags,
    required this.compressionMethod,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
    required this.externalAttributes,
  });

  final String name;
  final int nameByteLength;
  final int archiveOrder;
  final int flags;
  final int compressionMethod;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
  final int externalAttributes;
  final int crc32;
  late SourcePageLocator locator;

  bool get isDirectory =>
      name.endsWith('/') || (externalAttributes & 0x10) != 0;

  bool get isSymbolicLink => ((externalAttributes >> 16) & 0xf000) == 0xa000;
}

class _Zip64Values {
  const _Zip64Values({
    required this.uncompressedSize,
    required this.compressedSize,
    required this.localHeaderOffset,
  });

  final int uncompressedSize;
  final int compressedSize;
  final int localHeaderOffset;
}

/// Internal ZIP resource access shared by EPUB and the established CBZ parser.
/// No extraction to disk and no eager decompression of image resources.
class ZipResourceArchive {
  ZipResourceArchive._(this._source, this._entries);
  final RandomAccessDataSource _source;
  final Map<String, _ZipEntry> _entries;
  final Map<String, Future<Uint8List>> _pending = {};
  bool _closed = false;

  static Future<ZipResourceArchive> open(RandomAccessDataSource source) async {
    try {
      final entries = await CbzDocument._readEntries(source);
      final map = <String, _ZipEntry>{};
      for (final entry in entries) {
        if (entry.isDirectory || entry.isSymbolicLink) continue;
        if (map.containsKey(entry.name)) {
          throw const ComicDocumentException('EPUB 包含重复资源路径。');
        }
        entry.locator = SourcePageLocator(
          entryName: entry.name,
          entryOccurrence: 0,
          archiveOrder: entry.archiveOrder,
          uncompressedSize: entry.uncompressedSize,
          crc32: entry.crc32,
        );
        map[entry.name] = entry;
      }
      return ZipResourceArchive._(source, map);
    } catch (_) {
      await source.close();
      rethrow;
    }
  }

  SourcePageLocator locator(String path) {
    final entry = _entries[path];
    if (entry == null) throw ComicDocumentException('EPUB 缺少资源：$path');
    return entry.locator;
  }

  bool contains(String path) => _entries.containsKey(path);

  /// Central-directory identity only; this does not read or decompress members.
  Iterable<SourcePageLocator> get resourceLocators =>
      _entries.values.map((entry) => entry.locator);

  /// Warms the existing remote block cache with runs of adjacent markup.
  /// The reader still verifies and decodes each entry in reading order.
  Future<void> warmAdjacentResources(
    Iterable<String> paths, {
    required int maxEntryBytes,
  }) async {
    final source = _source;
    if (source is! CachedRandomAccessDataSource) return;
    final wanted = paths.toSet();
    if (wanted.length < 2) return;

    final physical = _entries.values.toList()
      ..sort((a, b) => a.localHeaderOffset.compareTo(b.localHeaderOffset));
    final fileEnd = await source.length();
    final block = source.blockSize;
    var remaining = math.min(8 * 1024 * 1024, source.maxCachedBytes ~/ 2);
    int start = 0, end = 0, count = 0;

    int cacheBytes(int from, int to) =>
        ((to - 1) ~/ block - from ~/ block + 1) * block;

    Future<void> warmRun() async {
      if (count < 2) return;
      final bytes = cacheBytes(start, end);
      if (bytes <= block || bytes > remaining) return;
      await source.read(start, end - start);
      remaining -= bytes;
    }

    for (var index = 0; index < physical.length; index++) {
      final entry = physical[index];
      final offset = entry.localHeaderOffset;
      final estimatedEnd =
          offset + 30 + entry.nameByteLength + entry.compressedSize;
      final nextOffset = index + 1 < physical.length
          ? physical[index + 1].localHeaderOffset
          : fileEnd;
      // A local extra field may extend the entry beyond this estimate. The
      // ordinary entry read will use its actual length from the local header.
      if (!wanted.contains(entry.name) ||
          entry.uncompressedSize > maxEntryBytes ||
          offset < 0 ||
          estimatedEnd > math.min(nextOffset, fileEnd)) {
        await warmRun();
        count = 0;
        continue;
      }
      if (count > 0 &&
          (offset - end > 4096 ||
              cacheBytes(start, estimatedEnd) >
                  math.min(4 * block, 1024 * 1024))) {
        await warmRun();
        count = 0;
      }
      if (count == 0) start = offset;
      end = estimatedEnd;
      count++;
    }
    await warmRun();
  }

  Future<Uint8List> read(String path, {int maxBytes = 256 * 1024 * 1024}) {
    if (_closed) throw StateError('Archive is closed');
    final entry = _entries[path];
    if (entry == null || entry.uncompressedSize > maxBytes) {
      throw ComicDocumentException('EPUB 资源缺失或过大：$path');
    }
    return _pending.putIfAbsent(
      path,
      () => CbzDocument._readZipEntry(_source, entry).whenComplete(() {
        _pending.remove(path);
      }),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await Future.wait(
      _pending.values.toList().map((future) async {
        try {
          await future;
        } catch (_) {}
      }),
    );
    await _source.close();
  }
}
