import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _page(SeriesWorkspacePage page) =>
    find.byKey(ValueKey('series-workspace-page-${page.name}'));

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Widget _host({
  required Widget child,
  bool dark = false,
  double scale = 1,
  TargetPlatform platform = TargetPlatform.macOS,
}) => MaterialApp(
  theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('mounts only the selected page and releases the previous one', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 700));
    final mounted = <SeriesWorkspacePage>{};
    final disposed = <SeriesWorkspacePage>[];
    final built = <SeriesWorkspacePage>[];
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceShell(
          pageBuilder: (context, page, select) {
            built.add(page);
            return _PageProbe(
              page: page,
              mounted: mounted,
              disposed: disposed,
              child: TextButton(
                onPressed: () => select(SeriesWorkspacePage.resources),
                child: const Text('管理卷册'),
              ),
            );
          },
        ),
      ),
    );
    expect(built, [SeriesWorkspacePage.reading]);
    expect(mounted, {SeriesWorkspacePage.reading});
    await tester.tap(find.text('管理卷册'));
    await tester.pump();
    expect(mounted, {SeriesWorkspacePage.resources});
    expect(disposed, [SeriesWorkspacePage.reading]);
    expect(built.contains(SeriesWorkspacePage.metadata), isFalse);
    expect(built.contains(SeriesWorkspacePage.activity), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(mounted, isEmpty);
  });

  testWidgets('preserves independent page offsets and selection on rebuild', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 700));
    Widget shell() => _host(
      child: SeriesWorkspaceShell(
        pageBuilder: (context, page, select) => ListView.builder(
          key: const PageStorageKey('page-content'),
          primary: false,
          itemExtent: 50,
          itemCount: 100,
          itemBuilder: (context, index) => Text('${page.name} $index'),
        ),
      ),
    );
    await tester.pumpWidget(shell());
    await tester.drag(
      find.byKey(const PageStorageKey('page-content')),
      const Offset(0, -540),
    );
    await tester.pumpAndSettle();
    final readingOffset = _bodyScroll(tester).position.pixels;
    expect(readingOffset, greaterThan(400));
    await tester.tap(_page(SeriesWorkspacePage.resources));
    await tester.pumpAndSettle();
    expect(_bodyScroll(tester).position.pixels, 0);
    await tester.drag(
      find.byKey(const PageStorageKey('page-content')),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    final resourcesOffset = _bodyScroll(tester).position.pixels;
    await tester.pumpWidget(shell());
    await tester.pumpAndSettle();
    expect(find.textContaining('resources '), findsWidgets);
    expect(_bodyScroll(tester).position.pixels, resourcesOffset);
    await tester.tap(_page(SeriesWorkspacePage.reading));
    await tester.pumpAndSettle();
    expect(_bodyScroll(tester).position.pixels, readingOffset);
    await tester.tap(_page(SeriesWorkspacePage.resources));
    await tester.pumpAndSettle();
    expect(_bodyScroll(tester).position.pixels, resourcesOffset);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sidebar starts as icons and expands to page labels', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 700));
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceShell(
          pageBuilder: (context, page, select) => Text('内容：${page.label}'),
        ),
      ),
    );
    final sidebar = find.byKey(const ValueKey('series-workspace-sidebar'));
    expect(tester.getSize(sidebar).width, 54);
    expect(find.text('阅读首页'), findsNothing);
    expect(find.byTooltip('阅读首页'), findsOneWidget);
    await tester.tap(_page(SeriesWorkspacePage.metadata));
    await tester.pump();
    expect(find.text('内容：作品资料'), findsOneWidget);
    await tester.tap(find.byTooltip('展开作品侧栏'));
    await tester.pump();
    expect(tester.getSize(sidebar).width, CNLayout.sidebarWidth);
    expect(find.text('阅读首页'), findsOneWidget);
    expect(find.text('内容：作品资料'), findsOneWidget);
    await tester.tap(find.byTooltip('收起作品侧栏'));
    await tester.pump();
    expect(find.text('阅读首页'), findsNothing);
    expect(find.text('内容：作品资料'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone workspace keeps the more action in its navigation row', (
    tester,
  ) async {
    _viewport(tester, const Size(375, 812));
    var requests = 0;
    await tester.pumpWidget(
      _host(
        platform: TargetPlatform.iOS,
        scale: 1.6,
        child: SeriesWorkspaceShell(
          phoneTitle: '有一段比较长的作品标题',
          phoneTrailing: CNGlassCapsule(
            child: IconButton(
              tooltip: '更多操作',
              icon: const Icon(Icons.more_horiz),
              onPressed: () => requests++,
            ),
          ),
          pageBuilder: (_, page, _) => Text('内容：${page.label}'),
        ),
      ),
    );
    final title = find.text('有一段比较长的作品标题');
    final more = find.byTooltip('更多操作');
    final tabs = find.byType(
      CupertinoSlidingSegmentedControl<SeriesWorkspacePage>,
    );
    expect(tester.getSize(tabs).height, greaterThanOrEqualTo(44));
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(
      tester.getRect(title).right,
      lessThanOrEqualTo(tester.getRect(more).left),
    );
    expect(tester.getCenter(title).dy, closeTo(tester.getCenter(more).dy, 1));
    await tester.tap(_page(SeriesWorkspacePage.resources));
    await tester.pumpAndSettle();
    expect(find.text('内容：卷册与资源'), findsOneWidget);
    expect(more.hitTestable(), findsOneWidget);
    await tester.tap(more);
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      'compact tabs show short labels and explain the full names on $platform',
      (tester) async {
        _viewport(tester, const Size(480, 420));
        await tester.pumpWidget(
          _host(
            platform: platform,
            child: SeriesWorkspaceShell(
              pageBuilder: (context, page, select) => Text('内容：${page.label}'),
            ),
          ),
        );
        final notes = _page(SeriesWorkspacePage.activity);
        expect(find.text('笔记'), findsOneWidget);
        expect(find.byTooltip('笔记与记录'), findsOneWidget);
        if (platform == TargetPlatform.iOS) {
          final segmented = find.byType(
            CupertinoSlidingSegmentedControl<SeriesWorkspacePage>,
          );
          expect(tester.getSize(segmented).height, greaterThanOrEqualTo(44));
          await tester.longPress(find.text('笔记'));
        } else {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: tester.getCenter(notes));
          addTearDown(mouse.removePointer);
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('笔记与记录'), findsOneWidget);
        await tester.tap(notes);
        await tester.pumpAndSettle();
        expect(find.text('内容：笔记与记录'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final dark in [false, true]) {
    for (final (size, scale) in [
      (const Size(360, 420), 2.0),
      (const Size(520, 420), 1.5),
      (const Size(1100, 420), 2.0),
    ]) {
      testWidgets('navigation fits $size / $scale / dark=$dark', (
        tester,
      ) async {
        _viewport(tester, size);
        await tester.pumpWidget(
          _host(
            dark: dark,
            scale: scale,
            platform: TargetPlatform.iOS,
            child: SeriesWorkspaceShell(
              pageBuilder: (context, page, select) => Center(
                child: Text('内容：${page.label}', textAlign: TextAlign.center),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final compactTabs = find.byKey(const ValueKey('series-workspace-tabs'));
        if (size.width <= 520) {
          for (final page in SeriesWorkspacePage.values) {
            expect(
              find.descendant(
                of: compactTabs,
                matching: find.text(page.shortLabel),
              ),
              findsOneWidget,
            );
          }
        } else {
          expect(compactTabs, findsNothing);
        }
        await tester.ensureVisible(_page(SeriesWorkspacePage.activity));
        await tester.pumpAndSettle();
        await tester.tap(_page(SeriesWorkspacePage.activity));
        await tester.pump();
        expect(find.text('内容：笔记与记录'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

ScrollableState _bodyScroll(WidgetTester tester) =>
    tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const PageStorageKey('page-content')),
        matching: find.byType(Scrollable),
      ),
    );

class _PageProbe extends StatefulWidget {
  const _PageProbe({
    required this.page,
    required this.mounted,
    required this.disposed,
    required this.child,
  });
  final SeriesWorkspacePage page;
  final Set<SeriesWorkspacePage> mounted;
  final List<SeriesWorkspacePage> disposed;
  final Widget child;

  @override
  State<_PageProbe> createState() => _PageProbeState();
}

class _PageProbeState extends State<_PageProbe> {
  @override
  void initState() {
    super.initState();
    widget.mounted.add(widget.page);
  }

  @override
  void dispose() {
    widget.mounted.remove(widget.page);
    widget.disposed.add(widget.page);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
