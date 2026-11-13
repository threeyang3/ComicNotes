import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes/features/editorial/taiwan_isbn_catalog.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';

const _details = '''
<table class="table-bookinforight">
  <tr><td aria-label="書名">書名</td><td>名偵探柯南</td></tr>
  <tr><td aria-label="出版機構">出版機構</td><td>青文</td></tr>
  <tr><td aria-label="出版版次">出版版次</td><td>初版</td></tr>
</table>
<table class="table-bookinfo">
  <tr>
    <td data-th="ISBN(裝訂方式)">9789575392581 (第1冊：平裝)</td>
    <td data-th="出版年月">83/10</td>
  </tr>
  <tr>
    <td data-th="ISBN(裝訂方式)">9789575393144 (第２冊：平裝)</td>
    <td data-th="出版年月">85/02</td>
  </tr>
</table>
''';

void main() {
  test(
    'title lookup verifies the requested volume in the oldest results',
    () async {
      var orderedOldest = false;
      var detailRequests = 0;
      final records = await searchTaiwanIsbn('名偵探柯南', (uri, {form}) async {
        if (uri == taiwanIsbnHome) {
          return '<form id="F1"><input name="csrftoken" value="fixture"></form>';
        }
        if (form != null) {
          final fields = Uri.splitQueryString(form);
          expect(fields['FO_SearchValue0'], '名偵探柯南');
          if (uri.path.endsWith('/main_DisplayResults.php')) {
            expect(fields['FB_clicked'], 'FB_資料排序');
            expect(fields['FO_資料排序'], 'PubMonth_Pre ASC');
            orderedOldest = true;
          }
          return '''
          <div id="ResultBox"><table class="table-searchbooks">
            <tr><td data-th="書名"><a href="main_DisplayRecord.php?Pact=init&amp;Pstart=1">名偵探柯南電影版</a></td></tr>
            <tr><td data-th="書名"><a href="main_DisplayRecord.php?Pact=init&amp;Pstart=2">名偵探柯南</a></td></tr>
          </table></div>
          ''';
        }
        expect(orderedOldest, isTrue);
        expect(uri.queryParameters['Pstart'], '2');
        detailRequests++;
        return _details;
      }, volume: 1);
      expect(detailRequests, 1);
      expect(records.first.isbn, '9789575392581');
      expect(records.first.volume, '1');
    },
  );

  test(
    'ISBN form binds each book to its own volume and ignores other links',
    () async {
      final seen = <Uri>[];
      final records = await searchTaiwanIsbn('957-539-258-2', (
        uri, {
        form,
      }) async {
        seen.add(uri);
        expect(isTaiwanIsbnSearchUri(uri), isTrue);
        if (uri == taiwanIsbnHome) {
          return '<form id="F1"><input name="csrftoken" value="fixture"></form>';
        }
        if (form != null) {
          expect(
            Uri.splitQueryString(form),
            containsPair('csrftoken', 'fixture'),
          );
          expect(
            Uri.splitQueryString(form),
            containsPair('FO_SearchValue0', '9789575392581'),
          );
          expect(
            Uri.splitQueryString(form),
            containsPair('FO_SearchField0', 'ISBN'),
          );
          return '''
        <div id="ResultBox"><table class="table-searchbooks">
          <tr><td data-th="書名"><a href="https://example.org/NEW_ISBNNet/main_DisplayRecord.php?Pact=init&amp;Pstart=1">Other site</a></td></tr>
          <tr><td data-th="書名"><a href="main_DisplayRecord.php?Pact=init&amp;Pstart=1">名偵探柯南</a></td></tr>
        </table></div>
        ''';
        }
        return _details;
      });
      expect(seen, hasLength(3));
      final candidate = records.single;
      expect(candidate.source, OnlineMetadataSource.taiwanIsbn);
      expect(candidate.volume, '1');
      expect(candidate.publicationDate, '1994-10');
      expect(candidate.catalogEdition, contains('平裝'));
      expect(candidate.url, taiwanIsbnHome.toString());
    },
  );

  test(
    'title search distinguishes zero results from a failed response',
    () async {
      Future<List<OnlineMetadataCandidate>> search(
        String result,
      ) => searchTaiwanIsbn('名偵探柯南', (uri, {form}) async {
        if (uri == taiwanIsbnHome) {
          return '<form id="F1"><input name="csrftoken" value="fixture"></form>';
        }
        expect(
          Uri.splitQueryString(form!),
          containsPair('FO_SearchField0', 'Title'),
        );
        return result;
      });

      expect(
        await search('''
          <p class="text-right-ISBN">輸入查詢內容</p>
          <p class="text-right-ISBN">顯示查詢結果 ( 找到 0 筆 )</p>
        '''),
        isEmpty,
      );
      await expectLater(
        search('<p>Service unavailable</p>'),
        throwsFormatException,
      );
    },
  );

  test('Taiwan results cannot write Japanese fields or invent a date', () {
    final candidate = parseTaiwanIsbnRecord(_details).first;
    const current = OnlineEditionScope.current;
    const japanese = OnlineEditionScope.japanese;
    expect(candidate.proposals(current), {
      EditorialField.publisher: '青文',
      EditorialField.isbn: '9789575392581',
    });
    expect(candidate.proposals(japanese), isEmpty);
    final precise = parseTaiwanIsbnRecord(
      _details.replaceFirst('83/10', '84/06/05'),
    ).first;
    expect(
      precise.proposals(current)[EditorialField.releaseDate],
      '1995-06-05',
    );
    expect(
      parseTaiwanIsbnRecord(
        _details.replaceFirst('83/10', '84/02/30'),
      ).first.publicationDate,
      isEmpty,
    );

    const hints = OnlineMetadataHints(
      title: '名偵探柯南',
      volume: '1',
      edition: '台版',
    );
    final matched = rankOnlineMetadata(
      [candidate],
      hints,
      scope: current,
    ).single;
    expect(matched.blocked, isFalse);
    expect(
      rankOnlineMetadata([candidate], hints, scope: japanese).single.blocked,
      isTrue,
    );
    expect(
      rankOnlineMetadata(
        [candidate],
        const OnlineMetadataHints(title: '名探偵コナン', volume: '1', edition: '日版'),
        scope: current,
      ).single.blocked,
      isTrue,
    );
    final history = EditorialHistory(
      EditorialContent(
        metadata: {
          EditorialField.japaneseIsbn: '9784091233714',
          EditorialField.japaneseReleaseDate: '1994-06-18',
          EditorialField.japaneseEbookReleaseDate: '2013-01-01',
        },
      ),
    );
    stageOnlineFields(history, matched, current, {
      EditorialField.publisher,
      EditorialField.isbn,
    });
    expect(
      history.current.metadata[EditorialField.japaneseIsbn],
      '9784091233714',
    );
    expect(history.current.metadata[EditorialField.isbn], '9789575392581');
    expect(
      history.current.metadata[EditorialField.japaneseReleaseDate],
      '1994-06-18',
    );
    expect(
      history.current.metadata[EditorialField.japaneseEbookReleaseDate],
      '2013-01-01',
    );
    expect(
      history.current.metadata.containsKey(EditorialField.releaseDate),
      isFalse,
    );
  });
}
