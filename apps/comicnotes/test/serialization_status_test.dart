import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _wikiLink = 'https://zh.wikipedia.org/wiki/測試漫畫';
const _moeLink = 'https://zh.moegirl.org.cn/測試漫畫';
final _today = DateTime.utc(2026, 11, 9);

String _wikiBox(String field, String value) =>
    '''
<table class="infobox bordered"><tbody>
<tr><th colspan="2">测试作品</th></tr>
<tr><th colspan="2"><a>漫画</a></th></tr>
<tr><th>連載網站</th><td>漫画杂志网站</td></tr>
<tr><th>$field</th><td>$value</td></tr>
<tr><th>冊數</th><td>全7冊</td></tr>
<tr><th colspan="2">電視動畫</th></tr>
<tr><th>播放期間</th><td>2020年1月1日—2020年3月31日</td></tr>
</tbody></table>''';

// Minimal public-field shapes verified on the official articles on 2026-11-09:
// https://zh.wikipedia.org/wiki/風之谷_(漫畫)
// https://zh.wikipedia.org/wiki/SPY×FAMILY間諜家家酒
// https://zh.moegirl.org.cn/魔法骑士
// Moegirl's current info box uses flex divs rather than table rows.
String _moeBox(String status, {String medium = '漫画'}) =>
    '''
<div class="moe-infobox infobox3">
  <div class="infobox-title">测试作品</div>
  <div style="display:flex"><div><span>作者</span></div><div>测试作者</div></div>
  <div style="display:flex"><div><span>连载状态</span></div>
    <div><span>$status</span><sup class="reference">[1]</sup></div></div>
</div>
<p>《测试作品》是测试作者创作的一部$medium，并有漫画、动画等衍生作品。</p>''';

void main() {
  test(
    'Wikipedia manga periods supply status without using anime or releases',
    () {
      final ongoing = WikipediaPublicationParser.parse(
        _wikiBox('出版期間', '2019年3月25日—出版中'),
        today: _today,
      );
      expect(ongoing.serialization?.status, PublicationStatus.ongoing);
      expect(ongoing.serialization?.field, '出版期間');
      final completed = WikipediaPublicationParser.parse(
        _wikiBox('連載期間', '1982年2月號—1994年3月號'),
        today: _today,
      );
      expect(completed.serialization?.status, PublicationStatus.completed);
      expect(completed.ranges, isEmpty);
      for (final (field, value) in [
        ('發售日', '1982年9月25日－1995年1月15日'),
        ('連載期間', '1982年2月號—2099年3月號'),
        ('連載期間', '1993年2月—1995年3月（休止）'),
        ('連載期間', '2023年1月1日—2024年2月31日'),
      ]) {
        expect(
          WikipediaPublicationParser.parse(
            _wikiBox(field, value),
            today: _today,
          ).serialization,
          isNull,
          reason: '$field: $value is not a confirmed serialization status',
        );
      }
    },
  );

  test(
    'Moegirl explicit status handles modern info boxes and rejects novel status',
    () {
      for (final (text, status) in [
        ('已完结', PublicationStatus.completed),
        ('连载中', PublicationStatus.ongoing),
        ('未完结', PublicationStatus.ongoing),
      ]) {
        final parsed = WikipediaPublicationParser.parse(
          _moeBox(text),
          today: _today,
        );
        expect(parsed.serialization?.status, status);
        expect(parsed.serialization?.value, text);
      }
      expect(
        WikipediaPublicationParser.parse(
          _moeBox('已完结', medium: '轻小说'),
          today: _today,
        ).serialization,
        isNull,
      );
      expect(
        WikipediaPublicationParser.parse(
          _moeBox('连载中（休载）'),
          today: _today,
        ).serialization,
        isNull,
      );
      expect(
        WikipediaPublicationParser.parse(
          '<p>动画已经完结，漫画仍在连载。</p><table><tr><td>连载状态</td>'
          '<td>已完结</td></tr></table>',
          today: _today,
        ).serialization,
        isNull,
      );
    },
  );

  test(
    'the primary manga block does not inherit a sequel or nested table status',
    () {
      final html = '''
      <table class="infobox"><tbody>
      <tr><th colspan="2">漫画</th></tr>
      <tr><th>其他</th><td><table><tr><th>連載期間</th>
        <td>2000年1月—2001年1月</td></tr></table></td></tr>
      <tr><th colspan="2">漫画：外传</th></tr>
      <tr><th>連載期間</th><td>2000年1月—連載中</td></tr>
      </tbody></table>''';
      expect(
        WikipediaPublicationParser.parse(html, today: _today).serialization,
        isNull,
      );
    },
  );

  group('shared source adoption', () {
    late Database db;
    late SqliteLibraryCatalog catalog;
    late DiscoveryStore bangumi;
    late _WikiClient wiki;
    late _MoeClient moe;
    late WikipediaPublicationService service;

    setUp(() {
      db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      catalog = SqliteLibraryCatalog(db);
      db.execute(
        'INSERT INTO series (id,title,created_at,updated_at) VALUES (?,?,?,?)',
        ['work', '测试漫画', _today.toIso8601String(), _today.toIso8601String()],
      );
      bangumi = DiscoveryStore(db);
      wiki = _WikiClient();
      moe = _MoeClient();
      service = WikipediaPublicationService(
        db,
        client: wiki,
        moegirlClient: moe,
        now: () => _today,
      );
    });

    PublicationStatus status() =>
        catalog.findSeries(const SeriesId('work'))!.publicationStatus;

    test(
      'confirmed article evidence wins in either refresh order and unlinks fall back',
      () async {
        bangumi.applyMetadata('work', {
          'id': 1,
          'publicationStatus': 'ongoing',
        });
        expect(status(), PublicationStatus.ongoing);
        final preview = await service.preview(_wikiLink);
        expect(
          preview.result.serialization?.status,
          PublicationStatus.completed,
        );
        expect(
          status(),
          PublicationStatus.ongoing,
          reason: 'a preview is not adopted',
        );
        service.save('work', preview);
        expect(status(), PublicationStatus.completed);
        final reopened = WikipediaPublicationService(db);
        final reference = reopened.reference('work')!;
        expect(reference.serialization?.field, '連載期間');
        expect(reference.serialization?.value, '1982年2月號—1994年3月號');
        expect(reference.sourceUri, Uri.parse(_wikiLink));
        bangumi.applyMetadata('work', {
          'id': 1,
          'publicationStatus': 'ongoing',
        });
        expect(status(), PublicationStatus.completed);
        bangumi.applyMetadata('work', {'id': 1, 'publicationStatus': null});
        expect(
          status(),
          PublicationStatus.completed,
          reason: 'unknown Bangumi data cannot erase article evidence',
        );
        bangumi.applyMetadata('work', {
          'id': 1,
          'publicationStatus': 'ongoing',
        });
        service.remove('work');
        expect(status(), PublicationStatus.ongoing);
        bangumi.removeMetadata('work');
        expect(status(), PublicationStatus.unknown);
      },
    );

    test(
      'changing article source and manual refresh update the persisted status',
      () async {
        service.save('work', await service.preview(_wikiLink));
        expect(status(), PublicationStatus.completed);
        service.save('work', await service.preview(_moeLink));
        expect(status(), PublicationStatus.ongoing);
        expect(
          service.reference('work')!.page.source,
          PublicationSource.moegirl,
        );
        moe.state = '已完结';
        moe.revision++;
        await service.refresh('work');
        expect(status(), PublicationStatus.completed);
        expect(service.reference('work')!.serialization?.value, '已完结');
      },
    );

    test(
      'manual ongoing and unknown survive both provider refreshes and unlink',
      () async {
        service.save('work', await service.preview(_wikiLink));
        for (final manual in [
          PublicationStatus.ongoing,
          PublicationStatus.unknown,
        ]) {
          catalog.saveSeries(
            Series(
              id: const SeriesId('work'),
              title: '测试漫画',
              publicationStatus: manual,
            ),
          );
          bangumi.applyMetadata('work', {
            'id': 1,
            'publicationStatus': 'completed',
          });
          wiki.revision++;
          await service.refresh('work');
          expect(status(), manual);
        }
        service.remove('work');
        bangumi.removeMetadata('work');
        expect(status(), PublicationStatus.unknown);
      },
    );
  });
}

class _WikiClient extends WikipediaPublicationClient {
  int revision = 1;
  @override
  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async => WikipediaPage(
    identity: WikipediaPageIdentity(
      pageId: 12,
      title: '測試漫畫',
      uri: Uri.parse(_wikiLink),
    ),
    revision: revision,
    html: _wikiBox('連載期間', '1982年2月號—1994年3月號'),
  );
}

class _MoeClient extends MoegirlPublicationClient {
  int revision = 1;
  String state = '连载中';
  @override
  Future<WikipediaPage> fetch({
    String? link,
    WikipediaPageIdentity? previous,
    CancellationToken? cancellation,
  }) async => WikipediaPage(
    identity: WikipediaPageIdentity(
      pageId: 22,
      title: '測試漫畫',
      uri: Uri.parse(_moeLink),
      source: PublicationSource.moegirl,
    ),
    revision: revision,
    html: _moeBox(state),
  );
}
