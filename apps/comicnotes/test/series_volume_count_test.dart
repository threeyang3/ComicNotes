import 'package:comicnotes/features/library/series_volume_count.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final series = Series(id: const SeriesId('work'), title: '作品');
  LibraryEntry entry(
    String id,
    int? number,
    String? edition, {
    String? copyOf,
    PublicationType type = PublicationType.volume,
  }) => LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId(copyOf ?? id),
      seriesId: series.id,
      title: number == null ? '未编号作品' : '第 $number 卷',
      number: number,
      type: type,
    ),
    document: Document(
      id: DocumentId(id),
      format: DocumentFormat.cbz,
      pageCount: 200,
    ),
    edition: edition,
  );

  int largest(List<LibraryEntry> entries) => seriesVolumeCount(
    summarizeSeries(entries).single,
    SeriesVolumeCountMode.largestEdition,
  );

  test('counts the largest actual edition despite changing credits', () {
    final summary = summarizeSeries([
      for (var volume = 1; volume <= 11; volume++) ...[
        entry(
          'tw$volume',
          volume,
          '台版 · 东立 · ${volume == 1 ? '' : '电子版'} · 译者$volume',
        ),
        entry('color$volume', volume, '8K · milianaisu · 双页 · 彩版 · 民间'),
      ],
    ]).single;
    expect(seriesVolumeCount(summary, SeriesVolumeCountMode.allEditions), 22);
    expect(
      seriesVolumeCount(summary, SeriesVolumeCountMode.largestEdition),
      11,
    );
  });

  test('counts registered slots and keeps competing formats separate', () {
    expect(
      largest([
        entry('tw01', 1, '台版 · 单页 · 4K'),
        entry('tw02', 2, '台版 · 单页 · 4K'),
        entry('tw04', 4, '台版 · 单页 · 4K'),
        entry('tw04copy', 4, '台版 · 单页 · 4K'),
        entry('tw05', 5, '台版 · 双页 · 4K'),
        entry('tw06', 6, '台版 · 双页 · 4K'),
        entry('tw07', 7, '台版 · 单页 · 8K'),
        entry('tw08', 8, '台版 · 单页 · ８Ｋ'),
        entry('jp09', 9, '日版 · 电子版'),
      ]),
      3,
    );
  });

  test('separates publishers, explicit special editions and fan groups', () {
    expect(
      largest([
        entry('a1', 1, '人民文学出版社 · 译者甲 · 扫描版'),
        entry('a2', 2, '人民文学出版社 · 译者乙 · 电子版'),
        entry('a3', 3, '人民文学出版社 · 珍藏版'),
        entry('b1', 1, '上海译文出版社'),
        entry('b4', 4, '上海译文出版社 · 译者丙'),
        entry('fan1', 1, '民间 · 甲组'),
        entry('fan2', 2, '民间 · 甲组'),
        entry('fan3', 3, '民间 · 乙组'),
        entry('fan4', 4, '民间'),
      ]),
      2,
    );
  });

  test('does not collapse different unnumbered publications', () {
    expect(
      largest([
        entry('a', null, '台湾版 · 译者甲'),
        entry('copy-a', null, '台版 · 译者乙', copyOf: 'a'),
        entry('b', null, '台版 · 译者丙'),
        entry('jp', null, '日版'),
      ]),
      2,
    );
  });

  test(
    'ordinary volume counts exclude SP, artbooks and reference material',
    () {
      final extra = [
        entry('sp', 1, '台版', type: PublicationType.special),
        entry('art', 1, '台版', type: PublicationType.artbook),
        entry('guide', 2, '台版', type: PublicationType.fanbook),
        entry('index', 3, '台版', type: PublicationType.other),
      ];
      final mixed = summarizeSeries([
        entry('one', 1, '台版'),
        entry('two', 2, '台版'),
        ...extra,
      ]).single;
      final onlyExtras = summarizeSeries(extra).single;
      for (final mode in SeriesVolumeCountMode.values) {
        expect(seriesVolumeCount(mixed, mode), 2);
        expect(seriesCollectionCountLabel(mixed, mode), '2 卷');
        expect(seriesVolumeCount(onlyExtras, mode), 0);
        expect(seriesCollectionCountLabel(onlyExtras, mode), '4 册');
      }
    },
  );
}
