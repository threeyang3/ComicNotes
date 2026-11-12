import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';

typedef TocEntry = ({String title, int printedPage});

final _heading = RegExp(
  r'^(?:第\s*[0-9一二三四五六七八九十百千〇零]+(?:\.\d+)?\s*[话話章回]|'
  r'(?:chapter|chap\.?|episode)\s*\d+(?:\.\d+)?|'
  r'番外(?:篇)?|特[别別]篇|序章|[终終]章|[附後后]記|附[录錄])',
  caseSensitive: false,
);
final _printed = RegExp(r'^\d{1,5}$');
final _trailing = RegExp(r'^(.*?)[\s.…·・:：|]{1,}(\d{1,5})$');
final _notWord = RegExp(r'[^\p{L}\p{N}]', unicode: true);

String _digits(String text) => String.fromCharCodes(
  text.runes.map((r) => r >= 0xff10 && r <= 0xff19 ? r - 0xfee0 : r),
);
String _word(String text) =>
    _digits(text).toLowerCase().replaceAll(_notWord, '');

/// OCR sometimes splits a single TOC line into number, title and page boxes.
/// Keep only entries with an explicit chapter marker and an unambiguous folio.
List<TocEntry> parseChapterToc(Iterable<String> lines) {
  final entries = <TocEntry>[];
  String? title;
  void add(String value) {
    final text = title;
    title = null;
    final printed = int.tryParse(value);
    if (text != null && printed != null && printed > 0) {
      entries.add((title: text, printedPage: printed));
    }
  }

  for (final raw in lines.take(300)) {
    final line = _digits(raw).replaceAll('\u0000', '').trim();
    if (line.isEmpty || line.length > 160) continue;
    if (_heading.firstMatch(line) case final heading?) {
      final ending = _trailing.firstMatch(line);
      final inline = ending != null && ending.group(1)!.length >= heading.end
          ? ending
          : null;
      title = (inline?.group(1) ?? line).replaceFirst(
        RegExp(r'[\s.…·・:：|]+$'),
        '',
      );
      if (inline != null) add(inline.group(2)!);
    } else if (title != null && _printed.hasMatch(line)) {
      add(line);
    } else if (title != null && title!.length + line.length < 240) {
      final inline = _trailing.firstMatch(line);
      title = '$title ${inline?.group(1) ?? line}'.trim();
      if (inline != null) add(inline.group(2)!);
    }
    if (entries.length >= 48) break;
  }
  return [for (final entry in entries.toSet()) entry];
}

class AlignedChapter {
  const AlignedChapter(this.toc, {this.pageIndex, this.evidence});

  final TocEntry toc;
  final int? pageIndex;
  final String? evidence;
}

bool _headingMatches(String title, String text) {
  final expected = _heading.stringMatch(title);
  final actual = _heading.stringMatch(_digits(text.trim()));
  if (expected == null || actual == null || _word(expected) != _word(actual)) {
    return false;
  }
  if (!RegExp(r'\d|[一二三四五六七八九十百千〇零]').hasMatch(expected)) {
    // Several specials may carry the same generic heading. Require the title.
    return _word(title).length > _word(expected).length &&
        _word(text).contains(_word(title));
  }
  return true;
}

/// A title may be printed after the story starts. Never use an isolated title
/// as a page offset. Require corroboration across chapters; infer an unseen
/// row only between neighbouring rows with the same supported offset.
List<AlignedChapter> alignChapterToc(
  List<TocEntry> toc,
  Map<int, List<OcrLine>> probes, {
  required int pageCount,
  required int tocIndex,
}) {
  final offsets = <int, Set<int>>{};
  final byRow = <int, Set<int>>{};
  final folios = <int, int>{};
  for (final (row, entry) in toc.indexed) {
    for (final page in chapterProbeIndices(
      entry.printedPage,
      tocIndex,
      pageCount,
    )) {
      final lines = probes[page] ?? const [];
      final offset = page - entry.printedPage;
      if (lines.any(
        (line) =>
            line.confidence >= .5 &&
            (line.box[1] >= .87 || line.box[1] <= .07) &&
            _digits(line.text.trim()) == '${entry.printedPage}',
      )) {
        if (!folios.containsKey(row)) {
          folios[row] = page;
        } else if (folios[row] != page) {
          folios[row] = -1;
        }
      }
      if (lines.any(
        (line) =>
            line.confidence >= .28 && _headingMatches(entry.title, line.text),
      )) {
        byRow.putIfAbsent(row, () => {}).add(offset);
      }
    }
    final matched = byRow[row];
    if (folios[row] case final int page when page >= 0) {
      offsets.putIfAbsent(page - entry.printedPage, () => {}).add(row);
    } else if (!folios.containsKey(row) && matched?.length == 1) {
      offsets.putIfAbsent(matched!.single, () => {}).add(row);
    }
  }
  final supported = offsets.entries.where((offset) => offset.value.length >= 2);
  final consistent = supported.length == 1 ? supported.single : null;
  return [
    for (final (row, entry) in toc.indexed)
      (() {
        if ((folios[row] ?? -1) >= 0) {
          return AlignedChapter(
            entry,
            pageIndex: folios[row],
            evidence: '识别到页边印刷页码',
          );
        }
        if (folios.containsKey(row)) return AlignedChapter(entry);
        final guessed = entry.printedPage + (consistent?.key ?? 0);
        final matches = byRow[row];
        final before = consistent?.value
            .where((other) => other < row)
            .lastOrNull;
        final after = consistent?.value
            .where((other) => other > row)
            .firstOrNull;
        final between =
            before != null &&
            after != null &&
            List.generate(after - before - 1, (i) => i + before + 1).every(
              (other) =>
                  (byRow[other]?.isEmpty ?? true) && !folios.containsKey(other),
            );
        if (consistent != null &&
            chapterProbeIndices(
              entry.printedPage,
              tocIndex,
              pageCount,
            ).contains(guessed) &&
            (matches?.length == 1 && matches!.single == consistent.key ||
                between)) {
          return AlignedChapter(
            entry,
            pageIndex: guessed,
            evidence: between ? '前后话首的页差一致' : '本卷多个话首的页差一致',
          );
        }
        return AlignedChapter(entry);
      })(),
  ];
}

Iterable<int> chapterProbeIndices(
  int printed,
  int tocIndex,
  int pageCount,
) sync* {
  for (final offset in const [1, 0, 2, -1, 3]) {
    final index = printed + offset;
    if (index > tocIndex && index < pageCount) yield index;
  }
}

class ChapterTocScan {
  const ChapterTocScan(this.pageIndex, this.chapters);
  final int? pageIndex;
  final List<AlignedChapter> chapters;
}

Future<ChapterTocScan> scanChapterToc({
  required ComicDocument document,
  required NativeEditorial native,
  required String language,
  int? tocIndex,
}) async {
  Future<List<OcrLine>> read(int page) async {
    final image = await document.readPage(page);
    return (await native.recognize(bytes: image, language: language)).lines;
  }

  final pages = tocIndex == null
      ? [for (var i = 0; i < 6 && i < document.pageCount; i++) i]
      : [tocIndex];
  List<TocEntry> best = const [];
  int? bestPage;
  for (final page in pages) {
    final lines = await read(page);
    final entries = parseChapterToc(lines.map((line) => line.text));
    if (entries.length > best.length) {
      best = entries;
      bestPage = page;
    }
    // Two distinct entries, in increasing printed order, make a real TOC.
    if (entries.length >= 2 &&
        entries.first.printedPage < entries.last.printedPage) {
      break;
    }
  }
  if (bestPage == null || (tocIndex == null && best.length < 2)) {
    return const ChapterTocScan(null, []);
  }
  final probes = <int, List<OcrLine>>{};
  for (final entry in best) {
    for (final page in chapterProbeIndices(
      entry.printedPage,
      bestPage,
      document.pageCount,
    )) {
      if (!probes.containsKey(page)) {
        probes[page] = await read(page);
      }
    }
  }
  return ChapterTocScan(
    bestPage,
    alignChapterToc(
      best,
      probes,
      pageCount: document.pageCount,
      tocIndex: bestPage,
    ),
  );
}

EditorialChapter anchoredBatchChapter(
  ComicDocument document,
  String title,
  int pageIndex, {
  required int? printedPage,
  required String? evidence,
}) {
  final page = document.pageAt(pageIndex);
  return EditorialChapter(
    id: generateUuidV4(),
    title: title,
    pageIndex: pageIndex,
    pageId: page.id.value,
    resource: page.sourceName,
    source: printedPage == null ? 'manual' : 'ocr-toc',
    evidence: printedPage == null
        ? null
        : '印刷第 $printedPage 页 · ${evidence ?? '人工核对'}',
  );
}

/// Keep chapters not part of this review. A chapter title match (including
/// number punctuation) lets a reviewed page correct a prior bookmark.
List<EditorialChapter> applyReviewedToc(
  Iterable<EditorialChapter> existing,
  Iterable<EditorialChapter> approved,
) {
  final result = existing.toList();
  for (final chapter in approved) {
    final key = _word(chapter.title);
    final matches = result.indexed
        .where((item) => _word(item.$2.displayTitle) == key)
        .toList();
    if (matches.length == 1) {
      final (index, original) = matches.single;
      result[index] = EditorialChapter(
        id: original.id,
        title: chapter.title,
        pageIndex: chapter.pageIndex,
        pageId: chapter.pageId,
        resource: chapter.resource,
        parentId: original.parentId,
        source: chapter.source,
        evidence: chapter.evidence,
      );
    } else {
      result.add(chapter);
    }
  }
  return result;
}
