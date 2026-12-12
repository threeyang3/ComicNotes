import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'bad settings leave usable options and the stored record intact',
    () async {
      final dir = await Directory.systemTemp.createTemp('manjian-settings-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'web.sqlite');
      final store = WebComicStore(path);
      addTearDown(store.close);
      final db = sqlite3.open(path);
      addTearDown(db.dispose);
      for (final saved in ['{broken', 'null', '[]', '{"lang":["zh"]}']) {
        db.execute('INSERT OR REPLACE INTO settings VALUES(?,?)', [
          'id',
          saved,
        ]);
        final choices = store.settings('id');
        expect(choices, isEmpty);
        choices['lang'] = 'en';
        expect(
          db.select('SELECT choices FROM settings').single['choices'],
          saved,
        );
      }
      db.execute('UPDATE settings SET choices=?', [
        '{"bad":null, "lang":"zh"}',
      ]);
      expect(store.settings('id'), {'lang': 'zh'});
    },
  );

  test('recent and resume agree with history on simultaneous updates', () {
    final store = WebComicStore(null);
    addTearDown(store.close);
    final time = DateTime.utc(2026);
    for (final id in ['1', '2']) {
      store.remember('s', 'work', id, 'book', 'part', 'v', 1, seenAt: time);
    }
    expect(store.history().first.episode, '2');
    expect(store.recent('s').first['episode'], '2');
    expect(store.lastRead('s', 'work')!['episode'], '2');
    expect(store.history().first.chapterUrl, isNull);
  });

  test(
    'favorites survive reopen and source removal, scoped to the saved work',
    () async {
      final dir = await Directory.systemTemp.createTemp('manjian-favorite-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'web.sqlite');
      final site = WebFavorite(
        source: 'website:baozi',
        comic: 'book',
        sourceName: '包子漫画',
        title: '同名作品',
        workUrl: Uri.parse('https://www.twmanga.com/comic/book'),
      );
      const script = WebFavorite(
        source: 'sample',
        comic: 'book',
        sourceName: '示例',
        title: '同名作品',
      );
      final original = WebComicStore(path);
      try {
        original.save({
          'key': 'sample',
          'name': '示例',
          'version': '1',
        }, 'fixture');
        original.favorites
          ..save(site)
          ..save(script)
          ..save(site);
        original.remember(
          script.source,
          script.comic,
          'ep1',
          script.title,
          '第一话',
          'a',
          2,
        );
        original.remember(
          script.source,
          script.comic,
          'ep2',
          script.title,
          '第二话',
          'b',
          7,
        );
        original.remove(script.source);
      } finally {
        original.close();
      }
      final reopened = WebComicStore(path);
      addTearDown(reopened.close);
      expect(reopened.favorites.contains(script), isTrue);
      final entries = reopened.favorites.entries(limit: 4);
      expect(entries.length, 2);
      expect(entries.first.progress?.page, 7);
      expect(entries.first.progress?.episode, 'ep2');
      expect(entries.last.work.workUrl, site.workUrl);
      expect(entries.last.progress, isNull);
      reopened.favorites.remove(script);
      expect(reopened.favorites.contains(script), isFalse);
      expect(reopened.favorites.contains(site), isTrue);
      expect(reopened.history(source: script.source).length, 2);
    },
  );

  test(
    'existing history is indexed and the source list reflects changes',
    () async {
      final dir = await Directory.systemTemp.createTemp('manjian-web-history-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'web-comics.sqlite');
      final db = sqlite3.open(path);
      db.execute(
        'CREATE TABLE history (source TEXT NOT NULL, comic TEXT NOT NULL, episode TEXT NOT NULL, title TEXT NOT NULL, chapter TEXT NOT NULL, version TEXT NOT NULL, page INTEGER NOT NULL, seen INTEGER NOT NULL, PRIMARY KEY(source,comic,episode))',
      );
      db.execute(
        "INSERT INTO history VALUES('site','book','ep','作品','第一话','v1',2,10)",
      );
      db.dispose();

      final store = WebComicStore(path);
      addTearDown(store.close);
      expect(store.recent('site').single['page'], 2);
      expect(store.history().single.title, '作品');
      expect(store.position('site', 'book', 'ep', 'v1'), (page: 2, half: null));
      expect(store.sources, isEmpty);
      store.rememberJapaneseWork('site', 'book');
      final reopened = WebComicStore(path);
      addTearDown(reopened.close);
      expect(reopened.isJapaneseWork('site', 'book'), isTrue);
      expect(reopened.isJapaneseWork('other', 'book'), isFalse);
      store.save({'key': 'site', 'name': '书源', 'version': '1'}, 'first');
      expect(store.sources.single['version'], '1');
      store.save({'key': 'site', 'name': '书源', 'version': '2'}, 'second');
      expect(store.sources.single['version'], '2');
      store.remember('site', 'book', 'ep', '作品', '第一话', 'v1', 5);
      expect(store.recent('site').single['page'], 5);
      store.remove('site');
      expect(store.sources, isEmpty);
      expect(store.resume('site', 'book', 'ep', 'v1'), 5);
      final check = sqlite3.open(path);
      addTearDown(check.dispose);
      expect(
        check.select("PRAGMA index_list('history')").map((r) => r['name']),
        contains('history_recent'),
      );
    },
  );
  test(
    'history pages span sources and homepage snapshots survive a reopen',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'manjian-home-history-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'web.sqlite');
      final writer = WebComicStore(path);
      try {
        for (var i = 0; i < 45; i++) {
          writer.remember(
            'source${i % 2}',
            'comic',
            'ep$i',
            '作品',
            '话$i',
            'v1',
            i,
          );
        }
        writer.remember('source0', 'comic', 'ep0', '作品', '话0', 'v1', 8);
        writer.cacheHome('baozi', 'homepage');
      } finally {
        writer.close();
      }
      final store = WebComicStore(path);
      addTearDown(store.close);
      final head = store.history();
      expect(head.first.episode, 'ep0');
      expect(head.first.page, 8);
      final scoped = store.history(source: 'source1', limit: 7);
      final older = store.history(source: 'source1', before: scoped.last);
      expect([...scoped, ...older].every((r) => r.source == 'source1'), isTrue);
      expect([...scoped, ...older].map((r) => r.episode).toSet().length, 22);
      final tail = store.history(before: head.last);
      expect(tail.length, 5);
      expect([...head, ...tail].map((r) => r.episode).toSet().length, 45);
      expect(store.cachedHome('baozi')?.snapshot, 'homepage');
      expect(store.cachedHome('other'), isNull);
    },
  );
  test(
    'split positions follow the chapter version and continue is scoped to the work',
    () {
      final store = WebComicStore(null);
      addTearDown(store.close);
      final part = Uri.https(
        'www.twmanga.com',
        '/comic/chapter/work/0_1_2.html',
      );
      store.remember(
        'site',
        'work',
        'ep',
        '作品',
        '第一话',
        'v1',
        3,
        half: 1,
        chapterUrl: part,
      );
      store.remember('site', 'other', 'ep', '别作', '上', 'v1', 8);
      expect(store.position('site', 'work', 'ep', 'v1'), (page: 3, half: 1));
      expect(store.position('site', 'work', 'ep', 'v2'), (page: 0, half: null));
      expect(store.lastRead('site', 'work')?['chapter_url'], part.toString());
      store.remember('site', 'work', 'ep', '作品', '第一话', 'v1', 3, half: 0);
      expect(store.position('site', 'work', 'ep', 'v1'), (page: 3, half: 0));
      store.remember('site', 'work', 'ep', '作品', '第一话', 'v1', 4);
      expect(store.position('site', 'work', 'ep', 'v1'), (page: 4, half: null));
    },
  );
}
