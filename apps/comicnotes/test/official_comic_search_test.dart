import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/official_comic_reader.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_chapter_images.dart';

void main() {
  for (final site in [
    OfficialComicSite.copyMangaCn,
    OfficialComicSite.copyManga,
  ]) {
    testWidgets(
      'native search fetches one result page and resets the offset on a new query (${site.name})',
      (tester) async {
        final requests = <Uri>[];
        var attempts = 0;
        final store = WebComicStore(null);
        final preferences = ReaderPreferencesStore();
        addTearDown(store.close);
        addTearDown(preferences.dispose);
        final server = (await tester.runAsync(() async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen((req) async {
            requests.add(req.uri);
            final params = req.uri.queryParameters;
            final offset = int.parse(params['offset']!);
            if (params['q'] == '重试查询' && ++attempts == 1) {
              req.response.statusCode = HttpStatus.serviceUnavailable;
              await req.response.close();
              return;
            }
            final empty = params['q'] == '空';
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'code': 200,
                'results': {
                  'offset': offset,
                  'total': empty ? 0 : 13,
                  'list': [
                    if (!empty)
                      {
                        'name': '作品 $offset',
                        'path_word': 'work',
                        'author': [
                          {'name': '作者名'},
                        ],
                      },
                  ],
                },
              }),
            );
            await req.response.close();
          });
          return server;
        }))!;
        addTearDown(() => server.close(force: true));
        // Flutter can build subsequent frames in the binding's own zone.
        final previous = HttpOverrides.current;
        HttpOverrides.global = ChapterImageFixture(
          server.port,
          host: site.homeHost,
        );
        addTearDown(() => HttpOverrides.global = previous);
        Future<void> waitFor(String text) async {
          for (var i = 0; i < 100 && find.text(text).evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          expect(find.text(text), findsWidgets);
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: OfficialComicReader(
              site: site,
              start: Uri.https(site.homeHost, '/search', {
                'q': '芙莉蓮 & 勇者',
                'q_type': 'name',
              }),
              preferences: preferences,
              store: store,
              appPreferences: const AppPreferences(),
              onWebViewCreated: (_) =>
                  fail('Search should not start a WebView'),
            ),
          ),
        );
        await waitFor('作品 0');
        expect(find.text('作者名'), findsOneWidget);
        await tester.ensureVisible(find.text('2'));
        await tester.tap(find.text('2'));
        await tester.tap(find.text('2'));
        await tester.pump();
        expect(find.text('作品 0'), findsWidgets);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        await waitFor('作品 12');
        // Returning to the page from the initial search (which had no
        // explicit page=1) and back again must not issue another request.
        // Drafts are local UI state, even while paging through cached results.
        await tester.enterText(find.byType(TextField), '未提交');
        for (final (page, title) in [('1', '作品 0'), ('2', '作品 12')]) {
          await tester.ensureVisible(find.text(page));
          await tester.tap(find.text(page));
          await tester.pump();
          expect(find.text(title), findsWidgets);
          expect(find.byType(LinearProgressIndicator), findsNothing);
        }
        expect(requests, hasLength(2));
        expect(find.text('未提交'), findsOneWidget);
        await tester.tap(find.byTooltip('切换到紧凑目录'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('切换到封面画廊'), findsOneWidget);
        expect(requests, hasLength(2));
        await tester.enterText(find.byType(TextField), '重试查询');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await waitFor('重试');
        expect(find.text('作品 12'), findsWidgets);
        expect(find.textContaining('503'), findsOneWidget);
        await tester.tap(find.text('重试'));
        await waitFor('作品 0');
        expect(attempts, 2);
        expect(find.text('重试'), findsNothing);
        await tester.enterText(find.byType(TextField), '空');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await waitFor('没有找到相关作品');
        expect(requests.map((r) => r.path).toSet(), {
          '/api/kb/web/searchcl/comics',
        });
        expect(requests.map((r) => r.queryParameters['q']), [
          '芙莉蓮 & 勇者',
          '芙莉蓮 & 勇者',
          '重试查询',
          '重试查询',
          '空',
        ]);
        expect(requests.map((r) => r.queryParameters['q_type']).toSet(), {
          'name',
        });
        expect(requests.map((r) => r.queryParameters['offset']), [
          '0',
          '12',
          '0',
          '0',
          '0',
        ]);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
