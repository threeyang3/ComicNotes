import 'dart:ui';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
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
}
