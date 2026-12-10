import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'chapter_candidates.dart';

typedef TocEntry = ({String title, int printedPage});

final _heading = RegExp('^$chapterHeadingPattern', caseSensitive: false);
final _printed = RegExp(r'^\d{1,5}$');
final _trailing = RegExp(r'^(.*?)[\s.…·・:：|]{1,}(\d{1,5})$');
final _notWord = RegExp(r'[^\p{L}\p{N}]', unicode: true);

String _digits(String text) => String.fromCharCodes(
  text.runes.map((r) => r >= 0xff10 && r <= 0xff19 ? r - 0xfee0 : r),
);
String _word(String text) =>
    _digits(text).toLowerCase().replaceAll(_notWord, '');

final _leadingBracket = RegExp(
  r'^[\[［【〔（(「『〈《|Iｌ]+\s*(?=第|番外|特[别別]篇)', // l10n-ignore
);
final _closingBracket = RegExp(r'^\s*[\]］】〕）)」』〉》|]+\s*');
final _numberedHeading = RegExp(
  r'^第\s*([\d一二三四五六七八九十百千〇零两]+(?:\.\d+)?)\s*([话話章回幕节節])', // l10n-ignore
);

String _chapterText(String text) {
  final clean = _digits(text).replaceAll('\u0000', '').trim();
  final opening = _leadingBracket.firstMatch(clean);
  var unwrapped = clean.substring(opening?.end ?? 0);
  if (opening != null) {
    unwrapped = unwrapped.replaceFirstMapped(
      RegExp(r'^(第\s*\d+\s*)[語语](?=\s*[\]］】〕」])'), // l10n-ignore
      (match) => '${match[1]}話', // l10n-ignore
    );
  }
  if (_numberedHeading.firstMatch(unwrapped) case final heading?) {
    var rest = unwrapped.substring(heading.end);
    if (opening != null) {
      // A thin closing bracket is sometimes recognized as the numeral 1.
      rest = rest.replaceFirst(RegExp(r'^1(?=\s+\D)'), '');
    }
    rest = rest.replaceFirst(_closingBracket, '').trim();
    return '第${heading[1]}${heading[2]}${rest.isEmpty ? '' : ' $rest'}'; // l10n-ignore
  }
  return unwrapped;
}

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
    final line = _chapterText(raw);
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

/// A right-hand folio column may be returned after all titles by Vision. Use
/// positions to rebuild horizontal rows before falling back to the OCR order.
List<String> _horizontalRows(Iterable<OcrLine> lines) {
  double center(OcrLine line) => line.box[1] + line.box[3] / 2;
  final sorted = lines.take(300).toList()
    ..sort((a, b) => center(a).compareTo(center(b)));
  final rows = <List<OcrLine>>[];
  for (final line in sorted) {
    final previous = rows.lastOrNull;
    if (previous != null &&
        (center(line) - center(previous.first)).abs() <= .011) {
      previous.add(line);
    } else {
      rows.add([line]);
    }
  }
  return [
    for (final row in rows)
      (row..sort((a, b) => a.box[0].compareTo(b.box[0])))
          .map((line) => line.text)
          .join(' '),
  ];
}

List<TocEntry> parseChapterTocBoxes(List<OcrLine> lines) {
  // Geometry only combines text within a single row, so stray numbers from
  // other rows cannot be appended to a chapter with a missing folio.
  final rows = [
    for (final row in _horizontalRows(lines))
      if (_heading.hasMatch(_chapterText(row))) ...parseChapterToc([row]),
  ];
  final inOrder = parseChapterToc(lines.map((line) => line.text));
  bool increasing(List<TocEntry> entries) => [
    for (var i = 1; i < entries.length; i++)
      entries[i].printedPage > entries[i - 1].printedPage,
  ].every((value) => value);
  if (increasing(rows) &&
      (rows.length >= inOrder.length || !increasing(inOrder))) {
    return rows;
  }
  return inOrder;
}

class AlignedChapter {
  const AlignedChapter(this.toc, {this.pageIndex, this.evidence});

  final TocEntry toc;
  final int? pageIndex;
  final String? evidence;
}

bool _headingMatches(String title, String text) {
  final expected = _heading.stringMatch(title);
  final actual = _heading.stringMatch(_chapterText(text));
  if (expected == null || actual == null || _word(expected) != _word(actual)) {
    return false;
  }
  // l10n-ignore
  if (!RegExp(r'\d|[一二三四五六七八九十百千〇零]').hasMatch(expected)) {
    // l10n-ignore
    // l10n-ignore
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
            (line.confidence ?? 0) >= .5 &&
            (line.box[1] >= .87 || line.box[1] <= .07) &&
            int.tryParse(_digits(line.text.trim())) == entry.printedPage,
      )) {
        if (!folios.containsKey(row)) {
          folios[row] = page;
        } else if (folios[row] != page) {
          folios[row] = -1;
        }
      }
      // WinRT does not provide confidence. Headings can still infer an offset
      // from independent matches. A single folio above still needs confidence.
      final labels = lines.where(
        (line) => line.confidence == null || line.confidence! >= .28,
      );
      if (labels.any((line) => _headingMatches(entry.title, line.text)) ||
          _horizontalRows(
            labels,
          ).any((label) => _headingMatches(entry.title, label))) {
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
            evidence: tr('识别到页边印刷页码'),
          );
        }
        if (folios.containsKey(row)) return AlignedChapter(entry);
        final guessed = entry.printedPage + (consistent?.key ?? 0);
        final matches = byRow[row];
        if (matches?.length == 1 &&
            (offsets[matches!.single]?.length ?? 0) >= 2) {
          return AlignedChapter(
            entry,
            pageIndex: entry.printedPage + matches.single,
            evidence: tr('本卷多个话首的页差一致'),
          );
        }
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
            between) {
          return AlignedChapter(
            entry,
            pageIndex: guessed,
            evidence: tr('前后话首的页差一致'),
          );
        }
        return AlignedChapter(entry);
      })(),
  ];
}

const _nearOffsets = [1, 0, -1, -2, -3, 2, 3, -4, -5];
const _farOffsets = [-6, -7, -8, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
const _allOffsets = [..._nearOffsets, ..._farOffsets];

Iterable<int> chapterProbeIndices(
  int printed,
  int tocIndex,
  int pageCount, {
  Iterable<int> offsets = _allOffsets,
}) sync* {
  for (final offset in offsets) {
    final index = printed + offset;
    if (index > tocIndex && index < pageCount) yield index;
  }
}

/// Probe a representative prefix for a corroborated offset, then concentrate
/// remaining image reads around that offset. Each file page is read once.
Future<List<AlignedChapter>> probeAndAlignChapterToc(
  List<TocEntry> toc, {
  required int pageCount,
  required int tocIndex,
  required Future<List<OcrLine>> Function(int index) read,
}) async {
  if (toc.isEmpty) return const [];
  final probes = <int, List<OcrLine>>{};
  final anchors = toc.take(4).toList(growable: false);
  Future<void> probe(Iterable<TocEntry> rows, Iterable<int> offsets) async {
    for (final entry in rows) {
      for (final page in chapterProbeIndices(
        entry.printedPage,
        tocIndex,
        pageCount,
        offsets: offsets,
      )) {
        if (!probes.containsKey(page)) probes[page] = await read(page);
      }
    }
  }

  int? consistentOffset() {
    final aligned = alignChapterToc(
      anchors,
      probes,
      pageCount: pageCount,
      tocIndex: tocIndex,
    );
    final counts = <int, int>{};
    for (final row in aligned) {
      if (row.pageIndex case final page?) {
        counts.update(
          page - row.toc.printedPage,
          (n) => n + 1,
          ifAbsent: () => 1,
        );
      }
    }
    final supported = counts.entries.where((entry) => entry.value >= 2);
    return supported.length == 1 ? supported.single.key : null;
  }

  await probe(anchors, _nearOffsets);
  var offset = consistentOffset();
  if (offset == null) {
    await probe(anchors, _farOffsets);
    offset = consistentOffset();
  }
  final remaining = toc.skip(anchors.length);
  if (offset == null) {
    await probe(remaining, _nearOffsets);
  } else {
    await probe(remaining, [
      for (final delta in [0, -1, 1, -2, 2])
        if (_allOffsets.contains(offset + delta)) offset + delta,
    ]);
  }
  return alignChapterToc(toc, probes, pageCount: pageCount, tocIndex: tocIndex);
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
  bool Function()? isCancelled,
}) async {
  void check() {
    if (isCancelled?.call() == true) throw StateError(tr('目录扫描已取消。'));
  }

  Future<List<OcrLine>> read(int page) async {
    check();
    final image = await document.readPage(page);
    check();
    final result = await native.recognize(bytes: image, language: language);
    check();
    return result.lines;
  }

  final pages = tocIndex == null
      ? [for (var i = 0; i < 10 && i < document.pageCount; i++) i]
      : [tocIndex];
  List<TocEntry> best = const [];
  int? bestPage;
  for (final page in pages) {
    final lines = await read(page);
    final entries = parseChapterTocBoxes(lines);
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
  return ChapterTocScan(
    bestPage,
    await probeAndAlignChapterToc(
      best,
      pageCount: document.pageCount,
      tocIndex: bestPage,
      read: read,
    ),
  );
}

EditorialChapter anchoredBatchChapter(
  ComicDocument document,
  String title,
  int pageIndex, {
  required int? printedPage,
  required String? evidence,
  String? source,
}) {
  final page = document.pageAt(pageIndex);
  return EditorialChapter(
    id: generateUuidV4(),
    title: title,
    pageIndex: pageIndex,
    pageId: page.id.value,
    resource: page.sourceName,
    source: source ?? (printedPage == null ? 'manual' : 'ocr-toc'),
    evidence: printedPage == null
        ? evidence
        : trf('印刷第 {page} 页 · {evidence}', {
            'page': printedPage,
            'evidence': evidence ?? tr('人工核对'),
          }),
  );
}

List<ChapterCandidate> alignedTocCandidates(
  ComicDocument document,
  int tocPage,
  Iterable<AlignedChapter> aligned,
) => [
  for (final candidate in aligned)
    ChapterCandidate(
      chapter: anchoredBatchChapter(
        document,
        candidate.toc.title,
        candidate.pageIndex ?? tocPage,
        printedPage: candidate.toc.printedPage,
        evidence: candidate.evidence,
      ),
      printedPage: candidate.toc.printedPage,
      pageReviewed: candidate.pageIndex != null,
    ),
];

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
