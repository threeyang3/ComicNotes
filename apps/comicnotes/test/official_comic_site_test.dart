import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'old history reconstructs the specific chapter without mixing works',
    () {
      const site = OfficialComicSite.baozi;
      final old = site.historyChapter('first', '0_1_2.html', null)!;
      expect(old.path, '/comic/chapter/first/0_1_2.html');
      final mirror = old.replace(host: 'www.twmanga.com');
      expect(site.historyChapter('first', '0_1_2.html', mirror), mirror);
      expect(
        site.historyChapter('other', '0_1_2.html', mirror)?.path,
        '/comic/chapter/other/0_1_2.html',
      );
      expect(site.historyChapter('first', 'broken', null), isNull);
      expect(
        OfficialComicSite.copyManga.historyChapter('work', 'a1-b2', null)?.path,
        '/comic/work/chapter/a1-b2',
      );
    },
  );
  test('Japanese labels are matched as source categories', () {
    for (final label in ['推薦日漫', '日本漫畫', '地区： 日本']) {
      expect(OfficialComicSite.isJapaneseCategory(label), isTrue);
    }
    for (final label in ['推荐国漫', '作者：日本桥', '日本旅行记']) {
      expect(OfficialComicSite.isJapaneseCategory(label), isFalse);
    }
  });
  test(
    'Baozi directory redirects, saved filenames and HTML parts identify the same chapter',
    () {
      const site = OfficialComicSite.baozi;
      const expected = (comic: 'work', episode: '0_12');
      for (final url in [
        'https://www.baozimh.com/user/page_direct?comic_id=work&section_slot=0&chapter_slot=12',
        'https://www.baozimh.com/comic/chapter/work/0_12.html',
        'https://www.twmanga.com/comic/chapter/work/0_12_2.html#p=10',
        'https://www.twbzmg.com/comic/chapter/work/0_12.html',
      ]) {
        expect(site.catalogIdentity(Uri.parse(url)), expected);
      }
      expect(site.catalogEpisode('0_12_2.html'), expected.episode);
      for (final bad in ['0_x.html', '0_1_1_2.html']) {
        expect(
          site.catalogIdentity(site.home.resolve('/comic/chapter/work/$bad')),
          isNull,
        );
      }
      expect(
        site.catalogIdentity(
          site.home.resolve(
            '/user/page_direct?comic_id=work&section_slot=x&chapter_slot=12',
          ),
        ),
        isNull,
      );
      expect(
        site.catalogIdentity(
          Uri.https('example.org', '/comic/chapter/work/0_12.html'),
        ),
        isNull,
      );
    },
  );

  test(
    'CopyManga keeps its chapter id across catalog mirrors and page fragments',
    () {
      const site = OfficialComicSite.copyManga;
      final uri = Uri.parse(
        'https://www.copy4000.com/comic/work/chapter/abc-123/#p=3',
      );
      expect(site.catalogIdentity(uri), (comic: 'work', episode: 'abc-123'));
      expect(site.chapter(uri)?.fragment, 'p=3');
      expect(site.sourceKey, 'website:copyManga');
      expect(site.catalogIdentity(site.work('work')), isNull);
    },
  );
}
