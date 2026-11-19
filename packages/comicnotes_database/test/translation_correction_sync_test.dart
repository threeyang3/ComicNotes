import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _engine = TranslationEngine(
  id: 'system',
  model: 'local',
  promptVersion: 'private-prompt',
);

TranslationOcrKey _key({
  String document = 'original-book',
  String page = 'original-page',
  String digest = 'a',
  NormalizedRect? region,
}) => TranslationOcrKey(
  documentId: DocumentId(document),
  pageId: PageId(page),
  pageDigest: digest * 64,
  region: region ?? NormalizedRect(0, 0, 1, 1),
  engineVersion: 'local-ocr-config',
);

TranslationBlock _block({String id = 'line', String text = 'こんにちは'}) =>
    TranslationBlock(
      id: id,
      text: text,
      region: NormalizedRect(.6, .1, .9, .3),
      confidence: .8,
    );

final class _Peer {
  _Peer({
    void Function(Database)? beforeSync,
    int maximumVersions = SqlitePersonalDataStore.maximumRecords,
  }) {
    beforeSync?.call(db);
    data = SqlitePersonalDataStore(db, maximumStoredVersions: maximumVersions);
    translations = SqliteTranslationStore(db, personalData: data);
  }
  final db = sqlite3.openInMemory();
  late final SqlitePersonalDataStore data;
  late final SqliteTranslationStore translations;
  List<PersonalDataVersion> get wire => [
    for (final row in data.allVersions())
      PersonalDataVersion.fromJson(jsonDecode(jsonEncode(row.toJson()))),
  ];
  Future<void> close() async {
    await data.dispose();
    db.dispose();
  }
}

_Peer peer({
  void Function(Database)? beforeSync,
  int maximumVersions = SqlitePersonalDataStore.maximumRecords,
}) {
  final value = _Peer(beforeSync: beforeSync, maximumVersions: maximumVersions);
  addTearDown(value.close);
  return value;
}

void main() {
  test('outer rollback cannot mark legacy corrections as already migrated', () {
    final a = peer(
      beforeSync: (db) {
        final old = SqliteTranslationStore(db);
        old.saveOcr(_key(), [_block()]);
        old.editSource(_key(), 'line', '待迁移的旧修订');
      },
    );
    expect(a.translations.untrackedCorrectionCount, 1);
    expect(
      () => a.data.transaction(() {
        a.translations.savedCorrections(_key(), engine: _engine);
        expect(a.translations.untrackedCorrectionCount, 0);
        throw StateError('outer operation failed');
      }),
      throwsStateError,
    );
    expect(a.data.allVersions(), isEmpty);
    expect(a.translations.untrackedCorrectionCount, 1);
    a.translations.savedCorrections(_key(), engine: _engine);
    expect(a.data.allVersions(), hasLength(1));
    expect(a.translations.untrackedCorrectionCount, 0);
  });

  test(
    'untracked count invalidates after legacy edits and a rolled-back count',
    () {
      final a = peer();
      expect(a.translations.untrackedCorrectionCount, 0);
      final old = SqliteTranslationStore(a.db);
      old.saveOcr(_key(), [_block()]);
      old.editSource(_key(), 'line', '尚未绑定');
      expect(a.translations.untrackedCorrectionCount, 1);
      expect(
        () => a.data.transaction(() {
          old.editSource(_key(), 'line', null);
          expect(a.translations.untrackedCorrectionCount, 0);
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      expect(a.translations.untrackedCorrectionCount, 1);
      old.editSource(_key(), 'line', null);
      expect(a.translations.untrackedCorrectionCount, 0);
    },
  );

  test(
    'only explicit corrections produce payload; machine caches never do',
    () {
      final a = peer(), b = peer();
      final key = _key(), block = _block();
      a.translations.saveOcr(key, [
        block,
        _block(id: 'uncorrected', text: 'OTHER OCR CACHE'),
      ]);
      final original = a.translations.entries(key, engine: _engine).first;
      a.translations.saveTranslation(
        key,
        block.id,
        expectedSourceRevision: original.sourceRevision,
        engine: _engine,
        text: 'MACHINE CACHE SECRET',
      );
      expect(a.data.allVersions(), isEmpty);
      a.translations.editSource(key, block.id, 'こんばんは');
      a.translations.editTranslation(key, block.id, '晚上好');
      final value = a.wire.single.value!;
      expect(value.keys.toSet(), {
        'version',
        'documentId',
        'pageId',
        'pageDigest',
        'coordinateVersion',
        'block',
        'sourceCorrection',
        'translationCorrection',
        'correctionSourceDigest',
        'updatedAt',
      });
      final json = jsonEncode(a.wire.single.toJson());
      for (final excluded in [
        'MACHINE CACHE SECRET',
        'OTHER OCR CACHE',
        'local-ocr-config',
        'private-prompt',
      ]) {
        expect(json, isNot(contains(excluded)));
      }
      b.data.merge(a.wire);
      expect(b.translations.readOcr(key), isNull);
      expect(b.db.select('SELECT * FROM translation_ocr_cache'), isEmpty);
      expect(b.db.select('SELECT * FROM translation_machine_cache'), isEmpty);
      final copy = b.translations.savedCorrections(key, engine: _engine).single;
      expect(copy.effectiveSource, 'こんばんは');
      expect(copy.effectiveTranslation, '晚上好');
      expect(copy.block.text, 'こんにちは');
      expect(copy.block.region, block.region);
      expect(copy.retainedCorrection, isTrue);
      expect(copy.machineTranslation, isNull);
      expect(copy.translationIsStale, isFalse);
    },
  );

  test(
    'imported corrections stay on original document page bytes and rectangle',
    () {
      final a = peer(), b = peer();
      a.translations.saveOcr(_key(), [_block()]);
      a.translations.editTranslation(_key(), 'line', '人工译文');
      b.data.merge(a.wire);
      for (final different in [
        _key(document: 'same-title-other-book'),
        _key(page: 'page-2'),
        _key(digest: 'b'),
        _key(region: NormalizedRect(0, .5, .4, 1)),
      ]) {
        expect(
          b.translations.savedCorrections(different, engine: _engine),
          isEmpty,
        );
      }
      expect(
        b.translations.savedCorrections(
          _key(region: NormalizedRect(.5, 0, 1, .5)),
          engine: _engine,
        ),
        hasLength(1),
      );
      expect(b.translations.untrackedCorrectionCount, 0);
    },
  );

  test(
    'old hash-only work bootstraps only when its exact scope is supplied',
    () {
      final a = peer(
        beforeSync: (db) {
          final old = SqliteTranslationStore(db);
          for (final page in ['original-page', 'other-page']) {
            old.saveOcr(_key(page: page), [_block()]);
            old.editSource(_key(page: page), 'line', '旧修订-$page');
          }
        },
      );
      expect(a.data.allVersions(), isEmpty);
      expect(a.translations.untrackedCorrectionCount, 2);
      a.translations.savedCorrections(_key(digest: 'b'), engine: _engine);
      expect(a.data.allVersions(), isEmpty);
      final restored = a.translations
          .savedCorrections(_key(), engine: _engine)
          .single;
      expect(restored.effectiveSource, '旧修订-original-page');
      expect(a.data.allVersions(), hasLength(1));
      expect(
        a.data.allVersions().single.clock.keys.single,
        startsWith('legacy-'),
      );
      expect(a.data.allVersions().single.value!['documentId'], 'original-book');
      expect(a.translations.untrackedCorrectionCount, 1);
      // A narrow first selection still proves the page bytes, so all old boxes
      // on that exact page can be captured without opening any other page.
      a.translations.savedCorrections(
        _key(page: 'other-page', region: NormalizedRect(0, .5, .4, 1)),
        engine: _engine,
      );
      expect(a.data.allVersions(), hasLength(2));
      expect(a.translations.untrackedCorrectionCount, 0);
    },
  );

  test(
    'first incoming identity preserves an untracked local legacy candidate',
    () {
      final a = peer(),
          b = peer(
            beforeSync: (db) {
              final old = SqliteTranslationStore(db);
              old.saveOcr(_key(), [_block()]);
              old.editSource(_key(), 'line', '本机未迁移的人工原文');
            },
          );
      a.translations.saveOcr(_key(), [_block()]);
      a.translations.editSource(_key(), 'line', '远端人工原文');
      expect(b.data.allVersions(), isEmpty);
      b.data.merge(a.wire);
      final candidates = b.translations.correctionCandidates(_key(), 'line');
      expect(candidates, hasLength(2));
      expect(candidates.map((row) => row.value!['sourceCorrection']).toSet(), {
        '本机未迁移的人工原文',
        '远端人工原文',
      });
      expect(b.translations.correctionHasConflict(_key(), 'line'), isTrue);
      expect(b.translations.untrackedCorrectionCount, 0);
    },
  );

  test(
    'reset creates a tombstone and old remote snapshots cannot resurrect it',
    () {
      final a = peer(), b = peer();
      a.translations.saveOcr(_key(), [_block()]);
      a.translations.editSource(_key(), 'line', 'こんばんは');
      a.translations.editTranslation(_key(), 'line', '晚上好');
      final previous = a.wire;
      b.data.merge(previous);
      a.translations.editSource(_key(), 'line', null);
      expect(a.data.allVersions().single.deleted, isFalse);
      a.translations.editTranslation(_key(), 'line', null);
      expect(a.data.allVersions().single.deleted, isTrue);
      b.data.merge(a.wire);
      b.translations.clearMachineCaches();
      b.data.merge(previous);
      final reopened = SqliteTranslationStore(b.db, personalData: b.data);
      expect(reopened.savedCorrections(_key(), engine: _engine), isEmpty);
      expect(b.data.allVersions().single.deleted, isTrue);
    },
  );

  test('concurrent edit and reset retain both and block blind overwrites', () {
    final a = peer(), b = peer();
    a.translations.saveOcr(_key(), [_block()]);
    a.translations.editSource(_key(), 'line', '共通の原文');
    b.data.merge(a.wire);
    b.translations.saveOcr(_key(), [_block()]);
    a.translations.editSource(_key(), 'line', '甲の修訂');
    b.translations.editSource(_key(), 'line', null);
    final reset = b.wire;
    a.data.merge(reset);
    final candidates = a.translations.correctionCandidates(_key(), 'line');
    expect(candidates, hasLength(2));
    expect(a.translations.correctionHasConflict(_key(), 'line'), isTrue);
    final before = a.db.select('SELECT * FROM translation_regions').single;
    expect(
      () => a.translations.editTranslation(_key(), 'line', '未经核对的改动'),
      throwsA(isA<PersonalDataConflictException>()),
    );
    final after = a.db.select('SELECT * FROM translation_regions').single;
    expect(after['source_revision'], before['source_revision']);
    expect(after['translation_correction'], before['translation_correction']);
    final keep = candidates.singleWhere((row) => !row.deleted);
    a.data.resolve(
      'translation-correction',
      keep.id,
      keep.key,
      expectedToken: a.data.token('translation-correction', keep.id),
    );
    expect(
      a.translations
          .savedCorrections(_key(), engine: _engine)
          .single
          .effectiveSource,
      '甲の修訂',
    );
    b.data.merge(a.wire);
    b.data.merge(reset);
    expect(
      b.translations
          .savedCorrections(_key(), engine: _engine)
          .single
          .effectiveSource,
      '甲の修訂',
    );
    expect(b.translations.correctionHasConflict(_key(), 'line'), isFalse);
  });

  test(
    'remote changes invalidate editor snapshot and in-flight machine source',
    () {
      final a = peer(), b = peer();
      for (final p in [a, b]) p.translations.saveOcr(_key(), [_block()]);
      a.translations.editSource(_key(), 'line', '最初の原文');
      b.data.merge(a.wire);
      final draft = b.translations.correctionToken(_key(), 'line');
      final pending = b.translations.entries(_key(), engine: _engine).single;
      b.translations.readOcr(_key());
      expect(b.translations.correctionToken(_key(), 'line'), draft);
      a.translations.editSource(_key(), 'line', '新しい原文');
      b.data.merge(a.wire);
      final currentToken = b.translations.correctionToken(_key(), 'line');
      expect(
        () => b.translations.editTranslation(
          _key(),
          'line',
          '旧草稿',
          expectedToken: draft,
        ),
        throwsA(isA<PersonalDataConflictException>()),
      );
      expect(b.translations.correctionToken(_key(), 'line'), currentToken);
      expect(
        b.translations.saveTranslation(
          _key(),
          'line',
          expectedSourceRevision: pending.sourceRevision,
          engine: _engine,
          text: '迟到的旧机器译文',
        ),
        isFalse,
      );
      expect(b.db.select('SELECT * FROM translation_machine_cache'), isEmpty);
      expect(
        b.translations
            .savedCorrections(_key(), engine: _engine)
            .single
            .effectiveSource,
        '新しい原文',
      );
    },
  );

  test('source reset keeps explicitly retained translation marked stale', () {
    final a = peer(), b = peer();
    a.translations.saveOcr(_key(), [_block()]);
    a.translations.editSource(_key(), 'line', 'こんばんは');
    a.translations.editTranslation(_key(), 'line', '晚上好');
    a.translations.editSource(_key(), 'line', null);
    b.data.merge(a.wire);
    final copy = b.translations
        .savedCorrections(_key(), engine: _engine)
        .single;
    expect(copy.effectiveSource, 'こんにちは');
    expect(copy.translationCorrection, '晚上好');
    expect(copy.translationIsStale, isTrue);
  });

  test(
    'cache eviction and fresh OCR do not delete or bulk-export human work',
    () {
      final a = peer();
      a.translations.saveOcr(_key(), [_block()]);
      a.translations.editSource(_key(), 'line', '保留の修訂');
      final token = a.data.allVersions().single.key;
      a.translations.saveOcr(_key(), [
        _block(id: 'different-box', text: '新检测'),
      ]);
      a.translations.clearMachineCaches();
      expect(a.data.allVersions().single.key, token);
      expect(
        a.translations
            .savedCorrections(_key(), engine: _engine)
            .single
            .effectiveSource,
        '保留の修訂',
      );
      expect(a.db.select('SELECT * FROM translation_regions'), hasLength(1));
    },
  );

  test('budget failure rolls back correction and source revision together', () {
    final a = peer(maximumVersions: 1);
    a.translations.saveOcr(_key(), [_block(), _block(id: 'second')]);
    a.translations.editSource(_key(), 'line', '先の修訂');
    final before = a.translations
        .entries(_key(), engine: _engine)
        .singleWhere((row) => row.block.id == 'second');
    expect(
      () => a.translations.editSource(_key(), 'second', '容量外の修訂'),
      throwsA(isA<FormatException>()),
    );
    final after = a.translations
        .entries(_key(), engine: _engine)
        .singleWhere((row) => row.block.id == 'second');
    expect(after.sourceCorrection, isNull);
    expect(after.sourceRevision, before.sourceRevision);
    expect(a.data.allVersions(), hasLength(1));
  });

  test(
    'mismatched source and unapproved fields reject complete incoming data',
    () {
      final a = peer(), b = peer();
      a.translations.saveOcr(_key(), [_block()]);
      a.translations.editSource(_key(), 'line', '本人の原文');
      final original = a.wire.single;
      for (final value in [
        {...original.value!, 'pageId': 'guessed-page'},
        {...original.value!, 'endpoint': 'https://private.example'},
        {...original.value!, 'sourceCorrection': null},
        {
          ...original.value!,
          'block': {
            ...original.value!['block'] as Map,
            'engine': 'private-engine',
          },
        },
      ]) {
        final invalid = PersonalDataVersion(
          kind: original.kind,
          id: original.id,
          clock: original.clock,
          updatedAt: original.updatedAt,
          value: value,
        );
        expect(
          () => b.data.merge([original, invalid]),
          throwsA(isA<FormatException>()),
        );
        expect(b.data.allVersions(), isEmpty);
        expect(b.db.select('SELECT * FROM translation_regions'), isEmpty);
      }
      final invalidTombstone = PersonalDataVersion(
        kind: original.kind,
        id: 'hash-only-guess',
        clock: original.clock,
        updatedAt: original.updatedAt,
        value: null,
      );
      expect(
        () => b.data.merge([invalidTombstone]),
        throwsA(isA<FormatException>()),
      );
    },
  );
}
