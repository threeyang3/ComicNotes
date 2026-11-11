import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ndl = OnlineMetadataSource.ndl;
  const jp = OnlineEditionScope.japanese;
  const current = OnlineEditionScope.current;

  test('ISBN-10 and ISBN-13 normalize to one checksum-verified identity', () {
    expect(normalizeOnlineIsbn('ISBN-10: 0306406152'), '9780306406157');
    expect(normalizeOnlineIsbn('978-0-306-40615-7'), '9780306406157');
    expect(normalizeOnlineIsbn('9780306406158'), isNull);
    expect(normalizeOnlineIsbn('not an ISBN'), isNull);
  });

  test('NDL parses volume, ISBN, edition and full-precision Japanese date', () {
    const xml = '''
    <rss xmlns:dc="http://purl.org/dc/elements/1.1/"
         xmlns:dcterms="http://purl.org/dc/terms/"
         xmlns:dcndl="http://ndl.go.jp/dcndl/terms/"
         xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <channel>
        <item>
          <title>テスト漫画 第1巻</title>
          <link>https://ndlsearch.ndl.go.jp/books/test-1</link>
          <dcndl:volume>1巻</dcndl:volume>
          <dc:creator>テスト作者</dc:creator>
          <dc:publisher>日本出版社</dc:publisher>
          <dc:language>jpn</dc:language>
          <dc:identifier xsi:type="dcndl:ISBN">9780306406157</dc:identifier>
          <dcterms:issued>2024.09.03</dcterms:issued>
          <dcndl:edition>新装版</dcndl:edition>
        </item>
      </channel>
    </rss>
    ''';
    final results = parseNdlCandidates(xml);
    expect(results, hasLength(1));
    final candidate = results.single;
    expect(candidate.volume, '1');
    expect(candidate.isbn, '9780306406157');
    expect(candidate.language, 'ja');
    expect(candidate.publicationDate, '2024-09-03');
    expect(candidate.catalogEdition, '新装版');
    final match = rankOnlineMetadata(
      results,
      const OnlineMetadataHints(
        title: 'テスト漫画',
        isbn: '0306406152',
        volume: '1',
      ),
      scope: jp,
    ).single;
    expect(match.blocked, isFalse);
    expect(match.evidence, contains('ISBN 校验一致'));
    expect(
      candidate.proposals(jp)[EditorialField.japaneseReleaseDate],
      '2024-09-03',
    );
    expect(candidate.proposals(jp)[EditorialField.japanesePublisher], '日本出版社');
    expect(
      candidate.proposals(jp)[EditorialField.japaneseIsbn],
      '9780306406157',
    );
    expect(
      candidate.proposals(jp),
      isNot(contains(EditorialField.releaseDate)),
    );
    expect(candidate.proposals(jp), isNot(contains(EditorialField.edition)));
    expect(candidate.proposals(current)[EditorialField.publisher], '日本出版社');
    expect(
      candidate.proposals(current),
      isNot(contains(EditorialField.japanesePublisher)),
    );
  });

  test('partial date never gets a made-up day', () {
    const xml = '''
    <rss xmlns:dcterms="http://purl.org/dc/terms/">
    <channel><item><title>作品 1</title>
    <dcterms:issued>2024-09</dcterms:issued>
    </item></channel></rss>''';
    final candidate = parseNdlCandidates(xml).single;
    expect(candidate.publicationDate, '2024-09');
    expect(
      candidate.proposals(jp),
      isNot(contains(EditorialField.japaneseReleaseDate)),
    );
    expect(isCompleteOnlineDate('2024-02-30'), isFalse);
  });

  test('contradictory ISBN, volume and language block edition adoption', () {
    const candidate = OnlineMetadataCandidate(
      source: ndl,
      id: 'record-2',
      title: 'テスト漫画 第2巻',
      volume: '2',
      isbn: '9780306406157',
      language: 'ja',
      publisher: '日本出版社',
    );
    final match = rankOnlineMetadata(
      [candidate],
      const OnlineMetadataHints(
        title: 'テスト漫画',
        volume: '1',
        isbn: '9780131103627', // Valid, but a different physical book.
      ),
      scope: jp,
    ).single;
    expect(match.blocked, isTrue);
    expect(match.warnings, contains('卷号不一致'));
    final history = EditorialHistory(EditorialContent());
    expect(
      () => stageOnlineFields(history, match, jp, {
        EditorialField.japanesePublisher,
      }),
      throwsStateError,
    );
    expect(history.canUndo, isFalse);
  });

  test('current Taiwanese edition cannot adopt Japanese NDL volume record', () {
    const candidate = OnlineMetadataCandidate(
      source: ndl,
      id: 'record-ja',
      title: 'テスト漫画 1',
      volume: '1',
      publisher: '日本出版社',
      language: 'jpn',
    );
    final result = rankOnlineMetadata(
      [candidate],
      const OnlineMetadataHints(
        title: 'テスト漫画',
        volume: '1',
        language: 'zh-Hant',
        edition: '台版',
      ),
      scope: current,
    ).single;
    expect(result.blocked, isTrue);
    expect(result.warnings, contains('出版语言不一致'));
  });

  test(
    'an adopted proposal is one undo step and leaves explicit clears alone',
    () {
      const candidate = OnlineMetadataCandidate(
        source: ndl,
        id: 'record-1',
        title: 'テスト漫画 1',
        volume: '1',
        isbn: '9780306406157',
        language: 'ja',
        publisher: '日本出版社',
        publicationDate: '2024-09-03',
      );
      final match = rankOnlineMetadata(
        [candidate],
        const OnlineMetadataHints(title: 'テスト漫画', volume: '1'),
        scope: jp,
      ).single;
      final history = EditorialHistory(
        EditorialContent(
          metadata: {
            EditorialField.writer: '手工作者',
            EditorialField.japanesePublisher: null, // Explicit clear.
          },
        ),
      );
      stageOnlineFields(history, match, jp, {
        EditorialField.japaneseReleaseDate,
        EditorialField.japaneseIsbn,
      });
      expect(history.current.metadata[EditorialField.writer], '手工作者');
      expect(
        history.current.metadata.containsKey(EditorialField.japanesePublisher),
        isTrue,
      );
      expect(
        history.current.metadata[EditorialField.japanesePublisher],
        isNull,
      );
      expect(
        history.current.metadata[EditorialField.japaneseReleaseDate],
        '2024-09-03',
      );
      expect(
        history.current.provenance[EditorialField.japaneseIsbn],
        contains('online:ndl'),
      );
      history.undo();
      expect(
        history.current.metadata,
        isNot(contains(EditorialField.japaneseIsbn)),
      );
      expect(history.current.metadata[EditorialField.writer], '手工作者');
    },
  );

  test('series sources cannot write volume publisher/date/ISBN', () {
    final anilist = parseAniListCandidates({
      'data': {
        'Page': {
          'media': [
            {
              'id': 42,
              'siteUrl': 'https://anilist.co/manga/42',
              'title': {'native': '日本作品', 'romaji': 'Nihon'},
              'synonyms': ['中文别名'],
              'description': '测试简介',
              'countryOfOrigin': 'JP',
            },
          ],
        },
      },
    }).single;
    expect(anilist.isVolume, isFalse);
    final fields = anilist.proposals(jp);
    expect(fields[EditorialField.originalTitle], '日本作品');
    expect(fields[EditorialField.seriesSummary], '测试简介');
    expect(fields[EditorialField.originalLanguage], 'ja');
    expect(fields, isNot(contains(EditorialField.isbn)));
    expect(fields, isNot(contains(EditorialField.japaneseReleaseDate)));

    final baka = parseMangaBakaCandidates({
      'data': [
        {
          'id': 7,
          'type': 'manga',
          'original_language': 'ja',
          'titles': [
            {'title': '日本作品', 'language': 'ja', 'is_primary': true},
            {'title': '中文名', 'language': 'zh', 'is_primary': true},
          ],
          'authors': ['作者甲'],
        },
      ],
    }).single;
    expect(baka.author, '作者甲');
    expect(baka.aliases, contains('中文名'));

    final dex = parseMangaDexCandidates({
      'data': [
        {
          'id': 'uuid',
          'attributes': {
            'title': {'en': 'English Title', 'ja': '日本作品'},
            'originalLanguage': 'ja',
            'description': {'en': 'Overview'},
          },
          'relationships': [
            {
              'type': 'author',
              'attributes': {'name': 'Writer'},
            },
          ],
        },
      ],
    }).single;
    expect(dex.author, 'Writer');
    expect(dex.proposals(jp), isNot(contains(EditorialField.japaneseIsbn)));
  });
}
