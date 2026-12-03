import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:integration_test/integration_test.dart';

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

  for (final site in OfficialComicSite.values) {
    testWidgets(
      '${site.title} searches its native cards, opens the chapter directory and returns',
      (tester) async {
        final store = WebComicStore(null, importDownload: (_, _) async {});
        final preferences = ReaderPreferencesStore();
        addTearDown(store.close);
        addTearDown(preferences.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: OfficialComicReader(
              site: site,
              store: store,
              preferences: preferences,
              appPreferences: const AppPreferences(),
              start: site.home,
            ),
          ),
        );
        Future<void> until(Finder finder) => _waitFor(
          tester,
          finder.toString(),
          () => finder.evaluate().isNotEmpty,
        );

        final cards = find.byType(
          site == OfficialComicSite.baozi ? CNMediaRow : CNPosterCard,
        );
        String firstTitle() => site == OfficialComicSite.baozi
            ? tester.widget<CNMediaRow>(cards.first).title
            : tester.widget<CNPosterCard>(cards.first).title;
        await until(cards);
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        final first = firstTitle();
        final baozi = site == OfficialComicSite.baozi;
        final term = baozi ? '元尊' : '月刊少女';
        final title = baozi ? '元尊' : '月刊少女野崎君';
        await tester.enterText(find.byType(TextField), term);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        final result = find.byWidgetPredicate(
          (w) =>
              (w is CNMediaRow && w.title == title) ||
              (w is CNPosterCard && w.title == title),
        );
        await until(result);
        await Scrollable.ensureVisible(
          tester.element(result.first),
          alignment: .5,
        );
        await _tapWhenReady(tester, result);
        await until(find.text('章节目录'));
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.byType(CNMediaRow), findsWidgets);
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
        final copy = site == OfficialComicSite.copyManga;
        final chapter = Uri.parse(
          copy
              ? 'https://www.copy20.com/comic/yuekanshaonvyeqijun/chapter/8aeeabd6-a3e6-11eb-a882-024352452ce0'
              : 'https://www.twmanga.com/comic/chapter/yuanzun-weitianchuanmei_q3py2w/0_1.html',
        );
        final directory = await Directory.systemTemp.createTemp(
          'manjian-site-test-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final catalog = MemoryLibraryCatalog();
        final store = WebComicStore(
          null,
          importDownload: (path, token) async {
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
        await until(
          '首屏阅读位置',
          () => store.recent('website:${site.name}').firstOrNull?['page'] == 0,
        );
        // The lazy website may stay laid out below a non-opaque reader. An
        // indeterminate indicator on that route would tick on every idle frame.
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
        await launch(null);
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
