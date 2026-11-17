import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

const system = TranslationEngine(
  id: 'apple',
  model: 'system-v1',
  promptVersion: 'literal-v1',
);
const online = TranslationEngine(
  id: 'chat:example',
  model: 'model',
  promptVersion: 'ja-zh-v1',
);

TranslationOcrKey key({
  String page = 'page-1',
  String digest = 'a',
  String engine = 'vision-revision3',
  NormalizedRect? region,
}) => TranslationOcrKey(
  documentId: const DocumentId('book-id'),
  pageId: PageId(page),
  pageDigest: digest * 64,
  region: region ?? NormalizedRect(0, 0, 1, 1),
  engineVersion: engine,
);

TranslationBlock block({String text = 'こんにちは', String? id}) {
  final rect = NormalizedRect(.6, .1, .9, .3);
  return TranslationBlock(
    id: id ?? translationBlockId(rect),
    text: text,
    region: rect,
    confidence: .8,
  );
}

void main() {
  test('v35 migration preserves existing library data and is idempotent', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    dropTranslationSchema(db);
    db.userVersion = 35;
    db.execute('''INSERT INTO documents
      (id,format,page_count,fingerprint,created_at,updated_at)
      VALUES ('book','cbz',1,'fingerprint','2026-11-17','2026-11-17')''');
    migrateComicNotesDatabase(db);
    migrateComicNotesDatabase(db);
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(db.select('SELECT id FROM documents').single['id'], 'book');
    expect(db.select('SELECT * FROM translation_regions'), isEmpty);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'page bytes, region, OCR settings and engine identities invalidate appropriate caches',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      final first = store.entries(input, engine: system).single;
      expect(
        store.saveTranslation(
          input,
          source.id,
          expectedSourceRevision: first.sourceRevision,
          engine: system,
          text: '你好',
        ),
        isTrue,
      );
      expect(store.readOcr(key(page: 'page-2')), isNull);
      expect(store.readOcr(key(digest: 'b')), isNull);
      expect(store.readOcr(key(engine: 'vision-revision4')), isNull);
      expect(store.readOcr(key(region: NormalizedRect(0, 0, .5, 1))), isNull);
      expect(
        store.entries(input, engine: system).single.effectiveTranslation,
        '你好',
      );
      expect(
        store.entries(input, engine: online).single.effectiveTranslation,
        isNull,
      );
      expect(store.readOcr(input)!.single.text, 'こんにちは');
    },
  );

  test(
    'source correction makes old translation stale and rejects late replies',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      final before = store.entries(input, engine: system).single;
      store.saveTranslation(
        input,
        source.id,
        expectedSourceRevision: before.sourceRevision,
        engine: system,
        text: '你好',
      );
      store.editSource(input, source.id, 'こんばんは');
      final after = store.entries(input, engine: system).single;
      expect(after.block.text, 'こんにちは');
      expect(after.effectiveSource, 'こんばんは');
      expect(after.effectiveTranslation, '你好');
      expect(after.translationIsStale, isTrue);
      expect(
        store.saveTranslation(
          input,
          source.id,
          expectedSourceRevision: before.sourceRevision,
          engine: system,
          text: '迟到错误',
        ),
        isFalse,
      );
      expect(
        store.saveTranslation(
          input,
          source.id,
          expectedSourceRevision: after.sourceRevision,
          engine: system,
          text: '晚上好',
        ),
        isTrue,
      );
      expect(
        store.entries(input, engine: system).single.translationIsStale,
        isFalse,
      );
    },
  );

  test(
    'retranslation and provider switch preserve manual source and translation',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      store.editSource(input, source.id, 'やあ');
      store.editTranslation(input, source.id, '嗨');
      final edited = store.entries(input, engine: system).single;
      store.saveTranslation(
        input,
        source.id,
        expectedSourceRevision: edited.sourceRevision,
        engine: system,
        text: '喂',
      );
      store.saveTranslation(
        input,
        source.id,
        expectedSourceRevision: edited.sourceRevision,
        engine: online,
        text: '你好',
      );
      store.saveOcr(input, [block(text: 'OCR 新结果')]);
      final kept = store.entries(input, engine: online).single;
      expect(kept.block.text, 'OCR 新结果');
      expect(kept.effectiveSource, 'やあ');
      expect(kept.effectiveTranslation, '嗨');
      expect(kept.machineTranslation!.text, '你好');
      expect(kept.translationIsStale, isFalse);
      store.editSource(input, source.id, 'おはよう');
      expect(
        store.entries(input, engine: online).single.translationIsStale,
        isTrue,
      );
      store.editTranslation(input, source.id, null);
      expect(
        store.entries(input, engine: online).single.effectiveTranslation,
        '你好',
      );
    },
  );

  test(
    'cache cleanup and re-detection retain human entries with their original boxes',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      store.editTranslation(input, source.id, '人工译文');
      store.clearMachineCaches();
      expect(store.readOcr(input), isNull);
      final saved = store.savedCorrections(input, engine: system).single;
      expect(saved.effectiveTranslation, '人工译文');
      expect(saved.block.region, source.region);
      expect(saved.retainedCorrection, isTrue);
      store.saveOcr(input, [block(id: 'new-box')]);
      final entries = store.entries(input, engine: online);
      expect(entries, hasLength(2));
      expect(entries.last.block.id, source.id);
      expect(entries.last.effectiveTranslation, '人工译文');
      expect(entries.last.retainedCorrection, isTrue);
      store.saveOcr(input, [source]);
      expect(
        store.entries(input, engine: system).single.effectiveTranslation,
        '人工译文',
      );
    },
  );

  test(
    'OCR source replacement invalidates a running request even without manual edits',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      final before = store.entries(input, engine: system).single;
      store.saveOcr(input, [block(text: '新しい原文')]);
      expect(
        store.saveTranslation(
          input,
          source.id,
          expectedSourceRevision: before.sourceRevision,
          engine: system,
          text: '迟到',
        ),
        isFalse,
      );
    },
  );

  test(
    'a full page rediscovers corrections from a previous hand-drawn selection',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final source = block();
      final selection = key(region: NormalizedRect(.5, 0, 1, .4));
      store.saveOcr(selection, [source]);
      store.editSource(selection, source.id, 'やあ');
      store.editTranslation(selection, source.id, '嗨');
      final wholePage = key();
      expect(store.readOcr(wholePage), isNull);
      expect(
        store
            .savedCorrections(wholePage, engine: system)
            .single
            .effectiveTranslation,
        '嗨',
      );
      store.saveOcr(wholePage, [source]);
      final restored = store.entries(wholePage, engine: online).single;
      expect(restored.effectiveSource, 'やあ');
      expect(restored.effectiveTranslation, '嗨');
      expect(restored.retainedCorrection, isFalse);
      final unrelated = key(region: NormalizedRect(0, .5, .3, 1));
      expect(store.savedCorrections(unrelated, engine: system), isEmpty);
      expect(store.entries(unrelated, engine: system), isEmpty);
    },
  );

  test('bounded machine eviction does not delete human corrections', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteTranslationStore(
      db,
      maximumOcrCacheEntries: 1,
      maximumTranslationCacheEntries: 1,
    );
    final source = block();
    final first = key();
    store.saveOcr(first, [source]);
    store.editSource(first, source.id, '保留手改');
    for (var i = 0; i < 3; i++) {
      final input = key(page: 'other-$i');
      store.saveOcr(input, [source]);
      final entry = store.entries(input, engine: system).single;
      store.saveTranslation(
        input,
        source.id,
        expectedSourceRevision: entry.sourceRevision,
        engine: system,
        text: '译文 $i',
      );
    }
    expect(db.select('SELECT * FROM translation_ocr_cache'), hasLength(1));
    expect(db.select('SELECT * FROM translation_machine_cache'), hasLength(1));
    expect(
      store.savedCorrections(first, engine: system).single.effectiveSource,
      '保留手改',
    );
  });

  test(
    'old OS and OCR results stay readable without becoming current cache hits',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final source = block();
      final previous = key();
      store.saveOcr(previous, [source]);
      final entry = store.entries(previous, engine: system).single;
      store.saveTranslation(
        previous,
        source.id,
        expectedSourceRevision: entry.sourceRevision,
        engine: system,
        text: '以前的机器译文',
      );
      final current = key(engine: 'unavailable-on-this-os');
      const changedEngine = TranslationEngine(
        id: 'apple',
        model: 'different-os',
        promptVersion: 'literal-v1',
      );
      final before = db
          .select('SELECT * FROM translation_ocr_cache')
          .map(Map<String, Object?>.from)
          .toList();
      expect(store.readOcr(current), isNull);
      final saved = store.savedResults(current, engine: changedEngine).single;
      expect(saved.block.text, 'こんにちは');
      expect(saved.effectiveTranslation, '以前的机器译文');
      expect(saved.historicalResult, isTrue);
      expect(saved.machineTranslationIsCurrent, isFalse);
      expect(store.readOcr(current), isNull);
      expect(
        db
            .select('SELECT * FROM translation_ocr_cache')
            .map(Map<String, Object?>.from)
            .toList(),
        before,
      );
      store.editTranslation(previous, source.id, '保留人工译文');
      expect(
        store
            .savedResults(current, engine: changedEngine)
            .single
            .effectiveTranslation,
        '保留人工译文',
      );
    },
  );

  test(
    'historical fallback selects one applicable OCR job and matches engines first',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteTranslationStore(db);
      final source = block();
      final rightSelection = key(region: NormalizedRect(.5, 0, 1, .4));
      store.saveOcr(rightSelection, [source]);
      final entry = store.entries(rightSelection, engine: system).single;
      store.saveTranslation(
        rightSelection,
        source.id,
        expectedSourceRevision: entry.sourceRevision,
        engine: system,
        text: '匹配的服务',
      );
      store.saveTranslation(
        rightSelection,
        source.id,
        expectedSourceRevision: entry.sourceRevision,
        engine: online,
        text: '另一个服务',
      );
      final leftSelection = key(region: NormalizedRect(0, .5, .4, 1));
      store.saveOcr(leftSelection, [
        TranslationBlock(
          id: 'left',
          text: '左側',
          region: NormalizedRect(.1, .6, .3, .8),
        ),
      ]);
      final saved = store.savedResults(rightSelection, engine: system);
      expect(saved, hasLength(1));
      expect(saved.single.effectiveTranslation, '匹配的服务');
      expect(saved.single.historicalResult, isTrue);
      expect(store.savedResults(key(digest: 'b'), engine: system), isEmpty);
    },
  );

  test(
    'reopening a temporary database restores OCR, machine and human layers',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'manjian-translation-',
      );
      Database? database;
      addTearDown(() {
        database?.dispose();
        directory.deleteSync(recursive: true);
      });
      final path = '${directory.path}/test.sqlite';
      database = sqlite3.open(path);
      var store = SqliteTranslationStore(database);
      final input = key();
      final source = block();
      store.saveOcr(input, [source]);
      store.editSource(input, source.id, 'やあ');
      final entry = store.entries(input, engine: system).single;
      store.saveTranslation(
        input,
        source.id,
        expectedSourceRevision: entry.sourceRevision,
        engine: system,
        text: '你好',
      );
      store.editTranslation(input, source.id, '嗨');
      database.dispose();
      database = null;
      database = sqlite3.open(path);
      store = SqliteTranslationStore(database);
      final restored = store.entries(input, engine: system).single;
      expect(store.readOcr(input)!.single.text, 'こんにちは');
      expect(restored.effectiveSource, 'やあ');
      expect(restored.machineTranslation!.text, '你好');
      expect(restored.effectiveTranslation, '嗨');
      expect(restored.translationIsStale, isFalse);
    },
  );
}
