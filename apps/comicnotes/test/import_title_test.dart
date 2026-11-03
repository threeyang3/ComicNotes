import 'package:comicnotes/features/library/import_title.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'edition and Arabic or Chinese volumes belong to publication, not series',
    () {
      for (final name in [
        '我内心的糟糕念头（台版）第01卷.cbz',
        '我内心的糟糕念头 第01卷（台版）',
        '《我内心的糟糕念头》台版第一卷',
        '我内心的糟糕念头 台版 第１卷',
      ]) {
        final title = ImportTitle.parse(name);
        expect(title.series, '我内心的糟糕念头');
        expect(title.publication, '台版 · 第 1 卷');
        expect(title.number, 1);
      }
      expect(ImportTitle.parse('漫画 第十二卷').number, 12);
      expect(ImportTitle.parse('Comic Vol. 02.epub').series, 'Comic');
      expect(ImportTitle.parse('Comic Vol. 02.epub').number, 2);
      final parenthesized = ImportTitle.parse('SPY×FAMILY (13) [日版].epub');
      expect(parenthesized.series, 'SPY×FAMILY');
      expect(parenthesized.number, 13);
      expect(parenthesized.edition, '日版');
    },
  );
  test('numbers and ambiguous unmarked titles remain intact', () {
    expect(ImportTitle.parse('20世纪少年').series, '20世纪少年');
    expect(ImportTitle.parse('86').series, '86');
    expect(ImportTitle.parse('Rev2').series, 'Rev2');
    expect(ImportTitle.parse('漫画 2024').series, '漫画 2024');
    expect(ImportTitle.parse('漫画 第1话').series, '漫画 第1话');
    expect(ImportTitle.parse('Comic (86).cbz').number, isNull);
    expect(ImportTitle.parse('Comic (2024) [日版].cbz').number, isNull);
    expect(ImportTitle.parse('《漫画》[彩版].cbz').publication, '漫画');
  });
}
