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
}
