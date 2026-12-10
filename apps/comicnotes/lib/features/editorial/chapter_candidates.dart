import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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

const _chapterNumber = r'[0-9０-９一二三四五六七八九十百千零〇两]+'; // l10n-ignore
const _chapterNumberWithPart = '$_chapterNumber(?:[.．]$_chapterNumber)?';
// l10n-ignore
const _numberedHeading =
    r'第\s*'
    '$_chapterNumberWithPart'
    r'\s*[话話章回幕节節]|' // l10n-ignore
    r'(?:[话話章回幕节節]|その|[#＃])\s*' // l10n-ignore
    '$_chapterNumberWithPart|'
    r'(?:(?:chapter|chap\.?|ch\.?|episode)\s*|c)'
    '$_chapterNumberWithPart';
const _namedHeading =
    r'序章|[终終]章|番外(?:篇)?|特[别別]篇|[附後后]記|附[录錄]|' // l10n-ignore
    r'(?:extra|prologue|epilogue)(?![a-zA-Z])';

const chapterHeadingPattern = '(?:$_numberedHeading|$_namedHeading)';

final _heading = RegExp('^$chapterHeadingPattern', caseSensitive: false);
final _fileHeading = RegExp(
  r'(?:^|[\s/_.·-]|[\[【(（])('
  '$chapterHeadingPattern)',
  caseSensitive: false,
);
final _toc = RegExp(r'^(.+?)(?:\.{2,}|…+|·{2,}|\s{2,})\s*(\d{1,5})\s*$');
final _imagePageSuffix = RegExp(
  r'(?:\s*[_ .-]+(?:page|p)?\s*[0-9０-９]{1,5}|[\[（(][0-9０-９]+[\]）)])$',
  caseSensitive: false,
);
final _barePageCounter = RegExp(
  r'^(?:ch\.?|c)[0-9０-９]+$',
  caseSensitive: false,
);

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
  var bareCounters = 0;
  for (var i = 0; i < document.pageCount && result.length < 512; i++) {
    final page = document.pageAt(i);
    final components = page.sourceName.replaceAll('\\', '/').split('/');
    // Prefer a chapter folder over an individual image filename. This prevents
    // one chapter proposal per image in a correctly named chapter directory.
    final parent = components.length > 1
        ? components.reversed.skip(1).where(_fileHeading.hasMatch).firstOrNull
        : null;
    final file = components.last.replaceFirst(RegExp(r'\.[^.]+$'), '');
    if (parent == null && _barePageCounter.hasMatch(file)) bareCounters++;
    final match = _fileHeading.firstMatch(file);
    final title =
        parent ??
        (match == null
            ? null
            : file.substring(0, match.end) +
                  file.substring(match.end).replaceFirst(_imagePageSuffix, ''));
    if (title == null || !seen.add(title.trim().toLowerCase())) continue;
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
  // A flat archive named c001.png, c002.png, ... uses these tokens as
  // image numbers. Sparse chapter-start filenames still make candidates.
  if (bareCounters >= 3 &&
      bareCounters == result.length &&
      (result.length == 512 || bareCounters * 2 >= document.pageCount)) {
    return const [];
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
      throw StateError(tr('印刷页码尚未核对到文件页，请先指定起始页。'));
    }
    final c = candidate.chapter;
    if (seen.add((c.title.trim(), c.pageId, c.pageIndex))) result.add(c);
  }
  return result;
}
