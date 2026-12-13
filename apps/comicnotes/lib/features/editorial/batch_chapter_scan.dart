import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'chapter_alignment.dart';
import 'chapter_candidates.dart';
import 'editorial_session.dart';

typedef BatchChapterSuggestion = ({
  String title,
  int? printed,
  int? suggested,
  String? evidence,
  String? source,
  EditorialChapter? original,
});

typedef BatchChapterScan = ({
  List<BatchChapterSuggestion> rows,
  int? toc,
  String? nativeDirectory,
});

Future<BatchChapterScan> scanBatchChapterDirectory(
  EditorialSession session, {
  String? ocrLanguage,
  int? toc,
  bool tryFileDirectory = true,
}) async {
  final format = session.entry.document.format;
  final document = session.document;
  if (tryFileDirectory && toc == null) {
    // Use the same directory as the single-volume editor. A saved manual
    // tree and a matching MangaTag companion take precedence over flat bookmarks.
    final current = session.history.current;
    if (current.chapters.isNotEmpty) {
      final resolver = EditorialPageResolver(document.documentPages);
      final label = current.overridesChapters
          ? tr('书库目录')
          : current.chapters.first.source == 'sidecar'
          ? tr('外挂资料')
          : switch (format) {
              DocumentFormat.epub => tr('EPUB 原生目录'),
              DocumentFormat.pdf => tr('PDF 原生书签'),
              _ => tr('CBZ 内嵌目录'),
            };
      return (
        rows: [
          for (final chapter in current.chapters)
            (
              title: chapter.title,
              printed: null,
              suggested: resolver.resolve(chapter),
              evidence: label,
              source: chapter.source,
              original: chapter,
            ),
        ],
        toc: null,
        nativeDirectory: label,
      );
    }
    if (format == DocumentFormat.cbz) {
      final names = filenameChapterCandidates(document);
      if (names.isNotEmpty) {
        return (
          rows: [
            for (final candidate in names)
              (
                title: candidate.chapter.title,
                printed: null,
                suggested: candidate.chapter.pageIndex,
                evidence: tr('文件名或子目录'),
                source: 'filename',
                original: null,
              ),
          ],
          toc: null,
          nativeDirectory: null,
        );
      }
    }
  }
  if (ocrLanguage == null) {
    throw StateError(tr('文件未提供可用目录，当前无法使用文字识别。可以手动添加章节。'));
  }
  final scan = await scanChapterToc(
    document: document,
    native: session.native,
    language: ocrLanguage,
    tocIndex: toc,
  );
  return (
    rows: [
      for (final chapter in scan.chapters)
        (
          title: chapter.toc.title,
          printed: chapter.toc.printedPage,
          suggested: chapter.pageIndex,
          evidence: chapter.evidence,
          source: 'ocr-toc',
          original: null,
        ),
    ],
    toc: scan.pageIndex ?? toc,
    nativeDirectory: null,
  );
}
