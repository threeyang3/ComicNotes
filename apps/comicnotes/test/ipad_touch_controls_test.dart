import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_card_hover.dart';
import 'package:comicnotes/features/library/volume_card_actions.dart';
import 'package:comicnotes/features/notes/note_image_clipboard.dart';
import 'package:comicnotes/features/settings/file_associations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  const iPad = TargetPlatformVariant({TargetPlatform.iOS});
  const tablets = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  testWidgets(
    'tablet places search and navigation inside the current page toolbar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 920);
      tester.view.padding = const FakeViewPadding(top: 24);
      final splitWidth = defaultTargetPlatform == TargetPlatform.android
          ? 600.0
          : 390.0;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          androidTablet: defaultTargetPlatform == TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();

      final toolbar = find.byKey(const ValueKey('library-page-toolbar'));
      Finder inTools(Finder matching) =>
          find.descendant(of: toolbar, matching: matching);
      Finder button(String key) => inTools(find.byKey(ValueKey(key)));
      Finder sidebar(String label) => find.widgetWithText(CNSidebarItem, label);
      final search = button('library-search-button');
      final import = button('library-import-menu');
      const windowToolbar = ValueKey('library-window-toolbar');
      expect(toolbar, findsOneWidget);
      expect(find.byKey(windowToolbar), findsNothing);
      expect(find.byKey(const ValueKey('home-layout-menu')), findsNothing);
      final homeTitle = find.byKey(const ValueKey('home-title'));
      expect(
        tester.getRect(homeTitle).left,
        lessThan(tester.getRect(toolbar).left),
      );
      expect(tester.getRect(homeTitle).bottom, tester.getRect(toolbar).bottom);
      final collapse = button('sidebar-collapse');
      expect(
        tester.getCenter(search).dx,
        lessThan(tester.getCenter(collapse).dx),
      );
      expect(
        tester.getCenter(collapse).dx,
        lessThan(tester.getCenter(import).dx),
      );
      for (final control in [search, collapse, import]) {
        expect(tester.getSize(control), const Size.square(44));
        expect(tester.getTopLeft(control).dy, greaterThanOrEqualTo(24));
      }

      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      final heading = find.byKey(const ValueKey('library-heading'));
      final filter = button('library-table-filters');
      expect(filter, findsOneWidget);
      expect(tester.getRect(toolbar).bottom, tester.getRect(heading).bottom);
      expect(tester.getRect(toolbar).right, 1100 - 24);
      expect(tester.getCenter(filter).dy, tester.getCenter(search).dy);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      expect(find.text('应用筛选'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.tap(import);
      await tester.pumpAndSettle();
      final createEntry = find.text('手动创建条目…');
      expect(createEntry, findsOneWidget);
      final mountedImport = tester.element(import);
      tester.view.physicalSize = Size(splitWidth, 900);
      await tester.pumpAndSettle();
      expect(tester.element(import), same(mountedImport));
      await tester.tap(createEntry);
      await tester.pumpAndSettle();
      expect(find.text('添加条目'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(toolbar).top,
        greaterThan(tester.getRect(heading).bottom),
      );
      expect(tester.getRect(toolbar).right, splitWidth - 24);
      final drawer = button('sidebar-expand');
      expect(drawer.hitTestable(), findsOneWidget);
      expect(filter.hitTestable(), findsOneWidget);
      expect(inTools(find.byTooltip('书库选项')).hitTestable(), findsOneWidget);
      await tester.tap(drawer);
      await tester.pumpAndSettle();
      for (final label in ['漫画', '画集', '轻小说']) {
        expect(sidebar(label).hitTestable(), findsOneWidget);
      }
      expect(sidebar('笔记').hitTestable(), findsOneWidget);
      final shelves = find.byKey(const ValueKey('library-shelves-toggle'));
      expect(shelves.hitTestable(), findsOneWidget);
      await tester.tap(shelves);
      await tester.pumpAndSettle();
      final createShelf = find.text('新建书架');
      expect(createShelf, findsNothing);
      await tester.longPress(shelves);
      await tester.pumpAndSettle();
      expect(createShelf.hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(createShelf, findsNothing);
      expect(sidebar('笔记').hitTestable(), findsOneWidget);
      await tapLibraryDestination(tester, '笔记');
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('笔记工作区'), findsOneWidget);
      expect(button('notes-filter-action').hitTestable(), findsOneWidget);
      expect(inTools(find.byTooltip('已保存视图')).hitTestable(), findsOneWidget);
      final noteSearch = find.byKey(const ValueKey('note-search'));
      expect(
        tester.getRect(noteSearch).bottom,
        lessThan(tester.getRect(toolbar).top),
      );

      final mountedNotesImport = tester.element(import);
      tester.view.physicalSize = const Size(1100, 920);
      await tester.pumpAndSettle();
      expect(tester.element(import), same(mountedNotesImport));
      expect(tester.getCenter(noteSearch).dy, tester.getCenter(toolbar).dy);
      tester.view.physicalSize = Size(splitWidth, 900);
      await tester.pumpAndSettle();

      await tester.tap(search);
      await tester.pumpAndSettle();
      final field = button('global-search-field');
      final clear = inTools(find.byTooltip('退出搜索'));
      expect(field.hitTestable(), findsOneWidget);
      expect(find.byKey(windowToolbar), findsNothing);
      expect(
        tester.getTopLeft(field).dx,
        lessThan(tester.getTopLeft(drawer).dx),
      );
      expect(tester.getSize(clear).width, greaterThanOrEqualTo(44));
      expect(tester.getSize(clear).height, greaterThanOrEqualTo(44));
      expect(inTools(find.text('书库')), findsOneWidget);
      await tester.enterText(field, '月亮');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      final mountedField = tester.element(field);
      tester.view.physicalSize = const Size(1100, 920);
      await tester.pumpAndSettle();
      expect(tester.element(field), same(mountedField));
      expect(tester.widget<TextField>(field).controller!.text, '月亮');
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

      await tester.tap(sidebar('设置'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-search')), findsOneWidget);
      expect(find.byKey(const ValueKey('setting-homeLayout')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: tablets,
  );

  testWidgets(
    'tablet reveals library actions and cover-only titles without hovering',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(
            androidTablet: defaultTargetPlatform == TargetPlatform.android,
          ),
          home: Scaffold(
            body: Column(
              children: [
                LibraryCardHover(
                  builder: (_, visible) => Text(visible ? '操作可见' : '操作隐藏'),
                ),
                const SizedBox(
                  width: 180,
                  child: CNPosterCard(title: '触控标题', revealTitleOnCover: true),
                ),
                VolumeCardActions(
                  details: IconButton(
                    key: const ValueKey('volume-info'),
                    onPressed: () {},
                    icon: const Icon(Icons.info),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('操作可见'), findsOneWidget);
      expect(find.text('触控标题'), findsOneWidget);
      final actions = tester.widget<Flex>(
        find.byKey(const ValueKey('volume-card-actions')),
      );
      expect((actions.children.single as SizedBox).width, 44);
      expect(tester.takeException(), isNull);
    },
    variant: tablets,
  );

  testWidgets(
    'Android back dismisses navigation before changing section',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 860);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog(), androidTablet: true),
      );
      await tester.pumpAndSettle();
      final openDrawer = find.byTooltip('打开导航');
      await tester.tap(openDrawer);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CNSidebarItem, '设置'));
      await tester.pumpAndSettle();
      final settings = find.byKey(const ValueKey('settings-search'));
      expect(settings, findsOneWidget);

      await tester.tap(openDrawer);
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(settings, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(settings, findsNothing);
      expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Android settings explains opening comics from the file manager',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(750, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog(), androidTablet: true),
      );
      await tester.pumpAndSettle();
      await tapLibrarySidebar(tester, '设置');
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        androidFileOpeningTitle,
      );
      await tester.pumpAndSettle();
      final action = find.text('查看方法…');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.textContaining('打开方式 → 漫笺'), findsOneWidget);
      expect(find.textContaining('普通 ZIP'), findsOneWidget);
      expect(find.text('设为默认'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'iPad file help never calls the Mac default-association channel',
    (tester) async {
      var nativeCalls = 0;
      const channel = MethodChannel('comicnotes/file-access');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        _,
      ) async {
        nativeCalls++;
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showFileAssociations(context),
                child: const Text('文件打开方式'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('文件打开方式'));
      await tester.pumpAndSettle();
      expect(find.text('在 iPad 上打开漫画'), findsOneWidget);
      expect(find.textContaining('共享 → 漫笺」'), findsOneWidget);
      expect(find.text('设为默认'), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(nativeCalls, 0);
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );

  testWidgets(
    'iPad clipboard sends image bytes, never paths or read requests',
    (tester) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('comicnotes/image-clipboard');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(NoteImageClipboard.supported, isTrue);
      const clipboard = NoteImageClipboard();
      await expectLater(clipboard.copy(Uint8List(0)), throwsArgumentError);
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      await clipboard.copy(bytes);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'writeImage');
      expect((calls.single.arguments as Map)['png'], bytes);
      // PNG decoding/dimension validation belongs to the native host and is not
      // claimed by this mocked channel test.
    },
    variant: iPad,
  );
}
