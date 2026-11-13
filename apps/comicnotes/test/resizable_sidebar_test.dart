import 'dart:io';
import 'package:comicnotes/features/library/resizable_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('resize persists, clamps, and resets', (tester) async {
    final directory = Directory.systemTemp.createTempSync('sidebar-test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/width');
    Widget app() => MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            ResizableSidebar(
              preferencesFile: file,
              builder: (width, _) =>
                  SizedBox(key: const ValueKey('rail'), width: width),
            ),
            const Expanded(child: SizedBox()),
          ],
        ),
      ),
    );
    double width() => tester.getSize(find.byKey(const ValueKey('rail'))).width;
    final handle = find.byKey(const ValueKey('sidebar-resize-handle'));
    await tester.pumpWidget(app());
    final initial = width();
    await tester.drag(handle, const Offset(80, 0));
    await tester.pumpAndSettle();
    expect(width(), greaterThan(initial));
    final saved = width();
    expect(double.parse(file.readAsStringSync()), saved);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    expect(width(), saved);
    await tester.drag(handle, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(width(), 360);
    tester.view.physicalSize = const Size(600, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();
    expect(width(), 280);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    await tester.pumpAndSettle();
    expect(width(), 360);
    await tester.drag(handle, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(width(), 136);
    expect(double.parse(file.readAsStringSync()), 136);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    expect(width(), 136);
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(width(), initial);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed sidebar has zero extent and no hidden navigation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              ResizableSidebar(
                collapsed: true,
                builder: (width, collapsed) => SizedBox(
                  key: const ValueKey('collapsed-rail'),
                  width: width,
                  child: Text('$collapsed'),
                ),
              ),
              const Expanded(child: SizedBox()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('collapsed-rail')), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('sidebar-hidden'))).width,
      0,
    );
    expect(find.text('true'), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-resize-handle')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
