import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_page_curl.dart';
import 'package:flutter/cupertino.dart' show CupertinoAlertDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets(
    'native menus and effect sheets pause reading without a route',
    (tester) async {
      CNNativeGlass.available = false;
      const menuChannel = MethodChannel('comicnotes/context-menu');
      const formsChannel = MethodChannel('comicnotes/forms');
      final messenger = tester.binding.defaultBinaryMessenger;
      final menu = Completer<int?>();
      final form = Completer<Map<String, dynamic>?>();
      Map? menuArguments;
      Map? formArguments;
      messenger.setMockMethodCallHandler(menuChannel, (call) {
        expect(call.method, 'show');
        menuArguments = call.arguments as Map;
        return menu.future;
      });
      messenger.setMockMethodCallHandler(formsChannel, (call) {
        expect(call.method, 'show');
        formArguments = call.arguments as Map;
        return form.future;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(menuChannel, null);
        messenger.setMockMethodCallHandler(formsChannel, null);
      });
      final paused = <bool>[];
      final pages = <int>[];
      ReaderPreferences? saved;
      await _mount(
        tester,
        _TurnDocument(3),
        trackFrames: true,
        onPaused: paused.add,
        onPageChanged: pages.add,
        onPreferencesChanged: (value) => saved = value,
      );
      expect(paused.last, isFalse);
      await tester.tap(find.byTooltip('阅读布局'));
      await tester.pump();
      expect(menuArguments, isNotNull);
      expect(find.byType(Dialog), findsNothing);
      expect(CNModalActivity.active.value, isTrue);
      expect(paused.last, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(pages, isEmpty);

      final options = menuArguments!['items'] as List;
      final effect = options.cast<Map>().singleWhere(
        (item) => item['label'] == '翻页动画…',
      );
      menu.complete(effect['id'] as int);
      await tester.pumpAndSettle();
      expect(formArguments!['title'], '翻页动画');
      final field = (formArguments!['fields'] as List).single as Map;
      expect(field['value'], 'slide');
      expect((field['options'] as List).map((value) => value['value']), [
        'none',
        'slide',
        'fade',
        'curl',
      ]);
      expect(paused.last, isTrue);
      form.complete({'effect': 'none'});
      await tester.pumpAndSettle();
      expect(saved!.turnEffect, 'none');
      expect(paused.last, isFalse);
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  test('turn preferences survive serialization and recipe changes', () {
    for (final effect in ReaderTurnEffect.values) {
      final preferences = ReaderPreferences(
        turnEffect: effect.name,
        brightness: .6,
      );
      final restored = ReaderPreferences.fromJson(preferences.toJson());
      expect(restored.turnEffect, effect.name);
      for (final preset in ReaderPreset.values) {
        expect(preset.apply(restored).turnEffect, effect.name);
      }
    }
    expect(ReaderPreferences.fromJson({}).turnEffect, 'slide');
    expect(
      ReaderPreferences.fromJson({'turnEffect': 'obsolete'}).turnEffect,
      'slide',
    );
  });

  for (final vertical in [false, true]) {
    for (final rtl in [false, true]) {
      testWidgets('curl reuses one decoded spread ($vertical, $rtl)', (
        tester,
      ) async {
        final document = _TurnDocument(6);
        final changed = <int>[];
        final paused = <bool>[];
        await _mount(
          tester,
          document,
          preferences: ReaderPreferences(
            turnEffect: 'curl',
            layout: vertical ? 'vertical' : 'horizontal',
            direction: rtl ? 'rightToLeft' : 'leftToRight',
            doublePage: true,
            coverAlone: false,
          ),
          onPageChanged: changed.add,
          onPaused: paused.add,
          trackFrames: true,
        );
        final reads = List<int>.of(document.reads);
        final canvases = find.byType(AnnotationCanvas);
        final paperBounds = tester
            .getRect(canvases.at(0))
            .expandToInclude(tester.getRect(canvases.at(1)));
        await tester.sendKeyEvent(
          rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight,
        );
        await tester.pump();
        final effect = tester.widget<ReaderPageCurl>(
          find.byType(ReaderPageCurl),
        );
        expect(effect.axis, vertical ? Axis.vertical : Axis.horizontal);
        expect(effect.reverse, rtl);
        expect(effect.outgoing.images, hasLength(2));
        expect(tester.getRect(find.byType(ReaderPageCurl)), paperBounds);
        expect(effect.outgoing.size, paperBounds.size);
        expect(effect.outgoing.size.width, lessThan(1280));
        expect(effect.outgoing.isDisposed, isFalse);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        expect(effect.progress.value, inExclusiveRange(0, 1));
        expect(paused.last, isTrue);
        expect(find.byType(PageView), findsOneWidget);
        expect(changed, [2]);
        await tester.pumpAndSettle();
        expect(find.byType(ReaderPageCurl), findsNothing);
        expect(effect.outgoing.isDisposed, isTrue);
        expect(paused.last, isFalse);
        expect(document.reads, reads);
        await tester.sendKeyEvent(
          rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
        );
        await tester.pump();
        final back = tester.widget<ReaderPageCurl>(find.byType(ReaderPageCurl));
        expect(back.reverse, !rtl);
        await tester.pumpAndSettle();
        expect(changed, [2, 0]);
        expect(back.outgoing.isDisposed, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('rapid input settles curl without retaining older pages', (
    tester,
  ) async {
    final document = _TurnDocument(5);
    final changed = <int>[];
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(turnEffect: 'curl'),
      onPageChanged: changed.add,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final frame = tester
        .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
        .outgoing;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(frame.isDisposed, isTrue);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(changed, [1, 2]);
    expect(find.text('3 / 5'), findsOneWidget);
    expect(document.reads.where((page) => page == 2), hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('curl releases its old page while a slow target keeps loading', (
    tester,
  ) async {
    final document = _SlowTurnDocument();
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(turnEffect: 'curl'),
    );
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final effect = tester.widget<ReaderPageCurl>(find.byType(ReaderPageCurl));
    expect(effect.progress.value, 0);
    await tester.pump(const Duration(milliseconds: 510));
    expect(effect.outgoing.isDisposed, isTrue);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    document.ready.complete(document.bytes.last);
    await tester.pumpAndSettle();
    expect(find.text('4 / 4'), findsOneWidget);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('memory pressure releases curl and preserves the reading page', (
    tester,
  ) async {
    final document = _TurnDocument(5);
    final paused = <bool>[];
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(turnEffect: 'curl'),
      onPaused: paused.add,
      trackFrames: true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final frame = tester
        .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
        .outgoing;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();
    expect(frame.isDisposed, isTrue);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(find.text('2 / 5'), findsOneWidget);
    expect(paused.last, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('3 / 5'), findsOneWidget);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resizing during curl releases the frame and resumes reading', (
    tester,
  ) async {
    final paused = <bool>[];
    await _mount(
      tester,
      _TurnDocument(4),
      preferences: const ReaderPreferences(turnEffect: 'curl'),
      onPaused: paused.add,
      trackFrames: true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final frame = tester
        .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
        .outgoing;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(paused.last, isTrue);
    tester.view.physicalSize = const Size(1280, 760);
    await tester.pumpAndSettle();
    expect(frame.isDisposed, isTrue);
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(paused.last, isFalse);
    expect(find.text('2 / 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing during curl releases drawing and image handles', (
    tester,
  ) async {
    await _mount(
      tester,
      _TurnDocument(4),
      preferences: const ReaderPreferences(turnEffect: 'curl'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final frame = tester
        .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
        .outgoing;
    expect(frame.images, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(frame.isDisposed, isTrue);
    expect(frame.images.single.debugDisposed, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a reader mounted in background waits to start read-ahead', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    final document = _TurnDocument(8);
    await _mount(tester, document);
    expect(document.reads, [0]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(document.reads, contains(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reduce motion and continuous layout bypass curl', (
    tester,
  ) async {
    final document = _TurnDocument(3);
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(turnEffect: 'curl'),
      reducedMotion: true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _mount(
      tester,
      _TurnDocument(3),
      preferences: const ReaderPreferences(
        turnEffect: 'curl',
        layout: 'continuous',
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPageCurl), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('curl supports both halves of a rotated wide page', (
    tester,
  ) async {
    final document = _TurnDocument(1);
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(splitWide: true, turnEffect: 'curl'),
      rotations: {
        const PageId('page-0'): const ReaderPageRotation(
          quarterTurns: 1,
          sourceAspectRatio: .5,
        ),
      },
    );
    expect(find.text('1a / 1'), findsOneWidget);
    final paperBounds = tester.getRect(find.byType(AnnotationCanvas));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final effect = tester.widget<ReaderPageCurl>(find.byType(ReaderPageCurl));
    expect(effect.outgoing.images, hasLength(1));
    expect(tester.getRect(find.byType(ReaderPageCurl)), paperBounds);
    await tester.pumpAndSettle();
    expect(effect.outgoing.isDisposed, isTrue);
    expect(find.text('1b / 1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1a / 1'), findsOneWidget);
    expect(document.reads, [0]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final vertical in [false, true]) {
    testWidgets('slide animates one existing viewport ($vertical)', (
      tester,
    ) async {
      final document = _TurnDocument(5);
      final changed = <int>[];
      await _mount(
        tester,
        document,
        preferences: ReaderPreferences(
          layout: vertical ? 'vertical' : 'horizontal',
          direction: 'rightToLeft',
        ),
        onPageChanged: changed.add,
      );
      final pageView = tester.widget<PageView>(find.byType(PageView));
      expect(pageView.reverse, isTrue);
      expect(
        pageView.scrollDirection,
        vertical ? Axis.vertical : Axis.horizontal,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(pageView.controller!.page, greaterThan(0));
      expect(pageView.controller!.page, lessThan(1));
      await tester.pumpAndSettle();
      expect(pageView.controller!.page, 1);
      expect(changed, [1]);
      expect(document.reads.where((page) => page == 1), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'instant turns respect no animation and system motion ($reducedMotion)',
      (tester) async {
        final document = _TurnDocument(4);
        await _mount(
          tester,
          document,
          preferences: ReaderPreferences(
            turnEffect: reducedMotion ? 'fade' : 'none',
          ),
          reducedMotion: reducedMotion,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        final controller = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        expect(controller.page, 1);
        await tester.pump();
        final fade = tester.widget<FadeTransition>(
          find.byKey(const ValueKey('reader-page-fade-1')),
        );
        expect(fade.opacity.value, 1);
        // No-animation also avoids a ballistic swipe animation.
        await tester.dragFrom(const Offset(1000, 450), const Offset(-300, 0));
        await tester.pump();
        expect(controller.page, 2);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('system reduce motion cancels a running turn and stays instant', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    final document = _TurnDocument(5);
    await _mount(tester, document);
    final controller = tester
        .widget<PageView>(find.byType(PageView))
        .controller!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.page, inExclusiveRange(0, 1));
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    await tester.pump();
    expect(controller.page, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.page, 2);
    await tester.pumpAndSettle();
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.page, inExclusiveRange(2, 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'fade waits for the decoded target and does not restart on rebuild',
    (tester) async {
      final document = _TurnDocument(4);
      ReaderPreferences? saved;
      await _mount(
        tester,
        document,
        preferences: const ReaderPreferences(turnEffect: 'fade'),
        onPreferencesChanged: (value) => saved = value,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump();
      final finder = find.byKey(const ValueKey('reader-page-fade-1'));
      final fade = tester.widget<FadeTransition>(finder);
      expect(fade.opacity.value, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(fade.opacity.value, greaterThan(0));
      expect(fade.opacity.value, lessThan(1));
      await tester.pumpAndSettle();
      expect(fade.opacity.value, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(tester.widget<FadeTransition>(finder).opacity.value, 1);
      // Re-entering an already decoded cached page must also complete its fade.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FadeTransition>(
              find.byKey(const ValueKey('reader-page-fade-0')),
            )
            .opacity
            .value,
        1,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(tester.widget<FadeTransition>(finder).opacity.value, 1);
      expect(document.reads.where((page) => page == 1), hasLength(1));

      await tester.tap(find.byTooltip('阅读布局'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('翻页动画…'));
      await tester.tap(find.text('翻页动画…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('无动画'));
      await tester.pumpAndSettle();
      expect(saved!.turnEffect, 'none');
      expect(find.text('2 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'last split waits for forward intent and next selection keeps current book',
    (tester) async {
      final document = _TurnDocument(1);
      var next = 0;
      var home = 0;
      await _mount(
        tester,
        document,
        preferences: const ReaderPreferences(
          splitWide: true,
          turnEffect: 'fade',
        ),
        rotations: {
          const PageId('page-0'): const ReaderPageRotation(
            quarterTurns: 1,
            sourceAspectRatio: .5,
          ),
        },
        onNext: () => next++,
        onHome: () => home++,
      );
      expect(find.text('1a / 1'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('1b / 1'), findsOneWidget);
      expect(
        tester
            .widget<FadeTransition>(
              find.byKey(const ValueKey('reader-page-fade-0')),
            )
            .opacity
            .value,
        1,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('1a / 1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('1b / 1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final dialog = find.byWidgetPredicate(
        (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
      );
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('返回主页')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('继续阅读下一本')),
      );
      await tester.pumpAndSettle();
      expect(next, 1);
      expect(home, 0);
      expect(find.text('1b / 1'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'RTL paired pages fade around a rotated standalone and finish once',
    (tester) async {
      final document = _TurnDocument(5);
      await _mount(
        tester,
        document,
        preferences: const ReaderPreferences(
          doublePage: true,
          coverAlone: false,
          direction: 'rightToLeft',
          turnEffect: 'fade',
        ),
        rotations: {
          const PageId('page-2'): const ReaderPageRotation(
            quarterTurns: 1,
            sourceAspectRatio: .5,
          ),
        },
        onHome: () {},
      );
      expect(find.text('1-2 / 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('3 / 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('4-5 / 5'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<FadeTransition>(
              find.byKey(const ValueKey('reader-page-fade-3')),
            )
            .opacity
            .value,
        1,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('3 / 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('1-2 / 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'last page swipe opens completion and final volume can return home',
    (tester) async {
      final document = _TurnDocument(1);
      var home = 0;
      await _mount(tester, document, onHome: () => home++);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
        ),
        findsNothing,
      );
      await tester.dragFrom(const Offset(1000, 450), const Offset(-260, 0));
      await tester.pumpAndSettle();
      final dialog = find.byWidgetPredicate(
        (widget) => widget is AlertDialog || widget is CupertinoAlertDialog,
      );
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('继续阅读下一本')),
        findsNothing,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('返回主页')),
      );
      await tester.pumpAndSettle();
      expect(home, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'home choice respects annotation draft and activity pauses once per change',
    (tester) async {
      final document = _TurnDocument(1);
      var home = 0;
      var confirms = 0;
      var allowDiscard = false;
      final paused = <bool>[];
      await _mount(
        tester,
        document,
        onHome: () => home++,
        onPaused: paused.add,
        createAnnotation: (page, pageId, region, kind) => Annotation(
          id: 'draft',
          documentId: document.id,
          pageId: pageId,
          kind: kind,
          body: '',
          region: region,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
        confirmDiscard: () async {
          confirms++;
          return allowDiscard;
        },
      );
      expect(paused, [false]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pumpAndSettle();
      expect(paused, [false, true]);
      Future<void> chooseHome() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byWidgetPredicate(
              (widget) =>
                  widget is AlertDialog || widget is CupertinoAlertDialog,
            ),
            matching: find.text('返回主页'),
          ),
        );
        await tester.pumpAndSettle();
      }

      await chooseHome();
      expect(confirms, 1);
      expect(home, 0);
      expect(paused, [false, true]);
      allowDiscard = true;
      await chooseHome();
      expect(confirms, 2);
      expect(home, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a slow next page pauses reading until its decoded frame is ready',
    (tester) async {
      final document = _SlowTurnDocument();
      final paused = <bool>[];
      await _mount(tester, document, onPaused: paused.add, trackFrames: true);
      expect(paused.last, isFalse);
      paused.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(paused, [true]);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      document.ready.complete(document.bytes.last);
      await tester.pumpAndSettle();
      expect(paused, [true, false]);
      expect(find.text('4 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _mount(
  WidgetTester tester,
  _TurnDocument document, {
  ReaderPreferences preferences = const ReaderPreferences(),
  Map<PageId, ReaderPageRotation> rotations = const {},
  bool reducedMotion = false,
  bool trackFrames = false,
  ValueChanged<int>? onPageChanged,
  ValueChanged<ReaderPreferences>? onPreferencesChanged,
  VoidCallback? onNext,
  VoidCallback? onHome,
  ValueChanged<bool>? onPaused,
  Annotation Function(int, PageId, NormalizedRect?, AnnotationKind)?
  createAnnotation,
  Future<bool> Function()? confirmDiscard,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: ComicReaderScreen(
        document: document,
        preferences: preferences,
        pageRotations: rotations,
        onPageChanged: onPageChanged,
        onPageFrameReady: trackFrames ? (_) {} : null,
        onPreferencesChanged: onPreferencesChanged,
        onNextVolume: onNext,
        onReturnHome: onHome,
        nextVolumeTitle: onNext == null ? null : '测试系列 第 2 卷',
        showVolumeEnd: onNext != null || onHome != null,
        onReadingPausedChanged: onPaused,
        createAnnotation: createAnnotation,
        onSaveAnnotation: (_) async {},
        confirmDiscardAnnotation: confirmDiscard,
      ),
    ),
  );
  await tester.runAsync(() async {
    final context = tester.element(find.byType(ComicReaderScreen));
    for (final bytes in document.bytes) {
      for (final width in [
        readerPageDecodeWidth(1280),
        if (preferences.doublePage) readerPageDecodeWidth(1280) ~/ 2,
      ]) {
        await precacheImage(readerImageProvider(bytes, width: width), context);
      }
    }
  });
  await tester.pumpAndSettle();
}

class _TurnDocument extends ComicDocument {
  _TurnDocument(int count)
    : pages = List.generate(
        count,
        (index) => ComicPage(
          id: PageId('page-$index'),
          index: index,
          name: '$index.png',
          size: 100,
          locator: SourcePageLocator(
            entryName: '$index.png',
            entryOccurrence: 0,
            archiveOrder: index,
            uncompressedSize: 100,
            crc32: 0,
          ),
        ),
      ),
      bytes = List.generate(count, (index) {
        final image = img.Image(width: 16, height: 32);
        img.fill(image, color: img.ColorRgba8(index * 40, 40, 160, 255));
        return img.encodePng(image);
      });

  @override
  final List<ComicPage> pages;
  final List<Uint8List> bytes;
  final reads = <int>[];
  @override
  DocumentId get id => const DocumentId('turn-test');
  @override
  String get fingerprint => 'turn-test';
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    return bytes[index];
  }

  @override
  void close() {}
}

class _SlowTurnDocument extends _TurnDocument {
  _SlowTurnDocument() : super(4);
  final ready = Completer<Uint8List>();

  @override
  Future<Uint8List> readPage(int index) =>
      index == 3 ? ready.future : super.readPage(index);
}
