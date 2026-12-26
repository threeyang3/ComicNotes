import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_comic_ui.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:image/image.dart' as img;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../test/support/web_chapter_images.dart';

Future<void> _waitFor(
  WidgetTester tester,
  String label,
  bool Function() ready,
) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    final errors = tester.widgetList<CNEmptyState>(find.byType(CNEmptyState));
    for (final error in errors) {
      if (error.title.startsWith('无法')) {
        fail('${error.title} · ${error.description ?? label}');
      }
    }
    if (elapsed.elapsed > const Duration(seconds: 50)) {
      throw TimeoutException(label);
    }
    await tester.pump(const Duration(milliseconds: 120));
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
}

Future<void> _tapWhenReady(WidgetTester tester, Finder target) async {
  final visible = target.hitTestable();
  await _waitFor(
    tester,
    target.toString(),
    () => visible.evaluate().length == 1,
  );
  await tester.tap(visible);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('CopyManga waits for populated results or a confirmed empty page', (
    tester,
  ) async {
    final loaded = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: InAppWebView(
          initialData: InAppWebViewInitialData(
            data: '''
        <h4><span id="searchKey">作品</span>（0）</h4>
        <div id="comic"><div class="row"></div><ul class="page-all" hidden>
          <li class="page-all-item active">1</li><li class="page-total">/1000</li>
        </ul></div>
      ''',
          ),
          onLoadStop: (web, _) {
            if (!loaded.isCompleted) loaded.complete(web);
          },
        ),
      ),
    );
    await _waitFor(tester, '搜索模板加载', () => loaded.isCompleted);
    final web = await loaded.future;
    final script = await rootBundle.loadString(
      'assets/web_comics/website_browse.js',
    );
    Future<dynamic> extract() => web.evaluateJavascript(
      source:
          '(() => { const location = new URL("https://www.copy20.com/search?q=test"); return ($script); })()',
    );
    expect(await extract(), isNull);
    await web.evaluateJavascript(
      source: 'document.querySelector(".page-total").textContent = "/0"',
    );
    List items(dynamic result) =>
        jsonDecode(result as String)['sections'][0]['items'] as List;
    expect(items(await extract()), isEmpty);
    await web.evaluateJavascript(
      source: '''
      document.querySelector('.page-total').textContent = '/1';
      document.querySelector('.row').innerHTML =
        '<div class="exemptComic_Item"><div class="exemptComicItem-txt"><a href="https://www.copy20.com/comic/test"><p class="twoLines">作品</p></a></div></div>';
    ''',
    );
    expect(items(await extract()).single['title'], '作品');
  });

  testWidgets('a work page exposes its web view only after explicit fallback', (
    tester,
  ) async {
    const site = OfficialComicSite.baozi;
    final work = site.work('native-view-test');
    final store = WebComicStore(null);
    final preferences = ReaderPreferencesStore();
    addTearDown(store.close);
    addTearDown(preferences.dispose);
    final created = Completer<InAppWebViewController>();
    await tester.pumpWidget(
      MaterialApp(
        home: OfficialComicReader(
          site: site,
          store: store,
          start: work,
          preferences: preferences,
          appPreferences: const AppPreferences(),
          onWebViewCreated: (controller) {
            if (!created.isCompleted) created.complete(controller);
          },
        ),
      ),
    );
    expect(find.byType(InAppWebView), findsNothing);
    await _waitFor(tester, '后台网页启动', () => created.isCompleted);
    final controller = await created.future;
    await controller.loadData(
      data: '<p>此页没有可读取的作品目录</p>',
      baseUrl: WebUri.uri(work),
    );
    expect(
      await controller.evaluateJavascript(
        source: 'innerWidth > 0 && innerHeight > 0',
      ),
      isTrue,
    );
    final fallback = find.text('查看原网页');
    await _waitFor(tester, '原网页入口', () => fallback.evaluate().isNotEmpty);
    expect(
      await controller.evaluateJavascript(
        source:
            "getComputedStyle(document.documentElement).opacity === '0' && innerWidth > 0",
      ),
      isTrue,
    );
    expect(find.byType(InAppWebView), findsNothing);
    await tester.tap(fallback);
    await tester.pump();
    expect(find.byType(InAppWebView), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'stale homepage cards remain usable until the native refresh replaces them',
    (tester) async {
      const site = OfficialComicSite.baozi;
      final dir = await Directory.systemTemp.createTemp(
        'manjian-home-refresh-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/cache.sqlite';
      final store = WebComicStore(path);
      addTearDown(store.close);
      store.cacheHome(
        site.name,
        jsonEncode({
          'url': site.home.toString(),
          'nav': [],
          'param': 'q',
          'sections': [
            {
              'title': '最近更新',
              'items': [
                {'url': site.work('cached-test').toString(), 'title': '缓存作品'},
              ],
            },
          ],
        }),
      );
      final db = sqlite3.open(path);
      db.execute('UPDATE website_home_cache SET updated=0');
      db.dispose();
      final preferences = ReaderPreferencesStore();
      addTearDown(preferences.dispose);
      final started = Completer<InAppWebViewController>();
      await tester.pumpWidget(
        MaterialApp(
          home: OfficialComicReader(
            site: site,
            start: site.home,
            store: store,
            preferences: preferences,
            appPreferences: const AppPreferences(),
            onWebViewCreated: started.complete,
          ),
        ),
      );
      expect(find.text('缓存作品'), findsOneWidget);
      expect(find.text('正在读取网站内容…'), findsNothing);
      await _waitFor(tester, '后台刷新开始', () => started.isCompleted);
      final web = await started.future;
      await web.loadData(
        baseUrl: WebUri.uri(site.home),
        data: '''
        <div class="catalog-head"><h2>最近更新</h2></div>
        <div><div class="comics-card"><a class="comics-card__poster" href="/comic/new-test" title="新到作品"></a></div></div>
      ''',
      );
      await _waitFor(tester, '原生列表更新', () {
        expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
        return find.text('新到作品').evaluate().isNotEmpty;
      });
      expect(find.text('缓存作品'), findsNothing);
      expect(store.cachedHome(site.name)?.snapshot, contains('新到作品'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a translated work directory loads in a native route and retains its region',
    (tester) async {
      const site = OfficialComicSite.copyManga;
      final work = site.work('directory-test');
      final store = WebComicStore(null);
      final preferences = ReaderPreferencesStore();
      addTearDown(store.close);
      addTearDown(preferences.dispose);
      final created = Completer<InAppWebViewController>();
      await tester.pumpWidget(
        MaterialApp(
          home: OfficialComicReader(
            site: site,
            start: work,
            store: store,
            preferences: preferences,
            appPreferences: const AppPreferences(),
            onWebViewCreated: created.complete,
          ),
        ),
      );
      expect(find.text('正在读取网站内容…'), findsOneWidget);
      expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
      await _waitFor(tester, '后台目录启动', () => created.isCompleted);
      final web = await created.future;
      await web.loadData(
        baseUrl: WebUri.uri(work),
        data: '''
      <ul><li><h6 title="译名">译名</h6></li>
        <li><span class="comicParticulars-right-txt">地区：日本</span></li></ul>
      <div class="table-default"><div class="tab-pane" id="全部">
        <a href="/comic/directory-test/chapter/a1">第一话</a>
      </div></div>
    ''',
      );
      await _waitFor(tester, '原生作品目录', () {
        expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
        return find.text('章节目录').evaluate().isNotEmpty;
      });
      expect(find.text('第一话'), findsWidgets);
      expect(store.isJapaneseWork(site.sourceKey, 'directory-test'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an incremental chapter keeps its website out of the reader toolbar and margins',
    (tester) async {
      const site = OfficialComicSite.copyManga;
      final chapter = site.home.resolve('/comic/test/chapter/abc');
      final store = WebComicStore(null);
      final preferences = ReaderPreferencesStore()
        ..setDefaults(
          const ReaderPreferences(doublePage: true, coverAlone: false),
        );
      addTearDown(store.close);
      addTearDown(preferences.dispose);
      final image = img.encodePng(img.Image(width: 320, height: 480));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pageRequests = <String, int>{};
      server.listen((request) {
        pageRequests.update(request.uri.path, (n) => n + 1, ifAbsent: () => 1);
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(image);
        unawaited(request.response.close());
      });
      final previous = HttpOverrides.current;
      HttpOverrides.global = ChapterImageFixture(server.port);
      addTearDown(() => HttpOverrides.global = previous);

      final created = Completer<InAppWebViewController>();
      await tester.pumpWidget(
        CNWindowGlassScope(
          enabled: true,
          child: MaterialApp(
            theme: CNTheme.light(),
            home: OfficialComicReader(
              site: site,
              start: chapter,
              store: store,
              preferences: preferences,
              appPreferences: const AppPreferences(
                readerControlsAutoHideSeconds: 60,
              ),
              onWebViewCreated: (web) {
                if (!created.isCompleted) created.complete(web);
              },
            ),
          ),
        ),
      );
      await _waitFor(tester, '后台章节启动', () => created.isCompleted);
      expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
      final web = await created.future;
      await web.loadData(
        baseUrl: WebUri.uri(chapter),
        data: '''
      <title>排版测试 - 第一话 - 网站</title>
      <style>.comicContent-list li { height: 46vh; }</style>
      <span class="comicCount">10</span><ul class="comicContent-list"></ul>
      <script>
        const list = document.querySelector('ul');
        function addPage(i) {
          list.insertAdjacentHTML('beforeend', '<li><img data-src="https://test.mangafunb.fun/'+i+'.png"></li>');
        }
        for (let i=0; i<6; i++) addPage(i);
        let reachedEnd = false;
        addEventListener('scroll', () => {
          if (list.children.length !== 6) return;
          if (scrollY + innerHeight >= document.scrollingElement.scrollHeight - 2) reachedEnd = true;
          else if (reachedEnd) { for (let i=6; i<10; i++) addPage(i); }
        });
      </script>
    ''',
      );
      final reader = find.byType(ComicReaderScreen);
      final viewport = find.byKey(const ValueKey('reader-trackpad'));
      await _waitFor(
        tester,
        '原生双页首屏',
        () =>
            reader.evaluate().isNotEmpty &&
            find
                    .byWidgetPredicate((w) => w is RawImage && w.image != null)
                    .evaluate()
                    .length >=
                2 &&
            ModalRoute.of(tester.element(reader))?.animation?.isCompleted ==
                true,
      );
      expect(ModalRoute.of(tester.element(reader))!.opaque, isTrue);
      expect(find.byTooltip('网站首页'), findsNothing);
      expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
      expect(find.byTooltip('阅读'), findsOneWidget);
      await _waitFor(
        tester,
        '下一组双页已预读',
        () =>
            pageRequests.containsKey('/2.png') &&
            pageRequests.containsKey('/3.png'),
      );
      final doc = tester.widget<ComicReaderScreen>(reader).document;
      await Future.wait([doc.readPage(2), doc.readPage(3)]);
      expect(pageRequests['/2.png'], 1);
      expect(pageRequests['/3.png'], 1);
      final rect = tester.getRect(viewport);
      expect(rect.top, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(find.byTooltip('阅读'), findsNothing);
      expect(find.byTooltip('网站首页'), findsNothing);
      expect(tester.getRect(viewport), rect);
      final document = tester.widget<ComicReaderScreen>(reader).document;
      expect(await document.readPage(9), orderedEquals(image));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(find.byTooltip('阅读'), findsOneWidget);
      expect(tester.getRect(viewport), rect);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final site in OfficialComicSite.values) {
    testWidgets(
      '${site.title} searches its native cards, opens the chapter directory and returns',
      (tester) async {
        final store = WebComicStore(null, importDownload: (_, _, _) async {});
        final preferences = ReaderPreferencesStore();
        addTearDown(store.close);
        addTearDown(preferences.dispose);
        var browsers = 0;
        final firstOpen = Stopwatch()..start();
        Widget home() => MaterialApp(
          theme: CNTheme.light(),
          home: OfficialComicReader(
            site: site,
            store: store,
            preferences: preferences,
            appPreferences: const AppPreferences(),
            start: site.home,
            onWebViewCreated: (_) => browsers++,
          ),
        );
        await tester.pumpWidget(home());
        Future<void> until(Finder finder) =>
            _waitFor(tester, finder.describeMatch(Plurality.many), () {
              expect(find.byType(InAppWebView), findsNothing);
              return finder.evaluate().isNotEmpty;
            });
        void expectNativeLoading() {
          expect(find.text('正在读取网站内容…'), findsOneWidget);
          expect(find.byType(InAppWebView), findsNothing);
          expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
        }

        expectNativeLoading();
        final cards = find.byType(
          site == OfficialComicSite.baozi ? WebComicMediaRow : CNPosterCard,
        );
        String firstTitle() => site == OfficialComicSite.baozi
            ? tester.widget<WebComicMediaRow>(cards.first).title
            : tester.widget<CNPosterCard>(cards.first).title;
        await until(cards);
        firstOpen.stop();
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        final first = firstTitle();
        await tester.pumpWidget(const SizedBox.shrink());
        final before = browsers;
        final reopen = Stopwatch()..start();
        await tester.pumpWidget(home());
        expect(firstTitle(), first);
        expect(find.text('正在读取网站内容…'), findsNothing);
        expect(browsers, before);
        reopen.stop();
        debugPrint(
          'Homepage timing ${site.title}: cold ${firstOpen.elapsedMilliseconds} ms, cached first frame ${reopen.elapsedMilliseconds} ms',
        );
        store.remember(site.sourceKey, 'book', 'ep', '本网站的阅读记录', '第一话', 'v', 2);
        store.remember(
          'another-site',
          'book',
          'ep',
          '其他网站的阅读记录',
          '第二话',
          'v',
          5,
        );
        await _tapWhenReady(tester, find.byTooltip('阅读历史'));
        await until(find.text('本网站的阅读记录'));
        expect(find.text('其他网站的阅读记录'), findsNothing);
        Navigator.pop(tester.element(find.text('本网站的阅读记录')));
        await tester.pump();
        await until(cards);
        final baozi = site == OfficialComicSite.baozi;
        final term = baozi ? '元尊' : '月刊少女';
        final title = baozi ? '元尊' : '月刊少女野崎君';
        await tester.enterText(find.byType(TextField), term);
        final searchClock = Stopwatch()..start();
        await tester.testTextInput.receiveAction(TextInputAction.search);
        final result = find.byWidgetPredicate(
          (w) =>
              (w is WebComicMediaRow && w.title == title) ||
              (w is CNPosterCard && w.title == title),
        );
        await until(result);
        searchClock.stop();
        await Scrollable.ensureVisible(
          tester.element(result.first),
          alignment: .5,
        );
        final directoryClock = Stopwatch()..start();
        await _tapWhenReady(tester, result);
        await until(find.text('章节目录'));
        debugPrint(
          'Browse ${site.name} searchMs=${searchClock.elapsedMilliseconds} '
          'directoryMs=${directoryClock.elapsedMilliseconds}',
        );
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.text('开始阅读'), findsOneWidget);
        if (!baozi) {
          final group = find.widgetWithText(ChoiceChip, '默認 · 話');
          await _tapWhenReady(tester, group);
          await tester.pump();
          expect(tester.widget<ChoiceChip>(group).selected, isTrue);
        }
        await _tapWhenReady(tester, find.byTooltip('下载章节或整卷'));
        await until(find.text('起始章节'));
        if (!baozi) expect(find.text('默認 · 話'), findsWidgets);
        await _tapWhenReady(tester, find.text('取消'));
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.text('章节目录'))).pop();
        await until(result);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          term,
        );
        await _tapWhenReady(tester, find.byTooltip('网站首页'));
        await until(find.text(first));
        expect(firstTitle(), first);
        expect(find.byType(InAppWebView), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      skip: !const bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC'),
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets(
      '${site.title} opens, resumes and downloads a readable offline chapter',
      (tester) async {
        final copy = site.isCopyManga;
        final chapter = copy
            ? site.home.resolve(
                '/comic/yuekanshaonvyeqijun/chapter/9b31c1ca-855d-11ea-a879-00163e0ca5bd',
              )
            : Uri.parse(
                'https://www.twmanga.com/comic/chapter/yuanzun-weitianchuanmei_q3py2w/0_1.html',
              );
        final directory = await Directory.systemTemp.createTemp(
          'manjian-site-test-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final catalog = MemoryLibraryCatalog();
        final store = WebComicStore(
          null,
          importDownload: (path, token, _) async {
            await LocalComicImporter(
              catalog: catalog,
              directory: directory.path,
              temporarySources: true,
            ).importFile(path, cancellation: token);
          },
        );
        final preferences = ReaderPreferencesStore()
          ..setDefaults(const ReaderPreferences(doublePage: false));
        addTearDown(store.close);
        addTearDown(preferences.dispose);
        Future<void> launch(Uri? start) => tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: CNTheme.light(),
            home: OfficialComicReader(
              site: site,
              store: store,
              start: start,
              preferences: preferences,
              appPreferences: const AppPreferences(
                readerControlsAutoHideSeconds: 60,
              ),
            ),
          ),
        );
        Future<void> until(String label, bool Function() ready) =>
            _waitFor(tester, label, ready);

        final firstClock = Stopwatch()..start();
        await launch(chapter);
        final native = find.byType(ComicReaderScreen);
        Future<void> leaveReader() async {
          final context = tester.element(native);
          expect(ModalRoute.of(context)?.isCurrent, isTrue);
          expect(await Navigator.of(context).maybePop(), isTrue);
          await until('关闭阅读器', () => native.evaluate().isEmpty);
        }

        await until('原生阅读器', () => native.evaluate().isNotEmpty);
        final reader = tester.widget<ComicReaderScreen>(native);
        final manifestMs = firstClock.elapsedMilliseconds;
        final count = reader.document.pageCount;
        expect(count, copy ? 15 : 10);
        expect(reader.conserveNetwork, isTrue);
        expect(reader.onNextVolume, isNotNull);
        await until(
          '显示首张正文图',
          () => find
              .byWidgetPredicate(
                (w) => w is RawImage && (w.image?.width ?? 0) > 300,
              )
              .evaluate()
              .isNotEmpty,
        );
        debugPrint(
          'Read ${site.name} manifestMs=$manifestMs '
          'firstFrameMs=${firstClock.elapsedMilliseconds}',
        );
        await until(
          '首屏阅读位置',
          () => store.recent('website:${site.name}').firstOrNull?['page'] == 0,
        );
        expect(ModalRoute.of(tester.element(native))!.opaque, isTrue);
        expect(find.byType(InAppWebView, skipOffstage: false), findsNothing);
        // The source route should not tick an idle progress indicator.
        expect(
          find.descendant(
            of: find.byType(OfficialComicReader, skipOffstage: false),
            matching: find.byType(LinearProgressIndicator, skipOffstage: false),
            skipOffstage: false,
          ),
          findsNothing,
        );
        for (final page in [1, count - 1]) {
          if (page == 1) {
            await _tapWhenReady(tester, find.byTooltip('下一页'));
          } else {
            final slider = tester.widget<CNPreviewSlider>(
              find.byType(CNPreviewSlider),
            );
            slider.onChanged?.call(page.toDouble());
            slider.onChangeEnd?.call(page.toDouble());
          }
          await until(
            '翻到第${page + 1}页',
            () =>
                store.recent('website:${site.name}').firstOrNull?['page'] ==
                page,
          );
          final image = find.descendant(
            of: find.byKey(ValueKey('$page')),
            matching: find.byWidgetPredicate(
              (w) => w is RawImage && (w.image?.width ?? 0) > 300,
            ),
          );
          await until('第${page + 1}页正文已显示', () => image.evaluate().isNotEmpty);
        }
        expect(store.lastWebsiteChapter(site.name), chapter.toString());
        await leaveReader();
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: CNTheme.light(),
            home: WebComicScreen(
              store: store,
              preferences: preferences,
              appPreferences: const AppPreferences(),
            ),
          ),
        );
        await _tapWhenReady(tester, find.byTooltip('阅读历史'));
        final history = find.byType(CNMediaRow);
        await until('阅读历史', () => history.evaluate().isNotEmpty);
        expect(
          tester.widget<CNMediaRow>(history.first).subtitle,
          contains('第 $count 页'),
        );
        await _tapWhenReady(tester, history.first);
        await until(
          '重开同章',
          () =>
              native.evaluate().isNotEmpty &&
              !identical(
                tester.widget<ComicReaderScreen>(native).document,
                reader.document,
              ),
        );
        expect(tester.widget<ComicReaderScreen>(native).initialPage, count - 1);
        final download = find.byTooltip('下载本章');
        await _tapWhenReady(tester, download);
        await until('整话保存到书库', () => catalog.browseEntries.isNotEmpty);
        await until(
          '下载窗口关闭',
          () => ModalRoute.of(tester.element(native))?.isCurrent == true,
        );
        final current = tester.widget<ComicReaderScreen>(native);
        final route = ModalRoute.of(tester.element(native));
        expect(current.continueOnEndTurn, isTrue);
        final turn = Stopwatch()..start();
        await tester.sendKeyEvent(
          current.preferences.direction == 'rightToLeft'
              ? LogicalKeyboardKey.arrowLeft
              : LogicalKeyboardKey.arrowRight,
        );
        await tester.pump();
        expect(
          tester.widget<ComicReaderScreen>(native).document,
          same(current.document),
        );
        await until(
          '下一章节原生首屏',
          () =>
              native.evaluate().isNotEmpty &&
              tester.widget<ComicReaderScreen>(native).document.id !=
                  current.document.id,
        );
        expect(ModalRoute.of(tester.element(native)), same(route));
        await until(
          '下一章已记录第一页',
          () =>
              store.lastWebsiteChapter(site.name) != chapter.toString() &&
              store.recent(site.sourceKey).first['page'] == 0,
        );
        expect(
          tester.widget<ComicReaderScreen>(native).volumeLoadingLabel,
          isNull,
        );
        Future<void> waitForFirstFrame(int step) async {
          final image = find.descendant(
            of: find.byKey(const ValueKey('0')),
            matching: find.byWidgetPredicate(
              (w) => w is RawImage && (w.image?.width ?? 0) > 300,
            ),
          );
          await until('第 $step 章首图', () => image.evaluate().isNotEmpty);
          expect(ModalRoute.of(tester.element(native)), same(route));
          debugPrint(
            'Turn ${site.name} step=$step firstFrameMs=${turn.elapsedMilliseconds}',
          );
        }

        await waitForFirstFrame(2);
        final second = tester.widget<ComicReaderScreen>(native);
        final secondUrl = store.lastWebsiteChapter(site.name);
        expect(second.onNextVolume, isNotNull);
        turn.reset();
        second.onNextVolume!();
        await until('连续切换两次章节', () {
          if (native.evaluate().isEmpty) return false;
          final third = tester.widget<ComicReaderScreen>(native);
          final url = store.lastWebsiteChapter(site.name);
          return url != null &&
              url != secondUrl &&
              url != chapter.toString() &&
              third.document.id != second.document.id &&
              third.document.id != current.document.id &&
              store.recent(site.sourceKey).first['page'] == 0;
        });
        await waitForFirstFrame(3);
        await leaveReader();
        await tester.pumpWidget(const SizedBox.shrink());
        final entry = catalog.browseEntries.single;
        final offline = await CbzDocument.open(
          entry.replica!.location,
          id: entry.document.id,
        );
        addTearDown(offline.close);
        expect(offline.pageCount, count);
        expect(offline.embeddedComicInfo!.chapters.single.pageIndex, 0);
        for (var i = 0; i < offline.pageCount; i++) {
          final codec = await ui.instantiateImageCodec(
            await offline.readPage(i),
          );
          try {
            final frame = await codec.getNextFrame();
            expect(frame.image.width, greaterThan(550));
            expect(frame.image.height, greaterThan(600));
            frame.image.dispose();
          } finally {
            codec.dispose();
          }
        }
      },
      skip: !const bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC'),
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}
