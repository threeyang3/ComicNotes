import 'package:comicnotes/features/library/shelf_grid.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [280.0, 640.0, 1400.0]) {
    for (final cover in [128.0, 160.0, 200.0]) {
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
              closeTo(width < 480 ? 18 : 28, .001),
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
}
