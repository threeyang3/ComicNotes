import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _mount(
  WidgetTester tester, {
  int count = 12,
  double width = 540,
  bool dark = false,
  bool disableAnimations = false,
  bool spreadFittingItems = false,
  double scale = 1,
  Set<int>? built,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 500);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.macOS,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SeriesVolumeRail(
          itemCount: count,
          itemWidth: 160,
          itemHeight: 240,
          spreadFittingItems: spreadFittingItems,
          itemBuilder: (context, index) {
            built?.add(index);
            return ColoredBox(
              key: ValueKey(('volume-card', index)),
              color: CNPalette.of(context).surfaceElevated,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text('第 ${index + 1} 卷 · 漫画卷册'),
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _arrow(bool forward) =>
    find.byKey(ValueKey('series-volume-rail-${forward ? 'forward' : 'back'}'));

Finder _card(int index) => find.byKey(ValueKey(('volume-card', index)));

double _cardGap(WidgetTester tester) =>
    tester.getRect(_card(1)).left - tester.getRect(_card(0)).right;

bool _enabled(WidgetTester tester, bool forward) =>
    tester.widget<IconButton>(_arrow(forward)).onPressed != null;

ScrollController _scroll(WidgetTester tester) =>
    tester.widget<ListView>(find.byType(ListView)).controller!;

void main() {
  testWidgets('mouse arrows reach both ends and preserve the scroll thumb', (
    tester,
  ) async {
    await _mount(tester);
    final scroll = _scroll(tester);
    expect(_enabled(tester, false), isFalse);
    expect(_enabled(tester, true), isTrue);
    expect(
      tester.widget<Scrollbar>(find.byType(Scrollbar)).interactive,
      isTrue,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    Future<void> click(bool forward) async {
      final point = tester.getCenter(_arrow(forward));
      await mouse.moveTo(point);
      await mouse.down(point);
      await mouse.up();
      await tester.pumpAndSettle();
    }

    await click(true);
    expect(scroll.offset, greaterThan(0));
    expect(_enabled(tester, false), isTrue);
    for (var i = 0; i < 10 && _enabled(tester, true); i++) {
      await click(true);
    }
    expect(scroll.offset, closeTo(scroll.position.maxScrollExtent, .5));
    expect(_enabled(tester, true), isFalse);
    await click(false);
    expect(scroll.offset, lessThan(scroll.position.maxScrollExtent));
    expect(_enabled(tester, true), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one page stays lazy and reduced motion jumps immediately', (
    tester,
  ) async {
    final built = <int>{};
    await _mount(
      tester,
      count: 100,
      width: 420,
      disableAnimations: true,
      built: built,
    );
    expect(built, contains(0));
    expect(built.length, lessThan(10));
    expect(built, isNot(contains(99)));
    final scroll = _scroll(tester);
    await tester.tap(_arrow(true));
    expect(scroll.offset, greaterThan(0));
    await tester.pumpAndSettle();
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(built, contains(99));
    expect(built, isNot(contains(50)));
    expect(built.length, lessThan(20));
    expect(_enabled(tester, true), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fitting cards spread with the available width and keep size', (
    tester,
  ) async {
    await _mount(tester, count: 6, width: 1240, spreadFittingItems: true);
    expect(_cardGap(tester), closeTo((1240 - 6 * 160) / 5, .01));
    expect(tester.getRect(_card(5)).right, closeTo(1240, .01));
    expect(tester.getSize(_card(5)), const Size(160, 240));
    expect(_scroll(tester).position.maxScrollExtent, closeTo(0, .01));
    expect(_arrow(true), findsNothing);

    tester.view.physicalSize = const Size(1800, 500);
    await tester.pumpAndSettle();
    expect(_cardGap(tester), 64);
    expect(tester.getSize(_card(5)), const Size(160, 240));
    final leftMargin = tester.getRect(_card(0)).left;
    final rightMargin = 1800 - tester.getRect(_card(5)).right;
    expect(leftMargin, closeTo((1800 - 6 * 160 - 5 * 64) / 2, .01));
    expect(rightMargin, closeTo(leftMargin, .01));
    expect(_arrow(true), findsNothing);

    tester.view.physicalSize = const Size(940, 500);
    await tester.pumpAndSettle();
    expect(_cardGap(tester), 12);
    expect(_enabled(tester, true), isTrue);
    await tester.tap(_arrow(true));
    await tester.pumpAndSettle();
    expect(_scroll(tester).offset, closeTo(6 * (160 + 12) - 940, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('short and default rails have standard gaps at wide sizes', (
    tester,
  ) async {
    await _mount(tester, count: 3, width: 1240, spreadFittingItems: true);
    expect(_cardGap(tester), 12);
    await _mount(tester, count: 6, width: 1240);
    expect(_cardGap(tester), 12);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('short rail fits a narrow large-text window (dark=$dark)', (
      tester,
    ) async {
      await _mount(tester, count: 1, width: 280, scale: 2.5, dark: dark);
      expect(_arrow(false), findsNothing);
      expect(_arrow(true), findsNothing);
      expect(find.text('第 1 卷 · 漫画卷册'), findsOneWidget);
      expect(tester.getSize(find.byType(SeriesVolumeRail)).width, 280);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
