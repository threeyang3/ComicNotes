import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Mac notice fits the window and keeps its original action', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = GlobalKey<ScaffoldMessengerState>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: messenger,
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: CNNoticeTheme(child: child!),
        ),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    messenger.currentState!.showSnackBar(
      SnackBar(
        content: const CNNotice(
          title: '已加入下载队列',
          detail: '已加入 3 个卷册。可以在下载队列中查看等待和下载进度。',
          kind: CNNoticeKind.download,
        ),
        action: SnackBarAction(label: '查看', onPressed: () => calls++),
        showCloseIcon: true,
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.byType(SnackBar);
    final surface = find.descendant(
      of: notice,
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.elevation == 2,
      ),
    );
    final bounds = tester.getRect(surface);
    expect(bounds.left, greaterThanOrEqualTo(16));
    expect(bounds.right, lessThanOrEqualTo(344));
    expect(find.text('已加入下载队列').hitTestable(), findsOneWidget);
    expect(find.text('已加入 3 个卷册。可以在下载队列中查看等待和下载进度。'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
    final action = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '查看'),
    );
    final foreground = action.style!.foregroundColor!.resolve({})!;
    final background = tester.widget<Material>(surface).color!;
    expect(
      (background.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(notice, findsNothing);
  });

  testWidgets('brief Mac notice stays in the corner without taking input', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var presses = 0;
    const label = '已加入下载队列';
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => CNNoticeTheme(child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => Align(
              alignment: Alignment.topRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  presses++;
                  cnShowNotice(
                    context,
                    const CNNotice(title: label, kind: CNNoticeKind.download),
                  );
                },
                child: const SizedBox(width: 240, height: 120),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tapAt(const Offset(745, 24));
    await tester.pump();
    final text = find.text(label);
    expect(text, findsOneWidget);
    expect(tester.getCenter(text).dx, greaterThan(650));
    expect(tester.getCenter(text).dy, lessThan(100));
    expect(find.byType(SnackBar), findsNothing);
    await tester.tapAt(tester.getCenter(text));
    expect(presses, 2);
    await tester.pump(const Duration(seconds: 3));
    expect(text, findsNothing);
  });
}
