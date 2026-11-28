import 'dart:async';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_resource_link.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/phone_library_navigation.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_screen.dart';
import 'package:comicnotes/features/library/series_volume_row.dart';
import 'package:comicnotes/features/library/series_volume_sort.dart';
import 'package:comicnotes/features/library/series_workspace_notes.dart';
import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes/features/privacy/privacy_space_controller.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/app_shortcuts.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'fixtures/library_navigation.dart';
import 'shelf_contents_test.dart' show book;

const _privateSeries = SeriesId('private');
const _pin = '123456';

PrivacySpaceController _unconfiguredSpace() {
  final store = PrivateLibraryStore();
  final privacy = PrivacySpaceController(store: store);
  addTearDown(store.dispose);
  addTearDown(privacy.dispose);
  return privacy;
}

Future<PrivacySpaceController> _privateSpace(WidgetTester tester) async {
  final privacy = _unconfiguredSpace();
  final configured = await tester.runAsync(
    () => privacy.setup(_pin, createPrivacyRecoveryCode()),
  );
  expect(configured, isTrue);
  privacy.setHidden(_privateSeries, true);
  privacy.lock();
  return privacy;
}

void _setViewport(WidgetTester tester, [Size size = const Size(1180, 820)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Finder get _hiddenWorksRow => find.widgetWithText(ListTile, '隐藏的作品');

Future<void> _showDataSettings(WidgetTester tester) async {
  if (find.byType(SettingsPage).evaluate().isEmpty) {
    await tapLibrarySidebar(tester, '设置');
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('数据'));
  await tester.pumpAndSettle();
}

Future<void> _openHiddenWorks(WidgetTester tester, {bool phone = false}) async {
  await _showDataSettings(tester);
  expect(find.text('文件与存储'), findsOneWidget);
  final open = phone
      ? _hiddenWorksRow
      : find.descendant(of: _hiddenWorksRow, matching: find.text('打开…'));
  await tester.ensureVisible(open);
  await tester.pumpAndSettle();
  await tester.tap(open);
  await tester.pumpAndSettle();
}

Future<void> _sendHomePrivacyShortcut(WidgetTester tester) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

LibraryEntry _numberedPrivateVolume(
  int number, {
  bool started = false,
  bool completed = false,
  Series? series,
}) {
  final volume = book(
    '$number',
    series: series?.id.value ?? _privateSeries.value,
    read: started || completed,
    completed: completed,
  );
  return LibraryEntry(
    series: series ?? volume.series,
    publication: Publication(
      id: volume.publication.id,
      seriesId: volume.series.id,
      title: volume.publication.title,
      number: number,
    ),
    document: volume.document,
    progress: volume.progress,
  );
}

Future<void> _tapWorkspacePage(
  WidgetTester tester,
  SeriesWorkspacePage page,
) async {
  await tester.tap(find.byKey(ValueKey('series-workspace-page-${page.name}')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'the desktop privacy shortcut is active only on a configured home page',
    (tester) async {
      _setViewport(tester);
      final privacy = _unconfiguredSpace();
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      final catalog = MemoryLibraryCatalog([
        book('private-volume', series: _privateSeries.value),
      ]);
      var fileSelections = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          privacy: privacy,
          catalog: catalog,
          appPreferences: preferences,
          selectCbzPath: () async {
            fileSelections++;
            return null;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LibraryHome), findsOneWidget);
      await _sendHomePrivacyShortcut(tester);
      expect(find.text('解锁'), findsNothing);
      expect(find.text('再次输入 PIN'), findsNothing);

      expect(
        await tester.runAsync(
          () => privacy.setup(_pin, createPrivacyRecoveryCode()),
        ),
        isTrue,
      );
      privacy.setHidden(_privateSeries, true);
      privacy.lock();
      await tester.pumpAndSettle();

      await _sendHomePrivacyShortcut(tester);
      expect(find.text('解锁'), findsOneWidget);
      expect(find.text('Series private'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      await _sendHomePrivacyShortcut(tester);
      expect(find.text('解锁'), findsNothing);
      expect(privacy.unlocked, isFalse);

      await tapLibrarySidebar(tester, '主页');
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      preferences.setShortcut(
        AppShortcut.importFiles,
        ShortcutChord.encode(
          SingleActivator(
            LogicalKeyboardKey.keyP,
            shift: true,
            meta: mac,
            control: !mac,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _sendHomePrivacyShortcut(tester);
      expect(fileSelections, 1);
      expect(find.text('解锁'), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  for (final phone in [true, false]) {
    testWidgets(
      'long pressing the ${phone ? 'phone' : 'tablet'} home title requests PIN',
      (tester) async {
        _setViewport(
          tester,
          phone ? const Size(393, 852) : const Size(1050, 820),
        );
        final privacy = await _privateSpace(tester);
        await tester.pumpWidget(
          ComicNotesApp(
            iPhone: phone,
            privacy: privacy,
            catalog: MemoryLibraryCatalog([
              book('private-volume', series: _privateSeries.value),
            ]),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.byKey(const ValueKey('home-title'));
        expect(tester.widget<Text>(title).data, phone ? '在读' : '主页');
        await tester.tap(title);
        await tester.pumpAndSettle();
        expect(find.text('解锁'), findsNothing);

        await tester.longPress(title);
        await tester.pumpAndSettle();
        expect(find.text('解锁'), findsOneWidget);
        expect(find.text('Series private'), findsNothing);
        expect(privacy.unlocked, isFalse);
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  }

  testWidgets('private series require authentication and disappear on lock', (
    tester,
  ) async {
    _setViewport(tester);
    final privacy = await _privateSpace(tester);
    final catalog = MemoryLibraryCatalog([
      book('public-volume', series: 'visible'),
      book('private-volume', series: _privateSeries.value, read: true),
    ]);

    await tester.pumpWidget(ComicNotesApp(privacy: privacy, catalog: catalog));
    await tester.pumpAndSettle();
    expect(librarySidebarItem('隐私空间'), findsNothing);
    expect(librarySidebarItem('隐藏的作品'), findsNothing);
    expect(
      tester
          .widget<LibraryHome>(find.byType(LibraryHome))
          .series
          .map((summary) => summary.series.id),
      [const SeriesId('visible')],
    );
    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    expect(find.byType(MediaLibraryScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('media-poster-private')), findsNothing);

    await _openHiddenWorks(tester);
    expect(find.text('解锁'), findsOneWidget);
    expect(find.text('Series private'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(privacy.unlocked, isFalse);

    expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
    await _openHiddenWorks(tester);

    final poster = find.byKey(const ValueKey('private'));
    expect(poster, findsOneWidget);
    expect(find.byKey(const ValueKey('visible')), findsNothing);
    await tester.tap(poster);
    await tester.pumpAndSettle();
    expect(find.byTooltip('作品操作'), findsOneWidget);
    expect(find.text('锁定'), findsOneWidget);
    final volume = find.byKey(const ValueKey(DocumentId('private-volume')));
    expect(volume, findsOneWidget);

    await tester.tap(find.byTooltip('锁定隐私空间'));
    await tester.pumpAndSettle();
    expect(volume, findsNothing);
    expect(find.byTooltip('作品操作'), findsNothing);
    expect(find.byType(LibraryHome), findsOneWidget);
    expect(
      catalog
          .browseDocument(const DocumentId('private-volume'))
          ?.progress
          ?.pageIndex,
      3,
    );
  });

  testWidgets('private detail sorts by volume and can move a series out', (
    tester,
  ) async {
    _setViewport(tester, const Size(1180, 1000));
    final privacy = await _privateSpace(tester);
    expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
    final preferences = AppPreferencesStore()
      ..setSeriesDetailStyle(SeriesDetailStyle.classic);
    addTearDown(preferences.dispose);
    final catalog = MemoryLibraryCatalog([
      _numberedPrivateVolume(10, completed: true),
      _numberedPrivateVolume(2, started: true),
      _numberedPrivateVolume(1),
    ]);
    await tester.pumpWidget(
      ComicNotesApp(
        privacy: privacy,
        catalog: catalog,
        appPreferences: preferences,
      ),
    );
    await tester.pumpAndSettle();
    await _openHiddenWorks(tester);
    final poster = find.byKey(const ValueKey('private'));
    await tester.tap(poster);
    await tester.pumpAndSettle();

    expect(find.byType(SeriesCinematicHero), findsOneWidget);
    expect(find.byType(SeriesWorkspaceShell), findsNothing);
    final rows = tester.widgetList<SeriesVolumeRow>(
      find.byType(SeriesVolumeRow),
    );
    expect(rows.map((row) => row.entry.publication.number), [1, 2, 10]);
    for (final (number, status) in [(1, '未读'), (2, '在读'), (10, '已读')]) {
      final row = find.byKey(ValueKey(DocumentId('$number')));
      expect(
        find.descendant(of: row, matching: find.textContaining('第 $number 卷')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.textContaining(status)),
        findsOneWidget,
      );
    }

    expect(find.text('移出隐私空间'), findsNothing);
    expect(find.text('锁定'), findsOneWidget);
    await tester.tap(find.byTooltip('作品操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出隐私空间'));
    await tester.pumpAndSettle();
    expect(privacy.isPrivate(_privateSeries), isFalse);
    expect(privacy.unlocked, isTrue);
    expect(poster, findsNothing);
    expect(find.byType(SeriesVolumeRow), findsNothing);

    await tester.tap(find.byTooltip('锁定隐私空间'));
    await tester.pumpAndSettle();
    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-poster-private')), findsOneWidget);
    expect(privacy.unlocked, isFalse);
  });

  testWidgets('cinematic privacy detail uses the four shared workspace pages', (
    tester,
  ) async {
    _setViewport(tester, const Size(1180, 1000));
    final privacy = await _privateSpace(tester);
    final preferences = AppPreferencesStore()
      ..setSeriesDetailStyle(SeriesDetailStyle.cinematic)
      ..setSeriesCinematicVolumeLayout(SeriesVolumeLayout.compact);
    addTearDown(preferences.dispose);
    final work = Series(
      id: _privateSeries,
      title: '私密作品标题',
      author: '私密作品作者',
      description: '私密作品简介',
    );
    final catalog = MemoryLibraryCatalog([
      _numberedPrivateVolume(10, series: work, completed: true),
      _numberedPrivateVolume(2, series: work, started: true),
      _numberedPrivateVolume(1, series: work),
      book('ordinary-volume', series: 'ordinary'),
    ]);
    final timestamp = DateTime.utc(2026, 11, 1);
    final notes = MemoryAnnotationStore([
      for (final (id, volume, title) in [
        ('private-note', '2', '私密作品笔记'),
        ('ordinary-note', 'ordinary-volume', '普通作品笔记'),
      ])
        Annotation(
          id: id,
          documentId: DocumentId(volume),
          pageId: const PageId('page'),
          pageIndex: 0,
          kind: AnnotationKind.pageNote,
          title: title,
          body: title,
          createdAt: timestamp,
          updatedAt: timestamp,
        ),
    ]);
    await tester.pumpWidget(
      ComicNotesApp(
        privacy: privacy,
        catalog: catalog,
        annotationStore: notes,
        appPreferences: preferences,
      ),
    );
    await tester.pumpAndSettle();

    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('media-poster-ordinary')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('移入隐私空间…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tapWorkspacePage(tester, SeriesWorkspacePage.resources);
    await tester.tap(find.byTooltip('卷册排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卷号降序'));
    await tester.pumpAndSettle();
    final detail = find.byType(SeriesDetailScreen);
    expect(
      tester.widget<SeriesDetailScreen>(detail).sort,
      SeriesVolumeSort.numberDescending,
    );
    Navigator.of(tester.element(detail)).pop();
    await tester.pumpAndSettle();

    expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
    await _openHiddenWorks(tester);
    final poster = find.byKey(const ValueKey('private'));
    await tester.tap(poster);
    await tester.pumpAndSettle();
    expect(find.byType(SeriesWorkspaceShell), findsOneWidget);
    expect(find.byType(SeriesCinematicHero), findsOneWidget);
    expect(find.text('私密作品标题'), findsWidgets);
    expect(find.text('私密作品简介'), findsOneWidget);

    await _tapWorkspacePage(tester, SeriesWorkspacePage.resources);
    expect(
      find.byKey(const ValueKey('series-resource-overview')),
      findsOneWidget,
    );
    expect(
      tester
          .widgetList<SeriesVolumeRow>(find.byType(SeriesVolumeRow))
          .map((row) => row.entry.publication.number),
      [1, 2, 10],
    );
    expect(
      find.byKey(const ValueKey(DocumentId('ordinary-volume'))),
      findsNothing,
    );

    await _tapWorkspacePage(tester, SeriesWorkspacePage.metadata);
    expect(find.byKey(const ValueKey('series-metadata-local')), findsOneWidget);
    expect(find.textContaining('私密作品作者'), findsWidgets);

    await _tapWorkspacePage(tester, SeriesWorkspacePage.activity);
    expect(find.byType(SeriesWorkspaceNotes), findsOneWidget);
    final note = find.byKey(const ValueKey('series-note-private-note'));
    expect(note, findsOneWidget);
    expect(
      find.descendant(of: note, matching: find.text('私密作品笔记')),
      findsWidgets,
    );
    expect(
      find.byKey(const ValueKey('series-note-ordinary-note')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('锁定隐私空间'));
    await tester.pumpAndSettle();
    expect(find.byType(SeriesWorkspaceShell), findsNothing);
    expect(note, findsNothing);
    expect(privacy.unlocked, isFalse);

    expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
    await _openHiddenWorks(tester);
    await tester.tap(poster);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('作品操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出隐私空间'));
    await tester.pumpAndSettle();
    expect(privacy.isPrivate(_privateSeries), isFalse);
    expect(privacy.unlocked, isTrue);
    expect(find.byType(SeriesWorkspaceShell), findsNothing);
  });

  testWidgets(
    'tablet keeps private work actions in the same toolbar across all pages',
    (tester) async {
      _setViewport(tester, const Size(980, 820));
      final privacy = await _privateSpace(tester);
      expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
      final preferences = AppPreferencesStore()
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          privacy: privacy,
          catalog: MemoryLibraryCatalog([
            book('private-volume', series: _privateSeries.value),
          ]),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      await _openHiddenWorks(tester);
      final lock = find.byTooltip('锁定隐私空间');
      expect(tester.getSize(lock).height, greaterThanOrEqualTo(44));
      await tester.tap(find.byKey(const ValueKey('private')));
      await tester.pumpAndSettle();

      final workMenu = find.byTooltip('作品操作');
      final initialLockPosition = tester.getTopLeft(lock);
      for (final page in SeriesWorkspacePage.values) {
        await _tapWorkspacePage(tester, page);
        expect(lock.hitTestable(), findsOneWidget);
        expect(workMenu.hitTestable(), findsOneWidget);
        expect(tester.getSize(lock).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(workMenu).height, greaterThanOrEqualTo(44));
        expect(tester.getTopLeft(lock), initialLockPosition, reason: page.name);
        expect(
          find.ancestor(of: lock, matching: find.byType(AppBar)),
          findsOneWidget,
        );
      }
      await tester.tap(lock);
      await tester.pumpAndSettle();
      expect(privacy.unlocked, isFalse);
      expect(find.byType(SeriesWorkspaceShell), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Windows session lock closes the private reader and its document',
    (tester) async {
      _setViewport(tester);
      final privacy = await _privateSpace(tester);
      expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
      final catalog = MemoryLibraryCatalog([
        book('private-volume', series: _privateSeries.value),
      ]);
      final document = _TestDocument();
      await tester.pumpWidget(
        ComicNotesApp(
          privacy: privacy,
          catalog: catalog,
          openDocument: (_) async => document,
        ),
      );
      await tester.pumpAndSettle();
      await _openHiddenWorks(tester);
      await tester.tap(find.byKey(const ValueKey('private')));
      await tester.pumpAndSettle();
      final volume = find.byKey(const ValueKey(DocumentId('private-volume')));
      await tester.ensureVisible(volume);
      await tester.tap(volume);
      await tester.pumpAndSettle();
      expect(find.byType(ComicReaderScreen), findsOneWidget);

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'comicnotes/privacy-window',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('lock')),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(privacy.unlocked, isFalse);
      expect(find.byType(ComicReaderScreen), findsNothing);
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(document.closed, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the phone shelves omit hidden works and data settings opens it',
    (tester) async {
      _setViewport(tester, const Size(393, 852));
      final privacy = await _privateSpace(tester);
      await tester.pumpWidget(
        ComicNotesApp(
          iPhone: true,
          privacy: privacy,
          catalog: MemoryLibraryCatalog([
            book('private-volume', series: _privateSeries.value),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(PhoneLibraryNavigation),
          matching: find.text('书库'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('书库分类').hitTestable());
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('所有作品')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('隐私空间')),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('隐藏的作品')),
        findsNothing,
      );

      Navigator.of(tester.element(sheet)).pop();
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(PhoneLibraryNavigation),
          matching: find.text('设置'),
        ),
      );
      await tester.pumpAndSettle();
      await _openHiddenWorks(tester, phone: true);
      expect(find.text('解锁'), findsOneWidget);
    },
  );

  testWidgets('first use starts from a work before settings shows the entry', (
    tester,
  ) async {
    _setViewport(tester);
    final privacy = _unconfiguredSpace();
    final catalog = MemoryLibraryCatalog([book('first', series: 'visible')]);
    await tester.pumpWidget(ComicNotesApp(privacy: privacy, catalog: catalog));
    await tester.pumpAndSettle();
    await _showDataSettings(tester);
    expect(_hiddenWorksRow, findsNothing);

    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('media-poster-visible')));
    await tester.pumpAndSettle();
    final details = tester.widget<SeriesDetailScreen>(
      find.byType(SeriesDetailScreen),
    );
    details.onMoveToPrivacySpace!.call();
    await tester.pumpAndSettle();
    expect(find.text('再次输入 PIN'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
  });

  testWidgets('an unreadable privacy file can be diagnosed from settings', (
    tester,
  ) async {
    _setViewport(tester);
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('manjian-privacy-test-'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/${PrivateLibraryStore.fileName}')
      ..writeAsStringSync('invalid private library settings');
    final store = PrivateLibraryStore(file: file);
    addTearDown(store.dispose);
    final privacy = PrivacySpaceController(store: store);
    addTearDown(privacy.dispose);
    expect(privacy.unavailable, isTrue);
    await tester.pumpWidget(
      ComicNotesApp(privacy: privacy, catalog: MemoryLibraryCatalog()),
    );
    await tester.pumpAndSettle();
    await _openHiddenWorks(tester);
    expect(find.textContaining('暂时无法读取隐私'), findsOneWidget);
    expect(find.text('解锁'), findsNothing);
  });

  testWidgets('moving a work hides every existing volume and keeps its data', (
    tester,
  ) async {
    _setViewport(tester);
    final privacy = await _privateSpace(tester);
    expect(await tester.runAsync(() => privacy.unlock(_pin)), isTrue);
    const id = SeriesId('visible');
    final catalog = MemoryLibraryCatalog([
      book('first', series: id.value, read: true),
      book('second', series: id.value),
    ]);
    const shelf = ShelfId('shelf');
    catalog.saveShelf(
      Shelf(id: shelf, title: 'Sample shelf'),
      initialSeries: id,
    );
    await tester.pumpWidget(ComicNotesApp(privacy: privacy, catalog: catalog));
    await tester.pumpAndSettle();
    await tapLibraryDestination(tester, '媒体库');
    await tester.pumpAndSettle();
    final poster = find.byKey(const ValueKey('media-poster-visible'));
    await tester.tap(poster);
    await tester.pumpAndSettle();
    final details = tester.widget<SeriesDetailScreen>(
      find.byType(SeriesDetailScreen),
    );
    details.onMoveToPrivacySpace!.call();
    await tester.pumpAndSettle();

    expect(privacy.hiddenSeriesIds, contains(id));
    expect(privacy.unlocked, isFalse);
    expect(find.byType(SeriesDetailScreen), findsNothing);
    expect(poster, findsNothing);
    expect(catalog.entriesOnShelf(shelf), hasLength(2));
    expect(
      catalog.browseDocument(const DocumentId('first'))?.progress?.pageIndex,
      3,
    );
  });

  testWidgets('locked startup and library links cannot open a private work', (
    tester,
  ) async {
    _setViewport(tester);
    final privacy = await _privateSpace(tester);
    final catalog = MemoryLibraryCatalog([
      book('private-volume', series: _privateSeries.value, read: true),
    ]);
    final preferences = AppPreferencesStore()
      ..setStartupPage(AppStartupPage.lastRead);
    final links = StreamController<Uri>.broadcast();
    addTearDown(preferences.dispose);
    addTearDown(links.close);
    var opens = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        privacy: privacy,
        catalog: catalog,
        appPreferences: preferences,
        agentResourceLinks: links.stream,
        openDocument: (_) async {
          opens++;
          throw StateError('A locked private document must not be opened');
        },
      ),
    );
    await tester.pumpAndSettle();
    links.add(const SeriesResourceLink(_privateSeries).uri);
    links.add(const DocumentResourceLink(DocumentId('private-volume')).uri);
    await tester.pumpAndSettle();
    expect(opens, 0);
    expect(find.textContaining('Series private'), findsNothing);
    expect(find.byType(MediaLibraryScreen), findsOneWidget);
  });
}

class _TestDocument extends ComicDocument {
  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );
  static const _page = PageId('private-page');
  static final _locator = SourcePageLocator(
    entryName: 'page.png',
    entryOccurrence: 0,
    archiveOrder: 0,
    uncompressedSize: _image.length,
    crc32: 0,
  );

  bool closed = false;
  @override
  DocumentId get id => const DocumentId('private-volume');
  @override
  String get fingerprint => 'private-fingerprint';
  @override
  List<ComicPage> get pages => [
    ComicPage(id: _page, index: 0, locator: _locator, size: _image.length),
  ];
  @override
  List<DocumentPage> get documentPages => [
    DocumentPage(
      id: _page,
      pageIndex: 0,
      sourceName: 'page.png',
      locator: _locator,
    ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => _image;
  @override
  void close() => closed = true;
}
