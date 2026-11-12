import 'package:comicnotes/features/editorial/chapter_alignment.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter_test/flutter_test.dart';

OcrLine _line(String text, {double y = .4}) =>
    OcrLine(text: text, confidence: .9, box: [.1, y, .1, .02]);

void main() {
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

  test('ambiguous folios and conflicting offsets do not auto-fill a gap', () {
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
    expect(rows.map((r) => r.pageIndex), [6, null, null, null, null]);
  });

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
}
