import 'dart:convert';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Database db;
  late _CountingDatabase tracked;
  late DiscoveryStore store;

  setUp(() {
    db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    tracked = _CountingDatabase(db);
    store = DiscoveryStore(tracked);
    tracked.reads.clear();
  });

  test(
    'snapshot binds IDs, omits missing data, and leaves SQLite unchanged',
    () {
      const escapedId = "comic'); DROP TABLE series_metadata; --";
      final expected = <String, dynamic>{
        'title': '本地漫画',
        'tags': ['冒险', '历史'],
        'releaseDate': '2007-07-26',
        'score': 8.2,
        'applied': {'publisher': '出版社'},
      };
      _insertMetadata(db, escapedId, jsonEncode(expected));
      _insertMetadata(db, 'unrequested-corrupt', '{invalid JSON');
      db.execute('PRAGMA query_only=ON');

      expect(store.metadataForSeries(const []), isEmpty);
      expect(tracked.reads, isEmpty);

      final snapshot = store.metadataForSeries([
        escapedId,
        'missing',
        escapedId,
      ]);
      expect(snapshot, {escapedId: expected});
      expect(tracked.reads, hasLength(1));
      expect(tracked.reads.single.parameters, [escapedId, 'missing']);
      expect(tracked.reads.single.sql, isNot(contains(escapedId)));
      expect(store.metadata(escapedId), expected);

      snapshot[escapedId]!['title'] = '仅修改快照';
      expect(store.metadata(escapedId), expected);
      expect(
        db
            .select('SELECT COUNT(*) AS count FROM series_metadata')
            .single['count'],
        2,
      );
    },
  );

  test(
    'large snapshots use bounded batches and read each distinct ID once',
    () {
      final ids = List.generate(1203, (index) => 'series-$index');
      for (var index = 0; index < ids.length; index++) {
        _insertMetadata(db, ids[index], jsonEncode({'id': index}));
      }

      final snapshot = store.metadataForSeries([...ids, ...ids.reversed]);
      expect(snapshot, hasLength(ids.length));
      for (var index = 0; index < ids.length; index++) {
        expect(snapshot[ids[index]], {'id': index});
      }
      // A large library must not fall back to one SELECT per series or an
      // unbounded IN clause that fails on older SQLite builds.
      expect(tracked.reads.length, inInclusiveRange(2, 3));
      expect(
        tracked.reads.map((read) => read.parameters.length),
        everyElement(inInclusiveRange(1, 500)),
      );
      expect(tracked.reads.expand((read) => read.parameters).toList(), ids);
    },
  );

  test('tag projection batches distinct series and normalizes metadata', () {
    final ids = List.generate(1203, (i) => 'work-$i');
    _insertMetadata(
      db,
      ids.first,
      jsonEncode({
        'tags': ['  日常', '日常', 12, '', '冒险 ', '  '],
        'summary': 'unused',
      }),
    );
    _insertMetadata(db, ids.last, '{"tags":false}');
    _insertMetadata(db, 'hidden', '{malformed');

    final tags = store.tagsForSeries([...ids, ...ids.reversed]);
    expect(tags, {
      ids.first: {'日常', '冒险'},
      ids.last: <String>{},
    });
    expect(tracked.reads.map((r) => r.parameters.length), [500, 500, 203]);
    expect(tracked.reads.expand((r) => r.parameters), ids);
    expect(store.tagsForSeries([]), isEmpty);
    expect(tracked.reads, hasLength(3));
  });

  test(
    'snapshot observes updates and preserves single-read decoding errors',
    () {
      _insertMetadata(db, 'work', '{"title":"最初标题"}');
      _insertMetadata(db, 'malformed', '{invalid JSON');
      _insertMetadata(db, 'non-object', '[]');

      expect(store.metadataForSeries(['work']), {
        'work': {'title': '最初标题'},
      });
      db.execute('UPDATE series_metadata SET data=? WHERE series_id=?', [
        '{"title":"修改后的标题"}',
        'work',
      ]);
      expect(store.metadataForSeries(['work', 'missing']), {
        'work': {'title': '修改后的标题'},
      });
      expect(() => store.metadata('malformed'), throwsFormatException);
      expect(
        () => store.metadataForSeries(['malformed']),
        throwsFormatException,
      );
      expect(() => store.metadata('non-object'), throwsA(isA<TypeError>()));
      expect(
        () => store.metadataForSeries(['non-object']),
        throwsA(isA<TypeError>()),
      );
    },
  );

  test(
    'field preview and explicit adoption protect manual and cleared values',
    () {
      const id = 'protected';
      _insertMetadata(
        db,
        id,
        jsonEncode({
          'id': 10,
          'tags': ['收藏的旧标签'],
          'publicationStatus': 'ongoing',
        }),
      );
      db.execute(
        "UPDATE series SET author='手工作者', publication_status='ongoing' WHERE id=?",
        [id],
      );
      for (final field in ['author', 'description']) {
        db.execute('INSERT INTO series_field_locks VALUES (?,?)', [id, field]);
      }
      final candidate = {
        'id': 11,
        'author': '在线作者',
        'summary': '在线简介',
        'name': '漫画の原題',
        'tags': ['新的标签'],
        'publicationStatus': 'completed',
      };
      final preview = store.seriesMetadataPreview(id, candidate);
      expect(preview[SeriesMetadataField.author]?.current, '手工作者');
      expect(preview[SeriesMetadataField.author]?.locked, isTrue);
      expect(preview[SeriesMetadataField.description]?.current, isNull);
      expect(
        preview[SeriesMetadataField.description]?.selectedByDefault,
        isFalse,
      );
      expect(
        preview[SeriesMetadataField.originalTitle]?.selectedByDefault,
        isTrue,
      );
      expect(preview[SeriesMetadataField.tags]?.current, ['收藏的旧标签']);

      Map<String, Object?> row() =>
          db.select('SELECT * FROM series WHERE id=?', [id]).single;
      expect(
        store.applyMetadata(
          id,
          candidate,
          fields: {
            SeriesMetadataField.author,
            SeriesMetadataField.description,
            SeriesMetadataField.originalTitle,
          },
        ),
        isTrue,
      );
      expect(row()['author'], '手工作者');
      expect(row()['description'], isNull);
      expect(row()['original_title'], '漫画の原題');
      expect(row()['publication_status'], 'ongoing');
      expect(store.metadata(id)?['tags'], ['收藏的旧标签']);
      expect(store.metadata(id)?['id'], 11);

      expect(
        store.applyMetadata(
          id,
          candidate,
          fields: {SeriesMetadataField.author, SeriesMetadataField.tags},
          overwriteFields: {SeriesMetadataField.author},
        ),
        isTrue,
      );
      expect(row()['author'], '在线作者');
      expect(row()['description'], isNull);
      expect(store.metadata(id)?['tags'], ['新的标签']);
    },
  );
}

void _insertMetadata(Database db, String id, String data) {
  const timestamp = '2026-11-18T00:00:00.000Z';
  db.execute(
    'INSERT INTO series (id,title,created_at,updated_at) VALUES (?,?,?,?)',
    [id, id, timestamp, timestamp],
  );
  db.execute(
    'INSERT INTO series_metadata (series_id,data,updated_at) VALUES (?,?,?)',
    [id, data, timestamp],
  );
}

/// Records the query budget while executing every statement in real SQLite.
class _CountingDatabase implements Database {
  _CountingDatabase(this.delegate);

  final Database delegate;
  final reads = <({String sql, List<Object?> parameters})>[];

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    reads.add((sql: sql, parameters: List.of(parameters)));
    return delegate.select(sql, parameters);
  }

  @override
  void execute(String sql, [List<Object?> parameters = const []]) =>
      delegate.execute(sql, parameters);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unexpected database operation: $invocation');
}
