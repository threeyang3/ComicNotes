import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'comic_document.dart';

class CbzDocument implements ComicDocument {
  CbzDocument._({
    required String path,
    required List<ArchiveFile> pageFiles,
    required InputFileStream input,
  }) : _path = path,
       _input = input,
       _pageFiles = pageFiles,
       _pages = [
         for (var index = 0; index < pageFiles.length; index++)
           ComicPage(
             index: index,
             name: pageFiles[index].name,
             size: pageFiles[index].size,
           ),
       ];

  final String _path;
  final InputFileStream _input;
  final List<ArchiveFile> _pageFiles;
  final List<ComicPage> _pages;

  static Future<CbzDocument> open(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw ComicDocumentException('File does not exist: $path');
    }
    if (p.extension(path).toLowerCase() != '.cbz') {
      throw const ComicDocumentException(
        'Only .cbz files are supported in this milestone',
      );
    }

    InputFileStream? input;
    try {
      input = InputFileStream(path);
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
      return CbzDocument._(path: path, pageFiles: pageFiles, input: input);
    } on ComicDocumentException {
      input?.closeSync();
      rethrow;
    } catch (error) {
      input?.closeSync();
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
  List<ComicPage> get pages => List.unmodifiable(_pages);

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
  void close() => _input.closeSync();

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
