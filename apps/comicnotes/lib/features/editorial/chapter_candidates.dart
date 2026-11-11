import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

/// Candidates are local proposals. A printed page number is not a file anchor.
class ChapterCandidate {
  const ChapterCandidate({
    required this.chapter,
    this.printedPage,
    this.pageReviewed = true,
  });
  final EditorialChapter chapter;
  final int? printedPage;
  final bool pageReviewed;

  ChapterCandidate reviewed(EditorialChapter value) =>
      ChapterCandidate(chapter: value, printedPage: printedPage);
}

final _heading = RegExp(
  r'(?:第\s*[0-9０-９一二三四五六七八九十百千零〇两]+\s*[话話章回]|'
  r'(?:chapter|chap\.?|episode)\s*[0-9]+|序章|终章|終章|番外篇?)',
  caseSensitive: false,
);
final _toc = RegExp(r'^(.+?)(?:\.{2,}|…+|·{2,}|\s{2,})\s*(\d{1,5})\s*$');

List<ChapterCandidate> ocrChapterCandidates(
  Iterable<String> lines,
  ComicDocument document,
  int pageIndex,
) {
  final page = document.pageAt(pageIndex);
  final seen = <String>{};
  final result = <ChapterCandidate>[];
  for (final raw in lines.take(256)) {
    final line = raw.trim();
    if (line.isEmpty || line.length > 256 || !_heading.hasMatch(line)) continue;
    final toc = _toc.firstMatch(line);
    final title = toc?.group(1)?.trim() ?? line;
    if (!seen.add(title)) continue;
    result.add(
      ChapterCandidate(
        chapter: EditorialChapter(
          id: generateUuidV4(),
          title: title,
          pageIndex: pageIndex,
          pageId: page.id.value,
          resource: page.sourceName,
          source: toc == null ? 'ocr-title' : 'ocr-toc',
          evidence: line,
        ),
        printedPage: toc == null ? null : int.tryParse(toc.group(2)!),
        pageReviewed: toc == null,
      ),
    );
  }
  return result;
}

List<ChapterCandidate> filenameChapterCandidates(ComicDocument document) {
  final seen = <String>{};
  final result = <ChapterCandidate>[];
  for (var i = 0; i < document.pageCount; i++) {
    final page = document.pageAt(i);
    final components = page.sourceName.replaceAll('\\', '/').split('/');
    // Prefer a chapter folder over an individual image filename. This prevents
    // one chapter proposal per image in a correctly named chapter directory.
    final parent = components.length > 1
        ? components.reversed.skip(1).where(_heading.hasMatch).firstOrNull
        : null;
    final file = components.last.replaceFirst(RegExp(r'\.[^.]+$'), '');
    final title = parent ?? (_heading.hasMatch(file) ? file : null);
    if (title == null || !seen.add(title) || result.length >= 512) continue;
    result.add(
      ChapterCandidate(
        chapter: EditorialChapter(
          id: generateUuidV4(),
          title: title,
          pageIndex: i,
          pageId: page.id.value,
          resource: page.sourceName,
          source: 'filename',
          evidence: page.sourceName,
        ),
      ),
    );
  }
  return result;
}

List<EditorialChapter> mergeChapterCandidates(
  Iterable<EditorialChapter> existing,
  Iterable<ChapterCandidate> candidates,
) {
  final result = existing.toList();
  final seen = {
    for (final c in result) (c.title.trim(), c.pageId, c.pageIndex),
  };
  for (final candidate in candidates) {
    if (!candidate.pageReviewed) {
      throw StateError('印刷页码尚未核对到文件页，请先指定起始页。');
    }
    final c = candidate.chapter;
    if (seen.add((c.title.trim(), c.pageId, c.pageIndex))) result.add(c);
  }
  return result;
}
