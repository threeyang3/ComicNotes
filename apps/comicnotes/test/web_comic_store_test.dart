import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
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
      expect(store.position('site', 'book', 'ep', 'v1'), (page: 2, half: null));
      expect(store.sources, isEmpty);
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
