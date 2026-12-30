import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:test/test.dart';

void main() {
  test(
    'source ranges account for emoji, pair contractions and invalid pairs',
    () {
      const original = '📘ﾊﾟﾋﾟｱﾞﾍﾟﾝＡ１?';
      final range = japaneseSearchRange(original, japaneseSearchKey('ペンA1'))!;
      expect(original.substring(range.start, range.end), 'ﾍﾟﾝＡ１');
      expect(
        japaneseSearchOffset(
          original,
          japaneseSearchKey('📘ﾊﾟﾋﾟｱﾞ').runes.length,
        ),
        range.start,
      );
      expect(japaneseSearchRange(original, 'ぺん!'), isNull);
      expect(japaneseSearchRange(original, ''), isNull);
    },
  );
  test(
    'kana, dakuten and width compare without changing punctuation or kanji',
    () {
      for (final text in ['ペン', 'ぺん', 'ﾍﾟﾝ', 'ヘ\u309aン', 'へ\u309aん']) {
        expect(japaneseSearchKey(text), 'ぺん');
      }
      expect(japaneseSearchKey('ＧＡ １２　ｶﾞｯﾂ・ヴァ'), 'ga 12 がっつ・ゔぁ');
      expect(japaneseSearchKey('ABC① %_ 学校📖'), 'abc① %_ 学校📖');
      expect(japaneseSearchKey('ヘン'), isNot(japaneseSearchKey('ペン')));
    },
  );
}
