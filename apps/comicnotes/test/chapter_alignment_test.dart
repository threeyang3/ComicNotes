import 'package:comicnotes/features/editorial/chapter_alignment.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter_test/flutter_test.dart';

OcrLine _line(String text, {double y = .4}) =>
    OcrLine(text: text, confidence: .9, box: [.1, y, .1, .02]);

void main() {
  test(
    'spatial rows pair bracketed chapter fragments with a later folio column',
    () {
      OcrLine box(String text, double x, double y) =>
          OcrLine(text: text, confidence: .9, box: [x, y, .04, .012]);
      final entries = parseChapterTocBoxes([
        box('［第', .35, .66),
        box('話］', .47, .66),
        box('［第19語］', .35, .70),
        box('諾貝爾獎', .53, .70),
        box('18', .41, .662),
        box('鏈鋸VS永遠', .53, .663),
        box('047', .82, .702),
        box('027', .79, .661),
      ]);
      expect(entries, [
        (title: '第18話 鏈鋸VS永遠', printedPage: 27),
        (title: '第19話 諾貝爾獎', printedPage: 47),
      ]);
    },
  );

  test(
    'parses split OCR boxes, inline entries, specials and full-width digits',
    () {
      expect(
        parseChapterToc([
          '目次',
          '第１話',
          '給兩千年後的你',
          '１',
          '第2話 那一天……55',
          '特別篇',
          '里維士官長 97',
          'Chapter 4',
          'A new chapter',
          '143',
          '第5話 沒有頁碼',
        ]),
        [
          (title: '第1話 給兩千年後的你', printedPage: 1),
          (title: '第2話 那一天', printedPage: 55),
          (title: '特別篇 里維士官長', printedPage: 97),
          (title: 'Chapter 4 A new chapter', printedPage: 143),
        ],
      );
    },
  );

  final toc = parseChapterToc([
    '第1話 一 …… 5',
    '第2話 二 …… 20',
    '第3話 三 …… 35',
    '第4話 四 …… 45',
    '第5話 五 …… 60',
  ]);

  test(
    'agreed offsets suggest internal gaps; isolated or delayed headings remain pending',
    () {
      final rows = alignChapterToc(
        toc,
        {
          7: [_line('第1話 一')], // An isolated heading a page later.
          21: [_line('第2話 二')],
          46: [_line('第4話 四')],
        },
        pageCount: 80,
        tocIndex: 1,
      );
      expect(rows.map((r) => r.pageIndex), [null, 21, 36, 46, null]);
      expect(rows[2].evidence, contains('前后'));
    },
  );

  test(
    'different supported offsets retain direct matches but do not fill the gap',
    () {
      final rows = alignChapterToc(
        toc,
        {
          6: [_line('5', y: .93)],
          21: [_line('第2話 二')],
          35: [_line('35', y: .93)],
          36: [_line('35', y: .93)],
          47: [_line('第4話 四')],
          62: [_line('第5話 五')],
        },
        pageCount: 80,
        tocIndex: 1,
      );
      expect(rows.map((r) => r.pageIndex), [6, 21, null, 47, 62]);
    },
  );

  test(
    'a number in dialogue is not page evidence and one heading is insufficient',
    () {
      final rows = alignChapterToc(
        toc,
        {
          6: [_line('5')],
          21: [_line('第2話 二')],
        },
        pageCount: 25,
        tocIndex: 1,
      );
      expect(rows.every((r) => r.pageIndex == null), isTrue);
    },
  );

  test('wide OCR probes find anchor offsets and narrow later reads', () async {
    final toc = [
      for (final (index, printed) in [20, 55, 90, 125, 160, 195].indexed)
        (title: '第${index + 1}話', printedPage: printed),
    ];
    for (final offset in [-8, 12, 16]) {
      final pages = {
        for (final row in toc) row.printedPage + offset: row.title,
      };
      final read = <int>[];
      final aligned = await probeAndAlignChapterToc(
        toc,
        pageCount: 230,
        tocIndex: 1,
        read: (page) async {
          read.add(page);
          return [if (pages[page] case final heading?) _line(heading)];
        },
      );
      expect(aligned.map((row) => row.pageIndex), pages.keys);
      expect(read, read.toSet().toList());
      expect(
        read.where((page) => page >= 150),
        hasLength(lessThanOrEqualTo(10)),
      );
    }
  });
}
