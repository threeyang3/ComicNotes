import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('explicit volume after a part preserves the series and subtitle', () {
    final title = ImportTitle.parse('电锯人 第1部 第11卷 加油！鏈鋸人！.pdf');
    expect(title.series, '电锯人');
    expect(title.number, 11);
    expect(title.publication, '第 11 卷 · 加油！鏈鋸人！');
    expect(ImportTitle.parse('电锯人 第1部.pdf').number, isNull);
  });

  test(
    'distinguishes a CJK volume subtitle from a free-form English title',
    () {
      final cjk = ImportTitle.parse('作品 第02卷 风之声[单页].cbz');
      expect(cjk.number, 2);
      expect(cjk.publication, '第 2 卷 · 风之声');
      final english = ImportTitle.parse('Volume 1 Japanese edition.cbz');
      expect(english.number, isNull);
      expect(english.series, 'Volume 1 Japanese edition');
    },
  );

  test('local paths and scans use the catalog beyond the immediate folder', () {
    final known = {'风之谷'}.contains;
    for (final title in [
      ImportTitle.forLocalPath('/Downloads/风之谷-2.cbz', isKnownSeries: known),
      ImportTitle.forScan('风之谷-2.cbz', 'Downloads', isKnownSeries: known),
    ]) {
      expect(title.series, '风之谷');
      expect(title.number, 2);
      expect(title.publication, '第 2 卷');
    }
    final unknown = ImportTitle.forLocalPath('/Downloads/风之谷-2.cbz');
    expect(unknown.series, '风之谷-2');
    expect(unknown.number, isNull);
  });

  test(
    'a delimited 日文 tag preserves the work and identifies volume and edition',
    () {
      const work = '擅长捉弄人的高木同学';
      for (final title in [
        ImportTitle.forLocalPath('/Downloads/$work 第04卷[日文].cbz'),
        ImportTitle.forScan('第０４巻【日文】.cbz', work),
        ImportTitle.forScan('$work 04[日文].cbz', work),
      ]) {
        expect(title.series, work);
        expect(title.number, 4);
        expect(title.edition, '日版');
        expect(title.publication, '日版 · 第 4 卷');
      }
      expect(ImportTitle.parse('漫画日文.cbz').series, '漫画日文');
    },
  );

  test('a known complete title wins over a shorter local parent name', () {
    final title = ImportTitle.forLocalPath(
      '/漫画/ゴルゴ/ゴルゴ-13 [日版].cbz',
      isKnownSeries: {'ゴルゴ', 'ゴルゴ-13'}.contains,
    );
    expect(title.series, 'ゴルゴ-13');
    expect(title.number, isNull);
    expect(title.edition, '日版');
  });

  test('local paths inherit series through edition and format directories', () {
    for (final path in [
      '/漫画/作品/台版/01.cbz',
      '/漫画/作品/CBZ/台版/01.cbz',
      '/漫画/作品/台版/cbz/作品 第01卷.cbz',
    ]) {
      final title = ImportTitle.forLocalPath(path);
      expect(title.series, '作品');
      expect(title.number, 1);
      expect(title.publication, '台版 · 第 1 卷');
    }
    final subtitle = ImportTitle.forLocalPath('/漫画/作品/作品 02 - 风之声.cbz');
    expect(subtitle.series, '作品');
    expect(subtitle.publication, '第 2 卷 · 风之声');
    expect(ImportTitle.forLocalPath('/漫画/作品/2024.cbz').number, isNull);
  });

  test(
    'edition folders combine with ancestors without replacing series names',
    () {
      const path = '/漫画/台版/作品/[東立][珍藏版]/PDF/01.cbz';
      final directories = editionDirectoriesForFilePath(path);
      expect(directories, ['PDF', '[東立][珍藏版]', '作品', '台版', '漫画']);
      expect(editionDirectoriesForFilePath(r'C:\漫画\作品\東立\01.cbz'), [
        '東立',
        '作品',
        '漫画',
      ]);
      for (final title in [
        ImportTitle.forLocalPath(path),
        ImportTitle.forScan('01.cbz', 'PDF', ancestors: directories.skip(1)),
      ]) {
        expect(title.series, '作品');
        expect(title.number, 1);
        expect(
          splitEditionValue(title.edition),
          unorderedEquals(['台版', '东立', '珍藏版']),
        );
      }
      expect(editionWithDirectoryHints(null, directories: ['作品 台版']), '台版');
      expect(ImportTitle.forScan('01.cbz', '作品 台版').series, '作品');
      expect(ImportTitle.forScan('01.cbz', '作品 台版').edition, '台版');
    },
  );

  test('edition evidence is conservative and follows source precedence', () {
    expect(
      editionWithDirectoryHints('台版 · 收藏家修订版', directories: ['東立', '完全版']),
      '东立 · 台版 · 收藏家修订版',
    );
    final file = ImportTitle.forScan(
      '作品 第01卷 [尖端][珍藏版].cbz',
      '東立',
      ancestors: ['完全版', '台版', '作品'],
    );
    expect(file.series, '作品');
    expect(file.number, 1);
    expect(
      splitEditionValue(file.edition),
      unorderedEquals(['尖端', '珍藏版', '台版']),
    );
    expect(
      editionWithDirectoryHints(
        null,
        directories: ['甲汉化组', '乙汉化组', '东立', '批次2024', '我保留的旧版本'],
      ),
      '民间 · 甲汉化组',
    );
    expect(
      editionWithDirectoryHints(
        null,
        directories: ['2024', '待整理的漫画', '我保留的旧版本'],
      ),
      isNull,
    );
  });

  test('long filename markings keep the title and fit the catalog limit', () {
    final group = '${'长' * 75}汉化组';
    final title = ImportTitle.forScan('作品 第01卷 [$group][台版].cbz', '作品');
    expect(title.series, '作品');
    expect(title.number, 1);
    expect(title.edition, isNotNull);
    expect(title.edition!.length, lessThanOrEqualTo(80));
  });

  test('keeps a subtitle after an explicit volume marker', () {
    final local = ImportTitle.parse('作品 第02卷：追逐星星.cbz');
    expect(local.series, '作品');
    expect(local.number, 2);
    expect(local.publication, '第 2 卷 · 追逐星星');

    final remote = ImportTitle.forScan('Vol.02 - 追逐星星.cbz', '作品 [台版]');
    expect(remote.series, '作品');
    expect(remote.number, 2);
    expect(remote.publication, '台版 · 第 2 卷 · 追逐星星');
  });

  test(
    'edition and Arabic or Chinese volumes belong to publication, not series',
    () {
      for (final name in [
        '我内心的糟糕念头（台版）第01卷.cbz',
        '我内心的糟糕念头 第01卷（台版）',
        '《我内心的糟糕念头》台版第一卷',
        '我内心的糟糕念头 台版 第１卷',
        '我内心的糟糕念头_01 [台版].cbz',
        '我内心的糟糕念头（台版） 01巻.cbz',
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
      final bare = ImportTitle.forScan('Vol.02.cbz', '作品（台版）');
      expect(bare.series, '作品');
      expect(bare.publication, '台版 · 第 2 卷');
      expect(bare.number, 2);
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
    for (final name in [
      'ゴルゴ-13',
      '漫画 Chapter_02',
      '漫画 第3话_02',
      '漫画 Vol. 1_02',
      '漫画_2024-02',
    ]) {
      final hint = ImportTitle.parse('$name.cbz');
      expect(hint.series, name);
      expect(hint.number, isNull);
    }
    expect(ImportTitle.forScan('2024.cbz', '漫画').number, isNull);
  });

  test('hyphenated volume hints continue past the zero-padded range', () {
    for (final (suffix, number) in [('09', 9), ('10', 10), ('100', 100)]) {
      final scanned = ImportTitle.forScan('漫画-$suffix.cbz', '漫画 [台版]');
      expect(scanned.series, '漫画');
      expect(scanned.number, number);
      expect(scanned.edition, '台版');

      final imported = ImportTitle.parse(
        '《漫画》 [台版]-$suffix.cbz',
        isKnownSeries: (title) => title == '漫画',
      );
      expect(imported.series, '漫画');
      expect(imported.number, number);
      expect(imported.edition, '台版');
    }
  });

  test('a known complete title and dates win over a hyphenated hint', () {
    final exact = ImportTitle.parse(
      'ゴルゴ-13 [日版].cbz',
      isKnownSeries: {'ゴルゴ', 'ゴルゴ-13'}.contains,
    );
    expect(exact.series, 'ゴルゴ-13');
    expect(exact.number, isNull);
    expect(exact.edition, '日版');
    expect(ImportTitle.forScan('ゴルゴ-13.cbz', 'ゴルゴ-13').number, isNull);
    expect(
      ImportTitle.parse(
        '漫画-2024.cbz',
        isKnownSeries: (title) => title == '漫画',
      ).number,
      isNull,
    );
    final dated = ImportTitle.parse(
      '漫画-2024-10.cbz',
      isKnownSeries: (title) => title == '漫画-2024',
    );
    expect(dated.series, '漫画-2024-10');
    expect(dated.number, isNull);
  });
}
