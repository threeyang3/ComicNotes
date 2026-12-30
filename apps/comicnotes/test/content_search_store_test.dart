import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/search/content_search_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _live = {'book': 'version-one'};
final _digest = 'a' * 64;
final _whole = NormalizedRect(0, 0, 1, 1);

ContentSearchStore _store({
  bool enabled = true,
  bool trigram = true,
  int units = 2000,
  int bytes = 8 * 1024 * 1024,
}) {
  final database = sqlite3.openInMemory();
  var minute = 0;
  final store = ContentSearchStore(
    database,
    ownsDatabase: true,
    useTrigram: trigram,
    maximumUnits: units,
    maximumTextBytes: bytes,
    now: () => DateTime.utc(2026, 11, 19, 0, minute++),
  );
  if (enabled) store.setEnabled(true);
  addTearDown(store.dispose);
  return store;
}

bool _ocr(
  ContentSearchStore store,
  String text, {
  String page = 'page-0',
  int index = 0,
  String fingerprint = 'version-one',
  String? digest,
  NormalizedRect? region,
  String blockId = 'block',
}) => store.captureOcr(
  documentId: 'book',
  fingerprint: fingerprint,
  pageId: page,
  pageIndex: index,
  pageDigest: digest ?? _digest,
  selection: region ?? _whole,
  blocks: [TranslationBlock(id: blockId, text: text, region: region ?? _whole)],
);

Future<bool> _chapter(ContentSearchStore store, String html, {int index = 0}) =>
    store.captureEpub(
      documentId: 'book',
      fingerprint: 'version-one',
      spineIndex: index,
      href: 'OPS/$index.xhtml',
      title: '第 ${index + 1} 章',
      bytes: Uint8List.fromList(utf8.encode(html)),
    );

void main() {
  test(
    'OCR excerpts follow original offsets and titles follow the active locale',
    () {
      final previous = AppLocale.current;
      addTearDown(() => AppLocale.current = previous);
      AppLocale.current = AppLanguage.zh;
      final store = _store();
      expect(_ocr(store, '${'📚ﾍﾟ' * 90}ﾊﾟﾋﾟﾌﾟ元の文', index: 4), isTrue);
      final hit = store.search('ぱぴぷ', validDocuments: _live).hits.single;
      expect(hit.snippet, contains('ﾊﾟﾋﾟﾌﾟ元の文'));
      expect(hit.title, '第 5 页 · 已识别文字');
      AppLocale.current = AppLanguage.ja;
      expect(hit.title, '5 ページ · 認識テキスト');
    },
  );

  for (final trigram in [true, false]) {
    test('ruby-free text and original excerpts, trigram=$trigram', () async {
      final store = _store(trigram: trigram);
      expect(
        await _chapter(
          store,
          '<ruby>学<rp>（</rp><rt>がっ</rt><rp>）</rp>校<rt>こう</rt></ruby>へ行く。'
          '<ruby><rb>東京</rb><rtc>とうきょう</rtc></ruby>でﾍﾟﾝを買う。',
        ),
        isTrue,
      );
      for (final query in ['学校', '学校へ', '東京で', 'ペン', 'ぺんを', 'ヘ\u309aンを']) {
        final hit = store.search(query, validDocuments: _live).hits.single;
        expect(hit.snippet, contains('学校へ行く。東京でﾍﾟﾝを買う。'));
        expect(hit.unitKey, 'OPS/0.xhtml');
      }
      expect(store.search('がっ', validDocuments: _live).total, 0);
      expect(store.search('とうきょう', validDocuments: _live).total, 0);
    });
  }
  test(
    'v1 keeps opt-in and OCR, reparses unchanged chapter on next capture',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final old = ContentSearchStore(db)..setEnabled(true);
      _ocr(old, 'ﾍﾟﾝを持つ');
      const ruby = '<ruby>学<rt>がっ</rt>校<rt>こう</rt></ruby>へ';
      await _chapter(old, ruby);
      old.dispose();
      db.execute('ALTER TABLE content_search_units DROP COLUMN extractor');
      db.execute(
        "UPDATE content_search_units SET body='学がっ校こうへ' WHERE kind='epub'",
      );
      db.execute('UPDATE content_search_units SET search_text=body');
      db.execute('PRAGMA user_version=1');
      final migrated = ContentSearchStore(db, useTrigram: false);
      expect(migrated.enabled, isTrue);
      expect(migrated.search('ぺんを', validDocuments: _live).total, 1);
      expect(migrated.search('学校へ', validDocuments: _live).total, 0);
      expect(await _chapter(migrated, ruby), isTrue);
      migrated.dispose();
      final reopened = ContentSearchStore(db);
      addTearDown(reopened.dispose);
      expect(reopened.search('学校へ', validDocuments: _live).total, 1);
      expect(reopened.search('がっ', validDocuments: _live).total, 0);
      expect(reopened.search('ペンを', validDocuments: _live).total, 1);
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'index is opt-in, persists locally, and disabling keeps prior results',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'content-search-',
      );
      ContentSearchStore? store;
      try {
        final path = '${directory.path}/content-search.sqlite';
        store = ContentSearchStore.open(path);
        expect(store.enabled, isFalse);
        expect(_ocr(store, '未授权的原文'), isFalse);
        expect(
          await store.captureEpub(
            documentId: '',
            fingerprint: '',
            spineIndex: -1,
            href: '',
            title: '',
            bytes: Uint8List.fromList([255]),
          ),
          isFalse,
          reason: 'Disabled capture never parses received bytes',
        );
        expect(store.lastIssue, isNull);
        store.setEnabled(true);
        _ocr(store, '已收录的原文');
        store.dispose();
        store = ContentSearchStore.open(path);
        expect(store.enabled, isTrue);
        expect(store.search('原文', validDocuments: _live).total, 1);
        store.setEnabled(false);
        expect(_ocr(store, '新内容', page: 'page-1'), isFalse);
        expect(store.search('原文', validDocuments: _live).total, 1);
        store.dispose();
        store = ContentSearchStore.open(path);
        expect(store.enabled, isFalse);
        expect(store.coverage(_live).ocrPages, 1);
      } finally {
        store?.dispose();
        await directory.delete(recursive: true);
      }
    },
  );

  for (final trigram in [true, false]) {
    test(
      'literal queries handle CJK short words and punctuation (trigram=$trigram)',
      () {
        final store = _store(trigram: trigram);
        _ocr(store, '春の雨。危機の春。HELLO\n  world! 100%_ "quoted"');
        for (final query in [
          '春',
          '危機',
          '危機の',
          'HELLO WORLD',
          '%_',
          '100%_',
          '"quoted"',
        ]) {
          expect(
            store.search(query, validDocuments: _live).total,
            1,
            reason: query,
          );
        }
        for (final query in ['不存在', 'hello%world', 'OR nonexistent', '*']) {
          expect(
            store.search(query, validDocuments: _live).total,
            0,
            reason: query,
          );
        }
        expect(store.search(' ', validDocuments: _live).total, 0);
        expect(
          () => store.search('a' * 1001, validDocuments: _live),
          throwsArgumentError,
        );
        expect(
          () => store.search('a', validDocuments: _live, limit: 101),
          throwsArgumentError,
        );
        expect(
          () => store.search('a', validDocuments: _live, offset: -1),
          throwsArgumentError,
        );
      },
    );
  }

  test(
    'only exact current library identities and fingerprints are searchable',
    () {
      final store = _store();
      _ocr(store, '旧版文字');
      expect(store.search('文字', validDocuments: const {}).total, 0);
      expect(
        store.search('文字', validDocuments: {'alias': 'version-one'}).total,
        0,
      );
      expect(
        store.search('文字', validDocuments: {'book': 'version-two'}).total,
        0,
      );
      expect(store.coverage({'book': 'version-two'}).units, 0);
      _ocr(store, '新版文字', fingerprint: 'version-two', page: 'page-1', index: 1);
      expect(store.search('旧版', validDocuments: _live).total, 0);
      final hit = store
          .search('新版', validDocuments: {'book': 'version-two'})
          .hits
          .single;
      expect(hit.documentId, 'book');
      expect(hit.fingerprint, 'version-two');
      expect(hit.pageId, 'page-1');
      expect(hit.pageIndex, 1);
      expect(hit.contentDigest, _digest);
    },
  );

  test(
    'OCR merges explicit regions and replaces corrected or changed page text',
    () {
      final store = _store();
      final left = NormalizedRect(0, 0, .4, .4);
      final right = NormalizedRect(.6, 0, 1, .4);
      _ocr(store, '左侧原文', region: left, blockId: 'left');
      _ocr(store, '右侧原文', region: right, blockId: 'right');
      expect(store.coverage(_live).ocrPages, 1);
      expect(store.search('左侧', validDocuments: _live).total, 1);
      expect(store.search('右侧', validDocuments: _live).total, 1);
      _ocr(store, '人工校正', region: left, blockId: 'left');
      expect(store.search('左侧', validDocuments: _live).total, 0);
      expect(store.search('人工校正', validDocuments: _live).total, 1);
      expect(store.search('右侧', validDocuments: _live).total, 1);
      _ocr(store, '页面已替换', digest: 'b' * 64, region: left, blockId: 'left');
      expect(store.search('人工校正', validDocuments: _live).total, 0);
      expect(store.search('右侧', validDocuments: _live).total, 0);
      expect(
        store.search('页面已替换', validDocuments: _live).hits.single.contentDigest,
        'b' * 64,
      );
      expect(
        store.captureOcr(
          documentId: 'book',
          fingerprint: 'version-one',
          pageId: 'page-0',
          pageIndex: 0,
          pageDigest: 'b' * 64,
          selection: _whole,
          blocks: const [],
        ),
        isTrue,
      );
      expect(store.coverage(_live).units, 0);
    },
  );

  test(
    'bounded chapter extraction excludes markup and never follows resource URLs',
    () async {
      final store = _store();
      expect(
        await _chapter(store, '''<html><head><title>秘密标题</title></head><body>
      <h1>第一章</h1><p>雨夜<span>归来</span> &amp; 雪</p>
      <script>秘密脚本</script><style>秘密样式</style>
      <div hidden>秘密隐藏</div><div aria-hidden="true">秘密区域</div>
      <template>秘密模板</template><noscript>秘密备用</noscript>
      <img src="https://never-fetch.invalid/image.png">
      <a href="https://never-fetch.invalid/next.xhtml">下一章链接</a>
      </body></html>'''),
        isTrue,
      );
      expect(store.search('雨夜归来 & 雪', validDocuments: _live).total, 1);
      expect(store.search('秘密', validDocuments: _live).total, 0);
      final hit = store.search('下一章链接', validDocuments: _live).hits.single;
      expect(hit.kind, ContentSearchKind.epub);
      expect(hit.unitKey, 'OPS/0.xhtml');
      expect(hit.pageIndex, 0);
      expect(store.coverage(_live).epubChapters, 1);
    },
  );

  test(
    'unit and byte budgets evict old observations without truncating a unit',
    () {
      final store = _store(units: 2, bytes: 14);
      _ocr(store, 'first', page: 'first');
      _ocr(store, 'second', page: 'second');
      _ocr(store, 'third', page: 'third');
      expect(store.search('first', validDocuments: _live).total, 0);
      expect(store.coverage(_live).units, 2);
      expect(store.coverage(_live).textBytes, lessThanOrEqualTo(14));
      expect(_ocr(store, 'x' * 15, page: 'third'), isFalse);
      expect(store.search('third', validDocuments: _live).total, 0);
      expect(store.lastIssue, contains('上限'));
      expect(store.search('second', validDocuments: _live).total, 1);
    },
  );

  test(
    'oversize chapter is explicitly skipped and an old chapter is invalidated',
    () async {
      final store = _store();
      await _chapter(store, '<p>旧章节</p>');
      expect(
        await _chapter(
          store,
          'x' * (ContentSearchStore.maximumMarkupBytes + 1),
        ),
        isFalse,
      );
      expect(store.coverage(_live).units, 0);
      expect(store.lastIssue, contains('512 KiB'));
    },
  );

  test(
    'clear, disable and disposal prevent active or queued extraction resurrection',
    () async {
      for (final action in ['clear', 'disable', 'dispose']) {
        final store = _store();
        final active = _chapter(store, '<p>正在收录</p>');
        final queued = _chapter(store, '<p>队列收录</p>', index: 1);
        final secondQueued = _chapter(store, '<p>第二队列</p>', index: 2);
        final overflow = _chapter(store, '<p>超出队列</p>', index: 3);
        expect(await overflow, isFalse);
        switch (action) {
          case 'clear':
            store.clear();
          case 'disable':
            store.setEnabled(false);
          case 'dispose':
            store.dispose();
        }
        expect(await Future.wait([active, queued, secondQueued]), [
          false,
          false,
          false,
        ]);
        expect(store.search('收录', validDocuments: _live).total, 0);
        if (action == 'clear') expect(store.enabled, isTrue);
      }
    },
  );

  test(
    'a forgotten chapter cannot return from pending extraction and duplicate reads share work',
    () async {
      final store = _store();
      await _chapter(store, '<p>已收录旧章</p>');
      final identity = store.search('旧章', validDocuments: _live).hits.single.id;
      final pending = _chapter(store, '<p>待完成的新章</p>');
      final duplicate = _chapter(store, '<p>待完成的新章</p>');
      expect(identical(pending, duplicate), isTrue);
      store.forget(identity);
      expect(await pending, isFalse);
      expect(await duplicate, isFalse);
      expect(store.coverage(_live).units, 0);
      final old = _chapter(store, '<p>迟到的旧章</p>');
      final replacement = _chapter(store, '<p>最近获取的新章</p>');
      expect(await old, isFalse);
      expect(await replacement, isTrue);
      expect(store.search('迟到', validDocuments: _live).total, 0);
      expect(store.search('最近获取', validDocuments: _live).total, 1);
      final beforePause = _chapter(store, '<p>暂停时正在处理</p>');
      store.setEnabled(false);
      store.setEnabled(true);
      final afterPause = _chapter(store, '<p>暂停时正在处理</p>');
      expect(await beforePause, isFalse);
      expect(await afterPause, isTrue);
      expect(store.search('暂停时', validDocuments: _live).total, 1);
    },
  );

  test(
    'FTS rebuild after fallback mutations cannot reuse stale row tokens',
    () {
      final database = sqlite3.openInMemory();
      var store = ContentSearchStore(database)..setEnabled(true);
      try {
        _ocr(store, 'old-token');
        store.dispose();
        store = ContentSearchStore(database, useTrigram: false);
        expect(store.usesTrigram, isFalse);
        _ocr(store, 'new-token');
        expect(store.search('new-token', validDocuments: _live).total, 1);
        store.dispose();
        store = ContentSearchStore(database);
        expect(store.search('old-token', validDocuments: _live).total, 0);
        expect(store.search('new-token', validDocuments: _live).total, 1);
      } finally {
        store.dispose();
        database.dispose();
      }
    },
  );

  test(
    'an existing FTS table with an unavailable tokenizer falls back without losing text',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'content-search-fts-',
      );
      ContentSearchStore? store;
      try {
        final path = '${directory.path}/index.sqlite';
        store = ContentSearchStore.open(path)..setEnabled(true);
        _ocr(store, '原文仍可查询');
        if (!store.usesTrigram) {
          expect(store.search('原文', validDocuments: _live).total, 1);
          return;
        }
        store.dispose();
        // Model opening an existing index on an older SQLite with no tokenizer.
        // This changes only a dedicated test cache, never a user's database.
        final fixture = sqlite3.open(path);
        try {
          // macOS can enable defensive mode by default. This connection
          // exists only to create the incompatible test fixture.
          const sqliteDbConfigDefensive = 1010;
          fixture.config.setIntConfig(sqliteDbConfigDefensive, 0);
          fixture.execute('PRAGMA writable_schema=ON');
          fixture.execute(
            "UPDATE sqlite_master SET sql=replace(sql,'trigram','unavailable_tokenizer') WHERE name='content_search_fts'",
          );
        } finally {
          fixture.dispose();
        }
        store = ContentSearchStore.open(path);
        expect(store.usesTrigram, isFalse);
        expect(store.search('原文仍可', validDocuments: _live).total, 1);
        _ocr(store, '修改后原文');
        expect(store.search('修改后', validDocuments: _live).total, 1);
        expect(store.search('仍可', validDocuments: _live).total, 0);
      } finally {
        store?.dispose();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'paged counts, snippets and removing a result preserve other originals',
    () {
      final store = _store();
      for (var i = 0; i < 3; i++) {
        _ocr(
          store,
          '${'甲' * 70}原文关键词$i${'乙' * 180}',
          page: 'page-$i',
          index: i,
        );
      }
      final page = store.search(
        '关键词',
        validDocuments: _live,
        limit: 1,
        offset: 1,
      );
      expect(page.total, 3);
      expect(page.hits, hasLength(1));
      expect(page.hits.single.pageIndex, 1);
      expect(page.hits.single.snippet, contains('关键词1'));
      expect(page.hits.single.snippet.length, lessThanOrEqualTo(182));
      store.forget(page.hits.single.id);
      expect(store.search('关键词', validDocuments: _live).total, 2);
      expect(store.search('关键词1', validDocuments: _live).total, 0);
      store.clear();
      expect(store.coverage(_live).units, 0);
      expect(store.enabled, isTrue);
    },
  );

  test('common-term paging filters only index hits in a large library', () {
    final store = _store();
    final database = store.database;
    const unitCount = 2000, indexedDocuments = 250, libraryDocuments = 10000;
    const term = '常見原文';
    final body = '$term${' filler' * 580}';
    final bytes = utf8.encode(body).length;
    final identities = _CountingIdentities({
      for (var i = 0; i < libraryDocuments; i++) 'doc-$i': 'version-one',
    });
    final expected = <({String document, int group, int page, int row})>[];
    database.execute('BEGIN');
    final insert = database.prepare('''
      INSERT INTO content_search_units
        (identity,document_id,fingerprint,kind,unit_key,page_index,
         content_digest,title,body,search_text,fragments_json,text_bytes,updated_at)
      VALUES (?,?,'version-one',?,?,?,'fixture','正文',?,?,'[]',?,?)
    ''');
    try {
      for (var i = 0; i < unitCount; i++) {
        final document = 'doc-${i % indexedDocuments}';
        final group = i ~/ 1000;
        final page = i ~/ 500;
        insert.execute([
          'observation-$i',
          document,
          i ~/ indexedDocuments % 2 == 0 ? 'ocr' : 'epub',
          'unit-$i',
          page,
          body,
          body,
          bytes,
          '2026-11-2${group}T00:00:00.000Z',
        ]);
        expected.add((document: document, group: group, page: page, row: i));
      }
      if (store.usesTrigram) {
        database.execute('''INSERT INTO content_search_fts(rowid,body)
          SELECT id,search_text FROM content_search_units''');
      }
      database.execute('COMMIT');
    } finally {
      insert.dispose();
    }
    expected.sort((a, b) {
      final byTime = b.group.compareTo(a.group);
      if (byTime != 0) return byTime;
      final byDocument = a.document.compareTo(b.document);
      if (byDocument != 0) return byDocument;
      final byPage = a.page.compareTo(b.page);
      return byPage == 0 ? a.row.compareTo(b.row) : byPage;
    });

    void checkPage(String query, int offset) {
      identities.lookups = 0;
      final result = store.search(
        query,
        validDocuments: identities,
        offset: offset,
      );
      expect(result.total, expected.length);
      expect(
        result.hits.map((hit) => hit.id),
        expected.skip(offset).take(30).map((row) => 'observation-${row.row}'),
      );
      expect(result.hits.every((hit) => hit.snippet.contains(query)), isTrue);
      expect(identities.lookups, unitCount);
    }

    expect(unitCount * bytes, lessThan(store.maximumTextBytes));
    checkPage(term, 0);
    checkPage(term, 30);
    final coverage = store.coverage(identities);
    expect(coverage.documents, indexedDocuments);
    expect(coverage.ocrPages, 1000);
    expect(coverage.epubChapters, 1000);
    expect(coverage.textBytes, unitCount * bytes);

    identities.remove('doc-0');
    identities['doc-1'] = 'version-two';
    expected.removeWhere(
      (row) => row.document == 'doc-0' || row.document == 'doc-1',
    );
    checkPage(term, 0);
    checkPage('常見', expected.length - 2);
    checkPage(term, expected.length);
    final changed = store.coverage(identities);
    expect(changed.documents, 248);
    expect(changed.units, 1984);
    expect(changed.textBytes, 1984 * bytes);
  });
}

class _CountingIdentities extends MapBase<String, String> {
  _CountingIdentities(this.valuesById);
  final Map<String, String> valuesById;
  int lookups = 0;

  @override
  String? operator [](Object? id) {
    lookups++;
    return valuesById[id];
  }

  @override
  void operator []=(String id, String fingerprint) =>
      valuesById[id] = fingerprint;

  @override
  Iterable<String> get keys => valuesById.keys;

  @override
  String? remove(Object? key) => valuesById.remove(key);

  @override
  void clear() => valuesById.clear();
}
