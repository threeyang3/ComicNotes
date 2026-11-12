import 'package:comicnotes/features/library/series_volume_actions.dart';
import 'package:comicnotes/features/library/series_volume_editions.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

enum _Action { ascending, descending, chapters }

List<PopupMenuEntry<_Action>> _entries({bool navigation = true}) => [
  CNCheckedMenuItem(
    value: _Action.ascending,
    checked: true,
    child: const Text('卷号升序'),
  ),
  CNCheckedMenuItem(
    value: _Action.descending,
    checked: false,
    child: const Text('卷号降序'),
  ),
  if (navigation) ...[
    const PopupMenuDivider(),
    const PopupMenuItem(
      key: seriesChaptersLegacyItemKey,
      value: _Action.chapters,
      child: Text('聚合目录'),
    ),
  ],
];

void main() {
  test(
    'navigation partitions by stable identity, never by translated text',
    () {
      final original = _entries();
      final result = partitionSeriesVolumeActions(original);
      expect(result.chapters!.value, _Action.chapters);
      expect(result.sorting, [original[0], original[1]]);
      expect(original, hasLength(4));
      expect(result.sorting.last, isNot(isA<PopupMenuDivider>()));
      final ordinary = partitionSeriesVolumeActions<_Action>(const [
        PopupMenuItem(value: _Action.ascending, child: Text('聚合目录')),
      ]);
      expect(ordinary.chapters, isNull);
      expect(ordinary.sorting, hasLength(1));
      expect(
        () => partitionSeriesVolumeActions<_Action>([
          original.last,
          original.last,
        ]),
        throwsStateError,
      );
    },
  );

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'directory is a direct action and is absent from sorting at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final values = <_Action>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              body: Center(
                child: SeriesVolumeMenuButton<_Action>(
                  key: seriesVolumeActionsKey,
                  tooltip: '卷册操作',
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  itemBuilder: (_) => _entries(),
                  onSelected: values.add,
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('series-chapters-action')));
        await tester.pumpAndSettle();
        expect(values, [_Action.chapters]);
        expect(CNModalActivity.active.value, isFalse);
        expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsNothing);
        await tester.tap(find.byTooltip('卷册排序'));
        await tester.pumpAndSettle();
        expect(find.byKey(seriesChaptersLegacyItemKey), findsNothing);
        expect(
          find.widgetWithText(PopupMenuItem<_Action>, '聚合目录'),
          findsNothing,
        );
        await tester.tap(find.text('卷号降序'));
        await tester.pumpAndSettle();
        expect(values, [_Action.chapters, _Action.descending]);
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
          body: SeriesVolumeMenuButton<_Action>(
            key: seriesVolumeActionsKey,
            tooltip: '卷册操作',
            icon: Icons.sort,
            itemBuilder: (_) => _entries(navigation: false),
            onSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('series-chapters-action')), findsNothing);
    expect(find.byTooltip('卷册排序'), findsOneWidget);
  });

  testWidgets('edition and display menus are not repartitioned', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SeriesVolumeMenuButton<_Action>(
            key: const ValueKey('series-display-settings'),
            tooltip: '卷册显示设置',
            icon: Icons.grid_view,
            itemBuilder: (_) => _entries(),
            onSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('series-chapters-action')), findsNothing);
    expect(find.byTooltip('卷册显示设置'), findsOneWidget);
  });
}
