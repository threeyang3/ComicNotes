import 'dart:async';
import 'dart:ui' show ImageByteFormat, SemanticsAction;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

import 'reader_fixture_images.dart';

void main() {
  for (final spread in [false, true]) {
    testWidgets(
      'long press reopens its own OCR selection and page, spread=$spread',
      (tester) async {
        _viewport(tester);
        final requests = <ReaderTranslationRequest>[];
        final left = NormalizedRect(.1, .15, .45, .4);
        final right = NormalizedRect(.55, .55, .9, .8);
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TranslationDocument(spread ? 2 : 1, width: 400),
              preferences: ReaderPreferences(
                doublePage: spread,
                coverAlone: false,
                direction: 'rightToLeft',
              ),
              onTranslate: (request) async {
                requests.add(request);
                final first = request.region == left;
                if (requests.length == 4) {
                  request.onClearMachineOverlays!();
                  return;
                }
                request.onOverlayUpdated!([
                  if (requests.length < 3)
                    ReaderTranslationOverlayEntry(
                      id: first ? 'left' : 'right',
                      order: 1,
                      region: first
                          ? NormalizedRect(.15, .2, .35, .35)
                          : NormalizedRect(.6, .6, .8, .75),
                      sourceText: 'はい',
                      translatedText: '好',
                    ),
                ]);
              },
            ),
          ),
        );
        await _settle(tester);
        Future<void> select(NormalizedRect region, {bool last = false}) async {
          await _select(tester, '框选翻译');
          final canvases = find.byType(AnnotationCanvas);
          tester
              .widget<AnnotationCanvas>(last ? canvases.last : canvases.first)
              .onRegionCreated!(region);
          await tester.pumpAndSettle();
        }

        await select(left);
        await select(right, last: true);
        final first = find.byKey(const ValueKey('translation-bubble-left'));
        final second = find.byKey(const ValueKey('translation-bubble-right'));
        expect(first.hitTestable(), findsOneWidget);
        expect(second.hitTestable(), findsOneWidget);
        await tester.longPress(first);
        await tester.pumpAndSettle();
        expect(requests, hasLength(3));
        expect(requests.last.region, left);
        expect(requests.last.pageId, requests.first.pageId);
        expect(requests.last.wholePage, isFalse);
        expect(first, findsNothing);
        expect(second, findsOneWidget);
        requests[1].onOverlayUpdated!([]);
        await tester.pump();
        expect(second, findsOneWidget);
        await select(left);
        expect(second, findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('translation stays absent when the host has not enabled it', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await _settle(tester);
    expect(find.byTooltip('翻译'), findsNothing);
    expect(document.reads, [0]);
    await tester.tap(find.byTooltip('阅读'));
    await tester.pumpAndSettle();
    expect(find.text('日文阅读辅助…'), findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the translation entry remains available before enabling the aid',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final requests = <ReaderTranslationRequest>[];
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await _settle(tester);
      List<String?> toolbarLabels() => tester
          .widgetList<Tooltip>(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(Tooltip),
            ),
          )
          .map((tooltip) => tooltip.message)
          .toList();
      final originalToolbar = toolbarLabels();
      expect(originalToolbar, contains('阅读'));
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (request) async => requests.add(request),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final enabledToolbar = toolbarLabels();
      expect(enabledToolbar.where((label) => label != '翻译'), originalToolbar);
      expect(find.byTooltip('翻译'), findsOneWidget);
      expect(_quickTools, findsNothing);
      expect(find.text('日文阅读辅助…'), findsNothing);
      await _openTools(tester);
      expect(find.text('框选翻译'), findsOneWidget);
      expect(find.text('翻译当前页（原始整页）'), findsOneWidget);
      expect(requests, isEmpty);
      expect(document.reads, [0]);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(toolbarLabels(), enabledToolbar);
      expect(document.reads, [0]);
      await _openToolsFromReadingSettings(tester);
      await tester.tap(find.text('开启翻译辅助'));
      await tester.pumpAndSettle();
      expect(_quickTools, findsOneWidget);
      expect(requests, isEmpty);
      expect(document.reads, [0]);
      expect(toolbarLabels(), enabledToolbar);
      expect(tester.widget<TextButton>(_quick('reopen')).onPressed, isNull);
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      'translation is reachable in a narrow $platform toolbar',
      (tester) async {
        _viewport(tester);
        final previousCompact = CNCompactWindowToolbar.available;
        CNCompactWindowToolbar.available = platform == TargetPlatform.macOS;
        addTearDown(() => CNCompactWindowToolbar.available = previousCompact);
        final document = _TranslationDocument(1);
        final requests = <ReaderTranslationRequest>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(
              androidTablet: platform == TargetPlatform.android,
            ),
            home: ComicReaderScreen(
              title: '窗边的旧书',
              document: document,
              onTranslate: (request) async => requests.add(request),
            ),
          ),
        );
        await _settle(tester);
        tester.view.physicalSize = Size(
          platform == TargetPlatform.macOS ? 420 : 340,
          700,
        );
        await tester.pumpAndSettle();

        final phone =
            platform == TargetPlatform.iOS ||
            platform == TargetPlatform.android;
        final entry = phone ? '更多阅读操作' : '翻译';
        expect(find.byTooltip(entry).hitTestable(), findsOneWidget);
        expect(_quickTools, findsNothing);
        if (phone) {
          expect(find.byTooltip('翻译'), findsNothing);
          await tester.tap(find.byTooltip(entry));
          await tester.pumpAndSettle();
        }
        final translationAction = find.bySemanticsLabel(
          phone ? '日文阅读辅助…' : '翻译',
        );
        expect(translationAction, findsOneWidget);
        expect(
          tester
              .getSemantics(translationAction)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue,
        );
        await tester.tap(translationAction);
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await tester.tap(find.text('翻译当前页（原始整页）'));
        await tester.pumpAndSettle();
        expect(requests.single.wholePage, isTrue);
        expect(requests.single.pageIndex, 0);
        expect(document.reads, [0]);
        expect(find.byTooltip(entry).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('source highlight keeps the underlying ink visible', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1, width: 400);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: boundary,
          child: ComicReaderScreen(
            document: document,
            onTranslate: (request) =>
                request.revealRegion(NormalizedRect(.2, .2, .8, .8)),
          ),
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '翻译当前页（原始整页）');
    final center = tester.getCenter(
      find.byKey(const ValueKey('source-region-highlight')),
    );
    final box = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundary),
    );
    final pixel = box.globalToLocal(center);
    // The synthetic page is black. A white shadow filling the box washes out
    // the ink even if the selection fill itself is translucent.
    final brightness = await tester.runAsync(() async {
      final frame = await box.toImage();
      try {
        final data = await frame.toByteData(format: ImageByteFormat.rawRgba);
        final start = 4 * (pixel.dy.floor() * frame.width + pixel.dx.floor());
        return data!.getUint8(start) +
            data.getUint8(start + 1) +
            data.getUint8(start + 2);
      } finally {
        frame.dispose();
      }
    });
    await tester.pumpWidget(const SizedBox());
    expect(brightness, lessThan(3 * 90));
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
    testWidgets(
      'page gestures respect translation bubbles on $platform',
      (tester) async {
        _viewport(tester);
        final mac = platform == TargetPlatform.macOS;
        const channel = MethodChannel('comicnotes/reader-gestures');
        final messenger = tester.binding.defaultBinaryMessenger;
        if (mac) {
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => call.arguments,
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }
        final changes = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TranslationDocument(4, width: 400),
              initialPage: 1,
              preferences: const ReaderPreferences(
                direction: 'leftToRight',
                turnEffect: 'none',
              ),
              onPageChanged: changes.add,
              onTranslate: (request) async => request.onOverlayUpdated!([
                ReaderTranslationOverlayEntry(
                  id: 'short',
                  order: 1,
                  region: NormalizedRect(.25, .2, .75, .4),
                  sourceText: 'a',
                  translatedText: 'A',
                ),
                ReaderTranslationOverlayEntry(
                  id: 'long',
                  order: 2,
                  region: NormalizedRect(.25, .5, .75, .65),
                  sourceText: 'b',
                  translatedText: 'Long text ' * 100,
                ),
              ]),
            ),
          ),
        );
        await _settle(tester);
        await _select(tester, '翻译当前页（原始整页）');
        final short = find.byKey(const ValueKey('translation-bubble-short'));
        final long = find.byKey(const ValueKey('translation-bubble-long'));
        final collapsed = find.byKey(
          const ValueKey('translation-bubble-expand-short'),
        );
        expect(short.hitTestable(), findsOneWidget);
        expect(long.hitTestable(), findsOneWidget);

        var tick = 0;
        Future<void> wheel(Finder target) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              kind: PointerDeviceKind.mouse,
              position: tester.getCenter(target),
              scrollDelta: const Offset(0, 80),
              timeStamp: Duration(milliseconds: tick += 250),
            ),
          );
          await tester.pumpAndSettle();
        }

        Future<void> swipe(Offset point) async {
          if (mac) {
            for (final event in [
              {
                'phase': 'began',
                'x': point.dx,
                'y': point.dy,
                'trackpad': true,
              },
              {'phase': 'changed', 'dx': -120.0, 'dy': 0.0},
              {'phase': 'ended'},
            ]) {
              // ignore: deprecated_member_use
              await messenger.handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('gesture', event),
                ),
                (_) {},
              );
            }
          } else {
            final touchpad = await tester.createGesture(
              kind: PointerDeviceKind.trackpad,
            );
            await touchpad.panZoomStart(point);
            await touchpad.panZoomUpdate(point, pan: const Offset(-120, 0));
            await touchpad.panZoomEnd();
          }
          await tester.pumpAndSettle();
        }

        await tester.tap(short);
        await tester.pumpAndSettle();
        expect(collapsed.hitTestable(), findsOneWidget);
        await swipe(tester.getCenter(collapsed));
        expect(changes, isEmpty);
        await wheel(collapsed);
        expect(changes, isEmpty);
        await tester.tap(collapsed);
        await tester.pumpAndSettle();
        await wheel(short);
        expect(changes, isEmpty);
        final scroll = tester
            .state<ScrollableState>(
              find.descendant(of: long, matching: find.byType(Scrollable)),
            )
            .position;
        await wheel(long);
        expect(scroll.pixels, greaterThan(0));
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pumpAndSettle();
        await wheel(long);
        expect(changes, isEmpty);
        final transform = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!;
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await tester.pumpAndSettle();
        final zoom = transform.value.getMaxScaleOnAxis();
        expect(zoom, greaterThan(1));
        expect(short.hitTestable(), findsOneWidget);
        await wheel(short);
        expect(transform.value.getMaxScaleOnAxis(), closeTo(zoom, .001));
        await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
        await tester.pumpAndSettle();
        await swipe(tester.getCenter(short));
        expect(changes, isEmpty);
        await swipe(tester.getCenter(short) + const Offset(170, 0));
        expect(changes, [2]);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'continuous reader keeps touch drags in the translation that received them',
    (tester) async {
      _viewport(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: ComicReaderScreen(
            document: _TranslationDocument(2, width: 400),
            preferences: const ReaderPreferences(layout: 'continuous'),
            onTranslate: (request) async => request.onOverlayUpdated!([
              ReaderTranslationOverlayEntry(
                id: 'short',
                order: 1,
                region: NormalizedRect(.25, .1, .65, .16),
                sourceText: 'a',
                translatedText: 'A',
              ),
              ReaderTranslationOverlayEntry(
                id: 'long',
                order: 2,
                region: NormalizedRect(.25, .2, .65, .28),
                sourceText: 'b',
                translatedText: 'Long text ' * 200,
              ),
            ]),
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '翻译当前页（原始整页）');
      final outer = tester.widget<ListView>(find.byType(ListView)).controller!;
      final short = find.byKey(const ValueKey('translation-bubble-short'));
      final long = find.byKey(const ValueKey('translation-bubble-long'));
      final pill = find.byKey(
        const ValueKey('translation-bubble-expand-short'),
      );
      Future<void> drag(Finder target) async {
        expect(target.hitTestable(), findsOneWidget);
        await tester.drag(target, const Offset(0, -100));
        await tester.pumpAndSettle();
        expect(outer.offset, 0);
      }

      await drag(short);
      await tester.tap(short);
      await tester.pumpAndSettle();
      await drag(pill);
      final inner = tester
          .state<ScrollableState>(
            find.descendant(of: long, matching: find.byType(Scrollable)),
          )
          .position;
      await drag(long);
      expect(inner.pixels, greaterThan(0));
      inner.jumpTo(inner.maxScrollExtent);
      await tester.pumpAndSettle();
      await drag(long);
      await tester.dragFrom(const Offset(900, 500), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(outer.offset, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'explicit page request reuses bytes and reveals a transient box',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final done = Completer<void>();
      ReaderTranslationRequest? request;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (value) {
              request = value;
              return done.future;
            },
          ),
        ),
      );
      await _settle(tester);
      expect(request, isNull);
      expect(find.byTooltip('翻译'), findsOneWidget);
      expect(find.byIcon(Icons.translate), findsOneWidget);
      expect(find.text('日文阅读辅助…'), findsNothing);
      await _select(tester, '翻译当前页（原始整页）');
      final captured = request!;
      expect(captured.documentId, document.id);
      expect(captured.pageId, const PageId('translation-page-0'));
      expect(captured.pageIndex, 0);
      expect(captured.wholePage, isTrue);
      expect(captured.region, NormalizedRect(0, 0, 1, 1));
      expect(captured.isCurrent(), isTrue);
      expect(await captured.readPage(), same(document.bytes));
      expect(await captured.readPage(), same(document.bytes));
      expect(document.reads, [0]);
      await captured.revealRegion(NormalizedRect(.2, .1, .6, .4));
      await tester.pump();
      final marker = find.byKey(const ValueKey('source-region-highlight'));
      expect(marker, findsOneWidget);
      expect(tester.widget<Semantics>(marker).properties.label, '翻译来源选区');
      done.complete();
      await tester.pump();
      expect(captured.isCurrent(), isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(marker, findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  for (final rtl in [false, true]) {
    testWidgets('spread page is explicitly picked (${rtl ? 'RTL' : 'LTR'})', (
      tester,
    ) async {
      _viewport(tester);
      final document = _TranslationDocument(2);
      final requests = <ReaderTranslationRequest>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: ReaderPreferences(
              doublePage: true,
              coverAlone: false,
              direction: rtl ? 'rightToLeft' : 'leftToRight',
            ),
            onTranslate: (value) async => requests.add(value),
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '翻译当前页（原始整页）');
      expect(requests, isEmpty);
      expect(find.text('点按要翻译的那一页 · 识别原始整页'), findsOneWidget);
      final canvas = find.byType(AnnotationCanvas).at(1);
      tester.widget<AnnotationCanvas>(canvas).onPointTapped!(
        tester.getCenter(canvas),
      );
      await tester.pump();
      final expected = rtl ? 0 : 1;
      expect(requests.single.pageIndex, expected);
      expect(requests.single.pageId, PageId('translation-page-$expected'));
      expect(requests.single.wholePage, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('rotated half-page selection maps back to the full source page', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    final requests = <ReaderTranslationRequest>[];
    final currentAtOpen = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            splitWide: true,
            direction: 'leftToRight',
          ),
          pageRotations: {
            const PageId('translation-page-0'): const ReaderPageRotation(
              quarterTurns: 1,
              sourceAspectRatio: .5,
            ),
          },
          onTranslate: (value) async {
            requests.add(value);
            currentAtOpen.add(value.isCurrent());
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
        .onRegionCreated!(NormalizedRect(.2, .1, .6, .4));
    await tester.pump();
    final request = requests.single;
    expect(request.wholePage, isFalse);
    expect(request.quarterTurns, 1);
    expect(request.region.left, closeTo(.1, 1e-6));
    expect(request.region.right, closeTo(.4, 1e-6));
    expect(request.region.top, closeTo(.7, 1e-6));
    expect(request.region.bottom, closeTo(.9, 1e-6));
    expect(request.isCurrent(), isFalse);
    await _select(tester, '重新打开上次翻译');
    expect(requests, hasLength(2));
    expect(requests.last, isNot(same(request)));
    expect(requests.last.region, request.region);
    expect(requests.last.pageId, request.pageId);
    expect(requests.last.quarterTurns, 1);
    expect(requests.last.wholePage, isFalse);
    expect(currentAtOpen, [true, true]);
    await _select(tester, '翻译当前页（原始整页）');
    expect(requests.last.wholePage, isTrue);
    expect(requests.last.region, NormalizedRect(0, 0, 1, 1));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('cross-page translation drag is bounded to its starting page', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(2);
    final requests = <ReaderTranslationRequest>[];
    var notes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            doublePage: true,
            coverAlone: false,
            direction: 'leftToRight',
          ),
          onRegionCreated: (_, _, _) async {
            notes++;
            return null;
          },
          onTranslate: (value) async => requests.add(value),
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    final left = tester.getRect(find.byType(AnnotationCanvas).first);
    final right = tester.getRect(find.byType(AnnotationCanvas).last);
    expect(find.byType(AnnotationCanvas), findsNWidgets(2));
    expect(
      tester
          .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
          .enabled,
      isTrue,
    );
    expect(left.width, greaterThan(0));
    expect(left.height, greaterThan(0));
    final start = left.topLeft + Offset(left.width * .3, left.height * .2);
    final end = right.topLeft + Offset(right.width * .6, right.height * .6);
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(30, 30));
    await tester.pump();
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(requests.single.pageId, const PageId('translation-page-0'));
    expect(requests.single.region.left, closeTo(.3, 1e-6));
    expect(requests.single.region.top, closeTo(.2, 1e-6));
    expect(requests.single.region.right, 1);
    expect(notes, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel and disposal prevent stale operations', (tester) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    final done = Completer<void>();
    ReaderTranslationRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onTranslate: (value) {
            request = value;
            return done.future;
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '框选翻译');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(request, isNull);
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    await _select(tester, '框选翻译');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(request, isNull);
    await _select(tester, '翻译当前页（原始整页）');
    final captured = request!;
    await tester.pumpWidget(const SizedBox());
    expect(captured.isCurrent(), isFalse);
    await expectLater(captured.readPage(), throwsStateError);
    await captured.revealRegion(NormalizedRect(.1, .1, .4, .4));
    done.complete();
    await tester.pumpAndSettle();
    expect(document.closes, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a page change invalidates a pending translation request', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(2);
    final done = Completer<void>();
    ReaderTranslationRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(
            direction: 'leftToRight',
            turnEffect: 'none',
          ),
          onTranslate: (value) {
            request = value;
            return done.future;
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '翻译当前页（原始整页）');
    final captured = request!;
    expect(captured.isCurrent(), isTrue);
    captured.requestNextSelection!();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(captured.isCurrent(), isFalse);
    await captured.revealRegion(NormalizedRect(.1, .1, .5, .5));
    done.complete();
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('source-region-highlight')), findsNothing);
    expect(_quickTools, findsOneWidget);
    expect(tester.widget<TextButton>(_quick('reopen')).onPressed, isNull);
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    await _openTools(tester);
    expect(find.text('重新打开上次翻译'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'active tools support repeated actions and separate cancellation',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final requests = <ReaderTranslationRequest>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (request) async => requests.add(request),
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '开启翻译辅助');
      await tester.tap(_quick('region'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isTrue,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(_quickTools, findsOneWidget);
      expect(requests, isEmpty);
      await tester.tap(_quick('page'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(_quickTools, findsOneWidget);
      await tester.tap(_quick('reopen'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.last.pageId, requests.first.pageId);
      expect(document.reads, [0]);
      await tester.tap(_quick('region'));
      await tester.pumpAndSettle();
      await tester.tap(_quick('disable'));
      await tester.pumpAndSettle();
      expect(_quickTools, findsNothing);
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'closing the aid leaves an ordinary annotation selection intact',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onRegionCreated: (_, _, _) async => null,
            onTranslate: (_) async {},
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '开启翻译辅助');
      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出批注模式'), findsOneWidget);
      await tester.tap(_quick('disable'));
      await tester.pumpAndSettle();
      expect(_quickTools, findsNothing);
      expect(find.byTooltip('退出批注模式'), findsOneWidget);
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing the aid clears only its temporary source highlight', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onTranslate: (request) async =>
              request.revealRegion(NormalizedRect(.2, .1, .6, .4)),
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '翻译当前页（原始整页）');
    expect(
      find.byKey(const ValueKey('source-region-highlight')),
      findsOneWidget,
    );
    await tester.tap(_quick('disable'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('source-region-highlight')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('continue selection waits for the panel and never starts work', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    final done = Completer<void>();
    final requests = <ReaderTranslationRequest>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onTranslate: (request) {
            requests.add(request);
            return done.future;
          },
        ),
      ),
    );
    await _settle(tester);
    await _select(tester, '翻译当前页（原始整页）');
    requests.single.requestNextSelection!();
    await tester.pump();
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    expect(requests, hasLength(1));
    done.complete();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isTrue,
    );
    expect(requests, hasLength(1));
    expect(document.reads, [0]);
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas))
        .onRegionCreated!(NormalizedRect(.2, .1, .6, .4));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests.last.wholePage, isFalse);
    requests.first.requestNextSelection!();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'closing the aid invalidates a queued continue-selection intent',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final done = Completer<void>();
      ReaderTranslationRequest? request;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onTranslate: (value) {
              request = value;
              return done.future;
            },
          ),
        ),
      );
      await _settle(tester);
      await _select(tester, '翻译当前页（原始整页）');
      request!.requestNextSelection!();
      await tester.tap(_quick('disable'));
      await tester.pumpAndSettle();
      expect(request!.isCurrent(), isFalse);
      done.complete();
      await tester.pumpAndSettle();
      expect(_quickTools, findsNothing);
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  for (final replaceDocument in [false, true]) {
    testWidgets(
      'host ${replaceDocument ? 'document replacement' : 'callback withdrawal'} resets the aid',
      (tester) async {
        _viewport(tester);
        final document = _TranslationDocument(1);
        Future<void> translate(ReaderTranslationRequest _) async {}
        Widget app(ComicDocument document, {required bool available}) =>
            MaterialApp(
              home: ComicReaderScreen(
                document: document,
                onTranslate: available ? translate : null,
              ),
            );
        await tester.pumpWidget(app(document, available: true));
        await _settle(tester);
        await _select(tester, '框选翻译');
        expect(_quickTools, findsOneWidget);
        final current = replaceDocument ? _TranslationDocument(1) : document;
        await tester.pumpWidget(app(current, available: replaceDocument));
        await tester.pumpAndSettle();
        expect(_quickTools, findsNothing);
        expect(find.byTooltip('翻译'), findsNWidgets(replaceDocument ? 1 : 0));
        expect(
          tester
              .widget<AnnotationCanvas>(find.byType(AnnotationCanvas))
              .enabled,
          isFalse,
        );
        await tester.pumpWidget(app(current, available: true));
        await tester.pumpAndSettle();
        expect(_quickTools, findsNothing);
        expect(find.byTooltip('翻译'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('active tools fit a narrow window and follow focus controls', (
    tester,
  ) async {
    _viewport(tester);
    final document = _TranslationDocument(1);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(document: document, onTranslate: (_) async {}),
      ),
    );
    await _settle(tester);
    await _select(tester, '开启翻译辅助');
    tester.view.physicalSize = const Size(420, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final tools = tester.getRect(_quickTools);
    for (final action in ['region', 'page', 'reopen', 'disable']) {
      final rect = tester.getRect(_quick(action));
      expect(rect.left, greaterThanOrEqualTo(tools.left));
      expect(rect.right, lessThanOrEqualTo(tools.right));
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(_quickTools, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    expect(_quickTools, findsOneWidget);
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_quickTools, findsOneWidget);
    expect(
      tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
      isFalse,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(_quickTools, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(_quickTools, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'translation keys require activation and preserve custom bindings',
    (tester) async {
      _viewport(tester);
      final document = _TranslationDocument(1);
      final requests = <ReaderTranslationRequest>[];
      Widget app({bool custom = false}) => MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onTranslate: (value) async => requests.add(value),
          onMarkChapter: (_) async => true,
          keyboardShortcuts: custom
              ? {
                  ReaderShortcut.navigator: const SingleActivator(
                    LogicalKeyboardKey.keyM,
                    shift: true,
                  ),
                  ReaderShortcut.focusMode: const SingleActivator(
                    LogicalKeyboardKey.keyT,
                  ),
                }
              : const {},
        ),
      );
      Future<void> checkHelp({
        required bool enabled,
        bool custom = false,
      }) async {
        await tester.tap(find.byTooltip('阅读'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reader-toggle-shortcuts')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reader-key-translate-region')),
          enabled && !custom ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('reader-key-translate-page')),
          enabled ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('reader-key-mark-chapter')),
          custom ? findsNothing : findsOneWidget,
        );
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(app());
      await _settle(tester);
      await checkHelp(enabled: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.pumpAndSettle();
      expect(_quickTools, findsNothing);
      expect(requests, isEmpty);
      await _select(tester, '开启翻译辅助');
      await checkHelp(enabled: true);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(requests.single.wholePage, isTrue);
      await tester.pumpWidget(app(custom: true));
      await tester.pumpAndSettle();
      await checkHelp(enabled: true, custom: true);
      expect(find.byTooltip('框选翻译 · T'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.pumpAndSettle();
      expect(_quickTools, findsNothing);
      expect(
        tester.widget<AnnotationCanvas>(find.byType(AnnotationCanvas)).enabled,
        isFalse,
      );
      expect(requests, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}

Finder get _quickTools =>
    find.byKey(const ValueKey('reader-translation-quick-tools'));

Finder _quick(String action) =>
    find.byKey(ValueKey('reader-translation-$action'));

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  final screen = find.byType(ComicReaderScreen);
  final document =
      tester.widget<ComicReaderScreen>(screen).document as _TranslationDocument;
  await tester.runAsync(
    () => prepareReaderFixtureImages(
      [document.bytes],
      const Size(1280, 900),
      split: true,
      rotations: true,
      continuous: true,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String label) async {
  await _openTools(tester);
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('reader-translation-tools')),
      matching: find.text(label),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTools(WidgetTester tester) async {
  await tester.tap(find.byTooltip('翻译'));
  await tester.pumpAndSettle();
}

Future<void> _openToolsFromReadingSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('阅读'));
  await tester.pumpAndSettle();
  final entry = find.text('日文阅读辅助…');
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

class _TranslationDocument implements ComicDocument {
  _TranslationDocument(this.pageCount, {int width = 4})
    : bytes = image.encodePng(image.Image(width: width, height: width * 2));
  final reads = <int>[];
  int closes = 0;
  final Uint8List bytes;
  @override
  DocumentId get id => const DocumentId('translation-reader');
  @override
  String get fingerprint => 'translation-reader-content';
  @override
  final int pageCount;
  @override
  List<ComicPage> get pages => [for (var i = 0; i < pageCount; i++) pageAt(i)];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('translation-page-$index'),
    index: index,
    name: '$index.png',
    size: bytes.length,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes.length,
      crc32: 0,
    ),
  );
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
    return bytes;
  }

  @override
  void close() => closes++;
}
