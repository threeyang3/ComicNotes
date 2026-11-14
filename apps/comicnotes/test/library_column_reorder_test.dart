import 'package:comicnotes/features/library/library_column_settings_dialog.dart';
import 'package:comicnotes/features/library/library_columns.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (singleBooks, liquidGlass) in [(false, true), (true, false)]) {
    testWidgets(
      'column drag preserves mounted editor, single=$singleBooks glass=$liquidGlass',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 530);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final previousGlass = CNNativeGlass.available;
        CNNativeGlass.available = true;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          (_) async => null,
        );
        addTearDown(() {
          CNNativeGlass.available = previousGlass;
          messenger.setMockMethodCallHandler(
            SystemChannels.platform_views,
            null,
          );
        });

        var order = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
            builder: (_, child) =>
                CNLiquidGlassScope(enabled: liquidGlass, child: child!),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    final result = await showLibraryColumnSettings(
                      context,
                      singleBooks: singleBooks,
                      initialColumns: {'author', 'progress'},
                      initialStyles: const {},
                      initialOrder: order,
                    );
                    if (result != null) order = result.order;
                  },
                  child: const Text('打开栏目'),
                ),
              ),
            ),
          ),
        );
        Future<void> openColumns() async {
          await tester.tap(find.text('打开栏目'));
          await tester.pumpAndSettle();
        }

        Finder handle(LibraryListColumn column) =>
            find.byKey(ValueKey('library-column-reorder-${column.name}'));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await openColumns();
        expect(
          find.byType(AppKitView),
          liquidGlass ? findsOneWidget : findsNothing,
        );

        await mouse.addPointer(location: const Offset(8, 8));
        Future<void> dragColumn(
          LibraryListColumn column,
          LibraryListColumn destination,
          double offset,
        ) async {
          final source = handle(column);
          expect(source.hitTestable(), findsOneWidget);
          final start = tester.getCenter(source);
          final end = tester.getCenter(handle(destination)) + Offset(0, offset);
          await mouse.moveTo(start);
          await tester.pumpAndSettle(const Duration(milliseconds: 500));
          await mouse.down(start);
          for (var step = 1; step <= 8; step++) {
            await mouse.moveTo(Offset.lerp(start, end, step / 8)!);
            await tester.pump(const Duration(milliseconds: 12));
            expect(tester.takeException(), isNull);
          }
          await mouse.up();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await dragColumn(
          LibraryListColumn.author,
          LibraryListColumn.publicationStatus,
          -24,
        );
        await mouse.moveTo(const Offset(8, 8));
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(order.take(3), ['author', 'publicationStatus', 'relatedLinks']);
        await openColumns();
        expect(
          tester.getCenter(handle(LibraryListColumn.author)).dy,
          lessThan(
            tester.getCenter(handle(LibraryListColumn.publicationStatus)).dy,
          ),
        );

        await dragColumn(
          LibraryListColumn.author,
          LibraryListColumn.relatedLinks,
          4,
        );
        await mouse.moveTo(const Offset(8, 8));
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        expect(order.take(3), ['publicationStatus', 'relatedLinks', 'author']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
}
