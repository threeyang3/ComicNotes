import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('converts a drag into normalized coordinates', (tester) async {
    NormalizedRect? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 100,
            child: AnnotationCanvas(
              enabled: true,
              onRegionCreated: (region) => selected = region,
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(const Offset(20, 10));
    await gesture.moveTo(const Offset(180, 80));
    await gesture.up();

    expect(selected?.toJson(), {
      'left': .1,
      'top': .1,
      'right': .9,
      'bottom': .8,
    });
  });

  testWidgets('disabled canvas does not create a region', (tester) async {
    NormalizedRect? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 200,
            height: 100,
            child: AnnotationCanvas(
              enabled: false,
              onRegionCreated: (region) => selected = region,
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(const Offset(20, 10));
    await gesture.moveTo(const Offset(180, 80));
    await gesture.up();

    expect(selected, isNull);
  });

  testWidgets(
    'saved regions and points follow display mode while drafts paint',
    (tester) async {
      Future<void> show(ReaderAnnotationDisplay mode, {bool draft = false}) =>
          tester.pumpWidget(
            Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: AnnotationCanvas(
                  enabled: false,
                  displayMode: mode,
                  regions: [NormalizedRect(.1, .2, .5, .6)],
                  points: const [NormalizedPoint(.8, .5)],
                  draftRegions: draft ? [NormalizedRect(.6, .1, .9, .3)] : [],
                  draftPoint: draft ? const NormalizedPoint(.2, .9) : null,
                ),
              ),
            ),
          );
      void paint(Canvas canvas) => tester
          .widget<CustomPaint>(
            find.descendant(
              of: find.byType(AnnotationCanvas),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!
          .paint(canvas, const Size(200, 100));
      const region = Rect.fromLTRB(20, 20, 100, 60);

      await show(ReaderAnnotationDisplay.filled);
      expect(
        paint,
        paints
          ..rect(rect: region, style: PaintingStyle.fill)
          ..rect(rect: region, style: PaintingStyle.stroke)
          ..circle(x: 160, y: 50, radius: 5, style: PaintingStyle.fill)
          ..circle(x: 160, y: 50, radius: 5, style: PaintingStyle.stroke),
      );

      await show(ReaderAnnotationDisplay.outline);
      expect(
        paint,
        paints
          ..rect(rect: region, style: PaintingStyle.stroke)
          ..circle(x: 160, y: 50, radius: 5, style: PaintingStyle.stroke),
      );
      expect(paint, paintsExactlyCountTimes(#drawRect, 1));
      expect(paint, paintsExactlyCountTimes(#drawCircle, 1));

      await show(ReaderAnnotationDisplay.hidden);
      expect(paint, paintsNothing);

      await show(ReaderAnnotationDisplay.hidden, draft: true);
      expect(
        paint,
        paints
          ..rect(rect: const Rect.fromLTRB(120, 10, 180, 30))
          ..circle(x: 40, y: 90, radius: 5),
      );
      expect(paint, paintsExactlyCountTimes(#drawRect, 2));
      expect(paint, paintsExactlyCountTimes(#drawCircle, 2));
    },
  );

  testWidgets(
    'point capture sends a global tap and never claims a region drag',
    (tester) async {
      final taps = <Offset>[];
      final regions = <NormalizedRect>[];
      Future<void> show({required bool enabled}) => tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 10, left: 30),
            child: SizedBox(
              width: 200,
              height: 100,
              child: AnnotationCanvas(
                enabled: enabled,
                onPointTapped: taps.add,
                onRegionCreated: regions.add,
              ),
            ),
          ),
        ),
      );

      await show(enabled: true);
      await tester.tapAt(const Offset(60, 30));
      await tester.dragFrom(const Offset(80, 30), const Offset(90, 50));
      expect(taps, [const Offset(60, 30)]);
      expect(regions, isEmpty);

      await show(enabled: false);
      await tester.tapAt(const Offset(80, 30));
      expect(taps, hasLength(1));
    },
  );
}
