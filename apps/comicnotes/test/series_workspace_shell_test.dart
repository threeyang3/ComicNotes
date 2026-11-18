import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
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
          title: '山海来信',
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
    Widget shell(String title) => _host(
      child: SeriesWorkspaceShell(
        title: title,
        pageBuilder: (context, page, select) => ListView.builder(
          key: const PageStorageKey('page-content'),
          primary: false,
          itemExtent: 50,
          itemCount: 100,
          itemBuilder: (context, index) => Text('${page.name} $index'),
        ),
      ),
    );
    await tester.pumpWidget(shell('原作品名'));
    await tester.drag(find.byType(ListView), const Offset(0, -540));
    await tester.pumpAndSettle();
    final readingOffset = _bodyScroll(tester).position.pixels;
    expect(readingOffset, greaterThan(400));
    await tester.tap(_page(SeriesWorkspacePage.resources));
    await tester.pumpAndSettle();
    expect(_bodyScroll(tester).position.pixels, 0);
    await tester.drag(find.byType(ListView), const Offset(0, -240));
    await tester.pumpAndSettle();
    final resourcesOffset = _bodyScroll(tester).position.pixels;
    await tester.pumpWidget(shell('更新后的作品名'));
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

  testWidgets('sidebar collapses without losing navigation or actions', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 700));
    var backs = 0, backgrounds = 0;
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceShell(
          title: '山海来信',
          subtitle: '我的馆藏 · 10 卷',
          cover: const ColoredBox(color: Colors.teal),
          onBack: () => backs++,
          onManageBackground: () => backgrounds++,
          pageBuilder: (context, page, select) => Text('内容：${page.label}'),
        ),
      ),
    );
    final sidebar = find.byKey(const ValueKey('series-workspace-sidebar'));
    expect(tester.getSize(sidebar).width, CNLayout.sidebarWidth);
    await tester.tap(find.byTooltip('收起作品侧栏'));
    await tester.pump();
    expect(tester.getSize(sidebar).width, 54);
    await tester.tap(_page(SeriesWorkspacePage.metadata));
    await tester.pump();
    expect(find.text('内容：作品资料'), findsOneWidget);
    await tester.tap(find.byTooltip('返回书库'));
    await tester.tap(find.byTooltip('作品背景'));
    expect(backs, 1);
    expect(backgrounds, 1);
    await tester.tap(find.byTooltip('展开作品侧栏'));
    await tester.pump();
    expect(find.text('内容：作品资料'), findsOneWidget);
    expect(tester.getSize(sidebar).width, CNLayout.sidebarWidth);
    expect(tester.takeException(), isNull);
  });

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
              title: '一部名称比较长的漫画作品，窄窗口下仍能切换页面',
              subtitle: '我的馆藏 · 卷号未知',
              onBack: () {},
              onManageBackground: () {},
              pageBuilder: (context, page, select) => Center(
                child: Text('内容：${page.label}', textAlign: TextAlign.center),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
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
        of: find.byType(ListView),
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
