import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// CBZ retains its random-access implementation. PDF is local-only on macOS.
class LocalDocumentFactory implements DocumentFactory {
  const LocalDocumentFactory();

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
    if (document.format != DocumentFormat.pdf &&
        document.format != DocumentFormat.epub &&
        document.format != DocumentFormat.mobi) {
      return const DefaultDocumentFactory().open(
        document: document,
        source: source,
        pageMap: pageMap,
      );
    }
    if (source is! LocalFileDataSource) {
      await source.close();
      throw const ComicDocumentException('PDF、EPUB 和 MOBI 暂仅支持本地导入，请先下载文件。');
    }
    if (document.format == DocumentFormat.mobi) {
      return MobiComicDocument.openSource(
        source,
        id: document.id,
        pageMap: pageMap,
        expectedFingerprint: document.fingerprint,
      );
    }
    if (document.format == DocumentFormat.epub) {
      return EpubComicDocument.openSource(
        source,
        id: document.id,
        pageMap: pageMap,
        expectedFingerprint: document.fingerprint,
      );
    }
    return PdfComicDocument.open(
      source,
      id: document.id,
      pageMap: pageMap,
      expectedFingerprint: document.fingerprint,
    );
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
    DocumentId id,
  ) async {
    final format = formatForPath(selectedPath);
    if (format == DocumentFormat.cbz) {
      return CbzDocument.importCopy(selectedPath, directory, id: id);
    }
    await Directory(directory).create(recursive: true);
    // A new directory prevents accidental overwrite, even for concurrent imports.
    final owned = await Directory(directory).createTemp('${format.name}-');
    final target = p.join(owned.path, 'original.${format.name}');
    try {
      await File(selectedPath).copy(target);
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
      return ImportedComicDocument(document: document, replicaLocation: target);
    } catch (_) {
      await owned.delete(recursive: true);
      rethrow;
    }
  }
}

class PdfComicDocument extends ComicDocument {
  PdfComicDocument._(
    this._source,
    this._handle,
    this.id,
    this.fingerprint,
    this.pages,
  );
  static const _channel = MethodChannel('comicnotes/pdf');
  final LocalFileDataSource _source;
  final String _handle;
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final List<ComicPage> pages;
  final Map<int, Future<Uint8List>> _cache = {};
  bool _closed = false;

  static Future<PdfComicDocument> open(
    LocalFileDataSource source, {
    required DocumentId id,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    String? handle;
    try {
      final hash = (await sha256.bind(File(source.identifier).openRead()).first)
          .toString();
      final fingerprint = 'pdf-sha256:$hash';
      if (expectedFingerprint != null && expectedFingerprint != fingerprint) {
        throw const ComicDocumentException('PDF 内容已改变，请重新导入，以保留原有笔记的位置。');
      }
      final metadata = await _channel.invokeMapMethod<String, dynamic>('open', {
        'path': source.identifier,
      });
      handle = metadata!['handle'] as String;
      final count = metadata['pageCount'] as int;
      final saved = {for (final page in pageMap) page.pageIndex: page};
      final pages = List<ComicPage>.generate(count, (index) {
        final name = 'pdf-page-$index';
        return ComicPage(
          id: saved[index]?.id ?? PageId('${id.value}/pdf/$index'),
          index: index,
          name: '第 ${index + 1} 页',
          size: 0,
          locator: SourcePageLocator(
            entryName: name,
            entryOccurrence: 0,
            archiveOrder: index,
            uncompressedSize: 0,
            crc32: 0,
          ),
        );
      });
      return PdfComicDocument._(
        source,
        handle,
        id,
        fingerprint,
        List.unmodifiable(pages),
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
      return cached;
    }
    final operation = _render(index);
    _cache[index] = operation;
    // Bound the document cache independently from Flutter's image cache.
    while (_cache.length > 4) {
      _cache.remove(_cache.keys.first);
    }
    return operation;
  }

  Future<Uint8List> _render(int index) async {
    try {
      return (await _channel.invokeMethod<Uint8List>('render', {
        'handle': _handle,
        'index': index,
      }))!;
    } catch (error) {
      _cache.remove(index);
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
    try {
      await _channel.invokeMethod<void>('close', {'handle': _handle});
    } finally {
      await _source.close();
    }
  }
}
