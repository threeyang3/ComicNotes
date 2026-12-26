import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/phone_library_navigation.dart';
import 'package:comicnotes/features/library/series_detail_screen.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test/remote_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'iPhone imports a cloud CBZ, splits a spread and resumes reading',
    (tester) async {
      expect(
        await const MethodChannel(
          'comicnotes/platform',
        ).invokeMethod<bool>('isPhone'),
        isTrue,
      );
      await CNNativeGlass.initialize();
      final libraryGlyph = await const MethodChannel(
        'comicnotes/native-glass',
      ).invokeMethod<Uint8List>('systemSymbol', 'books.vertical.fill');
      expect(libraryGlyph, isNotEmpty);
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-iphone.',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final databasePath = p.join(workspace.path, 'library.sqlite');
      final preferenceFile = File(
        p.join(workspace.path, 'reader-preferences.json'),
      );
      final appPreferenceFile = File(
        p.join(workspace.path, 'app-preferences.json'),
      );
      final remote = RemoteFixture(
        remoteArchive(count: 3, wideFirstPage: true),
      );
      Future<
        ({
          SqliteLibraryCatalog catalog,
          ReaderPreferencesStore preferences,
          Future<void> Function() close,
        })
      >
      launchWorkspace() async {
        final database = sqlite3.open(databasePath);
        final catalog = SqliteLibraryCatalog(database);
        final store = SqliteDocumentStore(database);
        final preferences = ReaderPreferencesStore(
          file: preferenceFile,
          database: database,
          defaultSplitWide: true,
        );
        final appPreferences = AppPreferencesStore(
          file: appPreferenceFile,
          defaultLiquidGlass: true,
        )..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
        final registry = SourceRegistry([remote]);
        final opener = OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: catalog,
          sources: registry,
        );
        final sources = SourcesController(
          registry: registry,
          catalog: catalog,
          importer: AddRemotePublication(
            catalog: catalog,
            validateFirstPage: validatePageImage,
          ),
          describeSources: () => [
            BrowseSourceInfo(
              remote.id,
              '演示网盘',
              SourceLocator('opaque-root'),
              '',
              providerLabel: 'WebDAV',
            ),
          ],
        );
        var closed = false;
        Future<void> close() async {
          if (closed) return;
          closed = true;
          try {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          } finally {
            sources.dispose();
            preferences.dispose();
            appPreferences.dispose();
            catalog.close();
          }
        }

        addTearDown(close);
        await tester.pumpWidget(
          ComicNotesApp(
            iPhone: true,
            catalog: catalog,
            annotationStore: SqliteAnnotationStore(database),
            appPreferences: appPreferences,
            readerPreferences: preferences,
            sources: sources,
            openDocument: opener.execute,
          ),
        );
        await tester.pumpAndSettle();
        return (catalog: catalog, preferences: preferences, close: close);
      }

      final initial = await launchWorkspace();
      final catalog = initial.catalog;

      final tabs = find.byType(PhoneLibraryNavigation);
      final glass = find.descendant(of: tabs, matching: find.byType(UiKitView));
      if (CNNativeGlass.available && CNNativeGlass.systemAllowsGlass.value) {
        expect(glass, findsOne);
        CNNativeGlass.systemAllowsGlass.value = false;
        await tester.pumpAndSettle();
        expect(glass, findsNothing);
        CNNativeGlass.systemAllowsGlass.value = true;
        await tester.pumpAndSettle();
        expect(glass, findsOne);
      } else {
        expect(glass, findsNothing);
      }
      Future<void> tab(String label) async {
        await tester.tap(find.descendant(of: tabs, matching: find.text(label)));
        await tester.pumpAndSettle();
      }

      Finder immersiveReadingAction(String label) {
        final detail = find.byType(SeriesDetailScreen);
        expect(detail, findsOne);
        final backdrop = find.descendant(
          of: detail,
          matching: find.byKey(const ValueKey('series-cinematic-background')),
        );
        expect(backdrop, findsOne);
        expect(
          find.descendant(of: backdrop, matching: find.byType(ComicCover)),
          findsOne,
        );
        final artwork = find.descendant(
          of: detail,
          matching: find.byKey(const ValueKey('series-cinematic-artwork')),
        );
        expect(artwork, findsOne);
        expect(
          find.descendant(of: artwork, matching: find.byType(ComicCover)),
          findsOne,
        );
        final intro = find.descendant(
          of: detail,
          matching: find.byKey(const ValueKey('series-cinematic-content')),
        );
        final action = find.descendant(
          of: intro,
          matching: find.widgetWithText(FilledButton, label),
        );
        expect(action.hitTestable(), findsOne);
        return action;
      }

      for (final label in ['在读', '书库', '网盘', '笔记', '设置']) {
        expect(find.descendant(of: tabs, matching: find.text(label)), findsOne);
      }
      await tab('设置');
      expect(find.byKey(const ValueKey('phone-settings-reading')), findsOne);
      await tab('笔记');
      expect(find.byKey(const ValueKey('notes-workspace-title')), findsOne);
      await tab('书库');
      await tester.tap(find.byTooltip('书库分类'));
      await tester.pumpAndSettle();
      expect(find.text('已下载'), findsOne);
      await tester.tap(find.text('所有作品'));
      await tester.pumpAndSettle();

      await tab('网盘');
      await tester.tap(find.text('演示网盘'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(childDirectory.name));
      await tester.pumpAndSettle();
      expect(remote.opens, 0);
      expect(find.text(candidate.name), findsOne);
      await tester.tap(find.text('加入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入书库'));
      await tester.pumpAndSettle();

      expect(catalog.entries, hasLength(1));
      expect(tabs, findsNothing);
      final start = immersiveReadingAction('开始阅读');
      final volumes = find.byType(SeriesVolumeRail);
      await tester.scrollUntilVisible(
        volumes,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const PageStorageKey('series-reading-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<SeriesVolumeRail>(volumes).itemCount, 1);
      expect(
        find.descendant(of: volumes, matching: find.byType(ComicCover)),
        findsOne,
      );
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pumpAndSettle();
      Finder readerBack() => find.byTooltip(
        MaterialLocalizations.of(
          tester.element(find.byType(ComicReaderScreen)),
        ).backButtonTooltip,
      );
      final reader = tester.widget<ComicReaderScreen>(
        find.byType(ComicReaderScreen),
      );
      expect(reader.preferences.doublePage, isFalse);
      expect(reader.preferences.splitWide, isTrue);
      expect(find.text('1a / 3'), findsOne);
      expect(find.byTooltip('更多阅读操作'), findsOne);
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('1b / 3'), findsOne);
      final entry = catalog.entries.single;
      expect(entry.progress!.pageIndex, 0);
      await tester.tap(readerBack());
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderScreen), findsNothing);
      await initial.close();

      final reopened = await launchWorkspace();
      expect(reopened.catalog.entries.single.document.id, entry.document.id);
      expect(reopened.catalog.entries.single.progress!.pageIndex, 0);
      expect(reopened.preferences.lastReadDocumentId, entry.document.id.value);
      await tab('在读');
      final resume = find.widgetWithText(FilledButton, '继续阅读');
      expect(resume, findsOne);
      await tester.tap(
        find.descendant(
          of: find.byKey(
            ValueKey('home-reading-feature:${entry.series.id.value}'),
          ),
          matching: find.widgetWithText(TextButton, '详情'),
        ),
      );
      await tester.pumpAndSettle();
      immersiveReadingAction('继续阅读');
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(resume);
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderScreen), findsOne);
      expect(find.text('1b / 3'), findsOne);
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOne);
      expect(reopened.catalog.entries.single.progress!.pageIndex, 1);
      expect(tester.takeException(), isNull);
      await tester.tap(readerBack());
      await tester.pumpAndSettle();
    },
  );
}
