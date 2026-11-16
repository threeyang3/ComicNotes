import 'package:comicnotes/features/library/adaptive_library_navigation.dart';
import 'package:comicnotes/features/library/library_window_toolbar.dart';
import 'package:comicnotes/features/library/resizable_sidebar.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const iPad = TargetPlatformVariant({TargetPlatform.iOS});

  testWidgets(
    'split navigation retains the child state and closes only its drawer',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final state = GlobalKey<_WorkspaceState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: AdaptiveLibraryFrame(child: _Workspace(key: state)),
        ),
      );
      await tester.pumpAndSettle();
      final before = state.currentState;
      await tester.tap(find.text('增加'));
      await tester.pump();
      expect(find.text('计数 1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('sidebar-visible-extent')),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(state.currentState, same(before));
      expect(
        find.byKey(const ValueKey('sidebar-adaptive-hidden')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('打开导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记'));
      await tester.pumpAndSettle();
      expect(find.text('当前 笔记'), findsOneWidget);
      expect(find.text('计数 1'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('增加').hitTestable(), findsOneWidget);
      expect(state.currentState!.collapsed, isFalse);
      await tester.tap(find.text('增加'));
      await tester.pump();
      tester.view.physicalSize = const Size(1100, 900);
      await tester.pumpAndSettle();
      expect(state.currentState, same(before));
      expect(find.text('计数 2'), findsOneWidget);
      expect(state.currentState!.collapsed, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );

  testWidgets(
    'rotation while drawer is open does not retain an input barrier',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: const AdaptiveLibraryFrame(child: _Workspace()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开导航'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      await tester.tap(find.text('增加'));
      await tester.pump();
      expect(find.text('计数 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );

  testWidgets(
    'keyboard and safe-area insets leave content and navigation reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: const AdaptiveLibraryFrame(child: _Workspace()),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byTooltip('打开导航')).top,
        greaterThanOrEqualTo(24),
      );
      expect(tester.getRect(find.text('增加')).bottom, lessThan(500));
      expect(tester.takeException(), isNull);
    },
    variant: iPad,
  );
}

class _Workspace extends StatefulWidget {
  const _Workspace({super.key});
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  int count = 0;
  String current = '主页';
  bool collapsed = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: Row(
        children: [
          ResizableSidebar(
            collapsed: collapsed,
            builder: (width, _) => SizedBox(
              width: width,
              child: Column(
                children: [
                  for (final label in ['主页', '笔记', '网盘来源', '设置'])
                    CNSidebarItem(
                      icon: Icons.book,
                      label: label,
                      selected: current == label,
                      onTap: () => setState(() => current = label),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                LibraryPageTools(
                  collapsed: collapsed,
                  onToggleSidebar: () => setState(() => collapsed = !collapsed),
                  onImport: () {},
                  onImportFolder: () {},
                  onAdd: () {},
                  onSources: () {},
                  onSearch: () {},
                  actions: const [],
                ),
                Text('当前 $current'),
                Text('计数 $count'),
                TextButton(
                  onPressed: () => setState(() => count++),
                  child: const Text('增加'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
