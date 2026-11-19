import 'dart:io';

import 'package:comicnotes/app/personal_data_stores.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _now = DateTime.utc(2026, 11, 19, 12);
final _target = ReviewTarget.series(const SeriesId('series'));
const _engine = TranslationEngine(
  id: 'apple',
  model: 'system',
  promptVersion: 'literal',
);
final _ocr = TranslationOcrKey(
  documentId: const DocumentId('document'),
  pageId: const PageId('page'),
  pageDigest: 'a' * 64,
  region: NormalizedRect(0, 0, 1, 1),
  engineVersion: 'test-ocr',
);
final _block = TranslationBlock(
  id: 'box',
  text: '元の文章',
  region: NormalizedRect(.1, .1, .8, .3),
);

ReadingTimeSession _session(int minutes) => ReadingTimeSession(
  id: 'stable-session',
  localDay: '2026-11-19',
  target: const ReadingActivityTarget(
    documentId: 'document',
    publicationId: 'volume',
    seriesId: 'series',
    documentTitle: '第一卷',
    seriesTitle: '系列',
  ),
  startedAt: _now,
  updatedAt: _now.add(Duration(minutes: minutes)),
  elapsedMilliseconds: Duration(minutes: minutes).inMilliseconds,
);

String _legacy(Database db) {
  migrateComicNotesDatabase(db);
  final reviews = PersonalReviewStore(db, now: () => _now);
  reviews.save(_target, rating: 7, comment: '原有评价', expectedRevision: 0);
  reviews.dispose();
  final statistics = ReadingStatisticsStore(db)..save(_session(5));
  statistics.dispose();
  final word = SqliteVocabularyStore(db).add(term: '帰る', notes: '原有备注');
  final translations = SqliteTranslationStore(db);
  translations.saveOcr(_ocr, [_block]);
  translations.editSource(_ocr, _block.id, '原有人工原文');
  translations.editTranslation(_ocr, _block.id, '原有人工译文');
  return word.id;
}

class _Opened {
  _Opened(
    Database db, {
    int maximumBytes = SqlitePersonalDataStore.maximumBytes,
    int maximumVersions = SqlitePersonalDataStore.maximumRecords,
  }) : stores = PersonalDataStores.open(
         db,
         maximumStoredBytes: maximumBytes,
         maximumStoredVersions: maximumVersions,
         now: () => _now,
       ) {
    addTearDown(close);
  }
  final PersonalDataStores stores;
  bool _closed = false;
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    stores.readingStatistics.dispose();
    stores.personalReviews.dispose();
    await stores.journal.dispose();
    stores.catalog.close();
  }
}

void _expectPaused(PersonalDataStores stores) {
  expect(stores.syncData.available, isFalse);
  expect(stores.syncData.unavailableReason, contains('暂停'));
  expect(stores.syncData.hasRecords, isFalse);
  expect(stores.syncData.conflicts, isEmpty);
  expect(stores.syncData.untrackedCorrections, 0);
  expect(stores.readingStatistics.personalData, isNull);
  expect(stores.personalReviews.personalData, isNull);
  expect(stores.catalog.vocabulary.personalData, isNull);
  expect(stores.catalog.translations.personalData, isNull);
  expect(stores.syncData.encode, throwsStateError);
  expect(() => stores.syncData.decode('{}'), throwsStateError);
  expect(() => stores.syncData.merge(const []), throwsStateError);
  expect(() => stores.journal.merge(const []), throwsStateError);
}

void main() {
  for (final byteBudget in [false, true]) {
    test(
      'first backfill capacity pause preserves local deletions across restart ($byteBudget)',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'personal-capacity-first-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/library.sqlite';
        final db = sqlite3.open(path);
        final word = _legacy(db);
        final peerPath = '${directory.path}/peer.sqlite';
        db.execute('VACUUM INTO ?', [peerPath]);
        final peer = _Opened(sqlite3.open(peerPath));
        peer.stores.catalog.translations.savedCorrections(
          _ocr,
          engine: _engine,
        );
        final oldPeerRows = peer.stores.journal.allVersions();
        final oldPeerWire = peer.stores.syncData.encode();
        await peer.close();
        final opened = _Opened(
          db,
          maximumBytes: byteBudget ? 1 : SqlitePersonalDataStore.maximumBytes,
          maximumVersions: byteBudget
              ? SqlitePersonalDataStore.maximumRecords
              : 1,
        );
        final paused = opened.stores;
        _expectPaused(paused);
        expect(paused.journal.capacityPaused, isTrue);
        expect(paused.journal.allVersions(), isEmpty);
        expect(db.select('SELECT * FROM personal_data_bootstrap'), isEmpty);
        expect(paused.personalReviews.get(_target)!.comment, '原有评价');
        expect(
          paused.readingStatistics.totalMilliseconds(),
          const Duration(minutes: 5).inMilliseconds,
        );
        expect(paused.catalog.vocabulary.get(word)!.notes, '原有备注');
        expect(
          paused.catalog.translations
              .savedCorrections(_ocr, engine: _engine)
              .single
              .effectiveSource,
          '原有人工原文',
        );
        paused.personalReviews.save(
          _target,
          rating: 9,
          comment: '暂停时修改的评价',
          expectedRevision: 1,
        );
        paused.readingStatistics.save(_session(12));
        paused.catalog.vocabulary.update(
          paused.catalog.vocabulary.get(word)!.copyWith(notes: '暂停时修改的备注'),
        );
        paused.catalog.vocabulary.delete(word);
        paused.catalog.vocabulary.add(term: '読む', notes: '暂停时新增的词');
        paused.catalog.translations.editSource(_ocr, _block.id, '暂停时修改的人工原文');
        paused.catalog.translations.editSource(_ocr, _block.id, null);
        paused.catalog.translations.editTranslation(_ocr, _block.id, null);
        expect(paused.journal.allVersions(), isEmpty);
        expect(paused.syncData.encode, throwsStateError);
        await opened.close();

        final reopened = _Opened(sqlite3.open(path)).stores;
        _expectPaused(reopened);
        expect(reopened.personalReviews.get(_target)!.comment, '暂停时修改的评价');
        expect(
          reopened.readingStatistics.totalMilliseconds(),
          const Duration(minutes: 12).inMilliseconds,
        );
        expect(reopened.catalog.vocabulary.get(word), isNull);
        expect(reopened.catalog.vocabulary.list().single.notes, '暂停时新增的词');
        expect(
          reopened.catalog.translations.savedCorrections(_ocr, engine: _engine),
          isEmpty,
        );
        expect(reopened.journal.allVersions(), isEmpty);
        expect(reopened.journal.capacityPaused, isTrue);
        expect(() => reopened.syncData.decode(oldPeerWire), throwsStateError);
        expect(() => reopened.syncData.merge(oldPeerRows), throwsStateError);
        expect(reopened.catalog.vocabulary.get(word), isNull);
        expect(
          reopened.catalog.translations.savedCorrections(_ocr, engine: _engine),
          isEmpty,
        );
      },
    );
  }

  test(
    'existing history stays durably paused after local edits and a normal-budget restart',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'personal-capacity-history-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/library.sqlite';
      final original = _Opened(sqlite3.open(path));
      original.stores.personalReviews.save(
        _target,
        rating: 7,
        comment: '已同步的旧评价',
        expectedRevision: 0,
      );
      original.stores.readingStatistics.save(_session(5));
      final word = original.stores.catalog.vocabulary.add(
        term: '帰る',
        notes: '已同步的旧词',
      );
      final oldVersions = original.stores.journal.allVersions();
      final oldKeys = oldVersions.map((row) => row.key).toList();
      await original.close();

      final opened = _Opened(sqlite3.open(path), maximumVersions: 1);
      final paused = opened.stores;
      _expectPaused(paused);
      expect(paused.journal.capacityPaused, isTrue);
      paused.personalReviews.save(
        _target,
        rating: 9,
        comment: '暂停后保留在本机的新评价',
        expectedRevision: 1,
      );
      paused.readingStatistics.save(_session(15));
      paused.catalog.vocabulary.delete(word.id);
      expect(paused.journal.allVersions().map((row) => row.key), oldKeys);
      expect(
        () => paused.syncData.resolve(oldVersions.first, expectedToken: ''),
        throwsStateError,
      );
      await opened.close();

      final reopened = _Opened(sqlite3.open(path)).stores;
      _expectPaused(reopened);
      expect(reopened.journal.capacityPaused, isTrue);
      expect(reopened.personalReviews.get(_target)!.comment, '暂停后保留在本机的新评价');
      expect(
        reopened.readingStatistics.totalMilliseconds(),
        const Duration(minutes: 15).inMilliseconds,
      );
      expect(reopened.catalog.vocabulary.get(word.id), isNull);
      expect(reopened.journal.allVersions().map((row) => row.key), oldKeys);
      expect(() => reopened.syncData.merge(oldVersions), throwsStateError);
      expect(reopened.personalReviews.get(_target)!.comment, '暂停后保留在本机的新评价');
      reopened.personalReviews.clear(_target, expectedRevision: 2);
      expect(reopened.personalReviews.get(_target)!.deleted, isTrue);
      expect(reopened.journal.allVersions().map((row) => row.key), oldKeys);
    },
  );

  test(
    'malformed legacy content is not hidden behind a capacity fallback',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      _legacy(db);
      db.execute("UPDATE personal_reviews SET data='not valid JSON'");
      expect(
        () => PersonalDataStores.open(db, maximumStoredVersions: 1),
        throwsA(
          isA<FormatException>().having(
            (error) => error is PersonalDataCapacityException,
            'is capacity failure',
            isFalse,
          ),
        ),
      );
      expect(db.select('SELECT * FROM personal_data_pause'), isEmpty);
      expect(db.select('SELECT * FROM personal_data_versions'), isEmpty);
      expect(db.select('SELECT * FROM personal_data_bootstrap'), isEmpty);
      expect(
        db.select('SELECT data FROM personal_reviews').single['data'],
        'not valid JSON',
      );
      await Future<void>.delayed(Duration.zero);
    },
  );
}
