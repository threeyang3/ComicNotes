import 'dart:async';
import 'dart:convert';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/web_comics/web_offline_library.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:path/path.dart' as p;
import '../test/fixtures/library_navigation.dart';
import 'dart:io';
import 'package:image/image.dart' as img;
import '../test/support/web_chapter_images.dart';
import 'dart:ui' as ui;

import 'package:comicnotes/features/web_comics/imported_web_source.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_download.dart';
import 'package:comicnotes_core/comicnotes_core.dart' show DocumentId;
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CbzDocument, CancellationController;
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart'
    show BuiltInWebSource, webComicReadsRightToLeft;
import 'package:flutter_test/flutter_test.dart';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MethodCall, rootBundle;
import 'package:integration_test/integration_test.dart';

part 'web_offline_favorites_check.dart';

class _Network extends HttpOverrides {}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  webComicChecks();
}

const _sampleSource = r'''
class Sample extends ComicSource {
  key = 'sample'
  name = '示例网站'
  version = '1'
  settings = {language: {type: 'select', default: '中文', options: [{value:'中文'},{value:'日文'}]}}
  search = {load: async (query, options, page) => {
    const doc = new HtmlDocument('<p><b>漫画</b></p>');
    const title = query + doc.querySelector('b').text;
    doc.dispose();
    return {comics: [new Comic({id: '1', title})], maxPage: 3}
  }}
  comic = {
    loadInfo: async () => new ComicDetails({title:'漫画', originalLanguage:'ja', chapters: new Map([[this.loadSetting('language'), new Map([['c1', '第一话']])]])}),
    loadEp: async () => ({images: ['https://example.org/page1.jpg']}),
    onImageLoad: url => ({url, headers: {Referer:'https://example.org/'}})
  }
}''';

Future<void> _until(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 100 && target.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  expect(target, findsWidgets);
  await tester.pump(const Duration(milliseconds: 350));
}

void webComicChecks() {
  test(
    'incremental website pages keep stable positions and cancel pending reads',
    () async {
      const files = [
        'https://cdn.example.org/first.webp',
        'https://cdn.example.org/second.webp',
      ];
      final pending = Completer<String>();
      var requests = 0;
      final partial = WebComicDocument.website(
        'website:example',
        'work',
        'episode',
        [files.first],
        publishedCount: 2,
        resolve: (page, token) {
          expect(page, 1);
          requests++;
          return pending.future;
        },
      );
      addTearDown(partial.close);
      final complete = WebComicDocument.website(
        'website:example',
        'work',
        'episode',
        files,
        publishedCount: 2,
      );
      addTearDown(complete.close);
      expect(partial.pageCount, 2);
      expect(partial.pageAt(1).id, complete.pageAt(1).id);
      expect(requests, 0);
      final read = partial.readPage(1);
      expect(requests, 1);
      partial.close();
      pending.complete(files.last);
      await expectLater(read, throwsStateError);
    },
  );
  test(
    'loads an imported script, default settings, HTML selectors and grouped chapters',
    () async {
      final dir = await Directory.systemTemp.createTemp('manjian-web-comic-');
      addTearDown(() => dir.delete(recursive: true));
      final session = await ImportedWebSource.open(_sampleSource);
      addTearDown(session.close);
      final store = WebComicStore('${dir.path}/sources.sqlite');
      addTearDown(store.close);
      store.save(session.metadata, _sampleSource);
      expect(store.script('sample'), _sampleSource);
      await session.call('init');
      final found = await session.call('search', ['测试', 1]) as Map;
      expect(found['more'], true);
      expect(found['comics'].single['title'], '测试漫画');
      final details = await session.call('details', ['1']) as Map;
      expect(details['chapters'].single, {
        'id': 'c1',
        'title': '第一话',
        'group': '中文',
      });
      await session.call('settings', [
        {'language': '日文'},
      ]);
      final changed = await session.call('details', ['1']) as Map;
      expect(changed['chapters'].single['group'], '日文');
      final images = await session.call('chapter', ['1', 'c1']) as List;
      final doc = WebComicDocument(session, '1', 'c1', images.cast<String>());
      addTearDown(doc.close);
      expect(doc.pageCount, 1);
      expect(
        (await session.call('image', [images.first, '1', 'c1'])
            as Map)['headers']['Referer'],
        'https://example.org/',
      );
      store.remember('sample', '1', 'c1', '漫画', '第一话', 'version-a', 4);
      expect(store.resume('sample', '1', 'c1', 'version-a'), 4);
      expect(store.resume('sample', '1', 'c1', 'version-b'), 0);
      await expectLater(
        ImportedWebSource.open('class Broken extends ComicSource {}'),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'a built-in override needs confirmation and removal keeps reading history',
    (tester) async {
      final script = _sampleSource.replaceFirst(
        "key = 'sample'",
        "key = 'manga_dex'",
      );
      final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response.add(utf8.encode(script));
        unawaited(request.response.close());
      });
      final store = WebComicStore(null);
      addTearDown(store.close);
      final prefs = ReaderPreferencesStore();
      addTearDown(prefs.dispose);
      store.remember('manga_dex', 'book', 'ep', '书', '章', 'v', 5);
      await HttpOverrides.runWithHttpOverrides(() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: WebComicScreen(
              store: store,
              preferences: prefs,
              appPreferences: const AppPreferences(),
            ),
          ),
        );
        Future<void> attempt() async {
          await tester.tap(find.text('导入书源'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byType(TextField),
            'https://example.org/sample.js',
          );
          await tester.pump();
          await tester.tap(find.text('导入'));
          await _until(tester, find.text('使用本地脚本替代内置书源？'));
          expect(find.textContaining('「示例网站」访问「MangaDex」'), findsOneWidget);
        }

        await attempt();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(store.sources, isEmpty);
        await attempt();
        await tester.tap(find.text('替换'));
        await tester.pumpAndSettle();
        expect(store.script('manga_dex'), script);
        await tester.scrollUntilVisible(find.byTooltip('移除本地脚本'), 160);
        expect(find.text('已保存「MangaDex」的本地脚本'), findsOneWidget);
        await tester.tap(find.byTooltip('移除本地脚本'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移除'));
        await tester.pumpAndSettle();
        expect(store.sources, isEmpty);
        expect(find.text('MangaDex'), findsOneWidget);
        expect(store.lastRead('manga_dex', 'book')!['page'], 5);
      }, ChapterImageFixture(server.port, host: 'example.org'));
    },
  );

  testWidgets(
    'imported source opens from its list through search and chapters into the native reader',
    (tester) async {
      final pixels = img.encodePng(img.Image(width: 32, height: 48));
      final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      addTearDown(() => server.close(force: true));
      var failedPages = 0;
      server.listen((request) {
        if (request.uri.path == '/c2.png') {
          failedPages++;
          request.response.statusCode = 503;
        } else {
          request.response.add(pixels);
        }
        unawaited(request.response.close());
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        const presentation = MethodChannel('comicnotes/reader-presentation');
        final windowEvents = <MethodCall>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(presentation, (call) async {
          windowEvents.add(call);
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(presentation, null),
        );
        final store = WebComicStore(null);
        addTearDown(store.close);
        store.save(
          {'key': 'sample', 'name': '示例网站', 'version': '1'},
          _sampleSource
              .replaceFirst(
                "['c1', '第一话']",
                "['c1', '第一话'], ['c2', '第二话'], ['c3', '第三话']",
              )
              .replaceFirst(
                "loadEp: async () => ({images: ['https://example.org/page1.jpg']})",
                "loadEp: async (_, ep) => ({images:['https://example.org/'+ep+'.png']})",
              ),
        );
        final prefs = ReaderPreferencesStore()
          ..setDefaults(const ReaderPreferences(brightness: .8));
        addTearDown(prefs.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: WebComicScreen(
              store: store,
              preferences: prefs,
              appPreferences: const AppPreferences(),
            ),
          ),
        );

        await tester.scrollUntilVisible(find.text('示例网站'), 160);
        await tester.tap(find.text('示例网站'));
        await tester.pump();
        expect(find.byTooltip('导入书源'), findsNothing);
        expect(find.text('包子漫画'), findsNothing);
        await _until(tester, find.byType(TextField));
        store.remember('other', 'book', 'ch', '别的书源', '第一话', 'v1', 0);
        await tester.tap(find.byTooltip('阅读历史'));
        await tester.pumpAndSettle();
        expect(find.text('还没有在线阅读记录'), findsOneWidget);
        expect(find.text('别的书源'), findsNothing);
        Navigator.pop(tester.element(find.text('还没有在线阅读记录')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '测试');
        await tester.tap(find.byTooltip('搜索'));
        await _until(tester, find.text('测试漫画'));
        await tester.tap(find.text('测试漫画'));
        await _until(tester, find.text('第一话'));
        await tester.tap(find.text('收藏'));
        await tester.pump();
        expect(find.text('已收藏'), findsOneWidget);
        await tester.tap(find.text('第一话'));
        await _until(tester, find.byType(ComicReaderScreen));
        final reader = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(reader.document.pageCount, 1);
        expect(reader.conserveNetwork, isTrue);
        expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
        reader.onPreferencesChanged!(
          const ReaderPreferences(doublePage: true, direction: 'leftToRight'),
        );
        await tester.pump();
        final configured = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(configured.preferences.doublePage, isTrue);
        expect(configured.preferences.direction, 'leftToRight');
        expect(prefs.forSeries('web:sample:1').direction, 'leftToRight');
        expect(configured.nextVolumeTitle, '第二话');
        final readingRoute = ModalRoute.of(
          tester.element(find.byType(ComicReaderScreen)),
        );
        final idleReader = find.byWidgetPredicate(
          (w) => w is ComicReaderScreen && w.volumeLoadingLabel == null,
        );
        configured.onNextVolume!();
        await tester.pump();
        final changing = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(changing.document, same(configured.document));
        expect(changing.volumeLoadingLabel, contains('第二话'));
        changing.onCancelVolume!();
        await _until(tester, idleReader);
        expect(
          tester.widget<ComicReaderScreen>(idleReader).document,
          same(configured.document),
        );
        configured.onNextVolume!();
        await tester.pump();
        await _until(tester, idleReader);
        expect(failedPages, greaterThan(0));
        expect(
          tester.widget<ComicReaderScreen>(idleReader).document,
          same(configured.document),
        );
        configured.onChooseVolume!();
        await _until(tester, find.text('选择章节'));
        await tester.tap(find.widgetWithText(ListTile, '第三话').last);
        await _until(
          tester,
          find.byWidgetPredicate(
            (w) => w is ComicReaderScreen && w.subtitle!.endsWith('第三话'),
          ),
        );
        final third = tester.widget<ComicReaderScreen>(
          find.byType(ComicReaderScreen),
        );
        expect(
          ModalRoute.of(tester.element(find.byType(ComicReaderScreen))),
          same(readingRoute),
        );
        expect(third.fullscreenSession, same(configured.fullscreenSession));
        expect(tester.widget<PageView>(find.byType(PageView)).reverse, isFalse);
        expect(third.previousVolumeTitle, '第二话');
        expect(third.onNextVolume, isNull);
        expect(windowEvents.single.arguments['active'], isTrue);
        final owner = windowEvents.single.arguments['owner'];
        Navigator.of(tester.element(find.byType(ComicReaderScreen))).pop();
        await tester.pumpAndSettle();
        expect(windowEvents.map((call) => call.arguments), [
          {'owner': owner, 'active': true},
          {'owner': owner, 'active': false},
        ]);
        // Start from the aggregate history, including progress predating this UI.
        Navigator.of(
          tester.element(find.byType(Scaffold).last),
        ).popUntil((r) => r.isFirst);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('在线收藏'), -160);
        await tester.tap(find.text('在线收藏'));
        await tester.pumpAndSettle();
        final savedRow = tester.widget<CNMediaRow>(
          find.widgetWithText(CNMediaRow, '测试漫画'),
        );
        expect(savedRow.subtitle, contains('示例网站'));
        expect(savedRow.subtitle, contains('第三话'));
        await tester.tap(find.text('测试漫画'));
        await _until(tester, find.text('已收藏'));
        expect(find.text('章节目录'), findsOneWidget);
        expect(find.byType(ComicReaderScreen), findsNothing);
        Navigator.pop(tester.element(find.text('章节目录')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('在线续读'));
        await _until(tester, find.byType(ComicReaderScreen));
        expect(
          tester
              .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
              .subtitle,
          endsWith('第三话'),
        );
        Navigator.of(
          tester.element(find.byType(ComicReaderScreen)),
        ).popUntil((route) => route.isFirst);
        await tester.pumpAndSettle();
        await tester.tap(find.text('在线收藏'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('取消收藏'));
        await tester.pump();
        expect(find.text('还没有在线收藏'), findsOneWidget);
        Navigator.pop(tester.element(find.text('还没有在线收藏')));
        await tester.pumpAndSettle();
        store.remember('sample', '1', 'c3', '测试漫画', '第三话', 'legacy', 0);
        await tester.tap(find.byTooltip('阅读历史'));
        await tester.pumpAndSettle();
        final record = find.byWidgetPredicate(
          (w) => w is CNMediaRow && w.subtitle!.contains('第三话'),
        );
        expect(record, findsOneWidget);
        await tester.tap(record);
        await _until(tester, find.byType(ComicReaderScreen));
        expect(
          tester
              .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
              .subtitle,
          endsWith('第三话'),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }, ChapterImageFixture(server.port, host: "example.org"));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'an existing Japanese source keeps one entry, its own catalog and reading history',
    (tester) async {
      const id = 'seikaisha_twi4';
      const title = 'ツイ４（星海社）';
      final store = WebComicStore(null);
      addTearDown(store.close);
      final script = _sampleSource
          .replaceFirst("'sample'", "'$id'")
          .replaceFirst('示例网站', title);
      store.save({'key': id, 'name': title, 'version': '1'}, script);
      final preferences = ReaderPreferencesStore();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: WebComicScreen(
            store: store,
            preferences: preferences,
            appPreferences: const AppPreferences(),
          ),
        ),
      );
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text(title));
      await _until(tester, find.text('漫画'));
      expect(store.script(id), script);
      await tester.enterText(find.byType(TextField), '测试');
      await tester.tap(find.byTooltip('搜索'));
      await _until(tester, find.text('测试漫画'));
      await tester.tap(find.text('浏览作品'));
      await _until(tester, find.text('漫画'));
      store.remember(id, '1', 'c1', '已读作品', '第一话', 'a', 4);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除本地脚本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(store.sources, isEmpty);
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text(title));
      await _until(tester, find.text('已读作品'));
      expect(find.text('第一话 · 第 5 页'), findsOneWidget);
      expect(find.text('浏览作品'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  test(
    'built-in MangaDex source searches, lists translations and reads JPEG pages',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = BuiltInWebSource.mangaDex.open();
        addTearDown(session.close);
        await session.call('init');
        final search =
            await session.call('search', ['Joshi Shougakusei no Oujo-sama', 1])
                as Map;
        expect(search['comics'], isNotEmpty);
        final comic =
            (search['comics'] as List).firstWhere(
                  (c) => c['id'] == 'c7a0af34-4d98-4458-a0b2-c977c760d3a7',
                )['id']
                as String;
        const chapter = '3633123a-bf08-44cf-8659-b1ec97d4db75';
        final details = await session.call('details', [comic]) as Map;
        expect(details['originalLanguage'], 'ja');
        final row = (details['chapters'] as List).singleWhere(
          (c) => c['id'] == chapter,
        );
        expect(row['credit'], isNotEmpty);
        final images = (await session.call('chapter', [comic, chapter]) as List)
            .cast<String>();
        final doc = WebComicDocument(session, comic, chapter, images);
        addTearDown(doc.close);
        final first = await doc.readPage(0);
        final second = await doc.readPage(1);
        expect(await doc.readPage(0), same(first));
        expect(first.length, greaterThan(1000));
        expect(second.length, greaterThan(1000));
        // Report transfer sizes without exposing temporary CDN access URLs.
        for (final bytes in [first, second]) {
          final codec = await ui.instantiateImageCodec(bytes);
          final image = (await codec.getNextFrame()).image;
          expect(image.width, greaterThan(100));
          image.dispose();
          codec.dispose();
        }
        debugPrint(
          '${details['title']} · ${row['group']} · ${doc.pageCount} pages · ${first.length} / ${second.length} bytes',
        );
      }, _Network());
    },
    skip: !const bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC'),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'KADOKAWA catalog, pagination, search and first two public episodes',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = BuiltInWebSource.comicEssay.open();
        addTearDown(session.close);
        expect(session.metadata['key'], 'kadokawa_comic_essay');
        final catalog = await session.call('search', ['', 1]) as Map;
        final next = await session.call('search', ['', 2]) as Map;
        expect(catalog['more'], true);
        expect(next['comics'], isNotEmpty);
        expect(
          next['comics'].first['id'],
          isNot(catalog['comics'].first['id']),
        );
        final search = await session.call('search', ['ねことじいちゃん', 1]) as Map;
        final work = (search['comics'] as List).firstWhere(
          (r) => r['id'] == '6',
        );
        expect(
          work['cover'],
          startsWith('https://www.comic-essay.com/archives/'),
        );
        final details = await session.call('details', [work['id']]) as Map;
        expect(details['title'], contains('ねことじいちゃん'));
        final chapters = details['chapters'] as List;
        expect(chapters.length, greaterThan(1));
        for (final row in chapters.take(2)) {
          final images =
              (await session.call('chapter', [work['id'], row['id']]) as List)
                  .cast<String>();
          final doc = WebComicDocument(session, work['id'], row['id'], images);
          try {
            final codec = await ui.instantiateImageCodec(await doc.readPage(0));
            final frame = await codec.getNextFrame();
            expect(frame.image.width, greaterThan(100));
            expect(frame.image.height, greaterThan(100));
            debugPrint(
              "${details['title']} · ${row['title']} · ${frame.image.width}×${frame.image.height}",
            );
            frame.image.dispose();
            codec.dispose();
          } finally {
            doc.close();
          }
        }
      }, _Network());
    },
    skip: !const bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC'),
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'Japanese publisher Twi4 opens two consecutive public episodes',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final session = BuiltInWebSource.twi4.open();
        addTearDown(session.close);
        await session.call('init');
        final results = await session.call('search', ['トモちゃん', 1]) as Map;
        final book = (results['comics'] as List).firstWhere(
          (row) => row['id'] == 'tomochan',
        );
        final details = await session.call('details', [book['id']]) as Map;
        final chapters = (details['chapters'] as List).take(2).toList();
        expect(chapters.map((c) => c['id']), ['0001', '0002']);
        final dir = await Directory.systemTemp.createTemp(
          'manjian-twi4-offline-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/twi4.cbz');
        await downloadWebComic(
          series: details['title'] as String,
          title: '第1至2话',
          temporaryParent: dir,
          chapters: [
            for (final row in chapters)
              WebDownloadChapter(row['id'], row['title']),
          ],
          open: (chapter, token) => WebComicDocument.openSourceChapter(
            session,
            book['id'],
            chapter.id,
            token: token,
            rightToLeft: webComicReadsRightToLeft(
              session.metadata['key'],
              book['title'],
            ),
          ),
          importFile: (path, _, _) async {
            await File(path).copy(file.path);
          },
          token: CancellationController().token,
          onProgress: (_, _, _) {},
        );
        session.close();
        final local = await CbzDocument.open(
          file.path,
          id: const DocumentId('twi4-offline'),
        );
        addTearDown(local.close);
        expect(local.pageCount, 2);
        expect(local.rightToLeft, isTrue);
        expect(local.embeddedComicInfo!.chapters.map((c) => c.pageIndex), [
          0,
          1,
        ]);
        for (var i = 0; i < local.pageCount; i++) {
          final codec = await ui.instantiateImageCodec(await local.readPage(i));
          final image = (await codec.getNextFrame()).image;
          expect(image.width, greaterThan(100));
          expect(image.height, greaterThan(100));
          debugPrint(
            "${chapters[i]['title']} · 离线 CBZ · ${image.width}×${image.height}",
          );
          image.dispose();
          codec.dispose();
        }
      }, _Network());
    },
    skip: !const bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
  _offlineFavoriteChecks();
}
