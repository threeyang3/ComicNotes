import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/src/reader_controls.dart';
import 'package:comicnotes_reader/src/reader_page_transition.dart';
import 'package:comicnotes_reader/src/reader_phone_toolbar.dart';
import 'package:comicnotes_reader/src/reader_shortcut_hints.dart';
import 'package:comicnotes_reader/src/reader_shortcuts.dart';
import 'package:comicnotes_reader/src/reader_toolbar.dart';
import 'package:comicnotes_reader/src/reader_zoom.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'touch toolbar fits enlarged titles across phone and tablet widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final width in [320.0, 768.0]) {
        tester.view.physicalSize = Size(width, 980);
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(androidTablet: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                appBar: buildReaderToolbar(
                  context,
                  title: 'A long series title',
                  subtitle: 'Volume 10',
                  phone: ReaderPhoneToolbar.usesCompactLayout(context),
                  compact: false,
                  liveGlass: false,
                  continuous: false,
                  onBack: () {},
                  actions: [
                    for (var i = 0; i < 4; i++)
                      IconButton(
                        tooltip: 'action $i',
                        onPressed: () {},
                        icon: const Icon(Icons.book),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = width < 600
            ? find.byType(ReaderPhoneToolbar)
            : find.byType(AppBar);
        expect(
          tester.getRect(find.text('Volume 10')).bottom,
          lessThanOrEqualTo(tester.getRect(bar).bottom),
        );
        expect(find.byTooltip('action 3').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'hover events coalesce, focus loss releases stale hover regions',
    (tester) async {
      var changes = 0, blocked = false;
      final controls = ReaderControls(
        initiallyTemporary: false,
        blocked: () => blocked,
        onChanged: () => changes++,
        delay: () => const Duration(seconds: 2),
      );
      addTearDown(controls.dispose);
      controls.setFocusMode(true);
      for (var i = 0; i < 500; i++) {
        controls.edge(true);
      }
      expect(changes, 2);
      controls.hover(top: true, inside: true);
      controls.edge(false);
      await tester.pump(const Duration(seconds: 1));
      expect(controls.visible, isTrue);

      blocked = true;
      controls.resetPointers();
      controls.scheduleHide();
      await tester.pump(const Duration(seconds: 1));
      expect(controls.visible, isTrue);
      blocked = false;
      controls.scheduleHide();
      await tester.pump(ReaderControls.edgeDelay);
      expect(controls.visible, isFalse);
      expect(changes, 3);
    },
  );

  testWidgets('double tap restores the previous visibility and its delay', (
    tester,
  ) async {
    final controls = ReaderControls(
      initiallyTemporary: true,
      blocked: () => false,
      onChanged: () {},
      delay: () => const Duration(seconds: 2),
    );
    addTearDown(controls.dispose);
    const touch = PointerDeviceKind.touch;
    expect(controls.tap(Offset.zero, touch), isFalse);
    expect(controls.visible, isFalse);
    expect(controls.tap(const Offset(2, 1), touch), isTrue);
    expect(controls.temporary, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(controls.visible, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(controls.visible, isFalse);
  });

  testWidgets('only one complete spread can release a pending turn', (
    tester,
  ) async {
    var expirations = 0;
    final ready = ReaderTurnReadiness();
    addTearDown(ready.cancel);
    ready.start([1, 2], () => expirations++);
    expect(ready.ready(2), isFalse);
    ready.start([4, 3], () => expirations++);
    expect(ready.ready(1), isFalse);
    expect(ready.ready(4), isFalse);
    expect(ready.ready(4), isFalse);
    expect(ready.ready(3), isTrue);
    expect(ready.ready(3), isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(expirations, 0);

    ready.start([5, 6], () => expirations++);
    await tester.pump(const Duration(milliseconds: 500));
    expect(ready.ready(5), isFalse);
    expect(ready.waiting, isFalse);
    expect(expirations, 1);
  });

  test('zoom out at either panned edge leaves no empty viewport', () {
    const viewport = Size(400, 600);
    const center = Offset(200, 300);
    for (final scene in [const Offset(50, 75), const Offset(350, 525)]) {
      final transform = ReaderZoom.anchored(
        viewport: viewport,
        anchor: center,
        scene: scene,
        scale: 1.25,
      );
      final painted = MatrixUtils.transformRect(
        transform,
        Offset.zero & viewport,
      );
      expect(painted.intersect(Offset.zero & viewport), Offset.zero & viewport);
    }
    final zoom = ReaderZoom.anchored(
      viewport: viewport,
      anchor: center,
      scene: center,
      scale: 8,
    );
    expect(zoom.getMaxScaleOnAxis(), 4);
    expect(MatrixUtils.transformPoint(zoom, center), center);
  });

  testWidgets('shortcut labels wrap with narrow, enlarged text', (
    tester,
  ) async {
    const bindings = ReaderKeyBindings({
      ReaderShortcut.nextPage: SingleActivator(
        LogicalKeyboardKey.keyJ,
        control: true,
      ),
      ReaderShortcut.navigator: null,
    }, rightToLeft: true);
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 220,
                child: ReaderShortcutHints(
                  bindings: bindings,
                  canAnnotate: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Ctrl+J'), findsOneWidget);
    expect(find.text('→'), findsOneWidget);
    expect(find.text('未设定'), findsOneWidget);
    expect(find.text('截取选区做笔记'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
