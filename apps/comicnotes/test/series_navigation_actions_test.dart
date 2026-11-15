import 'package:comicnotes/features/library/series_volume_actions.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

enum _Sort { ascending, descending }

List<PopupMenuEntry<_Sort>> _sortItems(BuildContext _) => [
  CNCheckedMenuItem(
    value: _Sort.ascending,
    checked: true,
    child: const Text('卷号升序'),
  ),
  CNCheckedMenuItem(
    value: _Sort.descending,
    checked: false,
    child: const Text('卷号降序'),
  ),
];

void main() {
  const chaptersAction = ValueKey('series-chapters-action');

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'directory is a direct action and is absent from sorting at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var chapterRequests = 0;
        final sorts = <_Sort>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              body: Center(
                child: SeriesVolumeActions<_Sort>(
                  sortItems: _sortItems,
                  onSort: sorts.add,
                  onShowChapters: () => chapterRequests++,
                ),
              ),
            ),
          ),
        );
        final chapterButton = find.byKey(chaptersAction);
        expect(chapterButton, findsOneWidget);
        if (width < 1100) {
          expect(find.byTooltip('聚合目录'), findsOneWidget);
        } else {
          expect(find.text('聚合目录'), findsOneWidget);
        }
        await tester.tap(chapterButton);
        await tester.pumpAndSettle();
        expect(chapterRequests, 1);
        expect(sorts, isEmpty);
        expect(CNModalActivity.active.value, isFalse);
        expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsNothing);

        await tester.tap(find.byTooltip('卷册排序'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(PopupMenuItem<_Sort>, '聚合目录'), findsNothing);
        await tester.tap(find.text('卷号降序'));
        await tester.pumpAndSettle();
        expect(chapterRequests, 1);
        expect(sorts, [_Sort.descending]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unavailable directory does not add a dead navigation button', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeriesVolumeActions<_Sort>(
            sortItems: _sortItems,
            onSort: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(chaptersAction), findsNothing);
    expect(find.byTooltip('卷册排序'), findsOneWidget);
  });

  testWidgets('ordinary menu entries stay in their own menu', (tester) async {
    final selections = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeriesVolumeMenuButton<int>(
            key: const ValueKey('series-display-settings'),
            tooltip: '卷册显示设置',
            icon: Icons.grid_view,
            itemBuilder: (_) => const [
              PopupMenuItem(
                key: ValueKey('series-chapters-menu-item'),
                value: 1,
                child: Text('聚合目录'),
              ),
            ],
            onSelected: selections.add,
          ),
        ),
      ),
    );
    expect(find.byKey(chaptersAction), findsNothing);
    await tester.tap(find.byTooltip('卷册显示设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('聚合目录'));
    await tester.pumpAndSettle();
    expect(selections, [1]);
  });
}
