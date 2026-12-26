import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/official_comic_reader.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show PersistentRangeCache;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/web_chapter_images.dart';

class _ImageSessions extends ChapterImageFixture {
  _ImageSessions(super.port);
  final clients = <HttpClient>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    clients.add(client);
    return client;
  }
}

// Exercise navigation, the real parsers and controller callbacks without
// creating a platform view, loading a website or evaluating any JavaScript.
class _Site extends InAppWebViewPlatform {
  final requests = <_Request>[];
  void Function(PlatformInAppWebViewWidgetCreationParams)? onForeground;

  // On Windows the environment starts first. On the other platforms the
  // headless controller is the first asynchronous startup operation.
  Future<void>? nextStartup;
  Future<void>? _takeStartup() {
    final startup = nextStartup;
    nextStartup = null;
    return startup;
  }

  @override
  PlatformWebViewEnvironment createPlatformWebViewEnvironmentStatic() =>
      _Environment(_takeStartup());

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _Settings(params, onForeground);

  @override
  PlatformHeadlessInAppWebView createPlatformHeadlessInAppWebView(
    PlatformHeadlessInAppWebViewCreationParams params,
  ) {
    final request = _Request(params, _takeStartup());
    requests.add(request);
    return request;
  }
}

class _Environment extends PlatformWebViewEnvironment {
  final Future<void>? startup;
  _Environment(this.startup)
    : super.implementation(const PlatformWebViewEnvironmentCreationParams());
  @override
  Future<PlatformWebViewEnvironment> create({
    WebViewEnvironmentSettings? settings,
  }) async {
    if (startup != null) await startup;
    return this;
  }

  @override
  Future<void> dispose() async {}
}

class _Settings extends PlatformInAppWebViewWidget {
  _Settings(super.params, this.onForeground) : super.implementation();
  final void Function(PlatformInAppWebViewWidgetCreationParams)? onForeground;
  @override
  Widget build(BuildContext context) {
    if (onForeground == null) fail('Unexpected foreground browser');
    onForeground!(params);
    return const SizedBox.shrink();
  }

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;
  @override
  void dispose() {}
}

String _cards(Uri url, String title, {bool empty = false}) => jsonEncode({
  'url': url.toString(),
  'nav': [],
  'sections': [
    {
      'title': title,
      'items': [
        if (!empty) {'title': '读本', 'url': '/comic/book'},
      ],
    },
  ],
  'search': url.path == '/search' ? url.toString() : '/search',
  'param': 'q',
});

class _Request extends PlatformHeadlessInAppWebView {
  _Request(super.params, this.startup) : super.implementation();
  final Future<void>? startup;

  final extractor = _Extractor();
  late final controller = InAppWebViewController.fromPlatform(
    platform: extractor,
  );
  WebUri get url => params.initialUrlRequest!.url!;
  bool closed = false;

  @override
  Future<void> run() async {
    if (startup != null) await startup;
    params.onWebViewCreated!(controller);
  }

  @override
  Future<void> dispose() async {
    closed = true;
  }

  void navigate([WebUri? target]) {
    params.onLoadStart!(controller, target ?? url);
    params.onPageCommitVisible!(controller, target ?? url);
    params.onLoadStop!(controller, target ?? url);
  }

  void httpError(int code) => params.onReceivedHttpError!(
    controller,
    WebResourceRequest(url: url, isForMainFrame: true),
    WebResourceResponse(statusCode: code, reasonPhrase: 'Not Found'),
  );

  void cards(String title, {bool empty = false}) {
    extractor.reply.complete(
      CallAsyncJavaScriptResult(value: _cards(url, title, empty: empty)),
    );
  }

  void directory(String title, {bool updated = false}) {
    extractor.reply.complete(
      CallAsyncJavaScriptResult(
        value: jsonEncode({
          'url': url.toString(),
          'title': title,
          'description': '',
          'metadata': [],
          'groups': [
            {
              'label': '正文',
              'links': [
                ['$url/chapter/one', '第一话'],
                ['$url/chapter/two', '第二话'],
                ['https://example.org/comic/work/chapter/three', '站外章节'],
                ['https://www.mangacopy.com/comic/other/chapter/two', '另一部作品'],
              ],
            },
            if (!updated)
              {
                'label': '番外',
                'links': [
                  ['$url/chapter/extra', '特别篇'],
                ],
              },
          ],
        }),
      ),
    );
  }
}

class _Extractor extends PlatformInAppWebViewController {
  _Extractor()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );
  var reply = Completer<CallAsyncJavaScriptResult>();
  int calls = 0, polls = 0, stops = 0;
  final loads = <Uri>[];
  bool rejectNavigation = false;

  @override
  Future<void> stopLoading() async {
    stops++;
  }

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    loads.add(urlRequest.url!);
    if (rejectNavigation) throw StateError('browser gone');
    reply = Completer<CallAsyncJavaScriptResult>();
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    polls++;
    return null;
  }

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) {
    calls++;
    expect(functionBody, contains('DOMContentLoaded'));
    return reply.future;
  }
}

void main() {
  const site = OfficialComicSite.copyManga;
  late _Site fixture;
  late WebComicStore store;
  late ReaderPreferencesStore preferences;
  setUp(() {
    fixture = _Site();
    InAppWebViewPlatform.instance = fixture;
    // A path keeps Windows from looking up the application cache. This
    // SQLite database, like the simulated browser environment, is in memory.
    store = WebComicStore(':memory:');
    preferences = ReaderPreferencesStore();
  });
  tearDown(() {
    store.close();
    preferences.dispose();
  });

  Widget reader(Uri start, {OfficialComicSite source = site}) => MaterialApp(
    theme: CNTheme.light(),
    home: OfficialComicReader(
      site: source,
      start: start,
      preferences: preferences,
      store: store,
      appPreferences: const AppPreferences(),
    ),
  );

  for (final source in OfficialComicSite.values) {
    testWidgets(
      'search and history work before, during and after a failed home request (${source.name})',
      (tester) async {
        final episode = source.isCopyManga ? 'one' : '0_1.html';
        store.remember(
          source.sourceKey,
          'work',
          episode,
          '本网站的阅读记录',
          '第一话',
          'v',
          2,
        );
        store.remember('other', 'work', episode, '其他网站的阅读记录', '第一话', 'v', 8);
        await tester.pumpWidget(reader(source.home, source: source));
        expect(find.byType(TextField), findsOneWidget);
        expect(find.text('正在读取网站内容…'), findsOneWidget);
        expect(find.text('本网站的阅读记录'), findsOneWidget);
        expect(find.text('其他网站的阅读记录'), findsNothing);
        await tester.pump();
        await tester.tap(find.byTooltip('阅读历史'));
        await tester.pump();
        await tester.pump();
        expect(find.text('本网站的阅读记录'), findsOneWidget);
        expect(find.text('其他网站的阅读记录'), findsNothing);
        Navigator.of(tester.element(find.text('本网站的阅读记录'))).pop();
        await tester.pump();
        await tester.pump();
        final first = fixture.requests.single;
        await tester.enterText(find.byType(TextField), '草稿');
        first.httpError(404);
        await tester.pump();
        expect(find.text('草稿'), findsOneWidget);
        expect(find.textContaining('HTTP 404'), findsOneWidget);
        expect(find.text('查看原网页'), findsOneWidget);
        await tester.tap(find.text('重试'));
        await tester.pump();
        await tester.pump();
        expect(first.closed, isTrue);
        expect(fixture.requests, hasLength(2));
        expect(find.text('草稿'), findsOneWidget);
        await tester.pump(const Duration(seconds: 31));
        await tester.pump();
        expect(find.textContaining('网站响应超时。'), findsOneWidget);
        expect(find.text('草稿'), findsOneWidget);
        await tester.ensureVisible(find.text('本网站的阅读记录'));
        await tester.tap(find.text('本网站的阅读记录'));
        await tester.pump();
        await tester.pump();
        expect(fixture.requests, hasLength(3));
        expect(
          fixture.requests.last.url.toString(),
          source.historyChapter('work', episode, null).toString(),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        expect(fixture.requests.every((page) => page.closed), isTrue);
      },
    );
  }

  testWidgets(
    'Baozi can replace a pending search before the homepage finishes',
    (tester) async {
      const source = OfficialComicSite.baozi;
      await tester.runAsync(
        () => rootBundle.loadString('assets/web_comics/website_browse.js'),
      );
      await tester.pumpWidget(reader(source.home, source: source));
      await tester.pump();
      Future<void> submit(String query) async {
        await tester.enterText(find.byType(TextField), query);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.pump();
        expect(fixture.requests.last.url.path, '/search');
        expect(fixture.requests.last.url.queryParameters['q'], query);
      }

      await submit('慢查询');
      final obsolete = fixture.requests.last;
      obsolete.navigate();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(obsolete.extractor.calls, 1);
      await submit('海 & 风');
      await submit('海 & 风');
      expect(fixture.requests, hasLength(3));
      expect(obsolete.closed, isTrue);
      expect(
        find.byType(OfficialComicReader, skipOffstage: false),
        findsNWidgets(2),
      );
      final current = fixture.requests.last;
      current.navigate();
      current.cards('新结果', empty: true);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      obsolete.cards('过期结果', empty: true);
      await tester.pump();
      expect(find.text('新结果'), findsOneWidget);
      expect(find.text('过期结果'), findsNothing);
      await tester.tap(find.byTooltip('网站首页'));
      await tester.pump();
      await tester.pump();
      expect(find.text('慢查询'), findsOneWidget);
      expect(fixture.requests, hasLength(3));
      expect(fixture.requests.first.closed, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(fixture.requests.every((page) => page.closed), isTrue);
    },
  );

  testWidgets(
    'a new Baozi query leaves the previous result page, even if it fails',
    (tester) async {
      const source = OfficialComicSite.baozi;
      await tester.runAsync(
        () => rootBundle.loadString('assets/web_comics/website_browse.js'),
      );
      final page = source.home.resolve('/search?q=abc&page=7');
      await tester.pumpWidget(reader(page, source: source));
      await tester.pump();
      final previous = fixture.requests.single;
      previous.navigate();
      previous.cards('第七页', empty: true);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.text('第七页'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '下一本');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pump();
      await tester.pump();
      final next = fixture.requests.last;
      expect(next.url.queryParameters, {'q': '下一本'});
      next.httpError(504);
      await tester.pump();
      expect(find.text('下一本'), findsOneWidget);
      expect(find.text('第七页'), findsOneWidget);
      expect(find.textContaining('HTTP 504'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      expect(fixture.requests.last.url, next.url);
      expect(fixture.requests, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'late browser startup failure cannot replace a cached home or suppress refresh',
    (tester) async {
      const source = OfficialComicSite.baozi;
      final startup = Completer<void>();
      fixture.nextStartup = startup.future;
      store.cacheHome(source.name, _cards(source.home, '原首页'));
      await tester.pumpWidget(
        reader(source.home.resolve('/search?q=abc'), source: source),
      );
      await tester.pump();
      expect(fixture.nextStartup, isNull);
      await tester.tap(find.byTooltip('网站首页'));
      // The route is already on its saved home. The old platform widget is
      // still mounted until the next frame, and reports its launch failure.
      startup.completeError(StateError('delayed startup error'));
      await tester.idle();
      await tester.pump();
      expect(find.text('原首页'), findsOneWidget);
      expect(find.text('首页更新失败，重试'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.tap(find.byTooltip('刷新首页'));
      await tester.pump();
      await tester.pump();
      expect(fixture.requests.last.url.toString(), source.home.toString());
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an active startup failure can be retried without losing the draft',
    (tester) async {
      final startup = Completer<void>();
      fixture.nextStartup = startup.future;
      await tester.pumpWidget(reader(site.home));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '留在这里');
      startup.completeError(StateError('startup error'));
      await tester.idle();
      await tester.pump();
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      expect(find.text('留在这里'), findsOneWidget);
      expect(fixture.requests.last.url.toString(), site.home.toString());
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'home from a direct search reuses the snapshot and preserves edits across refresh',
    (tester) async {
      const source = OfficialComicSite.baozi;
      await tester.runAsync(
        () => rootBundle.loadString('assets/web_comics/website_home.js'),
      );
      store.cacheHome(source.name, _cards(source.home, '最近的首页'));
      await tester.pumpWidget(
        reader(source.home.resolve('/search?q=abc'), source: source),
      );
      await tester.pump();
      expect(find.text('abc'), findsOneWidget);
      await tester.tap(find.byTooltip('网站首页'));
      await tester.pump();
      await tester.pump();
      expect(find.text('最近的首页'), findsOneWidget);
      expect(find.text('abc'), findsNothing);
      expect(fixture.requests.single.closed, isTrue);
      await tester.tap(find.byTooltip('刷新首页'));
      await tester.pump();
      await tester.pump();
      expect(find.text('最近的首页'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '新草稿');
      final fresh = fixture.requests.last;
      fresh.navigate();
      fresh.cards('更新的首页');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.text('更新的首页'), findsOneWidget);
      expect(find.text('新草稿'), findsOneWidget);
      expect(fixture.requests, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  Future<List<Uri>> searchServer(
    WidgetTester tester,
    OfficialComicSite source,
  ) async {
    final queries = <Uri>[];
    final server = (await tester.runAsync(() async {
      await rootBundle.loadString('assets/web_comics/website_home.js');
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      local.listen((request) async {
        queries.add(request.uri);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'code': 200,
            'results': {
              'offset': 0,
              'total': 1,
              'list': [
                {'name': '查询作品', 'path_word': 'work'},
              ],
            },
          }),
        );
        await request.response.close();
      });
      return local;
    }))!;
    addTearDown(() => server.close(force: true));
    final previous = HttpOverrides.current;
    HttpOverrides.global = ChapterImageFixture(
      server.port,
      host: source.homeHost,
    );
    addTearDown(() => HttpOverrides.global = previous);
    return queries;
  }

  Future<void> waitForResult(WidgetTester tester) async {
    for (var i = 0; i < 100 && find.text('查询作品').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.text('查询作品'), findsWidgets);
  }

  testWidgets(
    'after a failed home request the original page can still start a search on a narrow screen',
    (tester) async {
      final queries = await searchServer(tester, site);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      late PlatformInAppWebViewWidgetCreationParams page;
      fixture.onForeground = (params) => page = params;
      await tester.pumpWidget(reader(site.home));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '草稿');
      tester.view.viewInsets = const FakeViewPadding(bottom: 315);
      fixture.requests.single.httpError(502);
      await tester.pump();
      expect(find.text('草稿').hitTestable(), findsOneWidget);
      expect(find.byTooltip('搜索').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('查看原网页'));
      await tester.pump();
      await tester.tap(find.text('查看原网页'));
      tester.view.resetViewInsets();
      await tester.pump();
      await tester.pump();
      expect(page.initialUrlRequest!.url!.toString(), site.home.toString());
      expect(find.byType(TextField), findsNothing);
      final controller = InAppWebViewController.fromPlatform(
        platform: _Extractor(),
      );
      page.onWebViewCreated!(controller);
      page.onLoadStart!(controller, WebUri.uri(site.home));
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
      page.onLoadStart!(
        controller,
        WebUri.uri(site.home.resolve('/search?q=next')),
      );
      await tester.pump();
      await waitForResult(tester);
      expect(queries.single.queryParameters['q'], 'next');
      expect(find.text('next'), findsOneWidget);
      expect(fixture.requests, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final source in OfficialComicSite.values.where((s) => s.isCopyManga)) {
    testWidgets(
      'native search needs neither homepage results nor another browser (${source.name})',
      (tester) async {
        final queries = await searchServer(tester, source);
        await tester.pumpWidget(reader(source.home, source: source));
        await tester.pump();
        final pending = fixture.requests.single;
        await tester.enterText(find.byType(TextField), '月刊 & 勇者');
        await tester.tap(find.byTooltip('搜索'));
        await tester.pump();
        await tester.pump();
        await waitForResult(tester);
        expect(queries.single.path, '/api/kb/web/searchcl/comics');
        expect(queries.single.queryParameters['q'], '月刊 & 勇者');
        expect(pending.closed, isFalse);
        await tester.tap(find.byTooltip('网站首页'));
        await tester.pump();
        await tester.pump();
        expect(find.text('月刊 & 勇者'), findsOneWidget);
        pending.navigate();
        pending.cards('首页已到');
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.text('月刊 & 勇者'), findsOneWidget);
        expect(find.text('首页已到'), findsOneWidget);
        expect(fixture.requests, hasLength(1));
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Baozi short search URLs open and reuse a canonical directory', (
    tester,
  ) async {
    const source = OfficialComicSite.baozi;
    final short = source.work('sample'), full = source.work('sample_q3py2w');
    await tester.runAsync(
      () => rootBundle.loadString('assets/web_comics/website_browse.js'),
    );
    await tester.pumpWidget(reader(short, source: source));
    await tester.pump();
    final request = fixture.requests.single;
    request.navigate(WebUri.uri(full));
    request.extractor.reply.complete(
      CallAsyncJavaScriptResult(
        value: jsonEncode({
          'url': full.toString(),
          'title': '作品目录',
          'description': '',
          'metadata': [],
          'groups': [
            {
              'label': '',
              'links': [
                for (final id in ['sample_q3py2w', 'sample_other1'])
                  [
                    'https://www.baozimh.com/user/page_direct?comic_id=$id&section_slot=0&chapter_slot=1',
                    id == 'sample_q3py2w' ? '第一话' : '错误作品',
                  ],
              ],
            },
          ],
        }),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    for (final url in [short, full]) {
      expect(find.text('第一话'), findsOneWidget);
      expect(find.text('错误作品'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(reader(url, source: source));
      await tester.pumpAndSettle();
      expect(fixture.requests, hasLength(1));
    }
    expect(find.text('第一话'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'directory is reused and survives a timed out refresh and late reply',
    (tester) async {
      await tester.runAsync(
        () => rootBundle.loadString('assets/web_comics/website_browse.js'),
      );
      final work = site.work('work');
      store.remember(site.sourceKey, 'work', 'extra', '原书', '特别篇', '1', 5);
      await tester.pumpWidget(reader(work));
      await tester.pump();
      final first = fixture.requests.single;
      first.navigate();
      first.directory('原书');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(first.extractor.calls, 1);
      expect(first.closed, isTrue);
      expect(find.text('特别篇'), findsWidgets);
      expect(find.text('特别篇 · 第 6 页'), findsOneWidget);
      expect(find.text('第一话'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(reader(work));
      expect(find.text('原书'), findsWidgets);
      expect(fixture.requests, hasLength(1));
      await tester.tap(find.byTooltip('刷新目录'));
      await tester.pump();
      final slow = fixture.requests.last;
      slow.navigate();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.text('特别篇'), findsWidgets);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(slow.closed, isTrue);
      expect(find.text('网站响应超时。'), findsOneWidget);
      expect(find.text('原书'), findsWidgets);
      await tester.tap(find.text('重试'));
      await tester.pump();
      final retry = fixture.requests.last;
      retry.navigate();
      retry.directory('已更新', updated: true);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(retry.closed, isTrue);
      expect(find.text('已更新'), findsWidgets);
      expect(find.text('第一话'), findsOneWidget);
      expect(find.text('另一部作品'), findsNothing);
      expect(find.text('站外章节'), findsNothing);
      slow.directory('过期目录');
      await tester.pumpAndSettle();
      expect(find.text('已更新'), findsWidgets);
      expect(fixture.requests, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a repeated resume opens one chapter in its saved group and rejects a wrong chapter',
    (tester) async {
      await tester.runAsync(
        () => rootBundle.loadString('assets/web_comics/website_browse.js'),
      );
      final work = site.work('work');
      store.remember(site.sourceKey, 'work', 'extra', '原书', '特别篇', '1', 5);
      await tester.pumpWidget(reader(work));
      await tester.pump();
      final first = fixture.requests.single;
      first.navigate();
      first.directory('原书');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('继续阅读'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
      );
      // Two activations in the same frame must not stack routes.
      button.onPressed!();
      button.onPressed!();
      await tester.pump();
      await tester.pump();
      final chapter = fixture.requests.last;
      expect(fixture.requests, hasLength(2));
      expect(chapter.url.path, '/comic/work/chapter/extra');
      final child = tester.widget<OfficialComicReader>(
        find.byType(OfficialComicReader),
      );
      expect(child.readingGroup?.single.title, '特别篇');
      final wrong = WebUri(
        'https://www.mangacopy.com/comic/work/chapter/other',
      );
      chapter.navigate(wrong);
      chapter.extractor.reply.complete(
        CallAsyncJavaScriptResult(
          value: jsonEncode({
            'url': wrong.toString(),
            'images': ['https://img.mangafunb.fun/1.jpg'],
            'title': '原书',
            'label': '不相干章节',
            'total': 1,
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('网站跳转到了其他页面'), findsOneWidget);
      expect(store.lastWebsiteChapter(site.name), isNull);
      expect(chapter.closed, isTrue);
      await tester.tap(find.text('返回作品目录'));
      await tester.pumpAndSettle();
      expect(find.text('特别篇 · 第 6 页'), findsOneWidget);
      expect(fixture.requests, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
      // A delayed event can arrive after both routes have been disposed.
      chapter.navigate(wrong);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stalled chapter bridge times out even with suspended browser timers',
    (tester) async {
      final chapter = site.home.resolve('/comic/work/chapter/one');
      await tester.pumpWidget(reader(chapter));
      await tester.pump();
      final stalled = fixture.requests.single;
      stalled.navigate();
      await tester.pump(const Duration(milliseconds: 14999));
      expect(stalled.extractor.calls, 1);
      expect(stalled.closed, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(stalled.closed, isTrue);
      expect(find.textContaining('未能取得本章节的完整页图'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      final retry = fixture.requests.last;
      retry.navigate();
      stalled.extractor.reply.complete(CallAsyncJavaScriptResult(value: null));
      retry.extractor.reply.complete(CallAsyncJavaScriptResult(value: null));
      await tester.pump();
      // Older engines without MutationObserver return null immediately. Poll
      // once at the normal cadence, and cancel the next check on disposal.
      await tester.pump(const Duration(milliseconds: 450));
      expect(stalled.extractor.polls, 0);
      expect(retry.extractor.polls, 1);
      expect(store.lastWebsiteChapter(site.name), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(retry.closed, isTrue);
    },
  );

  group('Baozi chapter navigation', () {
    const source = OfficialComicSite.baozi;
    Uri chapter(int id) =>
        source.home.resolve('/comic/chapter/sample/0_$id.html');
    Uri link(int id) => source.home.resolve(
      '/user/page_direct?comic_id=sample&section_slot=0&chapter_slot=$id',
    );
    final screen = find.byType(ComicReaderScreen);
    late final pixels = img.encodePng(img.Image(width: 40, height: 60));
    late List<String> reads;
    void publish(_Request browser, int id, {bool multipart = false}) {
      final target = chapter(id);
      browser.navigate(WebUri.uri(target));
      browser.extractor.reply.complete(
        CallAsyncJavaScriptResult(
          value: jsonEncode({
            'url': target.toString(),
            'title': '原书',
            'label': '第$id话',
            'total': 1,
            'images': ['https://test.bzcdn.net/$id.png'],
            if (multipart) 'next': target.resolve('0_${id}_2.html').toString(),
          }),
        ),
      );
    }

    Future<void> visible(WidgetTester tester, int id) async {
      for (var n = 0; n < 100; n++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (store.lastWebsiteChapter(source.name) == chapter(id).toString()) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(store.lastWebsiteChapter(source.name), chapter(id).toString());
      await tester.pumpAndSettle();
      expect(screen, findsOneWidget);
    }

    Future<_Request> open(
      WidgetTester tester, {
      int start = 1,
      bool multipart = false,
    }) async {
      reads = [];
      final server = (await tester.runAsync(() async {
        await rootBundle.loadString('assets/web_comics/website_browse.js');
        final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        local.listen((request) async {
          reads.add(request.uri.path);
          request.response.add(pixels);
          await request.response.close();
        });
        return local;
      }))!;
      addTearDown(() => server.close(force: true));
      final previous = HttpOverrides.current;
      HttpOverrides.global = ChapterImageFixture(
        server.port,
        host: 'test.bzcdn.net',
      );
      addTearDown(() => HttpOverrides.global = previous);
      await tester.pumpWidget(reader(source.work('sample'), source: source));
      await tester.pump();
      final book = fixture.requests.single;
      book.navigate();
      book.extractor.reply.complete(
        CallAsyncJavaScriptResult(
          value: jsonEncode({
            'url': book.url.toString(),
            'title': '原书',
            'description': '',
            'metadata': [],
            'groups': [
              {
                'label': '正文',
                'links': [
                  for (var i = 1; i <= 3; i++) [link(i).toString(), '第$i话'],
                ],
              },
            ],
          }),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第$start话').last);
      await tester.pump();
      await tester.pump();
      final browser = fixture.requests.last;
      expect(browser.url.toString(), link(start).toString());
      publish(browser, start, multipart: multipart);
      await visible(tester, start);
      return browser;
    }

    Future<void> close(WidgetTester tester) async {
      Navigator.of(tester.element(screen)).pop();
      await tester.pumpAndSettle();
      expect(find.text('原书'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(fixture.requests.every((page) => page.closed), isTrue);
    }

    testWidgets(
      'page_direct warms the index before the manifest, a directory does not',
      (tester) async {
        final root = Directory.systemTemp.createTempSync(
          'manjian-baozi-index-',
        );
        addTearDown(() => root.deleteSync(recursive: true));
        final lease = Completer<void Function()>();
        var calls = 0;
        store.close();
        store = WebComicStore(
          ':memory:',
          pageCache: PersistentRangeCache(
            root,
            acquire: () {
              calls++;
              return lease.future;
            },
          ),
        );
        await tester.pumpWidget(reader(source.work('sample'), source: source));
        await tester.pump();
        expect(calls, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(reader(link(1), source: source));
        await tester.pump();
        expect(calls, 1);
        expect(fixture.requests.last.extractor.calls, 0);
        lease.completeError(StateError('cleanup in progress'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(fixture.requests.last.closed, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    for (final cause in ['elapsed', 'hidden', 'pressure']) {
      testWidgets(
        'an idle controller retires on $cause and a later turn is isolated',
        (tester) async {
          final browser = await open(tester, start: 3);
          expect(browser.closed, isFalse);
          expect(browser.extractor.loads, isEmpty);
          if (cause == 'elapsed') {
            await tester.pump(const Duration(seconds: 46));
          } else if (cause == 'hidden') {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          } else {
            tester.binding.handleMemoryPressure();
          }
          await tester.pump();
          expect(browser.closed, isTrue);
          tester.widget<ComicReaderScreen>(screen).onPreviousVolume!();
          await tester.pump();
          await tester.pump();
          final fresh = fixture.requests.last;
          expect(fresh, isNot(same(browser)));
          expect(fresh.url.toString(), link(2).toString());
          publish(fresh, 2);
          await visible(tester, 2);
          expect(browser.extractor.loads, isEmpty);
          expect(reads, ['/3.png', '/2.png']);
          await close(tester);
        },
      );
    }

    for (final cause in ['cancel', 'timeout', 'navigation failure']) {
      testWidgets(
        'a $cause during a reused turn preserves the current chapter without a second request',
        (tester) async {
          final browser = await open(tester, start: 3);
          final web = browser.extractor;
          web.rejectNavigation = cause == 'navigation failure';
          tester.widget<ComicReaderScreen>(screen).onPreviousVolume!();
          await tester.pump();
          if (cause == 'cancel') {
            browser.navigate(WebUri.uri(chapter(2)));
            expect(web.calls, 2);
            tester.widget<ComicReaderScreen>(screen).onCancelVolume!();
            await tester.idle();
            publish(browser, 2);
          } else if (cause == 'timeout') {
            browser.navigate(WebUri.uri(chapter(1)));
            browser.navigate(
              WebUri.uri(
                source.home.resolve('/comic/chapter/sample/0_2_2.html'),
              ),
            );
            expect(web.calls, 1);
            await tester.pump(const Duration(seconds: 31));
            publish(browser, 2);
          }
          await tester.pumpAndSettle();
          expect(web.loads, hasLength(1));
          expect(fixture.requests, hasLength(2));
          expect(web.stops, 2);
          expect(browser.closed, isTrue);
          expect(
            tester.widget<ComicReaderScreen>(screen).volumeLoadingLabel,
            isNull,
          );
          expect(store.lastWebsiteChapter(source.name), chapter(3).toString());
          expect(reads, ['/3.png']);
          tester.widget<ComicReaderScreen>(screen).onPreviousVolume!();
          await tester.pump();
          await tester.pump();
          final fresh = fixture.requests.last;
          expect(fresh.url.toString(), link(2).toString());
          expect(fresh, isNot(same(browser)));
          publish(fresh, 2);
          await visible(tester, 2);
          await close(tester);
        },
      );
    }

    for (final initial in [true, false]) {
      testWidgets(
        'multipart chapters keep an exclusive browser (first=$initial)',
        (tester) async {
          final browser = await open(tester, multipart: initial);
          if (!initial) {
            tester.widget<ComicReaderScreen>(screen).onNextVolume!();
            await tester.pump();
            publish(browser, 2, multipart: true);
            await visible(tester, 2);
          }
          final following = fixture.requests.last;
          expect(following, isNot(same(browser)));
          expect(
            following.url.pathSegments.last,
            initial ? '0_1_2.html' : '0_2_2.html',
          );
          expect(browser.extractor.stops, initial ? 0 : 1);
          expect(browser.extractor.loads, hasLength(initial ? 0 : 1));
          tester.binding.handleMemoryPressure();
          await tester.pumpAndSettle();
          expect(browser.closed, isFalse);
          expect(following.closed, isTrue);
          await close(tester);
        },
      );
    }

    testWidgets(
      'a late turn callback cannot replace or abort a multipart download',
      (tester) async {
        store.close();
        final episodes = <String?>[];
        store = WebComicStore(
          ':memory:',
          importDownload: (_, _, parts) async {
            episodes.addAll(parts.map((part) => part.origin.episode));
          },
        );
        final browser = await open(tester);
        tester.widget<ComicReaderScreen>(screen).onNextVolume!();
        await tester.pump();
        publish(browser, 2, multipart: true);
        await visible(tester, 2);
        final web = browser.extractor;
        final speculative = fixture.requests.last;
        expect(speculative, isNot(same(browser)));
        tester.widget<ComicReaderScreen>(screen).onDownloadChapter!();
        Future<void> waitUntil(bool Function() finished) async {
          for (var i = 0; i < 200 && !finished(); i++) {
            await tester.pump(const Duration(milliseconds: 20));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
          expect(finished(), isTrue);
        }

        await waitUntil(() => web.loads.length == 2);
        final target = web.loads.last;
        expect(target.pathSegments.last, '0_2_2.html');
        browser.navigate(WebUri.uri(chapter(1)));
        browser.httpError(504);
        expect(web.calls, 2);
        browser.navigate(WebUri.uri(target));
        web.reply.complete(
          CallAsyncJavaScriptResult(
            value: jsonEncode({
              'url': target.toString(),
              'title': '原书',
              'label': '第2话',
              'total': 1,
              'images': ['https://test.bzcdn.net/part.png'],
            }),
          ),
        );
        await waitUntil(
          () => episodes.isNotEmpty && find.text('取消下载').evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        expect(episodes, ['0_2.html', '0_2_2.html']);
        expect(web.loads, hasLength(2));
        expect(store.lastWebsiteChapter(source.name), chapter(2).toString());
        await close(tester);
      },
    );

    testWidgets(
      'three complete chapters use one browser and one navigation per turn',
      (tester) async {
        final browser = await open(tester);
        final web = browser.extractor;
        for (final id in [2, 3]) {
          expect(fixture.requests, hasLength(2)); // Directory and reader.
          expect(web.loads.last.toString(), link(id).toString());
          expect(web.stops, id - 1);
          expect(web.calls, id - 1);
          tester.widget<ComicReaderScreen>(screen).onNextVolume!();
          await tester.pump();
          browser.navigate(
            WebUri.uri(chapter(id - 1)),
          ); // Late previous callback.
          browser.httpError(500);
          expect(web.calls, id - 1);
          publish(browser, id);
          await visible(tester, id);
        }
        expect(reads, ['/1.png', '/2.png', '/3.png']);
        expect(web.loads, hasLength(2));
        expect(web.stops, 3);
        await close(tester);
      },
    );
  });

  testWidgets(
    'the website owns one image client across chapter routes, cancellation and reentry',
    (tester) async {
      final pixels = img.encodePng(img.Image(width: 40, height: 60));
      final connections = <int>[];
      final server = (await tester.runAsync(() async {
        await rootBundle.loadString('assets/web_comics/website_browse.js');
        final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        local.listen((request) async {
          connections.add(request.connectionInfo!.remotePort);
          request.response.add(pixels);
          await request.response.close();
        });
        return local;
      }))!;
      addTearDown(() => server.close(force: true));
      final previous = HttpOverrides.current;
      final images = _ImageSessions(server.port);
      HttpOverrides.global = images;
      addTearDown(() => HttpOverrides.global = previous);
      final screen = find.byType(ComicReaderScreen);
      ComicReaderScreen current() => tester.widget<ComicReaderScreen>(screen);
      Future<void> leaveReader() async {
        Navigator.of(tester.element(screen)).pop();
        await tester.pumpAndSettle();
        expect(screen, findsNothing);
        expect(find.text('原书'), findsWidgets);
      }

      Future<void> enter(String label, int count) async {
        final previous = store.history(source: site.sourceKey).firstOrNull?.id;
        await tester.tap(find.text(label).last);
        await tester.pump();
        await tester.pump();
        final chapter = fixture.requests.last;
        expect(chapter.url.pathSegments.last, label == '第一话' ? 'one' : 'two');
        chapter.navigate();
        chapter.extractor.reply.complete(
          CallAsyncJavaScriptResult(
            value: jsonEncode({
              'url': chapter.url.toString(),
              'title': '原书',
              'label': label,
              'total': 1,
              'images': ['https://test.mangafunb.fun/$count.png'],
            }),
          ),
        );
        for (var n = 0; n < 100; n++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (connections.length == count &&
              store.lastWebsiteChapter(site.name) == chapter.url.toString() &&
              screen.evaluate().isNotEmpty &&
              store.history(source: site.sourceKey).firstOrNull?.id !=
                  previous) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(connections, hasLength(count));
        expect(chapter.closed, isTrue);
        expect(store.lastWebsiteChapter(site.name), chapter.url.toString());
      }

      Future<void> leaveSite() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          for (var n = 0; n < 100 && server.connectionsInfo().total > 0; n++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        expect(server.connectionsInfo().total, 0);
      }

      final work = site.work('work');
      await tester.pumpWidget(reader(work));
      await tester.pump();
      final directory = fixture.requests.single;
      directory.navigate();
      directory.directory('原书');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(images.clients, isEmpty);
      await enter('第一话', 1);
      final slow = fixture.requests.last;
      expect(slow.url.pathSegments.last, 'two');
      current().onNextVolume!();
      await tester.pump();
      expect(current().volumeLoadingLabel, isNotNull);
      current().onCancelVolume!();
      await tester.idle();
      // The native callback arrives before Flutter can unmount its overlay.
      slow.navigate();
      await tester.idle();
      expect(slow.extractor.calls, 0);
      await tester.pumpAndSettle();
      expect(slow.closed, isTrue);
      expect(current().volumeLoadingLabel, isNull);
      expect(connections, hasLength(1));
      await leaveReader();
      expect(server.connectionsInfo().total, 1);
      await enter('第二话', 2);
      expect(connections.toSet(), hasLength(1));
      expect(images.clients.single.idleTimeout, const Duration(seconds: 45));
      await leaveReader();
      await leaveSite();
      await tester.pumpWidget(reader(work));
      await tester.pumpAndSettle();
      await enter('第一话', 3);
      expect(images.clients, hasLength(2));
      expect(connections.last, isNot(connections.first));
      final warm = fixture.requests.last;
      expect(warm.url.pathSegments.last, 'two');
      warm.navigate();
      expect(warm.extractor.calls, 1);
      // Hiding discards the speculative chapter, not the visible one.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.idle();
      warm.extractor.reply.complete(
        CallAsyncJavaScriptResult(
          value: jsonEncode({
            'url': warm.url.toString(),
            'title': '原书',
            'label': '第二话',
            'total': 1,
            'images': ['https://test.mangafunb.fun/hidden.png'],
          }),
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(warm.closed, isTrue);
      expect(connections, hasLength(3));
      expect(current().nextVolumeTitle, '第二话');
      expect(store.lastWebsiteChapter(site.name), endsWith('/one'));
      await leaveReader();
      await leaveSite();
    },
  );

  testWidgets(
    'opening a chapter from history restores the directory sequence and returns to progress',
    (tester) async {
      final pixels = img.encodePng(img.Image(width: 40, height: 60));
      var reads = 0;
      final connections = <int>{};
      final server = (await tester.runAsync(() async {
        await rootBundle.loadString('assets/web_comics/website_browse.js');
        final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        local.listen((request) async {
          connections.add(request.connectionInfo!.remotePort);
          reads++;
          request.response.add(pixels);
          await request.response.close();
        });
        return local;
      }))!;
      addTearDown(() => server.close(force: true));
      final previous = HttpOverrides.current;
      HttpOverrides.global = ChapterImageFixture(server.port);
      addTearDown(() => HttpOverrides.global = previous);

      await tester.pumpWidget(reader(site.work('work')));
      await tester.pump();
      final directory = fixture.requests.single;
      directory.navigate();
      directory.directory('原书');
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());

      final entry = site.home.resolve('/comic/work/chapter/one');
      await tester.pumpWidget(reader(entry));
      await tester.pump();
      final chapter = fixture.requests.last;
      Future<void> load(_Request page, String label, int expectedReads) async {
        page.navigate();
        page.extractor.reply.complete(
          CallAsyncJavaScriptResult(
            value: jsonEncode({
              'url': page.url.toString(),
              'title': '原书',
              'label': label,
              'total': 1,
              'images': ['https://test.mangafunb.fun/$expectedReads.png'],
            }),
          ),
        );
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (reads == expectedReads &&
              fixture.requests.length >= 3 &&
              store.lastWebsiteChapter(site.name) == page.url.toString()) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(reads, expectedReads);
        expect(page.closed, isTrue);
        expect(store.lastWebsiteChapter(site.name), page.url.toString());
      }

      await load(chapter, '第一话', 1);
      final screen = find.byType(ComicReaderScreen);
      final reading = tester.widget<ComicReaderScreen>(screen);
      expect(reading.nextVolumeTitle, '第二话');
      expect(reading.onChooseVolume, isNotNull);
      // A one-page chapter is already at the tail. A foreground turn
      // must join the in-flight warmup, without creating another browser.
      final next = fixture.requests.last;
      expect(next.url.path, '/comic/work/chapter/two');
      reading.onNextVolume!();
      await load(next, '第二话', 2);
      expect(connections, hasLength(1));
      expect(
        tester.widget<ComicReaderScreen>(screen).previousVolumeTitle,
        '第一话',
      );
      Navigator.of(tester.element(screen)).pop();
      await tester.pumpAndSettle();
      expect(find.text('第二话 · 第 1 页'), findsOneWidget);
      expect(fixture.requests, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
