import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'web_comic_download.dart';
import 'web_comic_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef OfflineChapter = ({String title, int pageIndex});
typedef WebWorkKey = (String, String);

class WebOfflineVolume {
  WebOfflineVolume(this.file, this.parts);
  final ManagedComicArchive file;
  final List<DownloadedWebPart> parts;
  bool get legacy => parts.isEmpty;
  List<OfflineChapter> get chapters => [
    for (final part in parts)
      if (part.start == part.chapterStart)
        (title: part.chapter, pageIndex: part.start),
  ];
}

/// Resolves device-local files for one favorites page, without consulting websites.
class WebOfflineLibrary {
  const WebOfflineLibrary(this.store, this.catalog, this.visible, this.open);
  final WebComicStore store;
  final LibraryCatalog catalog;
  final bool Function(SeriesId) visible;
  final Future<void> Function(LibraryEntry, int) open;

  Future<Map<WebWorkKey, List<WebOfflineVolume>>> volumes(
    List<WebFavorite> works,
  ) async {
    if (works.isEmpty) return {};
    final links = {
      for (final work in works) work: store.archives.documents(work).toSet(),
    };
    final titles = works.map((work) => work.title).toSet();
    final documents = links.values.expand((ids) => ids).toSet();
    final db = catalog;
    final files = db is SqliteLibraryCatalog
        ? db.managedWebArchives(titles, documents)
        : [
            for (final entry in db.browseEntries)
              if ((documents.contains(entry.document.id.value) ||
                      titles.contains(entry.series.title)) &&
                  entry.replica?.kind == DocumentReplicaKind.managedLocal &&
                  entry.replica?.availability ==
                      DocumentAvailability.available &&
                  entry.document.format == DocumentFormat.cbz)
                (
                  id: entry.document.id.value,
                  seriesId: entry.series.id.value,
                  series: entry.series.title,
                  title: entry.document.title ?? '',
                  filename: entry.document.originalFilename ?? '',
                  path: entry.replica!.location,
                  pageCount: entry.document.pageCount,
                  localPage: entry.progress?.pageIndex,
                  lastRead: entry.progress?.updatedAt,
                  fingerprint: entry.document.fingerprint ?? '',
                ),
          ];
    final result = <WebWorkKey, List<WebOfflineVolume>>{};
    final found = <String>{};
    // Read SQLite before asynchronous file checks: the user can leave the route
    // (and close its store) while the filesystem is answering.
    for (final file in files) {
      if (!visible(SeriesId(file.seriesId)) || !found.add(file.id)) continue;
      final legacy =
          !store.archives.known(file.id) &&
          file.filename == webDownloadFilename(file.series, file.title);
      for (final work in works) {
        final linked = links[work]!.contains(file.id);
        if (!linked && !(legacy && file.series == work.title)) continue;
        final parts = linked
            ? store.archives.parts(work, file.id, file.fingerprint)
            : <DownloadedWebPart>[];
        if (linked && parts.isEmpty) continue;
        (result[(work.source, work.comic)] ??= []).add(
          WebOfflineVolume(file, parts),
        );
      }
    }
    final missing = <String>{};
    for (final path
        in result.values.expand((v) => v).map((v) => v.file.path).toSet()) {
      if (!await File(path).exists()) missing.add(path);
    }
    for (final group in result.values) {
      group.removeWhere((v) => missing.contains(v.file.path));
    }
    return result;
  }

  Future<List<OfflineChapter>> chapters(WebOfflineVolume volume) async {
    if (!volume.legacy) return volume.chapters;
    final file = volume.file;
    final id = DocumentId(file.id);
    final db = catalog;
    final cached = db is DocumentChapterCacheStore
        ? (db as DocumentChapterCacheStore).chapterCache(id)
        : null;
    if (cached != null &&
        cached.fingerprint == file.fingerprint &&
        cached.chapters.isNotEmpty) {
      return cached.chapters;
    }
    final doc = await CbzDocument.open(
      file.path,
      id: id,
      expectedFingerprint: file.fingerprint,
    );
    try {
      final bookmarks = doc.embeddedComicInfo?.chapters;
      return bookmarks == null || bookmarks.isEmpty
          ? [(title: file.title, pageIndex: 0)]
          : [
              for (final c in bookmarks)
                (title: c.title, pageIndex: c.pageIndex),
            ];
    } finally {
      await doc.close();
    }
  }

  Future<void> read(
    WebFavorite work,
    WebOfflineVolume volume,
    OfflineChapter chapter,
    int end, {
    required bool Function() active,
  }) async {
    final file = volume.file, id = DocumentId(file.id);
    final entry = catalog.browseDocument(id);
    if (entry == null ||
        !visible(entry.series.id) ||
        entry.document.fingerprint != file.fingerprint ||
        !await File(file.path).exists()) {
      throw FormatException(tr('本地文件已不可用，请重新下载。'));
    }
    if (!active()) return;
    final local = entry.progress;
    final saved = store.lastRead(work.source, work.comic);
    var page = chapter.pageIndex;
    if (local != null && local.pageIndex >= page && local.pageIndex < end) {
      page = local.pageIndex;
    }
    if (saved != null &&
        (local == null ||
            (saved['seen'] as int) > local.updatedAt.microsecondsSinceEpoch)) {
      for (final part in volume.parts) {
        final onlinePage = saved['page'] as int;
        if (part.chapterStart == chapter.pageIndex &&
            (part.origin.episode ?? '') == saved['episode'] &&
            part.origin.version == saved['version'] &&
            onlinePage >= 0 &&
            onlinePage < part.origin.pages) {
          page = part.start + onlinePage;
          break;
        }
      }
    }
    await open(entry, page);
  }

  // Also picks up reading done from the ordinary library or before a restart.
  bool restoreOnlinePosition(WebFavorite work, List<WebOfflineVolume> volumes) {
    WebOfflineVolume? latest;
    for (final volume in volumes) {
      if (volume.legacy ||
          volume.file.lastRead == null ||
          volume.file.localPage == null) {
        continue;
      }
      if (latest == null ||
          volume.file.lastRead!.isAfter(latest.file.lastRead!)) {
        latest = volume;
      }
    }
    if (latest == null) return false;
    final seen = latest.file.lastRead!, index = latest.file.localPage!;
    final last = store.lastRead(work.source, work.comic);
    if (last != null && seen.microsecondsSinceEpoch <= (last['seen'] as int)) {
      return false;
    }
    for (final part in latest.parts) {
      if (index < part.start || index >= part.start + part.origin.pages) {
        continue;
      }
      store.remember(
        work.source,
        work.comic,
        part.origin.episode,
        work.title,
        part.chapter,
        part.origin.version,
        index - part.start,
        chapterUrl: part.origin.url,
        seenAt: seen,
      );
      return true;
    }
    return false;
  }
}
