import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:test/test.dart';

const parser = OpdsParser();
final base = Uri.parse('https://catalog.test/library/opds/root');

String feed(String content, {String attributes = ''}) =>
    '<a:feed xmlns:a="$atomNamespace" xmlns:p="$pseNamespace" '
    'xmlns:o="$opdsNamespace" $attributes><a:title>书库</a:title>$content</a:feed>';

String entry(
  String content, {
  String id = 'urn:book:1',
  String attributes = '',
}) =>
    '<a:entry $attributes><a:id>$id</a:id><a:title>漫画</a:title>$content</a:entry>';

void main() {
  test(
    'HTML summaries preserve paragraphs, explicit breaks and inline words',
    () {
      final result = parser.parse('''
      <entry xmlns="$atomNamespace"><id>urn:book:html</id><title>简介</title>
      <summary type="html">&lt;p&gt;第一段&lt;strong&gt;加粗&lt;/strong&gt;结尾&lt;/p&gt;&lt;p&gt;第二段&lt;br&gt;第三行&lt;script&gt;tracking()&lt;/script&gt;&lt;/p&gt;</summary>
      </entry>
    ''', baseUri: base);
      expect(result.entries.single.summary, '第一段加粗结尾\n\n第二段\n第三行');
    },
  );

  test(
    'acquisition refresh normalizes MIME without merging Atom link roles',
    () {
      final original = CatalogEntry(
        id: 'urn:book:mime',
        title: '漫画',
        sourceUri: base,
        links: [
          CatalogLink(
            uri: base.resolve('file?token=old'),
            rel: 'http://opds-spec.org/acquisition',
            mediaType: 'application/zip',
          ),
          CatalogLink(
            uri: base.resolve('navigation'),
            rel: 'alternate',
            mediaType: 'application/atom+xml;type=feed',
          ),
        ],
      );
      final replacement = CatalogLink(
        uri: base.resolve('file?token=new'),
        rel: 'http://opds-spec.org/acquisition',
        mediaType: 'Application/ZIP; charset=binary',
      );
      final merged = original.mergeDetails(
        CatalogEntry(
          id: original.id,
          title: original.title,
          sourceUri: base,
          links: [
            replacement,
            CatalogLink(
              uri: base.resolve('detail'),
              rel: 'alternate',
              mediaType: 'application/atom+xml;type=entry',
            ),
          ],
        ),
      );
      expect(merged.acquisitions.map((link) => link.uri), [replacement.uri]);
      expect(
        merged.links.where((link) => link.rel == 'alternate'),
        hasLength(2),
      );
      final genuineAlternatives = original.mergeDetails(
        CatalogEntry(
          id: original.id,
          title: original.title,
          sourceUri: base,
          links: [
            replacement,
            CatalogLink(
              uri: base.resolve('other-edition'),
              rel: replacement.rel,
              mediaType: 'application/zip',
            ),
          ],
        ),
      );
      expect(genuineAlternatives.acquisitions, hasLength(2));
      expect(
        genuineAlternatives.acquisitions.map((link) => link.uri),
        isNot(contains(original.acquisitions.single.uri)),
      );
    },
  );

  test('namespace URI, inherited xml:base and limited legacy cover links', () {
    final result = parser.parse(
      feed(
        entry('''
        <a:author><a:name>作者</a:name></a:author>
        <a:link rel="http://opds-spec.org/cover/thumbnail" href="cover.png"/>
        <a:link rel="alternate" href="detail" type="application/atom+xml;type=entry;profile=opds-catalog"/>
      ''', attributes: 'xml:base="books/"'),
        attributes: 'xml:base="../"',
      ),
      baseUri: base,
    );
    final book = result.entries.single;
    expect(book.authors, ['作者']);
    expect(
      book.thumbnailUri.toString(),
      'https://catalog.test/library/books/cover.png',
    );
    expect(
      book.detailUri.toString(),
      'https://catalog.test/library/books/detail',
    );
    expect(book.navigationUri, isNull);
  });

  test('standalone entry and fields are independent of namespace prefix', () {
    final result = parser.parse('''
      <entry xmlns="$atomNamespace"><id>urn:book:1</id><title>独立条目</title>
      <summary type="html">&lt;p&gt;说明&lt;script&gt;tracking()&lt;/script&gt;&lt;/p&gt;</summary>
      <published>2020</published><updated>2026-01-02T00:00:00Z</updated></entry>
    ''', baseUri: base);
    expect(result.isEntry, isTrue);
    expect(result.entries.single.summary, '说明');
    expect(result.entries.single.published, '2020');
    expect(result.entries.single.updated, '2026-01-02T00:00:00Z');
  });

  test('PSE indexes are zero based while server progress is one based', () {
    final book = parser
        .parse(
          feed(
            entry('''
      <a:link rel="$pseStreamRelation" type="image/jpeg"
        href="pages/{pageNumber}?width={maxWidth}" p:count="3"
        p:lastRead="3" p:lastReadDate="2026-01-01T10:00:00Z"/>
    '''),
          ),
          baseUri: base,
        )
        .entries
        .single;
    expect(book.pse!.lastReadIndex, 2);
    expect(
      book.pse!.pageUri(0).toString(),
      'https://catalog.test/library/opds/pages/0?width=2048',
    );
    expect(
      book.pse!.pageUri(2, maxWidth: 1024).queryParameters['width'],
      '1024',
    );
    expect(() => book.pse!.pageUri(3), throwsRangeError);
    expect(() => book.pse!.pageUri(-1), throwsRangeError);
    expect(book.pse!.lastReadDate, DateTime.utc(2026, 1, 1, 10));
  });

  test(
    'invalid PSE observation is omitted without clamping local position',
    () {
      final book = parser
          .parse(
            feed(
              entry('''
      <a:link rel="$pseStreamRelation" type="image/png" href="page={pageNumber}"
        p:count="3" p:lastRead="100"/>
    '''),
            ),
            baseUri: base,
          )
          .entries
          .single;
      expect(book.pse!.lastRead, isNull);
    },
  );

  test('PSE count and supported image type are checked', () {
    expect(
      () => parser.parse(
        feed(
          entry('''
      <a:link rel="$pseStreamRelation" type="image/png" href="{pageNumber}" p:count="50001"/>
    '''),
        ),
        baseUri: base,
      ),
      throwsA(isA<CatalogException>()),
    );
    final unsupported = parser.parse(
      feed(
        entry('''
      <a:link rel="$pseStreamRelation" type="text/html" href="{pageNumber}" p:count="3"/>
    '''),
      ),
      baseUri: base,
    );
    expect(unsupported.entries.single.pse, isNull);
  });

  test(
    'acquisition never equates purchases, samples or indirection to files',
    () {
      final result = parser
          .parse(
            feed(
              entry('''
      <a:link rel="http://opds-spec.org/acquisition" href="book.cbz" type="application/vnd.comicbook+zip"/>
      <a:link rel="http://opds-spec.org/acquisition/buy" href="buy" type="text/html"/>
      <a:link rel="http://opds-spec.org/acquisition/sample" href="sample.cbz" type="application/zip"/>
      <a:link rel="http://opds-spec.org/acquisition" href="indirect" type="text/html">
        <o:indirectAcquisition type="application/zip"/>
      </a:link>
    '''),
            ),
            baseUri: base,
          )
          .entries
          .single;
      expect(result.acquisitions, hasLength(1));
      expect(result.links.map((link) => link.acquisitionKind), [
        CatalogAcquisitionKind.direct,
        CatalogAcquisitionKind.purchase,
        CatalogAcquisitionKind.sample,
        CatalogAcquisitionKind.indirect,
      ]);
    },
  );

  test('duplicates use atom IDs; absent IDs never cause guessed merges', () {
    final duplicates = parser.parse(feed(entry('') + entry('')), baseUri: base);
    expect(duplicates.entries, hasLength(1));
    final unidentified = parser.parse(
      feed(entry('', id: '') + entry('', id: '')),
      baseUri: base,
    );
    expect(unidentified.entries, hasLength(2));
    expect(unidentified.entries.first.identityIsStable, isFalse);
    expect(unidentified.entries.first.id, isNot(unidentified.entries.last.id));
  });

  test(
    'safe JSON round trip and partial details retain previous observations',
    () {
      final original = CatalogEntry(
        id: 'stable',
        title: '自有标题',
        sourceUri: base,
        authors: ['作者'],
        summary: '完整说明',
        links: [
          CatalogLink(
            uri: base.resolve('book.cbz'),
            rel: 'http://opds-spec.org/acquisition',
          ),
        ],
      );
      final merged = original.mergeDetails(
        CatalogEntry(
          id: 'stable',
          title: '',
          sourceUri: base,
          links: [
            CatalogLink(
              uri: base.resolve('cover.png'),
              rel: 'http://opds-spec.org/image',
            ),
          ],
        ),
      );
      expect(merged.title, '自有标题');
      expect(merged.summary, '完整说明');
      expect(merged.authors, ['作者']);
      expect(merged.acquisitions, hasLength(1));
      expect(CatalogEntry.fromJson(merged.toJson()).toJson(), merged.toJson());
      expect(
        () => original.mergeDetails(
          CatalogEntry(id: 'different', title: '', sourceUri: base),
        ),
        throwsA(isA<CatalogException>()),
      );
      final connection = CatalogConnection(
        id: 'source',
        name: 'display',
        uri: base,
        accountScope: 'opaque',
      );
      expect(
        CatalogConnection.fromJson(connection.toJson()).toJson(),
        connection.toJson(),
      );
      expect(connection.toJson().keys, isNot(contains('password')));
    },
  );

  test(
    'OpenSearch follows the declared endpoint and encodes a whole query',
    () {
      final template = parser.parseSearchTemplate('''
      <x:OpenSearchDescription xmlns:x="$openSearchNamespace" xml:base="../">
        <x:Url type="application/atom+xml;profile=opds-catalog"
          template="lookup?q={searchTerms}&amp;start={startIndex}&amp;extra={vendor?}"/>
      </x:OpenSearchDescription>
    ''', baseUri: base);
      final uri = parser.searchUri(template, '海贼 王&amp;chapter=?');
      expect(uri.path, '/library/lookup');
      expect(uri.queryParameters['q'], '海贼 王&amp;chapter=?');
      expect(uri.queryParameters['start'], '1');
      expect(uri.queryParameters['extra'], '');
      expect(
        () => parser.searchUri(
          'https://catalog.test?q={searchTerms}&x={vendor}',
          'a',
        ),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test(
    'DTD, malformed XML, wrong namespace, depth and response limits fail closed',
    () {
      for (final xml in [
        '<!DOCTYPE feed [<!ENTITY x SYSTEM "file:///secret">]><feed xmlns="$atomNamespace">&x;</feed>',
        '<feed xmlns="urn:wrong"/>',
        '<feed xmlns="$atomNamespace"><entry></feed>',
        '${List.filled(60, '<x>').join()}${List.filled(60, '</x>').join()}',
      ]) {
        expect(
          () => parser.parse(xml, baseUri: base),
          throwsA(isA<CatalogException>()),
        );
      }
      expect(
        () => const OpdsParser(
          maxBytes: 50,
        ).parse(feed('x' * 100), baseUri: base),
        throwsA(isA<CatalogException>()),
      );
      expect(
        () => const OpdsParser(
          maxEvents: 3,
        ).parse(feed(entry('')), baseUri: base),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test('escaped HTML has its own depth budget', () {
    final escaped =
        '${List.filled(60, '&lt;div&gt;').join()}text${List.filled(60, '&lt;/div&gt;').join()}';
    expect(
      () => parser.parse(
        feed(entry('<a:summary type="html">$escaped</a:summary>')),
        baseUri: base,
      ),
      throwsA(isA<CatalogException>()),
    );
  });

  test('pagination stops repeats and pages without new entries', () {
    final accumulator = CatalogPageAccumulator();
    final one = CatalogEntry(id: 'one', title: 'one', sourceUri: base);
    accumulator.add(
      CatalogFeed(
        uri: base,
        title: '',
        entries: [one],
        nextUri: base.resolve('next'),
      ),
    );
    expect(accumulator.nextUri, base.resolve('next'));
    accumulator.add(
      CatalogFeed(
        uri: base.resolve('next'),
        title: '',
        entries: [one],
        nextUri: base.resolve('third'),
      ),
    );
    expect(accumulator.nextUri, isNull);
    expect(accumulator.entries, hasLength(1));
    expect(
      () => accumulator.add(CatalogFeed(uri: base, title: '', entries: [])),
      throwsA(isA<CatalogException>()),
    );
  });
}
