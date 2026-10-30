import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'comic_document.dart';

/// A CBZ reader backed by the ZIP central directory.
///
/// Only directory metadata is retained while the document is open. Compressed
/// page data is read from disk when [readPage] is called, which keeps large
/// archives from occupying memory merely because they are displayed in the
/// library.
class CbzDocument implements ComicDocument {
  CbzDocument._({
    required String path,
    required RandomAccessFile file,
    required List<_ZipEntry> pageEntries,
  }) : _path = path,
       _file = file,
       _pageEntries = List.unmodifiable(pageEntries),
       _pages = List.unmodifiable([
         for (var index = 0; index < pageEntries.length; index++)
           ComicPage(
             index: index,
             name: pageEntries[index].name,
             size: pageEntries[index].uncompressedSize,
           ),
       ]);

  final String _path;
  final RandomAccessFile _file;
  final List<_ZipEntry> _pageEntries;
  final List<ComicPage> _pages;
  bool _closed = false;
  Future<void> _readQueue = Future<void>.value();

  static Future<CbzDocument> open(String path) async {
    final source = File(path);
    if (!await source.exists()) {
      throw ComicDocumentException('File does not exist: $path');
    }
    if (p.extension(path).toLowerCase() != '.cbz') {
      throw const ComicDocumentException(
        'Only .cbz files are supported in this milestone',
      );
    }

    RandomAccessFile? file;
    try {
      file = await source.open();
      final entries = await _readEntries(file);
      final pages =
          entries
              .where((entry) => !entry.isDirectory && !entry.isSymbolicLink)
              .where(
                (entry) => _imageExtensions.contains(
                  p.extension(entry.name).toLowerCase(),
                ),
              )
              .toList()
            ..sort((a, b) => _naturalCompare(a.name, b.name));
      if (pages.isEmpty) {
        throw const ComicDocumentException(
          'The CBZ archive contains no comic pages',
        );
      }
      return CbzDocument._(path: path, file: file, pageEntries: pages);
    } on ComicDocumentException {
      await file?.close();
      rethrow;
    } catch (error) {
      await file?.close();
      throw ComicDocumentException('Could not read CBZ archive: $error');
    }
  }

  static Future<CbzDocument> importCopy(
    String sourcePath,
    String managedDirectory,
  ) async {
    if (p.extension(sourcePath).toLowerCase() != '.cbz') {
      throw const ComicDocumentException('Choose a .cbz comic archive');
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw ComicDocumentException('File does not exist: $sourcePath');
    }
    await Directory(managedDirectory).create(recursive: true);
    final basename = p
        .basenameWithoutExtension(sourcePath)
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
    final copyPath = p.join(
      managedDirectory,
      '${DateTime.now().microsecondsSinceEpoch}-$basename.cbz',
    );
    await source.copy(copyPath);
    try {
      return await open(copyPath);
    } catch (_) {
      await File(copyPath).delete();
      rethrow;
    }
  }

  @override
  String get path => _path;

  @override
  List<ComicPage> get pages => _pages;

  @override
  Future<Uint8List> readPage(int index) async {
    if (index < 0 || index >= _pageEntries.length) {
      throw RangeError.index(index, _pages, null, 'Page index out of range');
    }
    if (_closed)
      throw const ComicDocumentException('The CBZ document is closed');
    final operation = _readQueue.then((_) => _readPage(index));
    _readQueue = operation.then<void>((_) {}, onError: (_) {});
    return operation;
  }

  Future<Uint8List> _readPage(int index) async {
    final entry = _pageEntries[index];
    try {
      await _file.setPosition(entry.localHeaderOffset);
      final localHeader = await _readExact(_file, 30);
      if (_u32(localHeader, 0) != _localFileHeaderSignature) {
        throw const ComicDocumentException('Invalid CBZ local file header');
      }
      final nameLength = _u16(localHeader, 26);
      final extraLength = _u16(localHeader, 28);
      await _skip(_file, nameLength + extraLength);
      final compressed = await _readExact(_file, entry.compressedSize);
      final bytes = switch (entry.compressionMethod) {
        0 => Uint8List.fromList(compressed),
        8 => ZLibDecoder().decodeBytes(compressed, raw: true),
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
      return bytes;
    } on ComicDocumentException {
      rethrow;
    } catch (error) {
      throw ComicDocumentException('Could not read page ${entry.name}: $error');
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _file.closeSync();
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

  static Future<List<_ZipEntry>> _readEntries(RandomAccessFile file) async {
    final length = await file.length();
    if (length < 22) throw const ComicDocumentException('Invalid CBZ archive');
    final tailLength = length < 22 + 65535 ? length : 22 + 65535;
    final tailOffset = length - tailLength;
    await file.setPosition(tailOffset);
    final tail = await _readExact(file, tailLength);
    var eocd = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) == _endOfCentralDirectorySignature &&
          i + 22 + _u16(tail, i + 20) <= tail.length) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0)
      throw const ComicDocumentException('ZIP end record not found');

    var entryCount = _u16(tail, eocd + 10);
    var directorySize = _u32(tail, eocd + 12);
    var directoryOffset = _u32(tail, eocd + 16);
    if (entryCount == 0xffff ||
        directorySize == 0xffffffff ||
        directoryOffset == 0xffffffff) {
      if (tailOffset < 20)
        throw const ComicDocumentException('Invalid ZIP64 archive');
      final locatorOffset = tailOffset + eocd - 20;
      if (locatorOffset < 0) {
        throw const ComicDocumentException('Invalid ZIP64 locator position');
      }
      await file.setPosition(locatorOffset);
      final locator = await _readExact(file, 20);
      if (_u32(locator, 0) != _zip64LocatorSignature) {
        throw const ComicDocumentException('ZIP64 locator not found');
      }
      final zip64Offset = _u64(locator, 8);
      await file.setPosition(zip64Offset);
      final header = await _readExact(file, 56);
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
    await file.setPosition(directoryOffset);
    final directory = await _readExact(file, directorySize);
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
          compressionMethod: method,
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

  static Future<Uint8List> _readExact(RandomAccessFile file, int length) async {
    if (length < 0) throw const ComicDocumentException('Invalid ZIP length');
    final result = Uint8List(length);
    var offset = 0;
    while (offset < length) {
      final chunk = await file.read(length - offset);
      if (chunk.isEmpty)
        throw const ComicDocumentException('Unexpected end of CBZ file');
      result.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return result;
  }

  static Future<void> _skip(RandomAccessFile file, int length) async {
    await file.setPosition(await file.position() + length);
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
}

class _ZipEntry {
  const _ZipEntry({
    required this.name,
    required this.compressionMethod,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
    required this.externalAttributes,
  });

  final String name;
  final int compressionMethod;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
  final int externalAttributes;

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
