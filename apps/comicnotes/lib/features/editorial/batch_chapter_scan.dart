import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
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
    final embedded = switch (format) {
      DocumentFormat.epub => await session.readEmbeddedEpubChapters(),
      DocumentFormat.pdf ||
      DocumentFormat.cbz => document.embeddedComicInfo?.chapters ?? const [],
      _ => const <ComicChapter>[],
    };
    final native = [
      for (final chapter in embedded)
        if (chapter.pageIndex >= 0 && chapter.pageIndex < document.pageCount)
          chapter,
    ];
    if (native.isNotEmpty) {
      final label = switch (format) {
        DocumentFormat.epub => tr('EPUB 原生目录'),
        DocumentFormat.pdf => tr('PDF 原生书签'),
        _ => tr('CBZ 内嵌目录'),
      };
      return (
        rows: [
          for (final chapter in native)
            (
              title: chapter.title,
              printed: null,
              suggested: chapter.pageIndex,
              evidence: label,
              source: 'native',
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
        ),
    ],
    toc: scan.pageIndex ?? toc,
    nativeDirectory: null,
  );
}
