import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'comic_document.dart';
import 'zip_page_name.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'zip_entry_reader.dart';
part 'zip_work_limit.dart';

/// A CBZ reader backed by the ZIP central directory.
///
/// Only directory metadata is retained while the document is open. Compressed
/// page data is read from disk when [readPage] is called, which keeps large
/// archives from occupying memory merely because they are displayed in the
/// library.
class CbzDocument
    implements
        ComicDocument,
        ComicPresentation,
        ComicInfoDocument,
        ComicReadShutdown,
        CancellableComicPageReads {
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
             name: pageEntries[index].pageName,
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
  Future<void>? _closing;
  final _readLifetime = CancellationController();
  final Map<int, Future<Uint8List>> _pendingPages = {};
  final Set<Future<Uint8List>> _cancellablePages = {};

  @override
  CancellableComicPageRead get cancellablePageRead => _readPageCancellable;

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

  /// Same ordering and ComicInfo cover as the reader, without a page map.
  /// Always closes the supplied source, including on oversized artwork.
  static Future<Uint8List?> readCoverFromSource(
    RandomAccessDataSource source, {
    required int maxBytes,
  }) async {
    try {
      final (pages, info, _) = await _readDirectory(
        source,
        _prepareCbzDirectory,
      );
      final metadata = await _readComicInfo(source, info, pages.length);
      final image = pages[metadata.coverIndex];
      if (image.uncompressedSize > maxBytes) return null;
      return await _readZipEntry(source, image);
    } finally {
      await source.close();
    }
  }

  static Future<CbzDocument> openSource(
    RandomAccessDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    try {
      final (pages, infoEntry, actualFingerprint) = await _readDirectory(
        source,
        _prepareCbzDirectory,
      );
      if (expectedFingerprint != null &&
          expectedFingerprint != actualFingerprint) {
        throw ComicDocumentFingerprintMismatch(
          expected: expectedFingerprint,
          actual: actualFingerprint,
        );
      }
      // Legacy bookmarks, companion chapters and some sync records refer to a
      // page index, not a UUID. Keep the old layout only when every persisted
      // locator still proves that layout. New imports get the corrected order.
      if (pageMap.length == pages.length &&
          pages.any(
            (entry) =>
                entry.pageName != entry.name ||
                _wideDigits.hasMatch(entry.name),
          )) {
        final legacy = _sortedPages(pages, display: false);
        final saved = [...pageMap]
          ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
        if (saved.indexed.every((item) {
          final (index, record) = item;
          final actual = legacy[index].locator;
          return record.pageIndex == index &&
              record.locator.matchBaseKey == actual.matchBaseKey &&
              record.locator.entryOccurrence == actual.entryOccurrence;
        })) {
          pages.setAll(0, legacy);
        }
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
      final comicInfo = await _readComicInfo(source, infoEntry, pages.length);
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

  static (List<_ZipEntry>, _ZipEntry?, String) _prepareCbzDirectory(
    List<_ZipEntry> entries,
  ) {
    final occurrences = <String, int>{};
    final pages = <_ZipEntry>[];
    _ZipEntry? comicInfo;
    var infoCount = 0;
    for (final entry in entries) {
      final occurrence = occurrences.update(
        entry.name,
        (value) => value + 1,
        ifAbsent: () => 0,
      );
      if (entry.isDirectory || entry.isSymbolicLink) continue;
      if (entry.name.toLowerCase() == 'comicinfo.xml' &&
          entry.uncompressedSize <= 1024 * 1024) {
        comicInfo = entry;
        infoCount++;
      }
      if (!_imageExtensions.contains(p.extension(entry.name).toLowerCase())) {
        continue;
      }
      entry.setLocator(occurrence);
      pages.add(entry);
    }
    if (pages.isEmpty) {
      throw const ComicDocumentException(
        'The CBZ archive contains no comic pages',
      );
    }
    // The fingerprint and locators predate Unicode display names. Preserve
    // that exact identity so old imports, companion files and annotations
    // still match, even when correcting the reading order.
    final legacy = _sortedPages(pages, display: false);
    final needsSorting = pages.any(
      (entry) =>
          entry.pageName != entry.name || _wideDigits.hasMatch(entry.name),
    );
    return (
      needsSorting ? _sortedPages(pages, display: true) : legacy,
      infoCount == 1 ? comicInfo : null,
      _fingerprint(legacy),
    );
  }

  static final _wideDigits = RegExp(r'[０-９]');

  static List<_ZipEntry> _sortedPages(
    List<_ZipEntry> pages, {
    required bool display,
  }) {
    String sortKey(_ZipEntry page) => display
        ? page.pageName.replaceAllMapped(
            _wideDigits,
            (digit) => String.fromCharCode(digit[0]!.codeUnitAt(0) - 0xfee0),
          )
        : page.name;
    final keyed = [
      for (final entry in pages) (entry: entry, parts: _parts(sortKey(entry))),
    ];
    keyed.sort((a, b) {
      final compared = _compareParts(a.parts, b.parts);
      return compared == 0
          ? a.entry.archiveOrder.compareTo(b.entry.archiveOrder)
          : compared;
    });
    return [for (final item in keyed) item.entry];
  }

  // ComicInfo is independent of the page identities and fingerprint.
  static Future<({int coverIndex, bool rightToLeft, ComicInfo? metadata})>
  _readComicInfo(
    RandomAccessDataSource source,
    _ZipEntry? entry,
    int count,
  ) async {
    const fallback = (coverIndex: 0, rightToLeft: false, metadata: null);
    if (entry == null) return fallback;
    try {
      final xml = XmlDocument.parse(
        utf8.decode(await _readZipEntry(source, entry)),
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
          issue: field('Number'),
          comicInfoVolume: field('Volume'),
          genres: field('Genre'),
          tags: field('Tags'),
          readingDirection: switch (manga) {
            'YesAndRightToLeft' => 'rightToLeft',
            'Yes' => 'leftToRight',
            _ => null,
          },
          publicationFormat: field('Format') ?? field('Type'),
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
        sourceName: page.locator.entryName,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    _requirePage(index);
    // Sources serialize their own seek/read operations when necessary. Keeping
    // a document-wide queue makes foreground reads wait behind speculation.
    return _pendingPages.putIfAbsent(
      index,
      () => _readPage(index).whenComplete(() {
        _pendingPages.remove(index);
      }),
    );
  }

  void _requirePage(int index) {
    if (index < 0 || index >= _pageEntries.length) {
      throw RangeError.index(index, _pages, null, 'Page index out of range');
    }
    if (_closed)
      throw const ComicDocumentException('The CBZ document is closed');
  }

  Future<Uint8List> _readPageCancellable(
    int index,
    CancellationToken cancellation,
  ) async {
    _requirePage(index);
    if (_pendingPages[index] case final shared?) {
      return cancellation.wait(shared);
    }
    final read = _readZipEntry(
      _source,
      _pageEntries[index],
      closing: _readLifetime.token,
      cancellation: cancellation,
    );
    _cancellablePages.add(read);
    try {
      return await read;
    } finally {
      _cancellablePages.remove(read);
    }
  }

  Future<Uint8List> _readPage(int index) async {
    return _readZipEntry(
      _source,
      _pageEntries[index],
      closing: _readLifetime.token,
    );
  }

  @override
  void stopPendingReads() {
    _closed = true;
    _readLifetime.cancel();
  }

  @override
  Future<void> close() => _closing ??= _finishClose();

  Future<void> _finishClose() async {
    stopPendingReads();
    await Future.wait(
      [..._pendingPages.values, ..._cancellablePages].map((future) async {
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
  static const _largeEntrySize = 4 * 1024 * 1024;
  static const _largeDirectorySize = 512 * 1024;
  // Keep two typical pages eligible while serializing entries whose expanded
  // buffers would each approach the reader's entire page-cache budget.
  static final _zipBuffers = _ZipWorkLimit(64 * 1024 * 1024);
  static final _zipWorkers = _ZipWorkLimit(2);

  static Future<T> _readDirectory<T>(
    RandomAccessDataSource source,
    T Function(List<_ZipEntry>) prepare,
  ) async {
    final length = await source.length();
    if (length < 22) throw const ComicDocumentException('Invalid CBZ archive');
    final (tailOffset, tail, eocd) = await _readZipTail(source, length);
    // Reuse even a partial overlap with the end-record search window. Keep
    // the parts separate so worker handoff never needs an extra joined copy.
    Future<List<Uint8List>> readDirectoryParts(int offset, int count) async {
      if (offset < 0 ||
          offset > length ||
          count < 0 ||
          count > length - offset) {
        throw const ComicDocumentException('Invalid ZIP directory range');
      }
      final missing = (tailOffset - offset).clamp(0, count);
      return [
        if (missing > 0) await _readExact(source, offset, missing),
        if (missing < count)
          Uint8List.sublistView(
            tail,
            offset + missing - tailOffset,
            offset + count - tailOffset,
          ),
      ];
    }

    Uint8List joinParts(List<Uint8List> parts) {
      if (parts.length == 1) return parts.single;
      final bytes = BytesBuilder(copy: false);
      for (final part in parts) {
        bytes.add(part);
      }
      return bytes.takeBytes();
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
      final locator = joinParts(await readDirectoryParts(locatorOffset, 20));
      if (_u32(locator, 0) != _zip64LocatorSignature) {
        throw const ComicDocumentException('ZIP64 locator not found');
      }
      final zip64Offset = _u64(locator, 8);
      final header = joinParts(await readDirectoryParts(zip64Offset, 56));
      if (_u32(header, 0) != _zip64EndOfCentralDirectorySignature) {
        throw const ComicDocumentException('ZIP64 end record not found');
      }
      entryCount = _u64(header, 32);
      directorySize = _u64(header, 40);
      directoryOffset = _u64(header, 48);
    }
    if (entryCount < 0 ||
        entryCount > _maxEntries ||
        directorySize < 0 ||
        directorySize > _maxDirectorySize ||
        directoryOffset < 0 ||
        directoryOffset > length ||
        directorySize > length - directoryOffset) {
      throw const ComicDocumentException('CBZ central directory is too large');
    }
    final release = await _zipBuffers.acquire(
      2 * directorySize + entryCount * 96 + tail.length,
    );
    try {
      final parts = await readDirectoryParts(directoryOffset, directorySize);
      if (directorySize < _largeDirectorySize) {
        return prepare(_parseDirectory(joinParts(parts), entryCount));
      }
      final finish = await _zipWorkers.acquire(1);
      try {
        return await _parseDirectoryOnWorker(
          TransferableTypedData.fromList(parts),
          entryCount,
          prepare,
        );
      } finally {
        finish();
      }
    } finally {
      release();
    }
  }

  static Future<T> _parseDirectoryOnWorker<T>(
    TransferableTypedData input,
    int count,
    T Function(List<_ZipEntry>) prepare,
  ) => Isolate.run(
    () => prepare(_parseDirectory(input.materialize().asUint8List(), count)),
    debugName: 'ZIP central directory',
  );

  static List<_ZipEntry> _parseDirectory(Uint8List directory, int entryCount) {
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
      final nameBytes = Uint8List.sublistView(
        directory,
        dataStart,
        dataStart + nameLength,
      );
      if (compressedSize == 0xffffffff ||
          uncompressedSize == 0xffffffff ||
          localHeaderOffset == 0xffffffff) {
        final zip64 = _readZip64Extra(
          Uint8List.sublistView(
            directory,
            dataStart + nameLength,
            dataStart + nameLength + extraLength,
          ),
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
      if (compressedSize < 0 ||
          compressedSize > _maxPageSize ||
          uncompressedSize < 0 ||
          uncompressedSize > _maxPageSize ||
          localHeaderOffset < 0) {
        throw const ComicDocumentException('CBZ entry is too large');
      }
      entries.add(
        _ZipEntry(
          name: _decodeName(nameBytes, flags),
          decodedName: (flags & 0x800) != 0
              ? null
              : zipPageName(
                  nameBytes,
                  Uint8List.sublistView(
                    directory,
                    dataStart + nameLength,
                    dataStart + nameLength + extraLength,
                  ),
                ),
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
    int length, {
    CancellationToken? cancellation,
  }) async {
    if (length < 0) throw const ComicDocumentException('Invalid ZIP length');
    if (offset < 0) throw const ComicDocumentException('Invalid ZIP offset');
    if (length == 0) return Uint8List(0);
    Future<Uint8List> read(int offset, int length) async {
      cancellation?.throwIfCancelled();
      final bytes =
          source is CancellableRandomAccessDataSource && cancellation != null
          ? await source.readCancellable(
              offset,
              length,
              cancellation: cancellation,
            )
          : await source.read(offset, length);
      cancellation?.throwIfCancelled();
      return bytes;
    }

    final first = await read(offset, length);
    if (first.length == length) return first;
    if (first.isEmpty || first.length > length) {
      throw const ComicDocumentException('Unexpected CBZ range length');
    }
    final result = Uint8List(length);
    result.setRange(0, first.length, first);
    var cursor = first.length;
    while (cursor < length) {
      final chunk = await read(offset + cursor, length - cursor);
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

  static final _naturalPartPattern = RegExp(r'\d+|\D+');

  static int _compareParts(List<Object> leftParts, List<Object> rightParts) {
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

  static List<Object> _parts(String value) => _naturalPartPattern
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

class _ZipEntry {
  _ZipEntry({
    required this.name,
    required this.nameByteLength,
    required this.decodedName,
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
  final String? decodedName;
  String get pageName => decodedName ?? name;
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

  void setLocator(int occurrence) {
    locator = SourcePageLocator(
      entryName: name,
      entryOccurrence: occurrence,
      archiveOrder: archiveOrder,
      uncompressedSize: uncompressedSize,
      crc32: crc32,
    );
  }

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
  final Set<Future<Uint8List>> _cancellableResources = {};
  final _readLifetime = CancellationController();
  bool _closed = false;
  Future<void>? _closing;

  static Future<ZipResourceArchive> open(RandomAccessDataSource source) async {
    try {
      final map = await CbzDocument._readDirectory(source, _prepareDirectory);
      return ZipResourceArchive._(source, map);
    } catch (_) {
      await source.close();
      rethrow;
    }
  }

  static Map<String, _ZipEntry> _prepareDirectory(List<_ZipEntry> entries) {
    final map = <String, _ZipEntry>{};
    for (final entry in entries) {
      if (entry.isDirectory || entry.isSymbolicLink) continue;
      if (map.containsKey(entry.name)) {
        throw ComicDocumentException(tr('EPUB 包含重复资源路径。'));
      }
      entry.setLocator(0);
      map[entry.name] = entry;
    }
    return map;
  }

  SourcePageLocator locator(String path) {
    final entry = _entries[path];
    if (entry == null)
      throw ComicDocumentException(trf('EPUB 缺少资源：{path}', {'path': path}));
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
    final maxRunBytes = math.min(
      source.defaultMaxBlocksPerBatch * block,
      1024 * 1024,
    );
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
              cacheBytes(start, estimatedEnd) > maxRunBytes)) {
        await warmRun();
        count = 0;
      }
      if (count == 0) start = offset;
      end = estimatedEnd;
      count++;
    }
    await warmRun();
  }

  Future<Uint8List> read(
    String path, {
    int maxBytes = 256 * 1024 * 1024,
    CancellationToken? cancellation,
  }) {
    if (_closed) throw StateError('Archive is closed');
    final entry = _entries[path];
    if (entry == null || entry.uncompressedSize > maxBytes) {
      throw ComicDocumentException(trf('EPUB 资源缺失或过大：{path}', {'path': path}));
    }
    if (cancellation != null) {
      if (_pending[path] case final shared?) {
        return cancellation.wait(shared);
      }
      final read = _readZipEntry(
        _source,
        entry,
        closing: _readLifetime.token,
        cancellation: cancellation,
      );
      _cancellableResources.add(read);
      return read.whenComplete(() => _cancellableResources.remove(read));
    }
    return _pending.putIfAbsent(
      path,
      () => _readZipEntry(_source, entry, closing: _readLifetime.token)
          .whenComplete(() {
            _pending.remove(path);
          }),
    );
  }

  Future<void> close() => _closing ??= _finishClose();

  void stopPendingReads() {
    _closed = true;
    _readLifetime.cancel();
  }

  Future<void> _finishClose() async {
    stopPendingReads();
    await Future.wait(
      [..._pending.values, ..._cancellableResources].map((future) async {
        try {
          await future;
        } catch (_) {}
      }),
    );
    await _source.close();
  }
}
