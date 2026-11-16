import 'dart:convert';

import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime.utc(2026, 11, 4);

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
    expect(japan.isJapaneseOriginal, isTrue);
    expect(japan.japaneseVolumeCount, isNull); // Volumes 1 and 3 are sparse.
    expect(limited.headers, ['臺灣地區 乙出版社', '限定版', '發售日期']);
    expect(standard.headers, ['臺灣地區 乙出版社', '通常版', '發售日期']);
    expect(standard.isJapaneseOriginal, isFalse);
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

  test('dates must be complete and reached in Japan to count as released', () {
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
      WikipediaVolumeStatus.released,
      scheduled,
      scheduled,
      scheduled,
    ]);
    expect(range.records[5].date, isNull);
    expect(range.records[7].date, '2026-11-04');
    expect(range.records[9].date, '2026-10-01');
    expect(range.records[10].date, isNull);
    expect(range.highestReleasedVolume, 8);
    expect(range.releasedCount, 2);
  });

  test('counts only a consecutive Japan release prefix on the JST day', () {
    const html = '''
<h2>出版書籍</h2><h3>漫畫</h3>
<table>
  <tr><th rowspan="2">卷數</th><th colspan="2">日本 甲出版社</th>
      <th>日本 特裝版</th><th>臺灣地區 通常版</th><th>乙出版社</th></tr>
  <tr><th>發售日期</th><th>ISBN</th><th>發售日期</th><th>發售日期</th><th>發售日期</th></tr>
  <tr><td>1</td><td>2026-10-01</td><td>ISBN（特裝版）</td><td>2026-09-01</td><td>2026-09-01</td><td>2026-09-01</td></tr>
  <tr><td>2</td><td>2026-11-04</td><td></td><td></td><td></td><td></td></tr>
  <tr><td>3</td><td>2026年11月4日（発売予定）</td><td></td><td></td><td></td><td></td></tr>
  <tr><td>4</td><td>—</td><td></td><td></td><td></td><td></td></tr>
</table>
''';
    final before = WikipediaPublicationParser.parse(
      html,
      today: DateTime.utc(2026, 11, 3, 14, 59),
    );
    final after = WikipediaPublicationParser.parse(
      html,
      today: DateTime.utc(2026, 11, 3, 15),
    );
    final japan = after.ranges
        .where((range) => range.isJapaneseOriginal)
        .single;
    expect(before.ranges.first.japaneseVolumeCount, 1);
    expect(japan.japaneseVolumeCount, 2);
    expect(japan.records[2].status, WikipediaVolumeStatus.scheduled);
    expect(japan.records[3].status, WikipediaVolumeStatus.unknown);
    final gap = WikipediaPublicationParser.parse(
      html.replaceFirst('2026-11-04', '未定').replaceFirst('—', '2026-11-04'),
      today: DateTime.utc(2026, 11, 3, 15),
    );
    expect(gap.ranges.first.japaneseVolumeCount, isNull);
  });

  test('rejects other Japanese editions and independent related works', () {
    WikipediaPublicationRange range(String header, {String? section}) =>
        WikipediaPublicationRange(
          section: ['出版書籍', ?section],
          headers: [header, '發售日期'],
          records: const [
            WikipediaVolumeRecord(
              volume: 1,
              status: WikipediaVolumeStatus.released,
              date: '2026-01-01',
            ),
          ],
        );
    expect(range('日本版 通常版').japaneseVolumeCount, 1);
    for (final header in [
      '日本 電子版',
      '日本 Kindle',
      '日本 文庫版',
      '日本 完全版',
      '日本 愛藏版',
      '日本 限定版',
      '日本 再版',
      '日本 復刻版',
      '日本／臺灣 通常版',
      '日本／北美',
      '日本語',
      '甲出版社',
    ]) {
      expect(range(header).japaneseVolumeCount, isNull, reason: header);
    }
    for (final section in ['動畫', '公式書', '外傳', '前传', '衍生作品', '小說', '畫集']) {
      expect(range('日本 甲出版社', section: section).japaneseVolumeCount, isNull);
    }
  });

  // Reduced and modified from 萌娘百科 contributors, 间谍过家家, revision 8725007 (CC BY-NC-SA 4.0).
  // https://zh.moegirl.org.cn/index.php?oldid=8725007
  const languageEditionTable = '''
<h2>原作简介</h2><h3>出版信息</h3>
<ul><li>日文版由集英社出版。</li></ul><p></p>
<small><table>
  <tr><th rowspan="3">卷</th><th colspan="4">日文版<sup class="reference">[1]</sup></th>
      <th rowspan="2" colspan="2">繁体中文版</th></tr>
  <tr><th colspan="2">通常版</th><th colspan="2">特装版</th></tr>
  <tr><th>出版日期</th><th>ISBN</th><th>出版日期</th><th>ISBN</th>
      <th>出版日期</th><th>ISBN</th></tr>
  <tr><th>１巻</th><td>２０１９年０７月０４日</td>
      <td>ISBN 978-4-08-882011-8<br>ISBN 978-4-08-882120-7</td>
      <td>2019年7月5日</td><td>ISBN 978-4-08-908415-1</td>
      <td>2019年12月20日</td><td>ISBN 978-957-26-4265-5</td></tr>
  <tr><th>2</th><td>2026-12-01（発売予定）</td><td></td>
      <td>2025年1月1日</td><td></td><td>2025年2月2日</td><td></td></tr>
</table></small>
''';

  test(
    'qualifies the original language range with local publisher evidence',
    () {
      for (final volumeHeader in ['卷', '巻']) {
        final result = WikipediaPublicationParser.parse(
          languageEditionTable.replaceFirst('>卷<', '>$volumeHeader<'),
          today: today,
        );
        final range = result.ranges.singleWhere(
          (range) => range.isJapaneseOriginal,
        );
        expect(range.section, ['原作简介', '出版信息']);
        expect(range.headers, ['日文版', '通常版', '出版日期']);
        expect(range.japanesePublisher, '集英社');
        expect(range.japaneseVolumeCount, 1);
        expect(range.records.first.date, '2019-07-04');
        expect(range.records.last.status, WikipediaVolumeStatus.scheduled);
        expect(result.ranges, hasLength(3));

        final restored = WikipediaPublicationRange.fromJson(range.toJson());
        expect(restored.key, range.key);
        expect(restored.japaneseVolumeCount, 1);
        final changed = WikipediaPublicationParser.parse(
          languageEditionTable.replaceFirst('集英社', '乙出版社'),
          today: today,
        ).ranges.singleWhere((range) => range.isJapaneseOriginal);
        expect(changed.key, isNot(range.key));
      }
    },
  );

  test('rejects language-only and mixed publication evidence', () {
    for (final (before, after) in [
      ('日文版由集英社出版。', '其他版本由集英社出版。'),
      ('<h3>出版信息</h3>', '<h3>衍生作品</h3><h4>出版信息</h4>'),
      ('978-4-08-882120-7', '978-7-08-882120-7'),
    ]) {
      final parsed = WikipediaPublicationParser.parse(
        languageEditionTable.replaceFirst(before, after),
        today: today,
      );
      expect(parsed.ranges.where((range) => range.isJapaneseOriginal), isEmpty);
    }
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
      '$header<tr><td>30＋1</td><td>2024年1月1日</td></tr>': '卷号',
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

  test('reads an explicitly labelled original-market infobox count', () {
    final parsed = WikipediaPublicationParser.parse(
      _countBox('''
        <span class="flagicon"><a title="日本"><img alt="Flag.svg"></a></span>
        １４卷<small>（截至2026年9月<span style="display:none"> (2026-09)</span>）</small><br>
        台灣：12卷（2026年10月）<br>馬來西亞：10卷
      '''),
      today: today,
    );
    final range = parsed.ranges.single;
    expect(range.isJapaneseOriginal, isTrue);
    expect(range.japaneseVolumeCount, 14);
    expect(range.records, isEmpty);
    expect(range.highestReleasedVolume, isNull);
    expect(range.reportedCount!.field, '冊數');
    expect(range.reportedCount!.value, '日本 １４卷（截至2026年9月）');
    final restored = WikipediaPublicationRange.fromJson(range.toJson());
    expect(restored.key, range.key);
    expect(restored.toJson(), range.toJson());
  });

  test('uses only the ordinary original among displayed editions', () {
    final parsed = WikipediaPublicationParser.parse(
      '<p>《某作品》是一部日本運動漫畫。</p>'
      '${_countBox('全31冊<br>全24冊（完全版）<br>全20冊（再編版）')}',
      today: today,
    );
    expect(parsed.ranges.single.japaneseVolumeCount, 31);
    final dated = WikipediaPublicationParser.parse(
      _countBox('108冊（2026年10月1日出版）', publisher: '甲出版社（日本）'),
      today: today,
    );
    expect(dated.ranges.single.japaneseVolumeCount, 108);
  });

  test('an incomplete date table can use the original infobox count', () {
    const table = '''
      <h2>出版書籍</h2><table>
        <tr><th rowspan="2">卷號</th><th>日本 甲出版社</th></tr>
        <tr><th>發售日期</th></tr>
        <tr><td>1</td><td>2024年1月1日</td></tr>
        <tr><td>3</td><td>2024年1月3日</td></tr>
      </table>''';
    final infobox = _countBox('日本：已出版3卷');
    final incomplete = WikipediaPublicationParser.parse(
      '$infobox$table',
      today: today,
    );
    expect(incomplete.ranges.last.reportedCount!.count, 3);
    expect(incomplete.ranges.first.japaneseVolumeCount, isNull);
    final complete = WikipediaPublicationParser.parse(
      '$infobox${table.replaceFirst('<td>3</td>', '<td>2</td>')}',
      today: today,
    );
    expect(complete.ranges.single.japaneseVolumeCount, 2);
    expect(complete.ranges.single.reportedCount, isNull);
  });

  test('rejects unspecified, conflicting, scheduled and adaptation counts', () {
    for (final html in [
      _countBox('20卷'),
      _countBox('全15卷（完全版）', publisher: '日本：甲出版社'),
      _countBox('日本：20卷<br>日本：21卷'),
      _countBox('19卷<br>20卷', publisher: '日本：甲出版社'),
      _countBox('日本：20卷（預定）'),
      _countBox('日本：20卷（2026年12月）'),
      _countBox('日本：20卷（2026年10月32日）'),
      _countBox('日本：累計發行1000萬冊'),
      _countBox('日本：20卷', before: '電視動畫'),
      _countBox('日本：20卷', medium: '漫畫：外傳'),
      '<h2>外傳</h2>${_countBox('日本：20卷')}',
    ]) {
      final parsed = WikipediaPublicationParser.parse(html, today: today);
      expect(parsed.ranges, isEmpty, reason: html);
    }
  });
}

String _countBox(
  String count, {
  String? publisher,
  String? before,
  String medium = '漫畫',
}) =>
    '''<table class="infobox">
      ${before == null ? '' : '<tr><th colspan="2">$before</th></tr>'}
      <tr><th colspan="2">$medium</th></tr>
      ${publisher == null ? '' : '<tr><th>出版社</th><td>$publisher</td></tr>'}
      <tr><th>冊數</th><td>$count</td></tr>
      <tr><th colspan="2">電視動畫</th></tr><tr><th>話數</th><td>全12話</td></tr>
    </table>''';
