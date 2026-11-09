import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'quarter turns preserve source anchors and round-trip non-square regions',
    () {
      final source = NormalizedRect(.1, .2, .4, .6);
      for (var turns = 0; turns < 4; turns++) {
        final rotation = ReaderPageRotation(
          quarterTurns: turns,
          sourceAspectRatio: .5,
        );
        final point = rotation.toDisplayPoint(const NormalizedPoint(.2, .7));
        final restoredPoint = rotation.toSourcePoint(point);
        expect(restoredPoint.x, closeTo(.2, 1e-10));
        expect(restoredPoint.y, closeTo(.7, 1e-10));
        final restored = rotation.toSourceRect(rotation.toDisplayRect(source));
        expect(restored.left, closeTo(source.left, 1e-10));
        expect(restored.top, closeTo(source.top, 1e-10));
        expect(restored.right, closeTo(source.right, 1e-10));
        expect(restored.bottom, closeTo(source.bottom, 1e-10));
        expect(rotation.isWide, turns.isOdd);
      }
      const clockwise = ReaderPageRotation(
        quarterTurns: 1,
        sourceAspectRatio: .5,
      );
      expect(clockwise.toDisplayRect(source).toJson(), {
        'left': .4,
        'top': .1,
        'right': .8,
        'bottom': .4,
      });
    },
  );

  test(
    'invalid rotations are ignored independently from valid saved pages',
    () {
      const rotation = ReaderPageRotation(
        quarterTurns: 3,
        sourceAspectRatio: .5,
      );
      final restored = ReaderPageRotation.tryFromJson(rotation.toJson())!;
      expect(restored.quarterTurns, 3);
      expect(restored.sourceAspectRatio, .5);
      for (final invalid in [
        null,
        90,
        {'quarterTurns': -1, 'sourceAspectRatio': .5},
        {'quarterTurns': 4, 'sourceAspectRatio': .5},
        {'quarterTurns': 1, 'sourceAspectRatio': 0},
        {'quarterTurns': 1, 'sourceAspectRatio': double.infinity},
        {'quarterTurns': 1, 'sourceAspectRatio': '2'},
      ]) {
        expect(ReaderPageRotation.tryFromJson(invalid), isNull);
      }
    },
  );
}
