import 'dart:async';
import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_page_curl.dart';
import 'package:comicnotes_reader/src/reader_page_slide.dart';
import 'package:flutter/cupertino.dart' show CupertinoAlertDialog;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerPanZoomEndEvent,
        PointerPanZoomStartEvent,
        PointerPanZoomUpdateEvent;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'reader_fixture_images.dart';

void main() {
  testWidgets(
    'reading controls pause page turns until the panel closes',
    (tester) async {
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
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      final effect = find.byType(CNSegmentedButton<ReaderTurnEffect>);
      expect(
        tester.widget<CNSegmentedButton<ReaderTurnEffect>>(effect).selected,
        {ReaderTurnEffect.slide},
      );
      expect(
        tester
            .widget<CNSegmentedButton<ReaderTurnEffect>>(effect)
            .segments
            .map((segment) => segment.value),
        ReaderTurnEffect.values,
      );
      expect(CNModalActivity.active.value, isTrue);
      expect(paused.last, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(pages, isEmpty);

      await tester.ensureVisible(find.text('无动画'));
      await tester.tap(find.text('无动画'));
      await tester.pumpAndSettle();
      expect(saved!.turnEffect, 'none');
      expect(paused.last, isTrue);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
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

  for (final native in [false, true]) {
    testWidgets(
      'trackpad slide follows the swipe and commits only on release ($native)',
      (tester) async {
        const channel = MethodChannel('comicnotes/reader-gestures');
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (_) async => native);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final pages = <int>[];
        await _mount(tester, _TurnDocument(4), onPageChanged: pages.add);
        final center = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        final slide = find.byKey(const ValueKey('reader-drag-page-slide'));
        Future<void> send(Map<String, Object> data) async {
          // ignore: deprecated_member_use
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('gesture', data),
            ),
            (_) {},
          );
        }

        var pointer = 10;
        Future<void> start() async {
          pointer++;
          tester.binding.handlePointerEvent(
            PointerPanZoomStartEvent(pointer: pointer, position: center),
          );
          if (native) {
            await send({'phase': 'began', 'x': center.dx, 'y': center.dy});
          }
        }

        Future<void> move(double dx, double delta) async {
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: center,
              pan: Offset(dx, 0),
              panDelta: Offset(delta, 0),
            ),
          );
          if (native) await send({'phase': 'changed', 'dx': dx, 'dy': 0});
          await tester.pump();
        }

        Future<void> end({bool cancel = false}) async {
          if (native) await send({'phase': cancel ? 'cancelled' : 'ended'});
          tester.binding.handlePointerEvent(
            PointerPanZoomEndEvent(pointer: pointer, position: center),
          );
          await tester.pump();
        }

        await start();
        await move(-110, -110);
        expect(slide, findsOneWidget);
        expect(pages, isEmpty);
        if (!native) await move(-5, 105);
        await end(cancel: native);
        await tester.pumpAndSettle();
        expect(slide, findsNothing);
        expect(pages, isEmpty);

        await start();
        await move(-100, -100);
        expect(slide, findsOneWidget);
        expect(pages, isEmpty);
        await end();
        await start();
        await move(-100, -100);
        expect(pages, [1]);
        await end();
        await tester.pumpAndSettle();
        expect(pages, [1, 2]);
        expect(slide, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'trackpad commits a wide spread first detected during the swipe',
    (tester) async {
      final document = _TurnDocument(5);
      document.bytes[2] = img.encodePng(img.Image(width: 32, height: 16));
      final pages = <int>[];
      await _mount(
        tester,
        document,
        preferences: const ReaderPreferences(
          doublePage: true,
          coverAlone: false,
        ),
        onPageChanged: pages.add,
      );
      final center = tester.getCenter(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final binding = tester.binding;
      binding.handlePointerEvent(PointerPanZoomStartEvent(position: center));
      binding.handlePointerEvent(
        PointerPanZoomUpdateEvent(
          position: center,
          pan: const Offset(-130, 0),
          panDelta: const Offset(-130, 0),
        ),
      );
      await tester.pumpAndSettle();
      expect(pages, isEmpty);
      binding.handlePointerEvent(PointerPanZoomEndEvent(position: center));
      await tester.pumpAndSettle();
      expect(pages, [2]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
        expect(effect.reverse, !vertical && rtl);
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
        expect(back.reverse, vertical || !rtl);
        await tester.pumpAndSettle();
        expect(changed, [2, 0]);
        expect(back.outgoing.isDisposed, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final effect in ['slide', 'fade', 'curl']) {
    testWidgets(
      'a canceled $effect drag restores the original page without a blank frame',
      (tester) async {
        final pages = <int>[];
        final boundary = GlobalKey();
        await _mount(
          tester,
          _TurnDocument(3),
          preferences: ReaderPreferences(turnEffect: effect),
          onPageChanged: pages.add,
          repaintBoundaryKey: boundary,
        );
        final original = await _readerCenterColor(tester, boundary);
        expect(original, [0, 40, 160, 255]);

        final gesture = await tester.startGesture(
          const Offset(900, 450),
          kind: defaultTargetPlatform == TargetPlatform.macOS
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await gesture.moveBy(
          const Offset(-85, 0),
          timeStamp: const Duration(milliseconds: 20),
        );
        await tester.pump();
        final controller = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        expect(controller.page, 1);
        await tester.pump(const Duration(milliseconds: 180));
        await gesture.up(timeStamp: const Duration(milliseconds: 200));
        await tester.pump();
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (effect != 'fade' || controller.page == 0) {
            expect(
              await _readerCenterColor(tester, boundary),
              original,
              reason: 'return frame ${frame + 1}',
            );
          }
        }
        expect(controller.page, 0);
        expect(pages, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'iPad curl tracks displacement linearly before easing on release',
    (tester) async {
      final pages = <int>[];
      await _mount(
        tester,
        _TurnDocument(3),
        preferences: const ReaderPreferences(turnEffect: 'curl'),
        onPageChanged: pages.add,
      );
      final bounds = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final gesture = await tester.startGesture(bounds.center);
      double curlProgress() => tester
          .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
          .progress
          .value;

      for (final fraction in [.125, .25, .5]) {
        await gesture.moveTo(
          bounds.center - Offset(bounds.width * .78 * fraction, 0),
        );
        await tester.pump();
        expect(curlProgress(), closeTo(fraction, 1e-6));
        expect(pages, isEmpty);
      }
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      // A half-finished drag has a 95 ms release animation by design.
      final eased = .5 + .5 * Curves.easeOutCubic.transform(20 / 95);
      expect(curlProgress(), closeTo(eased, 1e-6));
      expect(pages, isEmpty);
      await tester.pumpAndSettle();
      expect(pages, [1]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final (platform, kind, doublePage, expected) in [
    (TargetPlatform.iOS, PointerDeviceKind.touch, true, [2, 4]),
    (TargetPlatform.macOS, PointerDeviceKind.mouse, false, [1]),
  ]) {
    testWidgets(
      'rapid same-side $kind taps respect the input type',
      (tester) async {
        final pages = <int>[];
        await _mount(
          tester,
          _TurnDocument(6),
          preferences: ReaderPreferences(
            doublePage: doublePage,
            coverAlone: false,
            turnEffect: 'curl',
          ),
          onPageChanged: pages.add,
        );
        final bounds = tester.getRect(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        final side = Offset(bounds.right - 30, bounds.center.dy);
        for (final milliseconds in [0, 60]) {
          final tap = await tester.createGesture(kind: kind);
          await tap.down(side, timeStamp: Duration(milliseconds: milliseconds));
          await tap.up(timeStamp: Duration(milliseconds: milliseconds + 12));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pumpAndSettle();
        expect(pages, expected);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'iPad diagonal still resolves to paging after an undecided start',
    (tester) async {
      final pages = <int>[];
      await _mount(
        tester,
        _TurnDocument(3),
        preferences: const ReaderPreferences(turnEffect: 'curl'),
        onPageChanged: pages.add,
      );
      final center = tester.getCenter(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final curl = find.byType(ReaderPageCurl);
      var drag = await tester.startGesture(center);
      await drag.moveTo(center + const Offset(-12, 66));
      await drag.moveTo(center + const Offset(-230, 66));
      await tester.pump();
      expect(curl, findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(pages, isEmpty);

      drag = await tester.startGesture(center);
      for (final offset in [const Offset(-24, 22), const Offset(-90, 80)]) {
        await drag.moveTo(center + offset);
        await tester.pump();
        expect(curl, findsNothing);
        expect(pages, isEmpty);
      }
      await drag.moveTo(center + const Offset(-230, 80));
      await tester.pump();
      expect(tester.widget<ReaderPageCurl>(curl).outgoing.sourcePages, [0]);
      expect(pages, isEmpty);
      await drag.up();
      await tester.pumpAndSettle();
      expect(pages, [1]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final (firstDistance, waitForSettle, expected) in [
    (260.0, false, [1, 2]),
    (260.0, true, [1, 2]),
    (62.0, false, [1]),
  ]) {
    testWidgets(
      'a second iPad drag survives the previous release ($firstDistance, $waitForSettle)',
      (tester) async {
        final pages = <int>[];
        await _mount(
          tester,
          _TurnDocument(4),
          preferences: const ReaderPreferences(turnEffect: 'curl'),
          onPageChanged: pages.add,
        );
        final center = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        final curl = find.byType(ReaderPageCurl);
        final first = await tester.startGesture(center);
        await first.moveTo(
          center - Offset(firstDistance, 0),
          timeStamp: const Duration(milliseconds: 30),
        );
        await tester.pump();
        final departure = tester.widget<ReaderPageCurl>(curl).outgoing;
        await first.up(timeStamp: const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 10));
        expect(departure.isDisposed, isFalse);
        expect(pages, isEmpty);

        final second = await tester.createGesture();
        await second.down(center, timeStamp: const Duration(milliseconds: 210));
        if (waitForSettle) {
          // The second finger went down during the previous animation, but
          // it has not moved far enough to own paging yet.
          await tester.pumpAndSettle();
          expect(pages, [1]);
        }
        await second.moveBy(
          const Offset(-255, 0),
          timeStamp: const Duration(milliseconds: 370),
        );
        await tester.pump();
        expect(pages, expected.take(expected.length - 1));
        final nextDeparture = tester.widget<ReaderPageCurl>(curl).outgoing;
        expect(nextDeparture.sourcePages, [expected.last - 1]);
        if (expected.length == 1) {
          expect(nextDeparture, same(departure));
          expect(departure.isDisposed, isFalse);
        } else {
          expect(departure.isDisposed, isTrue);
        }
        await second.up(timeStamp: const Duration(milliseconds: 410));
        await tester.pumpAndSettle();
        expect(pages, expected);
        expect(departure.isDisposed, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'iPad resumes paging after pinch inertia returns the page to fit',
    (tester) async {
      final pages = <int>[];
      await _mount(
        tester,
        _TurnDocument(3),
        preferences: const ReaderPreferences(turnEffect: 'none'),
        onPageChanged: pages.add,
      );
      final viewport = find.byKey(const ValueKey('reader-trackpad'));
      final bounds = tester.getRect(viewport);
      final viewer = find.descendant(
        of: viewport,
        matching: find.byType(InteractiveViewer),
      );
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      double scale() => transform.value.getMaxScaleOnAxis();
      Offset finger(int side, double gap) =>
          bounds.center + Offset(side * bounds.width * gap, 0);

      var left = await tester.startGesture(finger(-1, .085));
      var right = await tester.startGesture(finger(1, .085));
      await left.moveTo(finger(-1, .14));
      await right.moveTo(finger(1, .14));
      await left.moveTo(finger(-1, .23));
      await right.moveTo(finger(1, .23));
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(scale(), greaterThan(1.5));

      const start = .24;
      const stride = .22 / 36;
      left = await tester.startGesture(finger(-1, start));
      right = await tester.startGesture(finger(1, start));
      var time = Duration.zero;
      for (var step = 1; step <= 36; step++) {
        final before = scale();
        final previousGap = start - stride * (step - 1);
        // Release just short of fit, so only the inertia can reach 100%.
        final gap = before < 1.14
            ? previousGap * (1.022 / before)
            : previousGap - stride;
        time += const Duration(milliseconds: 10);
        await left.moveTo(
          finger(-1, gap),
          timeStamp: time - const Duration(milliseconds: 1),
        );
        await right.moveTo(finger(1, gap), timeStamp: time);
        await tester.pump(const Duration(milliseconds: 10));
        if (scale() < 1.045) break;
      }
      expect(scale(), inExclusiveRange(1.01, 1.045));
      await left.up(timeStamp: time + const Duration(milliseconds: 2));
      await right.up(timeStamp: time + const Duration(milliseconds: 3));
      await tester.pumpAndSettle();
      expect(scale(), closeTo(1, 1e-6));
      expect(tester.widget<InteractiveViewer>(viewer).panEnabled, isFalse);
      expect(pages, isEmpty);
      await tester.dragFrom(bounds.center, const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(pages, [1]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final layout in ReaderLayout.values) {
    testWidgets(
      'iPad pull to close tracks release and leaves paging separate ($layout)',
      (tester) async {
        final pages = <int>[];
        var returned = 0;
        await _mount(
          tester,
          _TurnDocument(3),
          preferences: ReaderPreferences(layout: layout.name),
          reducedMotion: layout == ReaderLayout.continuous,
          onHome: () => returned++,
          onPageChanged: pages.add,
        );
        final viewport = find.byKey(const ValueKey('reader-trackpad'));
        final center = tester.getCenter(viewport);
        final ring = find.byKey(const ValueKey('reader-return-progress'));
        final horizontal = layout == ReaderLayout.horizontal;
        Offset pull(double distance) =>
            horizontal ? Offset(0, distance) : Offset(distance, 0);

        var pointer = await tester.startGesture(center);
        await pointer.moveBy(pull(40));
        await tester.pump();
        expect(tester.widget<CircularProgressIndicator>(ring).value, .5);
        await pointer.up();
        await tester.pumpAndSettle();
        expect(ring, findsNothing);
        expect(returned, 0);
        expect(pages, isEmpty);

        if (layout != ReaderLayout.continuous) {
          await tester.dragFrom(
            center,
            horizontal ? const Offset(-220, 0) : const Offset(0, -220),
          );
          await tester.pumpAndSettle();
          expect(pages, [1]);
          expect(ring, findsNothing);
          expect(returned, 0);
          pages.clear();
        }

        pointer = await tester.startGesture(center);
        await pointer.moveBy(pull(105));
        await tester.pump();
        expect(tester.widget<CircularProgressIndicator>(ring).value, 1);
        expect(returned, 0);
        await pointer.up();
        await tester.pumpAndSettle();
        expect(returned, 1);
        expect(pages, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  for (final vertical in [false, true]) {
    for (final rtl in [false, true]) {
      testWidgets('split slides retain both halves ($vertical, $rtl)', (
        tester,
      ) async {
        final document = _TurnDocument(2, distinguishHalves: true);
        final changed = <int>[];
        final paused = <bool>[];
        await _mount(
          tester,
          document,
          preferences: ReaderPreferences(
            layout: vertical ? 'vertical' : 'horizontal',
            direction: rtl ? 'rightToLeft' : 'leftToRight',
            splitWide: true,
          ),
          rotations: {
            const PageId('page-0'): const ReaderPageRotation(
              quarterTurns: 1,
              sourceAspectRatio: .5,
            ),
          },
          onPageChanged: changed.add,
          onPaused: paused.add,
          trackFrames: true,
        );
        final reads = List<int>.of(document.reads);
        final controller = tester
            .widget<PageView>(find.byType(PageView))
            .controller;
        expect(find.text('1a / 2'), findsOneWidget);
        // A backwards key at the beginning must not discard split-page state.
        await tester.sendKeyEvent(
          rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
        );
        await tester.pumpAndSettle();
        expect(find.text('1a / 2'), findsOneWidget);
        await tester.tap(find.byTooltip('下一页'));
        await tester.pump();
        final slide = tester.widget<ReaderPageSlide>(
          find.byType(ReaderPageSlide),
        );
        expect(slide.outgoing, isNotNull);
        expect(slide.outgoing!.images, hasLength(1));
        final firstHalfColor = await _frameCenterColor(tester, slide.outgoing!);
        expect(slide.axis, vertical ? Axis.vertical : Axis.horizontal);
        expect(slide.reverse, !vertical && rtl);
        expect(slide.progress.value, 0);
        final incoming = tester.widget<SlideTransition>(
          find.descendant(
            of: find.byType(ReaderPageSlide),
            matching: find.byType(SlideTransition),
          ),
        );
        expect(
          incoming.position.value,
          vertical ? const Offset(0, 1) : Offset(rtl ? -1 : 1, 0),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(slide.progress.value, inExclusiveRange(0, 1));
        expect(paused.last, isTrue);
        await tester.pumpAndSettle();
        expect(find.text('1b / 2'), findsOneWidget);
        expect(slide.outgoing!.isDisposed, isTrue);
        expect(paused.last, isFalse);
        expect(
          tester.widget<PageView>(find.byType(PageView)).controller,
          same(controller),
        );
        expect(controller!.page, 0);
        expect(document.reads, reads);
        expect(changed, isEmpty);

        // Leaving the second half must retain that half while the next page
        // enters; updating the global half must not flash the first half.
        await tester.tap(find.byTooltip('下一页'));
        await tester.pump();
        final departure = tester.widget<ReaderPageSlide>(
          find.byType(ReaderPageSlide),
        );
        expect(departure.outgoing, isNotNull);
        expect(
          await _frameCenterColor(tester, departure.outgoing!),
          isNot(firstHalfColor),
        );
        expect(departure.reverse, !vertical && rtl);
        await tester.pumpAndSettle();
        expect(departure.outgoing!.isDisposed, isTrue);
        expect(find.text('2 / 2'), findsOneWidget);
        expect(changed, [1]);
        await tester.tap(find.byTooltip('上一页'));
        await tester.pump();
        final returning = tester.widget<ReaderPageSlide>(
          find.byType(ReaderPageSlide),
        );
        expect(returning.outgoing, isNotNull);
        expect(returning.reverse, vertical || !rtl);
        await tester.pumpAndSettle();
        expect(find.text('1b / 2'), findsOneWidget);
        expect(returning.outgoing!.isDisposed, isTrue);
        expect(document.reads, reads);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets(
    'rapid slide inputs retarget the current offset without jumping',
    (tester) async {
      final document = _TurnDocument(5);
      final changed = <int>[];
      await _mount(tester, document, onPageChanged: changed.add);
      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final firstOffset = controller.page!;
      expect(firstOffset, inExclusiveRange(0, 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(controller.page, closeTo(firstOffset, .001));
      await tester.pump();
      expect(controller.page, closeTo(firstOffset, .001));
      await tester.pump(const Duration(milliseconds: 90));
      final secondOffset = controller.page!;
      expect(secondOffset, greaterThan(firstOffset));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(controller.page, closeTo(secondOffset, .001));
      await tester.pumpAndSettle();
      expect(controller.page, 1);
      expect(find.text('2 / 5'), findsOneWidget);
      expect(changed, [1, 2, 1]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('rapid split input and memory pressure release outgoing frames', (
    tester,
  ) async {
    final document = _TurnDocument(2);
    await _mount(
      tester,
      document,
      preferences: const ReaderPreferences(splitWide: true),
      rotations: {
        const PageId('page-0'): const ReaderPageRotation(
          quarterTurns: 1,
          sourceAspectRatio: .5,
        ),
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final frame = tester
        .widget<ReaderPageSlide>(find.byType(ReaderPageSlide))
        .outgoing!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(frame.isDisposed, isTrue);
    expect(find.text('1a / 2'), findsOneWidget);
    expect(
      tester.widget<ReaderPageSlide>(find.byType(ReaderPageSlide)).outgoing,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final second = tester
        .widget<ReaderPageSlide>(find.byType(ReaderPageSlide))
        .outgoing!;
    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();
    expect(second.isDisposed, isTrue);
    expect(find.text('1b / 2'), findsOneWidget);
    expect(
      tester.widget<ReaderPageSlide>(find.byType(ReaderPageSlide)).outgoing,
      isNull,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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

  testWidgets(
    'failed turn reveals retry immediately and releases the old image',
    (tester) async {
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
      final frame = tester
          .widget<ReaderPageCurl>(find.byType(ReaderPageCurl))
          .outgoing;
      document.ready.completeError(StateError('page unavailable'));
      // Pump just the response and follow-up paint, without waiting 500 ms.
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(
        find.widgetWithText(TextButton, '重试').hitTestable(),
        findsOneWidget,
      );
      expect(frame.isDisposed, isTrue);
      expect(find.byType(ReaderPageCurl), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
      expect(pageView.reverse, !vertical);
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

      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('无动画'));
      await tester.tap(find.text('无动画'));
      await tester.pumpAndSettle();
      expect(saved!.turnEffect, 'none');
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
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
  Key? repaintBoundaryKey,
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
        child: repaintBoundaryKey == null
            ? child!
            : RepaintBoundary(key: repaintBoundaryKey, child: child!),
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
  await tester.runAsync(
    () => prepareReaderFixtureImages(
      document.bytes,
      const Size(1280, 900),
      pairs: preferences.doublePage,
      split: preferences.splitWide,
      rotations: rotations.isNotEmpty,
    ),
  );
  await tester.pumpAndSettle();
}

Future<List<int>> _readerCenterColor(WidgetTester tester, GlobalKey key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final rect = Rect.fromCenter(
    center: boundary.size.center(Offset.zero),
    width: 1,
    height: 1,
  );
  return (await tester.runAsync(() async {
    final image = await (boundary.debugLayer! as OffsetLayer).toImage(rect);
    try {
      final bytes = (await image.toByteData())!.buffer.asUint8List();
      return bytes.toList();
    } finally {
      image.dispose();
    }
  }))!;
}

class _TurnDocument extends ComicDocument {
  _TurnDocument(int count, {bool distinguishHalves = false})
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
        if (distinguishHalves) {
          img.fillRect(
            image,
            x1: 0,
            y1: 16,
            x2: 15,
            y2: 31,
            color: img.ColorRgba8(200, 100, 40, 255),
          );
        }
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

Future<List<int>> _frameCenterColor(
  WidgetTester tester,
  ReaderCurlFrame frame,
) async => (await tester.runAsync(() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..scale(16 / frame.size.width, 16 / frame.size.height)
    ..drawPicture(frame.picture);
  // Keep the original frame alive; this tiny raster is only a test assertion.
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(16, 16);
    try {
      final bytes = (await image.toByteData())!.buffer.asUint8List();
      return bytes.sublist((8 * 16 + 8) * 4, (8 * 16 + 8) * 4 + 4);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}))!;

class _SlowTurnDocument extends _TurnDocument {
  _SlowTurnDocument() : super(4);
  final ready = Completer<Uint8List>();

  @override
  Future<Uint8List> readPage(int index) =>
      index == 3 ? ready.future : super.readPage(index);
}
