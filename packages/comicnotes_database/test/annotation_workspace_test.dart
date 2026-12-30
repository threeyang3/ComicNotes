import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Annotation note(
  String id, {
  String document = 'doc-1',
  String page = 'page-1',
  int? pageIndex = 1,
  AnnotationKind kind = AnnotationKind.region,
  String title = '',
  AnnotationSourceSnapshot? source,
  String body = '',
  List<String> tags = const [],
  int created = 1,
  int updated = 1,
  double top = .2,
  double left = .1,
}) => Annotation(
  id: id,
  documentId: document,
  pageId: page,
  pageIndex: pageIndex,
  kind: kind,
  title: title,
  source: source,
  body: body,
  tags: tags,
  region: kind == AnnotationKind.region
      ? NormalizedRect(left, top, .9, .9)
      : null,
  createdAt: DateTime.utc(2026, 11, 2, created),
  updatedAt: DateTime.utc(2026, 11, 2, updated),
);

List<String> ids(List<Annotation> notes) =>
    notes.map((n) => n.id.value).toList();

void main() {
  test('Japanese search works after reopening original records', () {
    final temp = Directory.systemTemp.createTempSync('annotation-search-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final path = '${temp.path}/notes.sqlite';
    final db = sqlite3.open(path);
    try {
      SqliteAnnotationStore(
        db,
      ).save(note('stored', body: 'ﾍﾟﾝ', tags: ['半角ｶﾅ']));
    } finally {
      db.dispose();
    }
    final reopened = sqlite3.open(path);
    addTearDown(reopened.dispose);
    final words = SqliteVocabularyStore(reopened)..add(term: 'ペン');
    final store = SqliteAnnotationStore(reopened);
    expect(words.list(query: 'ぺん').single.term, 'ペン');
    final saved = store.query(AnnotationQuery(text: 'ぺん')).single;
    expect(saved.body, 'ﾍﾟﾝ');
    expect(saved.tags, ['半角ｶﾅ']);
    expect(store.queryIds(AnnotationQuery(text: 'かな')), [saved.id]);
    final hidden = AnnotationQuery(
      text: 'ぺん',
      visibility: AnnotationVisibility(hiddenDocuments: {saved.documentId}),
    );
    expect(store.count(hidden), 0);
    expect(store.queryIds(hidden), isEmpty);
  });

  for (final sqlite in [false, true]) {
    group(sqlite ? 'SQLite workspace query' : 'Memory workspace query', () {
      late AnnotationStore store;
      Database? database;
      setUp(() {
        if (sqlite) {
          database = sqlite3.openInMemory();
          store = SqliteAnnotationStore(database!);
        } else {
          store = MemoryAnnotationStore();
        }
        store.saveAll([
          note('a', body: 'Smile', tags: ['表情', '心动'], updated: 2),
          note('b', page: 'page-2', pageIndex: 2, tags: ['表情'], created: 2),
          note(
            'c',
            document: 'doc-2',
            tags: ['心动'],
            kind: AnnotationKind.bookmark,
            updated: 3,
          ),
          note(
            'd',
            document: 'doc-2',
            body: '構圖',
            tags: ['构图'],
            kind: AnnotationKind.pageNote,
            created: 3,
            updated: 4,
          ),
        ]);
      });
      tearDown(() => database?.dispose());

      test('scope, page, kind and all tags combine before pagination', () {
        final query = AnnotationQuery(
          documentIds: [const DocumentId('doc-1')],
          pageId: const PageId('page-1'),
          kinds: [AnnotationKind.region],
          tags: ['表情', '心动'],
          limit: 1,
        );
        expect(ids(store.query(query)), ['a']);
        expect(store.count(query), 1);
        expect(store.query(AnnotationQuery(documentIds: [])), isEmpty);
        expect(store.count(AnnotationQuery(annotationIds: [])), 0);
        expect(
          ids(
            store.query(
              AnnotationQuery(annotationIds: [const AnnotationId('d')]),
            ),
          ),
          ['d'],
        );
      });

      test('all and any tag modes differ without duplicates', () {
        expect(ids(store.query(AnnotationQuery(tags: ['表情', '心动']))), ['a']);
        expect(
          ids(
            store.query(
              AnnotationQuery(
                tags: ['表情', '心动'],
                tagMatch: AnnotationTagMatch.any,
              ),
            ),
          ),
          ['c', 'a', 'b'],
        );
      });

      test('text searches bodies and tags or catalog source title matches', () {
        expect(ids(store.query(AnnotationQuery(text: 'SMILE'))), ['a']);
        expect(ids(store.query(AnnotationQuery(text: '构图'))), ['d']);
        expect(
          ids(
            store.query(
              AnnotationQuery(
                text: 'smile',
                sourceMatchDocumentIds: [const DocumentId('doc-2')],
              ),
            ),
          ),
          ['d', 'c', 'a'],
        );
        expect(ids(store.query(AnnotationQuery(text: '%_'))), isEmpty);
      });

      test('stable paging and count apply the same filters', () {
        final first = AnnotationQuery(limit: 2);
        final second = AnnotationQuery(offset: 2, limit: 2);
        expect(ids(store.query(first)), ['d', 'c']);
        expect(ids(store.query(second)), ['a', 'b']);
        expect(store.count(second), 4);
        expect(
          ids(store.query(AnnotationQuery(sort: AnnotationSort.createdAt))),
          ['d', 'b', 'a', 'c'],
        );
      });

      test('folds note and source fields before privacy, count and paging', () {
        store.saveAll([
          note('body', body: 'ﾍﾟﾝ', updated: 5),
          note('title', title: 'ペン', updated: 6),
          note('tag', tags: ['へ\u309aん', 'ぺん'], updated: 7),
          note(
            'snapshot',
            source: const AnnotationSourceSnapshot(
              seriesTitle: 'ペンの冒険',
              publicationTitle: 'ＶＯＬ．１',
            ),
            updated: 8,
          ),
          note('hidden', document: 'private', body: 'ぺん', updated: 9),
        ]);
        for (final text in ['ぺん', ' ﾍﾟﾝ ', 'ヘ\u309aン', 'ペン']) {
          final query = AnnotationQuery(
            text: text,
            visibility: AnnotationVisibility(
              hiddenDocuments: {const DocumentId('private')},
            ),
            sourceMatchDocumentIds: const [DocumentId('private')],
            offset: 1,
            limit: 2,
          );
          expect(store.count(query), 4);
          expect(ids(store.query(query)), ['tag', 'title']);
          expect(store.queryIds(query).map((id) => id.value), ['tag', 'title']);
        }
        expect(ids(store.query(AnnotationQuery(text: 'vol.1'))), ['snapshot']);
        expect(store.count(AnnotationQuery(text: 'へん')), 0);
        expect(store.count(AnnotationQuery(tags: ['ペン'])), 0);
        expect(store.count(AnnotationQuery(tags: ['ぺん'])), 1);
      });

      test(
        'ID queries keep filtered order across the workspace page boundary',
        () {
          String batchId(int i) => 'batch-${i.toString().padLeft(2, '0')}';
          final docs = [const DocumentId('doc-2'), const DocumentId('doc-1')];
          store.saveAll([
            for (var i = 50; i >= 0; i--)
              note(
                batchId(i),
                document: docs[i % 2].value,
                body: i.isOdd ? 'DETAIL' : '',
                tags: ['review', 'frame'],
              ),
            note('other-tag', body: 'detail', tags: ['review']),
            note('other-text', body: 'unrelated', tags: ['review', 'frame']),
            note(
              'other-document',
              document: 'doc-3',
              body: 'detail',
              tags: ['review', 'frame'],
            ),
            Annotation.fromJson({
              ...note(
                'trashed',
                body: 'detail',
                tags: ['review', 'frame'],
              ).toJson(),
              'deletedAt': DateTime.utc(2026, 11, 3).toIso8601String(),
            }),
          ]);
          AnnotationQuery filter(
            AnnotationSort sort, {
            int offset = 0,
            int limit = 51,
          }) => AnnotationQuery(
            documentIds: docs,
            documentOrder: docs,
            tags: ['review', 'frame'],
            text: 'detail',
            sourceMatchDocumentIds: [docs.first],
            sort: sort,
            offset: offset,
            limit: limit,
          );
          List<String> queryIds(AnnotationQuery query) =>
              store.queryIds(query).map((id) => id.value).toList();
          final reading = filter(AnnotationSort.readingOrder);
          final readingIds = [
            for (var i = 0; i <= 50; i += 2) batchId(i),
            for (var i = 1; i <= 50; i += 2) batchId(i),
          ];
          expect(queryIds(reading), readingIds);
          expect(queryIds(reading), ids(store.query(reading)));
          expect(
            queryIds(filter(AnnotationSort.readingOrder, limit: 48)),
            readingIds.take(48),
          );
          expect(
            queryIds(filter(AnnotationSort.readingOrder, offset: 48)),
            readingIds.skip(48),
          );
          expect(
            queryIds(filter(AnnotationSort.updatedAt)),
            List.generate(51, batchId),
          );
        },
      );

      test(
        'timestamp ordering keeps microseconds across ISO precision changes',
        () {
          final older = note('older');
          final newer = Annotation.fromJson({
            ...note('newer').toJson(),
            'updatedAt': older.updatedAt
                .add(const Duration(microseconds: 1))
                .toIso8601String(),
          });
          store.saveAll([older, newer]);
          final query = AnnotationQuery(annotationIds: [older.id, newer.id]);
          expect(ids(store.query(query)), ['newer', 'older']);
        },
      );

      test('reading order follows volume then page and selection position', () {
        store.saveAll([
          note('e', pageIndex: 1, top: .1, left: .3),
          note('f', pageIndex: 1, top: .1, left: .2),
          note('g', pageIndex: null),
        ]);
        final query = AnnotationQuery(
          documentOrder: [const DocumentId('doc-2'), const DocumentId('doc-1')],
          sort: AnnotationSort.readingOrder,
        );
        expect(ids(store.query(query)), ['c', 'd', 'f', 'e', 'a', 'b', 'g']);
      });

      test('recent tags are distinct and limited by most recent note edit', () {
        expect(store.recentTags(limit: 2), ['构图', '心动']);
        expect(store.recentTags(limit: 0), isEmpty);
        store.delete('d');
        expect(store.recentTags(), ['心动', '表情']);
      });

      test('lazy batch failure cannot partially save earlier elements', () {
        Iterable<Annotation> failing() sync* {
          yield note('new');
          throw StateError('validation failed');
        }

        expect(() => store.saveAll(failing()), throwsStateError);
        expect(store.count(AnnotationQuery()), 4);
      });
    });
  }

  test('SQLite ID selection does not decode annotation payloads', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteAnnotationStore(database);
    store.save(note('a'));
    database.execute('UPDATE annotations SET style_json = ? WHERE id = ?', [
      '{',
      'a',
    ]);
    final query = AnnotationQuery();
    expect(() => store.query(query), throwsFormatException);
    expect(store.queryIds(query), [const AnnotationId('a')]);
  });

  test('SQLite failed write rolls back annotations and tag index together', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final store = SqliteAnnotationStore(database);
    final original = note('a', body: 'original', tags: ['old']);
    store.save(original);
    database.execute(
      '''CREATE TRIGGER reject_tag BEFORE INSERT ON annotation_tags
      WHEN NEW.tag = 'reject' BEGIN SELECT RAISE(ABORT, 'test failure'); END''',
    );
    expect(
      () => store.saveAll([
        note('a', body: 'edited', tags: ['new']),
        note('b', tags: ['reject']),
      ]),
      throwsA(isA<SqliteException>()),
    );
    expect(store.forDocument('doc-1').single.toJson(), original.toJson());
    expect(ids(store.query(AnnotationQuery(tags: ['old']))), ['a']);
    expect(store.query(AnnotationQuery(tags: ['new'])), isEmpty);
  });

  test(
    'SQLite repairs missing legacy tag relations once without editing content',
    () {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final initial = SqliteAnnotationStore(database);
      final old = note('old', body: 'legacy note', tags: ['表情', '心动']);
      final partial = note('partial', tags: ['构图', '伏笔']);
      initial.saveAll([old, partial]);
      database.execute('DELETE FROM annotation_tags WHERE annotation_id = ?', [
        'old',
      ]);
      database.execute(
        'DELETE FROM annotation_tags WHERE annotation_id = ? AND tag = ?',
        ['partial', '伏笔'],
      );

      final repaired = SqliteAnnotationStore(database);
      expect(ids(repaired.query(AnnotationQuery(tags: ['表情', '心动']))), ['old']);
      expect(ids(repaired.query(AnnotationQuery(tags: ['构图', '伏笔']))), [
        'partial',
      ]);
      expect(repaired.recentTags().toSet(), {'表情', '心动', '构图', '伏笔'});
      expect(repaired.forDocument('doc-1').map((n) => n.toJson()).toList(), [
        old.toJson(),
        partial.toJson(),
      ]);
      final changes = database
          .select('SELECT total_changes() AS changes')
          .single['changes'];
      SqliteAnnotationStore(database);
      expect(
        database.select('SELECT total_changes() AS changes').single['changes'],
        changes,
      );
    },
  );
}
