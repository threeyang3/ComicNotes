import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/book_file_paths.dart';
import 'editorial_dialog.dart';
import 'editorial_session.dart';

/// Only cached, already associated source fields are offered. No account or
/// unreviewed search result can silently rewrite the user's catalog.
List<MetadataSuggestion> editorialSourceSuggestions(
  Map<String, dynamic>? source,
) {
  if (source == null) return const [];
  final id = source['id'];
  final url = id is int && id > 0 ? 'https://bgm.tv/subject/$id' : null;
  final fields = <EditorialField, Object?>{
    EditorialField.seriesTitle: source['name_cn'],
    EditorialField.originalTitle: source['name'],
    EditorialField.writer: source['author'],
    EditorialField.seriesSummary: source['summary'],
    EditorialField.aliases: source['aliases'] is List
        ? (source['aliases'] as List).whereType<String>().join('\n')
        : null,
    EditorialField.sourceLinks: ?url,
  };
  // The associated source is normally a series, so its publisher/date/ISBN
  // cannot identify this particular physical edition or Japanese volume.
  return [
    for (final item in fields.entries)
      if (item.value is String && (item.value as String).trim().isNotEmpty)
        MetadataSuggestion(
          item.key,
          item.value as String,
          '已关联 Bangumi 资料',
          url: url,
        ),
  ];
}

Future<String?> editorialLocalPath(LibraryEntry entry) async {
  for (final path in knownBookFilePaths(entry)) {
    if (!const {'本地路径', '本机副本路径'}.contains(path.label)) continue;
    if (await File(path.path).exists()) return path.path;
  }
  return null;
}

/// The live document owns native navigation. Only an explicit, matching manual
/// overlay may replace it; stale import caches cannot hide an updated file.
List<ComicChapter> editorialReaderChapters(
  SqliteLibraryCatalog catalog,
  ComicDocument opened,
) {
  final current = catalog.summaryForDocument(opened.id)?.document;
  if (current?.fingerprint != opened.fingerprint ||
      current?.pageCount != opened.pageCount) {
    return opened.embeddedComicInfo?.chapters ?? const [];
  }
  final content = catalog.editorialContent(opened.id);
  if (content?.overridesChapters != true) {
    return opened.embeddedComicInfo?.chapters ?? const [];
  }
  final cache = catalog.chapterCache(opened.id);
  if (cache?.fingerprint != opened.fingerprint ||
      cache?.pageCount != opened.pageCount) {
    return const [];
  }
  return [
    for (final c in cache!.chapters)
      ComicChapter(title: c.title, pageIndex: c.pageIndex),
  ];
}

Future<EditorialResult?> openLibraryEditorial(
  BuildContext context, {
  required SqliteLibraryCatalog catalog,
  required LibraryEntry entry,
  required Future<ComicDocument> Function(DocumentId) openDocument,
  List<MetadataSuggestion> suggestions = const [],
  NativeEditorial? native,
}) async {
  ComicDocument? opened;
  var readable = true;
  try {
    try {
      opened = await openDocument(entry.document.id);
    } on Exception {
      // Verified page identities remain useful for offline library edits.
      // An unprepared document has no identity to edit and still fails here.
      final current = catalog.browseDocument(entry.document.id);
      if (current == null ||
          current.document.fingerprint == null ||
          current.document.pageCount < 1) {
        rethrow;
      }
      opened = _StoredEditorialDocument(catalog, current.document);
      readable = false;
    }
    if (!context.mounted) return null;
    final current = catalog.browseDocument(entry.document.id);
    if (current == null) throw StateError('书库记录已移除。');
    final path = readable ? await editorialLocalPath(current) : null;
    if (!context.mounted) return null;
    return await showEditorialDialog(
      context,
      EditorialSession(
        catalog: catalog,
        document: opened,
        native: native ?? NativeEditorial(),
        localPath: path,
        readable: readable,
        suggestions: suggestions,
      ),
      pageIndex: (current.progress?.pageIndex ?? 0).clamp(
        0,
        opened.pageCount - 1,
      ),
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法打开整理工具：$error')));
    }
    return null;
  } finally {
    try {
      await opened?.close();
    } catch (error) {
      // A cleanup failure must not turn a committed edit into an unhandled
      // menu callback failure or suggest that already-saved changes were lost.
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('整理已结束，但文件资源未能正常关闭：$error')));
      }
    }
  }
}

class _StoredEditorialDocument implements ComicDocument, ComicInfoDocument {
  _StoredEditorialDocument(SqliteLibraryCatalog catalog, Document document)
    : id = document.id,
      fingerprint = document.fingerprint!,
      pageCount = document.pageCount,
      documentPages = catalog.pagesForDocument(document.id),
      embeddedComicInfo = ComicInfo(
        chapters: [
          for (final c
              in catalog.chapterCache(document.id, offline: true)?.chapters ??
                  [])
            ComicChapter(title: c.title, pageIndex: c.pageIndex),
        ],
      );
  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final int pageCount;
  @override
  final List<DocumentPage> documentPages;
  @override
  final ComicInfo embeddedComicInfo;
  @override
  List<ComicPage> get pages => [
    for (final p in documentPages)
      ComicPage(
        id: p.id,
        index: p.pageIndex,
        locator: p.locator,
        sourceName: p.sourceName,
        size: p.locator.uncompressedSize,
      ),
  ];
  @override
  ComicPage pageAt(int index) {
    final p = documentPages[index];
    return ComicPage(
      id: p.id,
      index: p.pageIndex,
      locator: p.locator,
      sourceName: p.sourceName,
      size: p.locator.uncompressedSize,
    );
  }

  @override
  Future<Uint8List> readPage(int index) =>
      Future.error(StateError('当前没有可读的页面副本。'));
  @override
  void close() {}
}
