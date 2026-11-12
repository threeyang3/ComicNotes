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

  test(
    'searched ISBN outranks title-only matches and still checks identity',
    () {
      const exact = OnlineMetadataCandidate(
        source: ndl,
        id: 'exact',
        title: 'からかい上手の高木さん',
        isbn: '978-4-09-127389-5',
        volume: '4',
        publicationDate: '2016-10',
      );
      const matchingName = OnlineMetadataCandidate(
        source: ndl,
        id: 'title',
        title: '擅长捉弄人的高木同学',
        volume: '4',
        language: 'ja',
      );
      const hints = OnlineMetadataHints(
        title: '擅长捉弄人的高木同学',
        volume: '4',
        searchedIsbn: '4091273890',
      );
      final ranked = rankOnlineMetadata(
        [matchingName, exact],
        hints,
        scope: jp,
      );
      expect(ranked.first.candidate, same(exact));
      expect(ranked.first.exactIsbn, isTrue);
      expect(ranked.first.score, 1);
      expect(ranked.first.evidence, contains('ISBN 校验一致'));
      expect(
        rankOnlineMetadata(
          [exact, matchingName],
          const OnlineMetadataHints(
            title: '擅长捉弄人的高木同学',
            volume: '5',
            searchedIsbn: '9784091273895',
          ),
          scope: jp,
        ).first.blocked,
        isTrue,
      );
      final wrongLocal = rankOnlineMetadata(
        [exact],
        const OnlineMetadataHints(
          title: '作品',
          isbn: '9780306406157',
          searchedIsbn: '9784091273895',
        ),
        scope: jp,
      ).single;
      expect(wrongLocal.blocked, isTrue);
      expect(wrongLocal.warnings, contains('ISBN 与本卷不一致'));
    },
  );

  test(
    'publisher supplements title and dates only for the exact paper ISBN',
    () {
      const page = """
    <div id="title_box"><h1>からかい上手の高木さん ４</h1></div>
    <div class="volume_detail_table">
      <div class="detail_paper"><table>
        <tr><th>発売日</th><td>2016/10/12</td></tr>
        <tr><th>ISBN</th><td>9784091273895</td></tr>
      </table></div>
      <div class="detail_digital"><table>
        <tr><th>配信日</th><td>2016/11/11</td></tr>
      </table></div>
    </div>
    <table><tr><th>発売日</th><td>2020/12/31</td></tr></table>
    """;
      expect(parseShogakukanVolume(page, isbn: '9780306406157'), isNull);
      final book = parseShogakukanVolume(page, isbn: '9784091273895')!;
      expect(book.title, 'からかい上手の高木さん ４');
      expect(
        parseShogakukanVolume(
          page.replaceFirst('2016/11/11', '2016/11'),
          isbn: book.isbn,
        )!.ebookReleaseDate,
        isEmpty,
      );

      const candidate = OnlineMetadataCandidate(
        source: ndl,
        id: 'ndl',
        title: 'からかい上手の高木さん',
        volume: '4',
        isbn: '9784091273895',
        publisher: '小学館',
        publicationDate: '2016-10',
        url: 'https://ndlsearch.ndl.go.jp/books/test',
      );
      final match = rankOnlineMetadata(
        [candidate],
        const OnlineMetadataHints(title: '作品'),
        scope: jp,
      ).single.withPublisherVolume(book);
      expect(
        match.proposals(jp),
        containsPair(EditorialField.japaneseReleaseDate, '2016-10-12'),
      );
      expect(
        match.proposals(jp),
        containsPair(EditorialField.japaneseEbookReleaseDate, '2016-11-11'),
      );
      expect(
        match.proposals(current),
        isNot(contains(EditorialField.releaseDate)),
      );
      final history = EditorialHistory(EditorialContent());
      stageOnlineFields(history, match, jp, {
        EditorialField.title,
        EditorialField.japaneseReleaseDate,
        EditorialField.japaneseEbookReleaseDate,
        EditorialField.japaneseIsbn,
      });
      expect(
        history.current.metadata[EditorialField.japaneseEbookReleaseDate],
        '2016-11-11',
      );
      expect(
        history.current.provenance[EditorialField.title],
        contains('shogakukan-comic.jp'),
      );
      expect(
        history.current.provenance[EditorialField.japaneseIsbn],
        contains('ndlsearch.ndl.go.jp'),
      );
    },
  );

  test('Taiwan volume can adopt only separate Japanese edition references', () {
    const candidate = OnlineMetadataCandidate(
      source: ndl,
      id: 'japanese-record',
      title: '名探偵コナン',
      author: '青山剛昌',
      volume: '1',
      isbn: '9784091233714',
      publisher: '小学館',
      url: 'https://ndlsearch.ndl.go.jp/books/test',
    );
    const hints = OnlineMetadataHints(
      title: '名偵探柯南',
      volume: '1',
      edition: '台版',
      searchedIsbn: '9784091233714',
    );
    final currentMatch = rankOnlineMetadata(
      [candidate],
      hints,
      scope: current,
    ).single;
    expect(currentMatch.blocked, isTrue);
    final reference = rankOnlineMetadata([candidate], hints, scope: jp).single
        .withPublisherVolume(
          const PublisherVolumeMetadata(
            isbn: '9784091233714',
            title: '名探偵コナン １',
            url: 'https://shogakukan-comic.jp/book?isbn=9784091233714',
            paperReleaseDate: '1994-06-18',
            ebookReleaseDate: '2013-01-01',
          ),
        );
    const expected = {
      EditorialField.japanesePublisher: '小学館',
      EditorialField.japaneseIsbn: '9784091233714',
      EditorialField.japaneseReleaseDate: '1994-06-18',
      EditorialField.japaneseEbookReleaseDate: '2013-01-01',
    };
    expect(reference.proposals(jp), expected);
    final history = EditorialHistory(
      EditorialContent(
        metadata: {
          EditorialField.title: '名偵探柯南 第 1 卷',
          EditorialField.publisher: '青文出版社',
        },
      ),
    );
    expect(
      () => stageOnlineFields(history, reference, jp, {EditorialField.title}),
      throwsStateError,
    );
    stageOnlineFields(history, reference, jp, expected.keys.toSet());
    expect(history.current.metadata, {
      EditorialField.title: '名偵探柯南 第 1 卷',
      EditorialField.publisher: '青文出版社',
      ...expected,
    });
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
