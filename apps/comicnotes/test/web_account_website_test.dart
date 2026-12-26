import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:flutter_test/flutter_test.dart';

WebComicStore _store([String? path]) {
  final store = WebComicStore(path);
  addTearDown(store.close);
  return store;
}

void main() {
  // The same work and chapter slugs used by WebComicWebKitLive.swift.
  const copy = 'yuekanshaonvyeqijun';
  const baozi = 'yuanzun-weitianchuanmei_q3py2w';
  const chapter = '9b31c1ca-855d-11ea-a879-00163e0ca5bd';
  final privateUrl = Uri.parse('https://reader.invalid/book?token=private');

  test('three website identities round-trip without links or scripts', () {
    final a = _store(), b = _store();
    final works = <OfficialComicSite, WebFavorite>{};
    for (final site in OfficialComicSite.values) {
      final comic = site.isCopyManga ? copy : baozi;
      final episode = site.isCopyManga ? chapter : '0_1.html';
      final work = works[site] = WebFavorite(
        source: site.sourceKey,
        sourceName: site.title,
        comic: comic,
        title: 'Title',
        workUrl: privateUrl,
        cover: privateUrl,
      );
      a.favorites.save(work);
      a.remember(
        site.sourceKey,
        comic,
        episode,
        work.title,
        'Chapter',
        'v',
        12,
        half: 1,
        chapterUrl: privateUrl,
      );
    }
    a.remember('website:baozi', baozi, '0_1_2.html', 'Title', 'Part', 'v', 5);
    a.remember('baozi', baozi, 'part', 'Script', 'Part', 'v', 3);
    final rows = a.accountRows();
    expect(rows, hasLength(8));
    expect(jsonEncode(rows), isNot(contains('private')));
    final legacyIdentifier = RegExp(r'^[a-zA-Z0-9_.-]{0,256}$');
    for (final row in rows) {
      expect(row[1], matches(legacyIdentifier));
      expect(row[2], matches(legacyIdentifier));
      if (row.first == 'read') {
        expect(row[4], matches(legacyIdentifier));
        expect(row[7], matches(legacyIdentifier));
      }
    }
    b.mergeAccountRows(jsonDecode(jsonEncode(rows)) as List);
    expect(b.accountRows(), rows);
    expect(b.history(source: 'baozi').single.title, 'Script');
    for (final entry in b.favorites.entries(limit: 10)) {
      expect(entry.work.cover, isNull);
      expect(entry.work.workUrl, isNull);
    }
    for (final site in OfficialComicSite.values) {
      final work = works[site]!;
      expect(b.favorites.contains(work), isTrue);
      final history = b.history(source: site.sourceKey);
      expect(history, hasLength(site.isCopyManga ? 1 : 2));
      for (final row in history) {
        expect(row.chapterUrl, isNull);
        final target = site.historyChapter(row.comic, row.episode, null)!;
        expect(site.workId(target), work.comic);
        expect(target.pathSegments.last, row.episode);
        expect(target.host, site.homeHost);
        expect(
          b.position(row.source, row.comic, row.episode, 'v'),
          row.page == 12 ? (page: 12, half: 1) : (page: 5, half: null),
        );
      }
      b.favorites.remove(work);
    }
    a.mergeAccountRows(b.accountRows());
    expect(a.favorites.entries(limit: 10), isEmpty);
    expect(a.accountRows(), b.accountRows());
    expect(a.history(), hasLength(5));
  });

  test(
    'older clients can relay rows before upgrading without duplicating or rolling back local edits',
    () {
      final store = _store();
      const work = WebFavorite(
        source: 'website:copyManga',
        sourceName: 'Site',
        comic: copy,
        title: 'Title',
      );
      const old = WebFavorite(
        source: '',
        sourceName: 'Site',
        comic: 'copyManga.$copy',
        title: 'Title',
      );
      store.favorites.save(old);
      store.remember(
        old.source,
        old.comic,
        chapter,
        'Title',
        'Chapter',
        'v',
        3,
        seenAt: DateTime.utc(2025),
      );
      store.remember(
        work.source,
        work.comic,
        chapter,
        'Title',
        'Chapter',
        'v',
        9,
        seenAt: DateTime.utc(2026),
      );
      final snapshot = store.accountRows();
      expect(snapshot, hasLength(2));
      expect(store.history().single.page, 9);
      expect(store.favorites.contains(old), isFalse);
      expect(store.favorites.contains(work), isTrue);
      expect(store.accountRows(), snapshot);
      store.favorites
        ..save(old)
        ..remove(old);
      store.mergeAccountRows(snapshot);
      expect(store.favorites.entries(limit: 10), isEmpty);
      expect(store.accountRows().first.first, 'remove');
      expect(store.accountRows(), hasLength(2));
    },
  );

  test('unsafe website keys cannot become chapter or source addresses', () {
    final store = _store();
    for (final id in ['..', 'a.b', 'a/b', privateUrl.toString(), 'a?token=x']) {
      store.remember('website:copyManga', id, chapter, 't', 'c', 'v', 1);
    }
    store.remember('website:unknown', copy, chapter, 't', 'c', 'v', 1);
    store.remember('website:baozi', baozi, 'malformed', 't', 'c', 'v', 1);
    store.remember('website:copyManga', copy, '0_1.html', 't', 'c', 'v', 1);
    expect(store.accountRows(), isEmpty);
    for (final comic in ['other.book', 'copyManga...', 'baozi.$baozi']) {
      expect(
        () => store.mergeAccountRows([
          ['read', '', comic, 1, chapter, 't', 'c', 'v', 3, null],
        ]),
        throwsFormatException,
      );
    }
  });

  test('private fallback labels stay out of account snapshots and backups', () {
    final dir = Directory.systemTemp.createTempSync('web-account-privacy-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final source = _store('${dir.path}/web.sqlite');
    source.save({
      'key': 'custom',
      'name': 'Site',
      'version': '1',
    }, 'private-script');
    source.saveSettings('custom', {'k': 'private-cookie'});
    source.favorites.save(
      WebFavorite(
        source: 'custom',
        sourceName: 'Bearer private',
        comic: 'a',
        title: privateUrl.toString(),
        workUrl: privateUrl,
      ),
    );
    final labels = [
      'Authorization: Bearer private',
      'cookie=private',
      'javascript:private()',
      '<script>private</script>',
      'file:///private/data',
      r'C:\private\book',
      '/Users/private',
      '//private.example',
      'https%3A%2F%2Fprivate',
      privateUrl.toString(),
    ];
    for (var i = 0; i < labels.length; i++) {
      source.remember('custom', 'a', 'e$i', labels[i], labels[i], 'v', 5);
    }
    source.remember(
      'custom',
      privateUrl.toString(),
      null,
      'private',
      'c',
      'v',
      1,
    );
    final rows = source.accountRows();
    expect(rows, hasLength(labels.length + 1));
    expect(jsonEncode(rows), isNot(contains('private')));
    final target = '${dir.path}/backup.sqlite';
    WebComicBackup.snapshot(source.path!, target, restoring: false);
    expect(
      latin1.decode(File(target).readAsBytesSync()),
      isNot(contains('private')),
    );
    final peer = _store();
    peer.mergeAccountRows([
      ['save', 'custom', 'a', 5, 'cookie=private', '/private'],
      [
        'read',
        'custom',
        'a',
        5,
        'e1',
        'Bearer private',
        'file:///private',
        'v',
        1,
        null,
      ],
    ]);
    expect(peer.history().single.title, isEmpty);
    expect(peer.favorites.entries(limit: 1).single.work.title, isEmpty);
    expect(jsonEncode(peer.accountRows()), isNot(contains('private')));
  });
}
