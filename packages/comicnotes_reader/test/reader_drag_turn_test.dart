import 'package:comicnotes_reader/src/reader_drag_turn.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pointer slop is distance-based, not a long-press timer', () {
    expect(
      ReaderDragTurn.followsAxis(const Offset(7, 0), Axis.horizontal),
      isFalse,
    );
    expect(
      ReaderDragTurn.followsAxis(const Offset(-12, 2), Axis.horizontal),
      isTrue,
    );
    expect(
      ReaderDragTurn.followsAxis(const Offset(4, 20), Axis.horizontal),
      isFalse,
    );
  });
  test('vertical navigation is independent of right-to-left reading', () {
    for (final rtl in [false, true]) {
      expect(
        ReaderDragTurn.forward(-100, axis: Axis.vertical, rightToLeft: rtl),
        isTrue,
      );
      expect(
        ReaderDragTurn.reverseCurl(true, axis: Axis.vertical, rightToLeft: rtl),
        isFalse,
      );
    }
    expect(
      ReaderDragTurn.forward(100, axis: Axis.horizontal, rightToLeft: true),
      isTrue,
    );
    expect(
      ReaderDragTurn.forward(-100, axis: Axis.horizontal, rightToLeft: false),
      isTrue,
    );
  });
  test('progress follows every move and a returned-to-origin drag cancels', () {
    expect(
      ReaderDragTurn.progress(150, 1000),
      greaterThan(ReaderDragTurn.progress(30, 1000)),
    );
    expect(
      ReaderDragTurn.shouldCommit(
        distance: 0,
        progress: 0,
        velocity: -500,
        forward: true,
        axis: Axis.horizontal,
        rightToLeft: false,
      ),
      isFalse,
    );
    expect(
      ReaderDragTurn.shouldCommit(
        distance: 200,
        progress: .25,
        velocity: 0,
        forward: true,
        axis: Axis.horizontal,
        rightToLeft: false,
      ),
      isTrue,
    );
    expect(ReaderDragTurn.progress(5000, 1000), .92);
  });
}
