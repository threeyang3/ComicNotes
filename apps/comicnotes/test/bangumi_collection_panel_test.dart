import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/bangumi_account.dart';
import 'package:comicnotes/features/discovery/bangumi_collection_panel.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('long credits stay readable and retain the publisher tooltip', (
    tester,
  ) async {
    const author = '许辰与一位名字较长的共同作者';
    const publisher = '吉林美术出版社、湖南美术出版社';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 150,
              child: SeriesCredits(author: author, publisher: publisher),
            ),
          ),
        ),
      ),
    );
    final authorText = find.text(author);
    final publisherText = find.text(publisher);
    expect(
      tester.getTopLeft(publisherText).dy,
      greaterThan(tester.getBottomLeft(authorText).dy),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(publisherText));
    await tester.pumpAndSettle();
    expect(find.text('出版社\n$publisher'), findsOneWidget);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'community tag settings react to whether personal tags are present',
    (tester) async {
      var collectionRequests = 0;
      var status = 3;
      final account = (await tester.runAsync(() async {
        final value = await _signedInAccount(() {
          collectionRequests++;
          return {
            'tags': ['甲', '乙', '个人三', '个人四', '个人五', '个人六'],
            'vol_status': 3,
            'ep_status': 22,
            'type': status,
          };
        });
        addTearDown(value.dispose);
        await value.collection(101);
        return value;
      }))!;
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);

      final panel = MaterialApp(
        home: Scaffold(
          body: BangumiCollectionPanel(
            account: account,
            subjectId: 101,
            communityTags: const ['甲', '社区特有', '社区三', '社区四', '社区五', '社区六'],
            appPreferences: preferences,
          ),
        ),
      );
      await tester.pumpWidget(panel);
      await tester.pumpAndSettle();
      final firstColor = tester.widget<Text>(find.text('甲')).style!.color;
      expect(
        tester.widget<Text>(find.text('乙')).style!.color,
        isNot(firstColor),
      );
      expect(find.textContaining('已读 3 卷'), findsNothing);
      expect(find.text('收藏'), findsNothing);
      preferences.setSeriesReadingStatusSource(
        SeriesReadingStatusSource.bangumi,
      );
      await tester.pumpAndSettle();
      expect(find.text('在读 · 已读 3 卷 · 已读 22 话'), findsOneWidget);
      expect(find.text('收藏'), findsNothing);
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysShow);
      await tester.pumpAndSettle();
      expect(find.text('社区特有'), findsOneWidget);
      expect(find.text('个人六'), findsOneWidget);
      expect(find.text('社区六'), findsNothing);
      preferences.setCommunityTagLimit(CommunityTagLimit.all);
      await tester.pumpAndSettle();
      expect(find.text('社区六'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('甲').first).style!.color,
        firstColor,
      );
      final communityColor = tester
          .widget<Text>(find.text('社区特有'))
          .style!
          .color;
      expect(
        tester.widget<Text>(find.text('甲').last).style!.color,
        communityColor,
      );
      expect(communityColor, isNot(firstColor));
      expect(collectionRequests, 1);

      status = 2;
      await tester.runAsync(() => account.collection(101, refresh: true));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(panel);
      await tester.pumpAndSettle();
      expect(find.text('已读'), findsOneWidget);
      expect(find.textContaining('已读 3 卷'), findsNothing);
      expect(find.textContaining('已读 22 话'), findsNothing);
      expect(find.text('收藏'), findsNothing);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysHide);
      await tester.pumpAndSettle();
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      await account.signOut();
      await tester.pumpAndSettle();
      expect(find.text('乙'), findsNothing);
      expect(find.text('社区'), findsNothing);
      expect(find.text('社区特有'), findsNothing);

      preferences.setCommunityTagVisibility(CommunityTagVisibility.automatic);
      await tester.pumpAndSettle();
      expect(find.text('社区特有'), findsOneWidget);
    },
  );

  testWidgets('series details display the chosen count in Bangumi tag order', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('series-tags-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final preferences = AppPreferencesStore();
    addTearDown(preferences.dispose);
    final catalog = SqliteLibraryCatalog(db);
    const seriesId = SeriesId('series');
    catalog.add(
      LibraryEntry(
        series: Series(id: seriesId, title: 'Series'),
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: seriesId,
          title: 'Volume 1',
        ),
        document: Document(
          id: const DocumentId('file'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    const tags = ['奇幻', '冒险', '群像', '公路', '友情', '战争', '人性', '音乐', '治愈'];
    final store = DiscoveryStore(db);
    store.applyMetadata(seriesId.value, {'id': 101, 'tags': tags});
    final model = ComicDiscovery(
      store: store,
      registry: SourceRegistry([]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: BangumiMetadataProvider(store, directory.path),
    );
    addTearDown(model.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeriesMetadataTagsPanel(
            model: model,
            seriesId: seriesId.value,
            appPreferences: preferences,
          ),
        ),
      ),
    );

    Iterable<String?> visibleTags() => tester
        .widgetList<Text>(
          find.byWidgetPredicate(
            (widget) => widget is Text && tags.contains(widget.data),
          ),
        )
        .map((widget) => widget.data);

    expect(visibleTags(), tags.take(5));
    preferences.setCommunityTagLimit(CommunityTagLimit.eight);
    await tester.pump();
    expect(visibleTags(), tags.take(8));
    preferences.setCommunityTagLimit(CommunityTagLimit.all);
    await tester.pump();
    expect(visibleTags(), tags);
    preferences.setCommunityTagVisibility(CommunityTagVisibility.alwaysHide);
    await tester.pump();
    expect(visibleTags(), isEmpty);
    expect(store.metadata(seriesId.value)?['tags'], tags);
  });

  testWidgets('series rating can use the cached personal score', (
    tester,
  ) async {
    var personalRating = 9;
    var collectionRequests = 0;
    final account = (await tester.runAsync(
      () => _signedInAccount(() {
        collectionRequests++;
        return {'rate': personalRating};
      }),
    ))!;
    final directory = Directory.systemTemp.createTempSync('series-rating');
    addTearDown(() => directory.deleteSync(recursive: true));
    final preferencesFile = File('${directory.path}/preferences.json');
    final preferences = AppPreferencesStore(file: preferencesFile);
    addTearDown(preferences.dispose);
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db);
    final series = Series(id: const SeriesId('series'), title: 'Series');
    catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: 'Volume 1',
        ),
        document: Document(
          id: const DocumentId('file'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    final store = DiscoveryStore(db);
    store.applyMetadata(series.id.value, {
      'id': 101,
      'score': 8.2,
      'votes': 1284,
    });
    final model = ComicDiscovery(
      store: store,
      registry: SourceRegistry([]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: BangumiMetadataProvider(store, directory.path),
      bangumiAccount: account,
    );
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeriesMetadataPanel(
            model: model,
            seriesId: series.id.value,
            title: series.title,
            appPreferences: preferences,
          ),
        ),
      ),
    );
    expect(find.text('8.2'), findsOneWidget);
    expect(find.text('1284 人评分'), findsNothing);
    expect(find.byTooltip('选择评分来源'), findsNothing);
    expect(collectionRequests, 0);

    await tester.runAsync(() => account.collection(101));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择评分来源'));
    await tester.pumpAndSettle();
    expect(find.text('社区评分'), findsOneWidget);
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<SeriesRatingSource>, '我的评分'),
    );
    await tester.pumpAndSettle();
    expect(find.text('9'), findsOneWidget);
    expect(find.text('8.2'), findsNothing);
    expect(find.text('我的'), findsNothing);
    expect(find.byTooltip('选择评分来源'), findsOneWidget);
    expect(collectionRequests, 1);
    final reopened = AppPreferencesStore(file: preferencesFile);
    addTearDown(reopened.dispose);
    expect(reopened.value.seriesRatingSource, SeriesRatingSource.personal);

    personalRating = 0;
    await tester.runAsync(() => account.collection(101, refresh: true));
    await tester.pumpAndSettle();
    expect(find.text('8.2'), findsOneWidget);
    expect(find.byTooltip('选择评分来源'), findsNothing);
    expect(preferences.value.seriesRatingSource, SeriesRatingSource.personal);
    expect(collectionRequests, 2);
  });
}

Future<BangumiAccount> _signedInAccount(
  Map<String, dynamic> Function() collection,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    request.response.headers.contentType = ContentType.json;
    switch (request.uri.path) {
      case '/v0/me':
        request.response.write(jsonEncode({'id': 1, 'username': 'reader'}));
      case '/v0/users/reader/collections/101':
        request.response.write(
          jsonEncode({'subject_id': 101, ...collection()}),
        );
      default:
        request.response.statusCode = HttpStatus.notFound;
    }
    request.response.close();
  });
  final account = HttpOverrides.runWithHttpOverrides(
    () => BangumiAccount(
      credentials: _Credentials(),
      apiBase: Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
    ),
    _FixtureHttpOverrides(),
  );
  await account.signIn('test-token');
  return account;
}

class _FixtureHttpOverrides extends HttpOverrides {}

class _Credentials implements CredentialStore {
  @override
  Future<void> delete(String reference) async {}

  @override
  Future<CredentialBundle?> read(String reference) async => null;

  @override
  Future<void> write(String reference, CredentialBundle bundle) async {}
}
