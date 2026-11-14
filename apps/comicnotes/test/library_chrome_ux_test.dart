import 'package:comicnotes/features/library/library_window_toolbar.dart';
import 'package:comicnotes/features/library/resizable_sidebar.dart';
import 'package:comicnotes/features/library/volume_card_actions.dart';
import 'package:comicnotes/features/library/series_resource_overview.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

  testWidgets('volume info/read/storage affordances share one vertical axis', (
    tester,
  ) async {
    Widget action(String id) => IconButton(
      key: ValueKey(id),
      onPressed: () {},
      icon: const Icon(Icons.circle),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: VolumeCardActions(
              details: action('info'),
              readStatus: action('read'),
              storage: action('download'),
            ),
          ),
        ),
      ),
    );
    final rects = [
      for (final id in ['info', 'read', 'download'])
        tester.getRect(find.byKey(ValueKey(id))),
    ];
    expect(rects[0].center.dx, rects[1].center.dx);
    expect(rects[1].center.dx, rects[2].center.dx);
    expect(rects[0].bottom, lessThanOrEqualTo(rects[1].top));
    expect(rects[1].bottom, lessThanOrEqualTo(rects[2].top));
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
                  overview: SeriesResourceOverview(
                    entries,
                    availableLocalDocuments: {const DocumentId('d1')},
                  ),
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
      expect(find.text('已入库'), findsOneWidget);
      expect(find.text('2 个文件'), findsOneWidget);
      expect(find.text('本机可读'), findsOneWidget);
      expect(find.text('1 个文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
