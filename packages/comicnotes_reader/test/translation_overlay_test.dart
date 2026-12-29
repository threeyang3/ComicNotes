import 'dart:ui';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sampleItems = <PositionedTranslationOverlay>[
    (
      entry: ReaderTranslationOverlayEntry(
        id: 'b1',
        order: 1,
        region: NormalizedRect(0.65, 0.10, 0.90, 0.30),
        sourceText: '報酬は何ですか？',
        translatedText: '报酬是什么呢？',
      ),
      displayRegion: NormalizedRect(0.65, 0.10, 0.90, 0.30),
    ),
    (
      entry: ReaderTranslationOverlayEntry(
        id: 'b2',
        order: 2,
        region: NormalizedRect(0.15, 0.50, 0.45, 0.72),
        sourceText: '民間魔法だよ。',
        translatedText: '是民间魔法。',
        isManualCorrection: true,
      ),
      displayRegion: NormalizedRect(0.15, 0.50, 0.45, 0.72),
    ),
  ];

  testWidgets(
    'switches between translation-only, bilingual, and hidden modes',
    (tester) async {
      Future<void> pumpMode(ReaderTranslationOverlayMode mode) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 1000,
                child: ReaderTranslationOverlay(
                  items: sampleItems,
                  mode: mode,
                  badgeMode: ReaderTranslationBubbleBadgeMode.always,
                  collapsedIds: const {},
                  onToggleBubble: (_) {},
                ),
              ),
            ),
          ),
        );
      }

      await pumpMode(ReaderTranslationOverlayMode.translationOnly);
      expect(find.text('报酬是什么呢？'), findsOneWidget);
      expect(find.text('是民间魔法。'), findsOneWidget);
      expect(find.text('報酬は何ですか？'), findsNothing);
      expect(find.text('民間魔法だよ。'), findsNothing);

      await pumpMode(ReaderTranslationOverlayMode.bilingual);
      expect(find.text('报酬是什么呢？'), findsOneWidget);
      expect(find.text('是民间魔法。'), findsOneWidget);
      expect(find.text('報酬は何ですか？'), findsOneWidget);
      expect(find.text('民間魔法だよ。'), findsOneWidget);

      await pumpMode(ReaderTranslationOverlayMode.hidden);
      expect(find.text('报酬是什么呢？'), findsNothing);
      expect(find.text('是民间魔法。'), findsNothing);
      expect(find.text('01'), findsNothing);
    },
  );

  testWidgets('collapses and expands individual bubbles independently', (
    tester,
  ) async {
    final collapsed = <String>{};
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1000,
              child: ReaderTranslationOverlay(
                items: sampleItems,
                mode: ReaderTranslationOverlayMode.bilingual,
                badgeMode: ReaderTranslationBubbleBadgeMode.always,
                collapsedIds: collapsed,
                onToggleBubble: (id) {
                  setState(() {
                    if (!collapsed.remove(id)) collapsed.add(id);
                  });
                },
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('报酬是什么呢？'), findsOneWidget);
    expect(find.text('是民间魔法。'), findsOneWidget);

    // Hide only bubble b1
    await tester.tap(find.byKey(const ValueKey('translation-bubble-hide-b1')));
    await tester.pumpAndSettle();

    expect(find.text('报酬是什么呢？'), findsNothing);
    expect(
      find.byKey(const ValueKey('translation-bubble-expand-b1')),
      findsOneWidget,
    );
    // Bubble b2 stays expanded
    expect(find.text('是民间魔法。'), findsOneWidget);
    expect(find.text('民間魔法だよ。'), findsOneWidget);

    // Re-expand bubble b1 via its mini numbered pill
    await tester.tap(
      find.byKey(const ValueKey('translation-bubble-expand-b1')),
    );
    await tester.pumpAndSettle();

    expect(find.text('报酬是什么呢？'), findsOneWidget);
    expect(find.text('報酬は何ですか？'), findsOneWidget);
  });

  testWidgets(
    'collapsed corner pill keeps a full touch target inside the page',
    (tester) async {
      final toggled = <String>[];
      final region = NormalizedRect(.9, 0, 1, .1);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(androidTablet: true),
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 500,
              child: ReaderTranslationOverlay(
                items: [
                  (entry: sampleItems.first.entry, displayRegion: region),
                ],
                mode: ReaderTranslationOverlayMode.translationOnly,
                collapsedIds: const {'b1'},
                onToggleBubble: toggled.add,
              ),
            ),
          ),
        ),
      );
      final target = tester.getRect(
        find.byKey(const ValueKey('translation-bubble-expand-b1')),
      );
      expect(target, const Rect.fromLTWH(356, 0, 44, 44));
      final badge = find.descendant(
        of: find.byKey(const ValueKey('translation-bubble-expand-b1')),
        matching: find.byType(Container),
      );
      expect(tester.getRect(badge), const Rect.fromLTWH(361, 3, 36, 28));
      await tester.tapAt(target.bottomLeft + const Offset(2, -2));
      await tester.pumpAndSettle();
      expect(toggled, ['b1']);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('bilingual text stays readable across reader backgrounds', (
    tester,
  ) async {
    for (final dark in [true, false]) {
      for (final skin in [CNSkin.classic, CNSkin.paper]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? CNTheme.light(skin: skin) : CNTheme.dark(skin: skin),
            home: Scaffold(
              body: ReaderTranslationOverlay(
                items: [sampleItems.first],
                mode: ReaderTranslationOverlayMode.bilingual,
                badgeMode: ReaderTranslationBubbleBadgeMode.always,
                darkSurface: dark,
                collapsedIds: const {},
                onToggleBubble: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final panel = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(const ValueKey('translation-bubble-b1')),
                matching: find.byType(Container),
              )
              .first,
        );
        final bg = (panel.decoration! as BoxDecoration).color!;
        for (final backing in [Colors.black, Colors.white]) {
          final paper = Color.alphaBlend(bg, backing).computeLuminance();
          for (final label in ['報酬は何ですか？', '报酬是什么呢？', '01']) {
            final text = tester.widget<Text>(find.text(label));
            final ink = text.style!.color!.computeLuminance();
            final ratio = (ink + .05) / (paper + .05);
            expect(
              dark ? ratio : 1 / ratio,
              greaterThanOrEqualTo(4.5),
              reason: '$skin $label on darkSurface=$dark',
            );
          }
        }
      }
    }
  });

  for (final mode in [
    ReaderTranslationBubbleBadgeMode.always,
    ReaderTranslationBubbleBadgeMode.onHover,
  ]) {
    testWidgets('small OCR bubbles keep a full line and tap action in $mode', (
      tester,
    ) async {
      final regions = [
        NormalizedRect(.2, .1, .25, .13), // 20 × 15
        NormalizedRect(.2, .3, .25, .5), // narrow, with enough height
        NormalizedRect(.2, .6, .6, .63), // short, with enough width
      ];
      final toggled = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 500,
              child: ReaderTranslationOverlay(
                items: [
                  for (final (i, region) in regions.indexed)
                    (
                      entry: ReaderTranslationOverlayEntry(
                        id: 'tiny-$i',
                        order: i + 1,
                        region: region,
                        sourceText: 'あ',
                        translatedText: '译',
                        isManualCorrection: true,
                      ),
                      displayRegion: region,
                    ),
                ],
                mode: ReaderTranslationOverlayMode.bilingual,
                badgeMode: mode,
                collapsedIds: const {},
                onToggleBubble: toggled.add,
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      for (var i = 0; i < regions.length; i++) {
        final bubble = find.byKey(ValueKey('translation-bubble-tiny-$i'));
        await mouse.moveTo(tester.getCenter(bubble));
        await tester.pump();
        final text = find.descendant(of: bubble, matching: find.text('译'));
        final viewport = find.descendant(
          of: bubble,
          matching: find.byType(Scrollable),
        );
        expect(
          tester.getRect(viewport).contains(tester.getTopLeft(text)),
          isTrue,
        );
        expect(
          tester.getBottomRight(text).dy,
          lessThanOrEqualTo(tester.getBottomRight(viewport).dy),
        );
        expect(
          find.byKey(ValueKey('translation-bubble-hide-tiny-$i')),
          findsNothing,
        );
        await tester.tap(bubble);
        await tester.pump();
        expect(toggled.last, 'tiny-$i');
      }
    });
  }

  testWidgets('supports onHover, always, and hidden corner badge modes', (
    tester,
  ) async {
    Future<void> pumpBadge(ReaderTranslationBubbleBadgeMode badgeMode) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1000,
              child: ReaderTranslationOverlay(
                items: sampleItems,
                mode: ReaderTranslationOverlayMode.translationOnly,
                badgeMode: badgeMode,
                collapsedIds: const {},
                onToggleBubble: (_) {},
              ),
            ),
          ),
        ),
      );
    }

    // onHover: hidden by default, appears when pointer hovers bubble b1
    await pumpBadge(ReaderTranslationBubbleBadgeMode.onHover);
    expect(
      find.byKey(const ValueKey('translation-bubble-hide-b1')),
      findsNothing,
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('translation-bubble-b1'))),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('translation-bubble-hide-b1')),
      findsOneWidget,
    );

    // hidden: stays hidden even while hovered
    await pumpBadge(ReaderTranslationBubbleBadgeMode.hidden);
    expect(
      find.byKey(const ValueKey('translation-bubble-hide-b1')),
      findsNothing,
    );

    // always: shown immediately without hover
    await pumpBadge(ReaderTranslationBubbleBadgeMode.always);
    expect(
      find.byKey(const ValueKey('translation-bubble-hide-b1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('translation-bubble-hide-b2')),
      findsOneWidget,
    );
  });

  testWidgets('claims and releases pointer when interacting with bubbles', (
    tester,
  ) async {
    final claimed = <int>[];
    final released = <int>[];
    final collapsed = <String>{};
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1000,
              child: ReaderTranslationOverlay(
                items: sampleItems,
                mode: ReaderTranslationOverlayMode.translationOnly,
                badgeMode: ReaderTranslationBubbleBadgeMode.always,
                collapsedIds: collapsed,
                onClaimPointer: claimed.add,
                onReleasePointer: released.add,
                onToggleBubble: (id) => setState(() {
                  if (!collapsed.remove(id)) collapsed.add(id);
                }),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('translation-bubble-hide-b1')));
    await tester.pumpAndSettle();
    expect(claimed, isNotEmpty);
    expect(released.length, claimed.length);

    final beforeExpand = claimed.length;
    await tester.tap(
      find.byKey(const ValueKey('translation-bubble-expand-b1')),
    );
    await tester.pumpAndSettle();
    expect(claimed.length, greaterThan(beforeExpand));
    expect(released.length, claimed.length);
  });
}
