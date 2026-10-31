import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:path/path.dart' as p;
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'comic_document.dart';

class CbzDocument implements ComicDocument {
  CbzDocument._({
    required SynchronousRandomAccessDataSource source,
    required DocumentId id,
    required List<ArchiveFile> pageFiles,
    required InputStream input,
  }) : _source = source,
       _id = id,
       _input = input,
       _pageFiles = pageFiles,
       _pages = [
         for (var index = 0; index < pageFiles.length; index++)
           ComicPage(
             id: PageId(_pageIdentity(pageFiles[index])),
             index: index,
             sourceName: pageFiles[index].name,
             size: pageFiles[index].size,
           ),
       ];

  final SynchronousRandomAccessDataSource _source;
  final DocumentId _id;
  final InputStream _input;
  final List<ArchiveFile> _pageFiles;
  final List<ComicPage> _pages;

  static Future<CbzDocument> open(String path) async {
    final source = await LocalFileDataSource.open(path);
    try {
      return await openSource(source);
    } catch (_) {
      await source.close();
      rethrow;
    }
  }

  static Future<CbzDocument> openSource(
    SynchronousRandomAccessDataSource source, {
    DocumentId? id,
  }) async {
    final path = source.identifier;
    if (p.extension(path).toLowerCase() != '.cbz') {
      throw const ComicDocumentException(
        'Only .cbz files are supported in this milestone',
      );
    }

    InputStream? input;
    try {
      input = _DataSourceInputStream(source);
      final archive = ZipDecoder().decodeStream(input);
      if (!archive.any((entry) => entry.isFile)) {
        throw const ComicDocumentException('The CBZ archive contains no files');
      }
      final pageFiles = _collectPageFiles(archive);
      if (pageFiles.isEmpty) {
        throw const ComicDocumentException(
          'The CBZ archive contains no comic pages',
        );
      }
      return CbzDocument._(
        source: source,
        id: id ?? DocumentId('document-${_stableHash(path)}'),
        pageFiles: pageFiles,
        input: input,
      );
    } on ComicDocumentException {
      input?.closeSync();
      rethrow;
    } catch (error) {
      input?.closeSync();
      throw ComicDocumentException('Could not read CBZ archive: $error');
    }
  }

  static Future<ImportedComicDocument> importCopy(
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
      return ImportedComicDocument(
        document: await open(copyPath),
        replicaLocation: copyPath,
      );
    } catch (_) {
      await File(copyPath).delete();
      rethrow;
    }
  }

  @override
  DocumentId get id => _id;

  @override
  int get pageCount => _pages.length;

  @override
  List<ComicPage> get pages => List.unmodifiable(_pages);

  @override
  ComicPage pageAt(int index) => _pages[index];

  @override
  Future<Uint8List> readPage(int index) async {
    if (index < 0 || index >= _pageFiles.length) {
      throw RangeError.index(index, pages, null, 'Page index out of range');
    }
    final bytes = _pageFiles[index].readBytes();
    if (bytes == null || bytes.isEmpty) {
      throw ComicDocumentException('Page ${pages[index].name} is empty');
    }
    return Uint8List.fromList(bytes);
  }

  @override
  Future<void> close() async {
    _input.closeSync();
    await _source.close();
  }

  static String _pageIdentity(ArchiveFile file) =>
      'page-${_stableHash('${file.name}|${file.size}|${file.crc32}')}';

  static String _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final byte in value.codeUnits) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static List<ArchiveFile> _collectPageFiles(Archive archive) {
    final files = archive.where((entry) {
      if (!entry.isFile || entry.isSymbolicLink) return false;
      final extension = p.extension(entry.name).toLowerCase();
      return const {
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
        '.gif',
        '.avif',
      }.contains(extension);
    }).toList()..sort((a, b) => _naturalCompare(a.name, b.name));
    return files;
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

class _DataSourceInputStream extends InputStream {
  _DataSourceInputStream(this._source)
    : _length = _source.lengthSync,
      super(byteOrder: ByteOrder.littleEndian);

  final SynchronousRandomAccessDataSource _source;
  final int _length;
  int _position = 0;
  bool _closed = false;

  @override
  int get position => _position;
  @override
  set position(int value) => setPosition(value);
  @override
  int get length => _length - _position;
  @override
  bool get isEOS => _position >= _length;
  @override
  bool open() => !_closed;
  @override
  Future<void> close() async => closeSync();
  @override
  void closeSync() => _closed = true;
  @override
  void reset() => _position = 0;
  @override
  void setPosition(int value) {
    if (value < 0 || value > _length) throw RangeError.value(value, 'position');
    _position = value;
  }

  @override
  void rewind([int length = 1]) =>
      setPosition(_position - length < 0 ? 0 : _position - length);
  @override
  void skip(int length) => setPosition(_position + length);
  @override
  int readByte() => isEOS ? 0 : _source.readSync(_position++, 1).single;
  @override
  InputStream subset({int? position, int? length, int? bufferSize}) =>
      _DataSourceInputStream(
        _SliceSource(
          _source,
          position ?? _position,
          (length ?? _length - (position ?? _position)).clamp(
            0,
            _length - (position ?? _position),
          ),
        ),
      );
  @override
  Uint8List toUint8List() => _source.readSync(_position, length);
}

class _SliceSource implements SynchronousRandomAccessDataSource {
  const _SliceSource(this._source, this._offset, this._length);
  final SynchronousRandomAccessDataSource _source;
  final int _offset;
  final int _length;
  @override
  String get identifier => '${_source.identifier}#$_offset:$_length';
  @override
  bool get supportsRandomAccess => true;
  @override
  int get lengthSync => _length;
  @override
  Future<int> length() async => _length;
  @override
  Uint8List readSync(int offset, int length) =>
      _source.readSync(_offset + offset, length);
  @override
  Future<Uint8List> read(int offset, int length) async =>
      readSync(offset, length);
  @override
  Future<void> close() async {}
}
