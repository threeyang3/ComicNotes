import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _a = '00000000-0000-4000-8000-000000000001';
const _b = '00000000-0000-4000-8000-000000000002';
String _cover(String value) => value;

List<Object?> _field(String id, String name, Object? value) => [
  ['publications', id, name],
  [
    [
      {_a: 1},
      value,
      false,
    ],
  ],
];

void main() {
  test('array batches keep nested values, escapes and Unicode intact', () {
    final values = <Object?>[
      null,
      3.14,
      false,
      'x' * 65536 + r'\"],["',
      {'text': '逗号,、引号"、换行\n、两个反斜杠\\\\、📖'},
      for (var i = 0; i < 2500; i++)
        [
          i,
          {
            'id': 'illustration-$i',
            'data': [null, '],["', {}, true],
          },
        ],
      'y' * 150000,
      [1, 2, 3],
    ];
    final text = ' \n\r\t[ ${jsonEncode(values).substring(1)} \n ';
    expect(decodeLibraryJsonArray(text), values);
    expect(decodeLibraryJsonArray('[${' ' * 70000}]'), isEmpty);
    expect(decodeLibraryJsonArray('[]'), isEmpty);
    final prefix = '["${'x' * 65534}",';
    expect(decodeLibraryJsonArray(prefix + r'"\u005d,\u0022"]'), [
      'x' * 65534,
      '],"',
    ]);
  });

  test('a bad final item stays invalid at and after the batch boundary', () {
    final prefix = '["${'x' * 65534}",';
    final sequence = decodeLibraryJsonArray('${prefix}oops]');
    expect(sequence.first, 'x' * 65534);
    for (final invalid in [
      '{}',
      '[,]',
      '${prefix}]',
      '${prefix}   ]',
      '${prefix},0]',
      '${prefix}{"a":]}]',
      '${prefix}1 2]',
      '${prefix}1] []',
      '${prefix}"open]',
      prefix + r'"bad\x"]',
      '[${' ' * 65536},1]',
      '${' ' * 65536}null',
    ]) {
      expect(
        () => decodeLibraryJsonArray(invalid).toList(),
        throwsFormatException,
      );
    }
  });

  test('validation spans batches and never accepts a duplicate field', () {
    final entries = [
      _field('p', 'title', 'x' * 65536),
      _field('q', 'title', 'same batch'),
    ];
    for (final invalid in [
      _field('p', 'title', 'duplicate'),
      _field('p', 'number', 'wrong type'),
      _field('p', 'secret', null),
      [
        ['publications', 'p', 'title'],
        [],
      ],
    ]) {
      expect(
        () => OrganizationSnapshot.fromJsonText(
          jsonEncode([...entries, invalid]),
        ),
        throwsFormatException,
      );
    }
    expect(
      () =>
          OrganizationSnapshot.fromJsonText(jsonEncode(entries), remarks: true),
      throwsFormatException,
    );
    expect(
      () => OrganizationSnapshot.fromJsonText('null'),
      throwsFormatException,
    );
  });

  test(
    'wire ordering, detached links, filtering and conflicting heads survive batching',
    () {
      final ids = [
        'A',
        'A-',
        'A!',
        'A0',
        'A.',
        'A 1',
        'A"',
        'A\\',
        'A\n',
        'A_',
        'αβ',
        '作品 📖',
      ];
      final entries = <List<Object?>>[
        for (final id in ids.reversed) ...[
          _field(id, 'title', id * 2500),
          _field(id, 'series_id', 's'),
          _field(id, 'number', null),
        ],
        [
          ['series', 's', 'title'],
          [
            [
              {_b: 1},
              'Other',
              false,
            ],
            [
              {_a: 1},
              'Mine',
              false,
            ],
          ],
        ],
        [
          ['document_publications', 'd', 'links'],
          [
            [
              {_a: 1},
              [
                ['p', 5],
              ],
              false,
            ],
          ],
        ],
        [
          ['shelf_series', 'z', 's', 'exists'],
          [
            [
              {_b: 1, _a: 2},
              true,
              false,
            ],
          ],
        ],
      ];
      final json = jsonEncode(entries);
      final direct = OrganizationSnapshot.fromJson(entries);
      final snapshot = OrganizationSnapshot.fromJsonText(json);
      final expected = jsonEncode(direct.toJson());
      expect(snapshot.encodeJson(), expected);
      final exported = snapshot.toJson() as List;
      final order = [for (final row in exported) jsonEncode(row[0])];
      expect(order, order.toList()..sort());
      for (final row in exported) {
        if (row[0].first == 'document_publications') row[1][0][1][0][1] = 90;
        row[0][1] = 'rewritten';
        row[1][0][0].clear();
      }
      (entries[0][0] as List)[1] = 'unsafe';
      expect(direct.encodeJson(), expected);
      expect(snapshot.encodeJson(), expected);
      final safe = snapshot.filtered(
        allow: (path) => path.first != 'publications',
        allowRelatedUrl: (_) => true,
      );
      expect(safe.encodeJson(), jsonEncode(safe.toJson()));
      expect(safe.publicationSeries, isEmpty);
      expect(safe.encodeJson(), isNot(contains('作品')));
    },
  );

  test(
    'large persisted journal can be reopened and failed validation rolls back',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      db.execute("""
      INSERT INTO series(id,title,created_at,updated_at)
      VALUES ('s','Series','2026-01-02T00:00:00Z','2026-01-02T00:00:00Z');
      WITH RECURSIVE n(i) AS (VALUES(0) UNION ALL SELECT i+1 FROM n WHERE i<999)
      INSERT INTO publications(id,title,series_id,type,sort_order)
      SELECT 'p'||i, '第 '||i||' 卷', 's', 'volume', i FROM n;
    """);
      final org = SqliteLibraryOrganization(db);
      final initial = org.capture(_a, encodeCover: _cover);
      final expected = initial.encodeJson();
      expect(expected.length, greaterThan(65536));
      expect(org.capture(_a, encodeCover: _cover).encodeJson(), expected);
      db.execute("UPDATE publications SET title='edited' WHERE id='p11'");
      final merged = org.capture(_b, encodeCover: _cover);
      expect(merged.encodeJson(), jsonEncode(merged.toJson()));
      expect(merged.encodeJson(), isNot(expected));
      final broken = merged.encodeJson().replaceFirst(RegExp(r'\]$'), ',]');
      db.execute('UPDATE library_organization_sync SET revisions=?', [broken]);
      expect(() => org.capture(_a, encodeCover: _cover), throwsFormatException);
      expect(db.autocommit, isTrue);
      expect(
        db
            .select('SELECT revisions FROM library_organization_sync')
            .single['revisions'],
        broken,
      );
      expect(
        db
            .select("SELECT title FROM publications WHERE id='p11'")
            .single['title'],
        'edited',
      );
    },
  );
}
