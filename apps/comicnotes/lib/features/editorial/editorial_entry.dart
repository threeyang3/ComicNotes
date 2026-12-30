import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../discovery/series_metadata.dart';
import '../library/book_file_paths.dart';
import 'editorial_catalog_document.dart';
import 'editorial_dialog.dart';
import 'editorial_session.dart';

/// Only cached, already associated source fields are offered. No account or
/// unreviewed search result can silently rewrite the user's catalog.
List<MetadataSuggestion> editorialSourceSuggestions(
  Map<String, dynamic>? source,
) {
  if (source == null) return const [];
  final metadata = SeriesMetadata(source);
  final url = metadata.articleUri?.toString();
  final attribution = metadata.isJapaneseWikipedia
      ? trf('{provider} · 已保存资料', {'provider': metadata.providerLabel})
      : tr('已关联 Bangumi 资料');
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
  // A series source cannot identify a particular physical edition's ISBN/date.
  return [
    for (final item in fields.entries)
      if (item.value is String && (item.value as String).trim().isNotEmpty)
        MetadataSuggestion(
          item.key,
          item.value as String,
          attribution,
          url: url,
        ),
  ];
}

Future<String?> editorialLocalPath(LibraryEntry entry) async {
  for (final path in knownBookFilePaths(entry)) {
    if (!{tr('本地路径'), tr('本机副本路径')}.contains(path.label)) continue;
    if (await File(path.path).exists()) return path.path;
  }
  return null;
}

/// Only an explicit, matching manual overlay replaces native navigation.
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
  bool startInMetadata = false,
}) async {
  ComicDocument? opened;
  var readable = true;
  try {
    try {
      opened = await openDocument(entry.document.id);
    } on Exception {
      // Shared with the online-matching shortcut. No attempt is made to assign
      // a new identity or open an unavailable file just to edit catalog fields.
      opened = editorialCatalogSnapshot(catalog, entry.document.id);
      readable = false;
    }
    if (!context.mounted) return null;
    final current = catalog.browseDocument(entry.document.id);
    if (current == null) throw StateError(tr('书库记录已移除。'));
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
      startInMetadata: startInMetadata || current.document.isReflowableEpub,
    );
  } catch (error) {
    if (context.mounted) {
      cnShowNotice(
        context,
        CNNotice(
          title: trf('无法打开整理工具：{error}', {'error': error}),
          kind: CNNoticeKind.error,
        ),
      );
    }
    return null;
  } finally {
    try {
      await opened?.close();
    } catch (error) {
      if (context.mounted) {
        cnShowNotice(
          context,
          CNNotice(
            title: trf('整理已结束，但文件资源未能正常关闭：{error}', {'error': error}),
            kind: CNNoticeKind.warning,
          ),
        );
      }
    }
  }
}
