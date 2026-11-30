import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/standalone_comic_detail.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixtures/library_navigation.dart';
import 'remote_fixture.dart';

void main() {
  testWidgets(
    'macOS shows compact detail for a plain local comic and keeps rich details accessible',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-standalone-detail-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final catalog = MemoryLibraryCatalog();
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'comics'),
      );
      Future<LibraryEntry> importComic(String name, {String? comicInfo}) async {
        final file = File(p.join(root.path, '$name.cbz'));
        await file.writeAsBytes(remoteArchive(count: 2, comicInfo: comicInfo));
        return (await importer.importFile(file.path)).entry;
      }

      final (plain, withImprint, withChapter) = (await tester.runAsync(
        () async {
          return (
            await importComic('扫描原稿'),
            await importComic(
              '馆藏原稿',
              comicInfo: '<ComicInfo><Imprint>藏书本</Imprint></ComicInfo>',
            ),
            await importComic(
              '目录原稿',
              comicInfo:
                  '<ComicInfo><Pages><Page Image="0" Bookmark="第一章"/>'
                  '</Pages></ComicInfo>',
            ),
          );
        },
      ))!;

      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) {
            final entry = catalog.browseDocument(id)!;
            return CbzDocument.open(entry.replica!.location, id: id);
          },
        ),
      );
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '漫画');
      await tester.pumpAndSettle();

      final compact = find.byKey(const ValueKey('standalone-comic-detail'));
      final classification = find.descendant(
        of: find.byType(StandaloneComicDetail),
        matching: find.byType(FutureBuilder<ComicInfo?>),
      );
      Future<ComicInfo?> openAndClassify(LibraryEntry entry) async {
        await tester.tap(
          find.byKey(ValueKey('media-poster-${entry.series.id.value}')),
        );
        await tester.pumpAndSettle();
        expect(classification, findsOneWidget);
        final future = tester
            .widget<FutureBuilder<ComicInfo?>>(classification)
            .future!;
        var classified = false;
        future.whenComplete(() => classified = true).ignore();
        await tester.runAsync(() async {
          for (var attempt = 0; attempt < 200 && !classified; attempt++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        expect(classified, isTrue);
        await tester.pumpAndSettle();
        return future;
      }

      expect((await openAndClassify(withImprint))?.imprint, '藏书本');
      expect(compact, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(
        (await openAndClassify(withChapter))?.chapters.single.title,
        '第一章',
      );
      expect(compact, findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(await openAndClassify(plain), isNull);
      expect(compact, findsOneWidget);
      expect(find.text('CBZ · 2 页').hitTestable(), findsOneWidget);
      expect(find.text('开始阅读').hitTestable(), findsOneWidget);
      expect(find.text('文件详情').hitTestable(), findsOneWidget);
      final chapters = find.widgetWithText(TextButton, '聚合目录');
      expect(chapters.hitTestable(), findsOneWidget);
      await tester.tap(chapters);
      await tester.pumpAndSettle();
      final closeChapters = find.byTooltip('关闭聚合目录');
      expect(closeChapters.hitTestable(), findsOneWidget);
      await tester.tap(closeChapters);
      await tester.pumpAndSettle();
      expect(compact, findsOneWidget);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看完整作品详情'));
      await tester.pumpAndSettle();
      expect(compact, findsNothing);
      expect(seriesDetailTitle(plain.series.title), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
