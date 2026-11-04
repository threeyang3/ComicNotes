import 'dart:convert';

import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 11, 4);

  test('keeps regions, publishers and sub-editions in distinct columns', () {
    final parsed = WikipediaPublicationParser.parse('''
<h2 id="publication">出版書籍</h2>
<div class="mw-heading"><h3 id="manga">漫畫</h3></div>
<table class="wikitable">
  <tr><th rowspan="3">卷數</th>
      <th colspan="2"><img src="flag.svg" alt="日本">甲出版社</th>
      <th colspan="4"><a title="臺灣地區"><img alt="flag.svg"></a>乙出版社</th></tr>
  <tr><th rowspan="2">發售日期</th><th rowspan="2">ISBN</th>
      <th colspan="2">限定版</th><th colspan="2">通常版</th></tr>
  <tr><th>發售日期</th><th>ISBN</th><th>發售日期</th><th>ISBN</th></tr>
  <tr><th>1</th><td rowspan="2">2024年2月2日<sup class="reference">[1]</sup></td><td></td>
      <td>2024年4月4日</td><td></td><td>2024年6月6日</td><td></td></tr>
  <tr><th>3</th><td></td>
      <td></td><td>ISBN 978-0-00-000000-0</td><td>2025年6月6日</td><td></td></tr>
</table>
<h3>小說</h3>
<table><tr><th>卷號</th><th>發售日期</th></tr><tr><td>1</td><td>2023年1月1日</td></tr></table>
''', today: today);
    expect(parsed.reasons, isEmpty);
    final [japan, limited, standard] = parsed.ranges;
    expect(japan.headers, ['日本 甲出版社', '發售日期']);
    expect(limited.headers, ['臺灣地區 乙出版社', '限定版', '發售日期']);
    expect(standard.headers, ['臺灣地區 乙出版社', '通常版', '發售日期']);
    expect(standard.section, ['出版書籍', '漫畫']);
    expect(standard.anchor, 'manga');
    expect(japan.records.map((record) => record.date), [
      '2024-02-02',
      '2024-02-02',
    ]);
    expect(limited.records.first.date, '2024-04-04');
    expect(limited.records.last.status, WikipediaVolumeStatus.unknown);
    expect(standard.records.first.date, '2024-06-06');
    expect(standard.highestReleasedVolume, 3);
    expect(standard.releasedCount, 2);

    final restored = WikipediaPublicationRange.fromJson(
      jsonDecode(jsonEncode(standard.toJson())) as Map<String, dynamic>,
    );
    expect(restored.key, standard.key);
    expect(restored.toJson(), standard.toJson());
  });

  test('dates must be complete and in the past to count as released', () {
    final parsed = WikipediaPublicationParser.parse('''
<h2>单行本</h2>
<table>
  <tr><th>卷号</th><th>发行日期</th></tr>
  <tr><th>1</th><td>2024年2月29日</td></tr>
  <tr><th>2</th><td> </td></tr>
  <tr><th>3</th><td>—</td></tr>
  <tr><th>4</th><td>未定</td></tr>
  <tr><th>5</th><td>978-0-00-000000-0</td></tr>
  <tr><th>6</th><td>2025年2月</td></tr>
  <tr><th>7</th><td>2025</td></tr>
  <tr><th>8</th><td>2026-11-04</td></tr>
  <tr><th>9</th><td>2026-11-05</td></tr>
  <tr><th>10</th><td>2026年10月1日（預定）</td></tr>
  <tr><th>11</th><td>预定</td></tr>
</table>
''', today: today);
    final range = parsed.ranges.single;
    const unknown = WikipediaVolumeStatus.unknown;
    const scheduled = WikipediaVolumeStatus.scheduled;
    expect(range.records.map((r) => r.status), [
      WikipediaVolumeStatus.released,
      unknown,
      unknown,
      unknown,
      unknown,
      unknown,
      unknown,
      unknown,
      scheduled,
      scheduled,
      scheduled,
    ]);
    expect(range.records[5].date, isNull);
    expect(range.records[7].date, '2026-11-04');
    expect(range.records[9].date, '2026-10-01');
    expect(range.records[10].date, isNull);
    expect(range.highestReleasedVolume, 1);
    expect(range.releasedCount, 1);
  });

  test('rejects an ambiguous date range without dropping its problem row', () {
    final parsed = WikipediaPublicationParser.parse('''
<h2>出版書籍</h2>
<table>
  <tr><th rowspan="2">卷數</th><th>甲出版社</th><th>乙出版社</th></tr>
  <tr><th>發售日期</th><th>發售日期</th></tr>
  <tr><th>1</th><td>2024年2月2日</td><td>2024年3月3日</td></tr>
  <tr><th>2</th><td>2024年6月6日</td><td>2024年7月1日<br>2024年7月7日</td></tr>
</table>
''', today: today);
    expect(parsed.ranges.single.headers, ['甲出版社', '發售日期']);
    expect(parsed.reasons.single, contains('乙出版社'));
    expect(parsed.reasons.single, contains('第 2 卷'));
  });

  test('rejects unsupported structures and absence of a comic table', () {
    const header = '<tr><th>卷數</th><th>發售日期</th></tr>';
    final cases = <String, String>{
      '$header<tr><td>1–2</td><td>2024年1月1日</td></tr>': '卷号',
      '$header<tr><td>1</td><td>2025年2月29日</td></tr>': '日期',
      '$header<tr><td>1</td></tr>': '行列',
      '$header<tr><td colspan="2">2024年1月1日</td></tr>': '卷号',
      '$header<tr><td>1</td><td><table><tr><td>2024年1月1日</td></tr></table></td></tr>':
          '嵌套',
      '$header<tr><td>1</td><td>2024年1月</td></tr>': '缺少完整',
    };
    for (final entry in cases.entries) {
      final parsed = WikipediaPublicationParser.parse(
        '<h2>出版書籍</h2><table>${entry.key}</table>',
        today: today,
      );
      expect(parsed.ranges, isEmpty, reason: entry.key);
      expect(parsed.reasons.single, contains(entry.value), reason: entry.key);
    }
    final absent = WikipediaPublicationParser.parse('''
<p>已有第 12 卷。</p><h2>動畫</h2>
<table>$header<tr><td>1</td><td>2024年1月1日</td></tr></table>
''', today: today);
    expect(absent.ranges, isEmpty);
    expect(absent.reasons.single, contains('没有可识别'));
  });

  test('scope key follows semantics and duplicate scopes are rejected', () {
    const traditional = '''
<table><tr><th rowspan="2">卷數</th><th>甲出版社</th></tr>
<tr><th>發售日期</th></tr><tr><th>1</th><td>2024年1月1日</td></tr></table>
''';
    final simplified = traditional.replaceFirst('發售日期', '发行日期');
    final old = WikipediaPublicationParser.parse(
      '<h2 id="old">出版書籍</h2>$traditional',
      today: today,
    ).ranges.single;
    final moved = WikipediaPublicationParser.parse(
      '<h2 id="new">出版书籍</h2>$simplified',
      today: today,
    ).ranges.single;
    expect(moved.key, old.key);
    final changed = WikipediaPublicationParser.parse(
      '<h2>出版書籍</h2>${traditional.replaceFirst('甲出版社', '乙出版社')}',
      today: today,
    ).ranges.single;
    expect(changed.key, isNot(old.key));
    final withCaption = traditional.replaceFirst(
      '<table>',
      '<table><caption>漫畫</caption>',
    );
    final explicitComic = WikipediaPublicationParser.parse(
      '<h2>出版書籍</h2>$withCaption',
      today: today,
    ).ranges.single;
    expect(explicitComic.section, ['出版書籍', '漫畫']);
    expect(explicitComic.key, isNot(old.key));
    final standalone = traditional.replaceFirst('<th>1</th>', '<th>全</th>');
    final numbered = WikipediaPublicationParser.parse(
      '<h2>漫畫</h2><h3>出版書籍</h3><h4>單行本</h4>$traditional$standalone',
      today: today,
    );
    expect(numbered.ranges.single.section, ['漫畫', '出版書籍', '單行本']);
    expect(numbered.reasons.single, contains('未编号'));
    final noComic = WikipediaPublicationParser.parse(
      '<h2>相關書籍</h2><h3>出版書籍</h3><h4>單行本</h4>$traditional',
      today: today,
    );
    expect(noComic.ranges, isEmpty);
    final ambiguous = WikipediaPublicationParser.parse(
      '<h2>出版書籍</h2>$traditional$simplified',
      today: today,
    );
    expect(ambiguous.ranges, isEmpty);
    expect(ambiguous.reasons, contains(contains('无法唯一定位')));
    final unspecified = WikipediaPublicationParser.parse(
      '<h2>出版書籍</h2>$traditional${traditional.replaceFirst('甲出版社', '乙出版社')}',
      today: today,
    );
    expect(unspecified.ranges, isEmpty);
    expect(unspecified.reasons.single, contains('无法区分漫画单行本'));
  });
}
