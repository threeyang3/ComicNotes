import 'dart:async';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/library/library_window_toolbar.dart';
import 'package:comicnotes/features/library/library_macos_chrome.dart';
import 'package:comicnotes/features/library/resizable_sidebar.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/library/volume_card_actions.dart';
import 'package:comicnotes/features/library/series_resource_overview.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _libraryWindowChannel = MethodChannel('comicnotes/library-window');

Future<void> _emitLibraryWindowLayout(
  WidgetTester tester, {
  required bool fullscreen,
  required double topInset,
}) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
  _libraryWindowChannel.name,
  const StandardMethodCodec().encodeMethodCall(
    MethodCall('libraryWindowLayoutChanged', {
      'fullscreen': fullscreen,
      'topInset': topInset,
    }),
  ),
  (_) {},
);

void main() {
  testWidgets(
    'macOS library and detail bar avoid the revealed fullscreen title bar',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final oldAvailable = CNCompactWindowToolbar.available;
      CNCompactWindowToolbar.available = true;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1220, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() => CNCompactWindowToolbar.available = oldAvailable);
      var initialReads = 0;
      messenger.setMockMethodCallHandler(_libraryWindowChannel, (call) async {
        expect(call.method, 'getLibraryWindowLayout');
        initialReads++;
        return {'fullscreen': true, 'topInset': 44.0};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_libraryWindowChannel, null),
      );

      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      const seriesId = SeriesId('native-fullscreen-series');
      await tester.pumpWidget(
        ComicNotesApp(
          appPreferences: preferences,
          catalog: MemoryLibraryCatalog([
            LibraryEntry(
              series: Series(id: seriesId, title: '全屏验收'),
              publication: Publication(
                id: const PublicationId('fullscreen-publication'),
                seriesId: seriesId,
                title: '第 1 卷',
                number: 1,
              ),
              document: Document(
                id: const DocumentId('fullscreen-document'),
                format: DocumentFormat.cbz,
                pageCount: 20,
              ),
            ),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(initialReads, 1);

      Future<void> emitLayout(bool fullscreen, double topInset) async {
        await _emitLibraryWindowLayout(
          tester,
          fullscreen: fullscreen,
          topInset: topInset,
        );
        await tester.pumpAndSettle();
      }

      final windowSpace = find.byKey(
        const ValueKey('library-native-window-controls-space'),
      );
      final sidebar = find.byKey(const ValueKey('sidebar-collapse'));
      final revealedSidebar = tester.getTopLeft(sidebar);
      await emitLayout(true, 0);
      final fullscreenSidebar = tester.getTopLeft(sidebar);
      expect(revealedSidebar - fullscreenSidebar, const Offset(0, 44));
      expect(windowSpace, findsNothing);
      await emitLayout(false, 0);
      expect(tester.getSize(windowSpace).width, 65);
      expect(
        tester.getTopLeft(sidebar) - fullscreenSidebar,
        const Offset(65, 0),
      );
      await emitLayout(true, 0);
      expect(tester.getTopLeft(sidebar), fullscreenSidebar);

      await tester.tap(
        find.byKey(const ValueKey('media-poster-native-fullscreen-series')),
      );
      await tester.pumpAndSettle();
      final detailBar = find.descendant(
        of: find.byType(CNCompactWindowToolbar),
        matching: find.byType(AppBar),
      );
      final detailBarElement = tester.element(detailBar);
      final fullscreenDetailBar = tester.getTopLeft(detailBar);
      expect(tester.widget<AppBar>(detailBar).leadingWidth, 30);
      await emitLayout(true, 52);
      expect(tester.element(detailBar), same(detailBarElement));
      expect(
        tester.getTopLeft(detailBar) - fullscreenDetailBar,
        const Offset(0, 52),
      );
      await emitLayout(true, 0);
      expect(tester.getTopLeft(detailBar), fullscreenDetailBar);
      await emitLayout(true, 36);
      await emitLayout(false, 36);
      expect(tester.widget<AppBar>(detailBar).leadingWidth, 95);
      expect(tester.getTopLeft(detailBar), fullscreenDetailBar);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(windowSpace, findsOneWidget);
      expect(initialReads, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS window layout events take priority over the pending initial reply',
    (tester) async {
      final initialReply = Completer<Map<String, Object>>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_libraryWindowChannel, (call) async {
        expect(call.method, 'getLibraryWindowLayout');
        return initialReply.future;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_libraryWindowChannel, null),
      );

      final window = MacLibraryWindowLayout();
      addTearDown(window.dispose);
      await _emitLibraryWindowLayout(tester, fullscreen: true, topInset: 36);
      initialReply.complete({'fullscreen': false, 'topInset': 0.0});
      await tester.pump();

      expect(window.value, (fullscreen: true, topInset: 36.0));
    },
  );

  testWidgets(
    'macOS viewport changes lay out the existing library shell',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ComicNotesApp(catalog: MemoryLibraryCatalog()));
      await tester.pumpAndSettle();

      final library = find.byType(LibraryScreen);
      final toolbar = find.byType(LibraryWindowToolbar);
      final initialLibrary = tester.widget<LibraryScreen>(library);
      final initialToolbar = tester.widget<LibraryWindowToolbar>(toolbar);
      expect(tester.getSize(toolbar).width, 1200);

      tester.view.physicalSize = const Size(1320, 860);
      await tester.pumpAndSettle();
      expect(tester.getSize(toolbar).width, 1320);
      expect(tester.widget<LibraryScreen>(library), same(initialLibrary));
      expect(
        tester.widget<LibraryWindowToolbar>(toolbar),
        same(initialToolbar),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS toolbar button uses a capsule and respects the group outline',
    (tester) async {
      const group = ValueKey('test-control-group');
      const button = ValueKey('test-active-control');
      var presses = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => CNMacControlGroup(
                  key: group,
                  liveGlass: false,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: button,
                        style: macLibraryIconStyle(context, active: true),
                        onPressed: () => presses++,
                        icon: const Icon(Icons.checklist),
                      ),
                      IconButton(
                        style: CNCompactWindowToolbar.buttonStyle(context),
                        onPressed: () {},
                        icon: const Icon(Icons.tune),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final groupBounds = tester.getRect(find.byKey(group));
      final buttonBounds = tester.getRect(find.byKey(button));
      final buttonMaterial = tester.widget<Material>(
        find.descendant(
          of: find.byKey(button),
          matching: find.byType(Material),
        ),
      );
      expect(buttonMaterial.shape, isA<StadiumBorder>());
      expect(buttonBounds.left - groupBounds.left, 2);
      expect(buttonBounds.top - groupBounds.top, 2);
      final outsideOutline = groupBounds.topLeft + const Offset(3, 3);
      expect(buttonBounds.contains(outsideOutline), isTrue);
      await tester.tapAt(outsideOutline);
      expect(presses, 0);
      await tester.tapAt(buttonBounds.center);
      expect(presses, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'window glass keeps the focused import menu and its callbacks',
    (tester) async {
      final originalAvailable = CNNativeGlass.available;
      CNNativeGlass.available = true;
      addTearDown(() => CNNativeGlass.available = originalAvailable);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      final enabled = ValueNotifier(false);
      addTearDown(enabled.dispose);
      var folderImports = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
          home: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (context, useGlass, _) => CNLiquidGlassScope(
              enabled: useGlass,
              child: Scaffold(
                appBar: LibraryWindowToolbar(
                  title: '书库',
                  collapsed: false,
                  onToggleSidebar: () {},
                  onImport: () {},
                  onImportFolder: () => folderImports++,
                  onAdd: () {},
                  onSources: null,
                ),
              ),
            ),
          ),
        ),
      );
      final importMenu = find.byTooltip('导入漫画');
      final originalBounds = tester.getRect(importMenu);
      expect(find.byType(AppKitView), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final focusedImport = FocusManager.instance.primaryFocus;
      expect(focusedImport, isNotNull);

      enabled.value = true;
      await tester.pumpAndSettle();
      expect(tester.getRect(importMenu), originalBounds);
      expect(
        tester.widget<AppKitView>(find.byType(AppKitView)).viewType,
        'comicnotes/glass-backdrop',
      );
      expect(FocusManager.instance.primaryFocus, same(focusedImport));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入本地文件夹…'));
      await tester.pumpAndSettle();
      expect(folderImports, 1);

      enabled.value = false;
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsNothing);
      expect(tester.getRect(importMenu), originalBounds);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'native window controls keep their row while sidebar completely hides',
    (tester) async {
      final native = CNCompactWindowToolbar.available;
      CNCompactWindowToolbar.available = true;
      addTearDown(() => CNCompactWindowToolbar.available = native);
      var collapsed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, update) => Scaffold(
              appBar: LibraryWindowToolbar(
                title: '书库',
                collapsed: collapsed,
                onToggleSidebar: () => update(() => collapsed = !collapsed),
                onImport: () {},
                onImportFolder: () {},
                onAdd: () {},
                onSources: null,
              ),
              body: Row(
                children: [
                  ResizableSidebar(
                    collapsed: collapsed,
                    builder: (width, _) =>
                        SizedBox(width: width, child: const Text('书库侧栏')),
                  ),
                  const Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text('主页'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = tester.getRect(
        find.byKey(const ValueKey('sidebar-collapse')),
      );
      final add = tester.getRect(
        find.byKey(const ValueKey('library-import-menu')),
      );
      expect(add.center.dy, closeTo(toggle.center.dy, 1));
      expect(toggle.left, greaterThanOrEqualTo(83));
      expect(tester.getTopLeft(find.text('主页')).dy, greaterThanOrEqualTo(44));
      await tester.tap(find.byKey(const ValueKey('sidebar-collapse')));
      await tester.pumpAndSettle();
      expect(find.text('书库侧栏'), findsNothing);
      expect(find.byKey(const ValueKey('sidebar-resize-handle')), findsNothing);
      expect(tester.getTopLeft(find.text('主页')).dx, 0);
      expect(find.byKey(const ValueKey('sidebar-expand')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-expand')));
      await tester.pumpAndSettle();
      expect(find.text('书库侧栏'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('volume action gaps shrink to fit while targets stay fixed', (
    tester,
  ) async {
    Widget action(String id) => IconButton(
      key: ValueKey(id),
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () {},
      icon: const Icon(Icons.circle, size: 16),
    );
    Future<void> show(double availableHeight) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: availableHeight),
              child: VolumeCardActions(
                details: action('info'),
                readStatus: action('read'),
                storage: action('download'),
                local: const Icon(Icons.computer, key: ValueKey('local')),
              ),
            ),
          ),
        ),
      ),
    );
    List<Rect> bounds() => [
      for (final id in ['info', 'read', 'download', 'local'])
        tester.getRect(find.byKey(ValueKey(id))),
    ];
    await show(130);
    final roomy = bounds();
    await show(99);
    final tight = bounds();
    for (var i = 0; i < tight.length; i++) {
      expect(tight[i].center.dx, tight.first.center.dx);
      expect(tight[i].size, roomy[i].size);
      if (i == 0) continue;
      final tightGap = tight[i].top - tight[i - 1].bottom;
      final roomyGap = roomy[i].top - roomy[i - 1].bottom;
      expect(tightGap, greaterThanOrEqualTo(0));
      expect(tightGap, lessThan(roomyGap));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'resource overview is compact but still expands file list and gaps',
    (tester) async {
      final series = Series(id: const SeriesId('s'), title: '同版作品');
      final entries = [
        for (final number in [1, 3])
          LibraryEntry(
            series: series,
            edition: '日版',
            publication: Publication(
              id: PublicationId('p$number'),
              seriesId: series.id,
              title: '第 $number 卷',
              number: number,
            ),
            document: Document(
              id: DocumentId('d$number'),
              format: DocumentFormat.cbz,
              title: 'vol$number.cbz',
              pageCount: 120,
            ),
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 700,
                child: SeriesResourceOverviewPanel(
                  scope: SeriesResourceEdition.fromEntries('日版', entries, {
                    const DocumentId('d1'),
                  }),
                  scopeLabel: '日版',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('文件清单'), findsNothing);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('series-resource-overview')))
            .height,
        lessThanOrEqualTo(48),
      );
      await tester.tap(find.byKey(const ValueKey('resource-summary-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('文件清单'), findsOneWidget);
      expect(find.text('第 2 卷未登记'), findsOneWidget);
      expect(find.byTooltip('已入库 2 个文件'), findsOneWidget);
      expect(find.byTooltip('本机可读 1 个文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
