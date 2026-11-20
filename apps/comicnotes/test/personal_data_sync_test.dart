import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/sync/personal_data_sync_data.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _time = DateTime.utc(2026, 11, 19);
final _target = ReviewTarget.series(const SeriesId('original-series'));

final class _Device {
  _Device() {
    journal = SqlitePersonalDataStore(db, now: () => _time);
    reviews = PersonalReviewStore(db, personalData: journal, now: () => _time);
    statistics = ReadingStatisticsStore(db, journal);
    SqliteVocabularyStore(db, personalData: journal);
    SqliteTranslationStore(db, personalData: journal);
    sync = PersonalDataSyncData(journal);
  }
  final db = sqlite3.openInMemory();
  late final SqlitePersonalDataStore journal;
  late final PersonalReviewStore reviews;
  late final ReadingStatisticsStore statistics;
  late final PersonalDataSyncData sync;
  void save(ReviewTarget target, String text) => reviews.save(
    target,
    rating: 8,
    comment: text,
    expectedRevision: reviews.get(target)?.revision ?? 0,
  );
  Future<void> close() async {
    reviews.dispose();
    statistics.dispose();
    await journal.dispose();
    db.dispose();
  }
}

void main() {
  late _Device a, b;
  setUp(() {
    a = _Device();
    b = _Device();
  });
  tearDown(() async {
    await a.close();
    await b.close();
  });

  test(
    'personal wire round-trips unknown original targets without title matching',
    () {
      a.save(_target, '尚未导入原书的个人评价');
      final wire = a.sync.encode();
      expect(jsonDecode(wire).keys.toSet(), {'format', 'version', 'records'});
      expect(b.sync.merge(b.sync.decode(wire)), isTrue);
      expect(b.reviews.get(_target)!.comment, '尚未导入原书的个人评价');
      expect(
        b.reviews.get(ReviewTarget.series(const SeriesId('same-title'))),
        isNull,
      );
      expect(b.sync.merge(b.sync.decode(wire)), isFalse);
      expect(b.sync.encode(), wire);
    },
  );

  test(
    'whole peer preflight rejects extra fields and keeps its valid prefix unapplied',
    () {
      a.save(_target, '完整人工内容');
      final object = jsonDecode(a.sync.encode()) as Map<String, dynamic>;
      final valid = Map<String, dynamic>.from(
        (object['records'] as List).single as Map,
      );
      final bad = jsonDecode(jsonEncode(valid)) as Map<String, dynamic>;
      bad['id'] = jsonEncode(['series', 'another-series']);
      (bad['value'] as Map)['apiKey'] = 'fixture-secret-must-not-travel';
      object['records'] = [valid, bad];
      expect(() => b.sync.decode(jsonEncode(object)), throwsFormatException);
      expect(b.journal.allVersions(), isEmpty);
      expect(b.reviews.get(_target), isNull);
      expect(a.sync.encode(), isNot(contains('apiKey')));
    },
  );

  test(
    'mirrored snapshots fold idempotently and failed candidate batches stay immutable',
    () {
      a.save(_target, '原稿');
      final rows = a.journal.exportVersions();
      var snapshot = PersonalDataSnapshot.empty();
      for (var i = 0; i < 100; i++) {
        snapshot = snapshot.merge(rows);
      }
      expect(
        snapshot.versions.map((row) => row.key),
        rows.map((row) => row.key),
      );
      final original = rows.single;
      final forged = PersonalDataVersion(
        kind: original.kind,
        id: original.id,
        clock: original.clock,
        updatedAt: original.updatedAt,
        value: {...original.value!, 'comment': 'same clock, different body'},
      );
      expect(() => snapshot.merge([forged]), throwsFormatException);
      expect(snapshot.versions.single.key, original.key);
      final independent = [
        for (var i = 1; i <= 17; i++)
          PersonalDataVersion(
            kind: original.kind,
            id: original.id,
            clock: {
              '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}': 1,
            },
            updatedAt: _time,
            value: {...original.value!, 'comment': '$i'},
          ),
      ];
      expect(() => snapshot.merge(independent), throwsFormatException);
      expect(snapshot.versions.single.key, original.key);
    },
  );

  test(
    'catalog-only edits and tombstones stay private and ignore forged remote replacements',
    () {
      final local = ReviewTarget.series(const SeriesId('opds-only'));
      a.db.execute(
        "INSERT INTO catalog_local_objects(kind,id) VALUES('series','opds-only')",
      );
      a.save(local, '本机专有短评');
      expect(a.sync.hasRecords, isFalse);
      b.save(local, '其他设备伪造的同 ID');
      b.save(_target, '普通可同步短评');
      a.sync.merge(a.sync.decode(b.sync.encode()));
      expect(a.reviews.get(local)!.comment, '本机专有短评');
      expect(a.reviews.get(_target)!.comment, '普通可同步短评');
      // Removal of the catalog source cannot leak the later personal tombstone.
      a.db.execute('DELETE FROM catalog_local_objects');
      a.reviews.clear(local, expectedRevision: a.reviews.get(local)!.revision);
      expect(a.sync.encode(), isNot(contains('opds-only')));
      a.sync.merge(a.sync.decode(b.sync.encode()));
      expect(a.reviews.get(local)!.deleted, isTrue);
    },
  );

  test('export cache follows committed privacy scope and normal edits', () {
    a.save(_target, '保存的原文');
    final first = a.sync.encodePublication();
    expect(a.sync.encodePublication(), same(first));
    expect(a.sync.hasRecords, isTrue);

    a.db.execute('BEGIN');
    a.db.execute(
      "INSERT INTO catalog_local_objects(kind,id) VALUES('series','original-series')",
    );
    expect(a.sync.hasRecords, isFalse);
    expect(a.sync.encode(), isNot(contains('保存的原文')));
    a.db.execute('ROLLBACK');
    expect(a.sync.hasRecords, isTrue);
    expect(a.sync.encode(), contains('保存的原文'));
    a.db.execute(
      "INSERT INTO catalog_local_objects(kind,id) VALUES('series','original-series')",
    );
    expect(a.sync.hasRecords, isFalse);
    expect(a.sync.encode(), isNot(contains('保存的原文')));
    a.db.execute('DELETE FROM catalog_local_objects');
    expect(a.sync.hasRecords, isTrue);
    a.save(_target, '更新后的原文');
    expect(a.sync.encode(), contains('更新后的原文'));
  });

  test(
    'validated read cache is reused only for exact bytes and current validators',
    () async {
      a.save(_target, '首次发布');
      final publication = a.sync.encodePublication();
      final token = CancellationController().token;
      Future<Never> noChunks(String digest) async => throw StateError(digest);
      final first = await b.sync.decodePublication(
        publication.manifest,
        readChunk: noChunks,
        cancellation: token,
      );
      final second = await b.sync.decodePublication(
        Uint8List.fromList(publication.manifest),
        readChunk: noChunks,
        cancellation: token,
      );
      expect(second, same(first));
      expect(second.versions.clear, throwsUnsupportedError);

      var validations = 0;
      b.journal.registerKind(
        'personal-review',
        validate: (_, _) => validations++,
        project: (_, _) {},
      );
      final after = await b.sync.decodePublication(
        publication.manifest,
        readChunk: noChunks,
        cancellation: token,
      );
      expect(after, isNot(same(first)));
      expect(validations, 1);
      expect(b.journal.allVersions(), isEmpty);
    },
  );

  test(
    'future envelopes, noncanonical timestamps and oversized UTF-8 files reject without writes',
    () {
      a.save(_target, '保留');
      final envelope = jsonDecode(a.sync.encode()) as Map<String, dynamic>;
      envelope['version'] = 99;
      expect(() => b.sync.decode(jsonEncode(envelope)), throwsFormatException);
      envelope['version'] = 1;
      ((envelope['records'] as List).single as Map)['updatedAt'] = '2026-11-19';
      expect(() => b.sync.decode(jsonEncode(envelope)), throwsFormatException);
      expect(
        () => b.sync.decode('日' * (3 * 1024 * 1024)),
        throwsFormatException,
      );
      expect(b.journal.allVersions(), isEmpty);
    },
  );

  test(
    'chunked wire preserves all records, verifies every chunk and keeps tombstones',
    () async {
      a.journal.registerKind(
        'vocabulary',
        validate: (_, _) {},
        project: (_, _) {},
      );
      b.journal.registerKind(
        'vocabulary',
        validate: (_, _) {},
        project: (_, _) {},
      );
      for (var i = 0; i < 26; i++) {
        a.journal.write('vocabulary', 'word-$i', {'human': '日' * 110000});
      }
      a.journal.write('vocabulary', 'removed-word', null);
      final before = a.journal.allVersions().map((row) => row.key).toList();
      expect(() => a.sync.encode(), throwsFormatException);
      final package = a.sync.encodePublication();
      final head = jsonDecode(utf8.decode(package.manifest)) as Map;
      expect(head['version'], 2);
      expect(head['records'], before.length);
      expect(package.chunks.length, greaterThan(1));
      expect(
        package.chunks.values.every((bytes) => bytes.length <= 4 * 1024 * 1024),
        isTrue,
      );
      final token = CancellationController().token;
      Future<VerifiedPersonalDataSnapshot> read(
        Future<Uint8List?> Function(String) chunks,
      ) => b.sync.decodePublication(
        package.manifest,
        readChunk: chunks,
        cancellation: token,
      );
      final last = package.chunks.keys.last;
      await expectLater(
        read((digest) async => digest == last ? null : package.chunks[digest]),
        throwsFormatException,
      );
      await expectLater(
        read((digest) async {
          final bytes = package.chunks[digest]!;
          return digest == last ? (Uint8List.fromList(bytes)..[1] = 0) : bytes;
        }),
        throwsFormatException,
      );
      expect(b.journal.allVersions(), isEmpty);
      final incoming = await read((digest) async => package.chunks[digest]);
      expect(b.sync.merge(incoming.versions), isTrue);
      expect(b.sync.merge(incoming.versions), isFalse);
      expect(b.journal.allVersions().map((row) => row.key), before);
      expect(b.journal.selected('vocabulary', 'removed-word')!.deleted, isTrue);
      expect(a.journal.allVersions().map((row) => row.key), before);
    },
  );
}
