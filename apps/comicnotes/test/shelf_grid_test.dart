import 'package:comicnotes/features/library/shelf_grid.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('nearby desktop widths keep covers aligned with the header', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final widths = <double>[];
    for (final viewport in [658.0, 674.0]) {
      tester.view.physicalSize = Size(viewport, 900);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShelfGrid(
              coverWidth: 128,
              itemCount: 12,
              itemBuilder: (_, index) => SizedBox(key: ValueKey(index)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.getRect(find.byKey(const ValueKey(0)));
      final fourth = tester.getRect(find.byKey(const ValueKey(3)));
      expect(first.left, 32);
      expect(fourth.top, first.top);
      expect(viewport - fourth.right, closeTo(32, .01));
      widths.add(first.width);
    }
    expect(widths.last - widths.first, closeTo(4, .01));
  });

  for (final width in [280.0, 640.0, 1400.0]) {
    for (final cover in [128.0, 160.0, 200.0, 240.0]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets('shelf fits $width, cover $cover, text $scale', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: ShelfGrid(
                    coverWidth: cover,
                    itemCount: 24,
                    itemBuilder: (_, index) => CNPosterCard(
                      key: ValueKey('book-$index'),
                      alignMetadata: true,
                      title: index.isEven ? '短书名' : '这是一个跨越两行的较长漫画系列名称',
                      subtitle: '$index 卷 · 未读',
                      trailing: const SizedBox(width: 24, height: 24),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final first = tester.getRect(find.byKey(const ValueKey('book-0')));
          expect(first.left, greaterThanOrEqualTo(0));
          expect(first.right, lessThanOrEqualTo(width));
          final second = tester.getRect(find.byKey(const ValueKey('book-1')));
          if (first.top == second.top) {
            expect(
              second.left - first.right,
              inInclusiveRange(width < 480 ? 18 : 28, width < 480 ? 30 : 40),
            );
            expect(
              tester.getTopLeft(find.text('0 卷 · 未读')).dy,
              tester.getTopLeft(find.text('1 卷 · 未读')).dy,
            );
          }
        });
      }
    }
  }

  for (final width in [700.0, 1200.0]) {
    testWidgets('each cover preset is distinct at $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rendered = <double>[];
      for (final cover in [128.0, 160.0, 200.0, 240.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ShelfGrid(
                key: ValueKey(cover),
                coverWidth: cover,
                itemCount: 8,
                itemBuilder: (_, _) =>
                    const CNPosterCard(title: '封面尺寸', subtitle: '1 卷'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        rendered.add(tester.getSize(find.byType(CNPosterCard).first).width);
      }
      for (var index = 1; index < rendered.length; index++) {
        expect(rendered[index], greaterThan(rendered[index - 1]));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
