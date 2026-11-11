import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_reader/src/reader_page_curl.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = Size(300, 400);
const _incoming = Color(0xff26b550);
const _paper = Color(0xfffaf9f4);
const _quadrants = [
  Color(0xffcb2428),
  Color(0xff244acb),
  Color(0xffefb830),
  Color(0xff983cc4),
];

void main() {
  for (final axis in Axis.values) {
    for (final reverse in [false, true]) {
      testWidgets('curl endpoints retain page orientation ($axis, $reverse)', (
        tester,
      ) async {
        final frame = _frame();
        final animation = AnimationController(vsync: tester);
        addTearDown(animation.dispose);
        addTearDown(frame.dispose);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          _surface(boundary, frame, animation, axis: axis, reverse: reverse),
        );
        final first = await _pixels(tester, boundary);
        expect(first.at(50, 50), _rgba(_quadrants[0]));
        expect(first.at(250, 50), _rgba(_quadrants[1]));
        expect(first.at(50, 350), _rgba(_quadrants[2]));
        expect(first.at(250, 350), _rgba(_quadrants[3]));
        animation.value = 1;
        await tester.pump();
        final last = await _pixels(tester, boundary);
        for (final point in [
          const Offset(50, 50),
          const Offset(250, 50),
          const Offset(50, 350),
          const Offset(250, 350),
        ]) {
          expect(last.at(point.dx.toInt(), point.dy.toInt()), _rgba(_incoming));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets(
        'curl exposes next page and a curved paper back ($axis, $reverse)',
        (tester) async {
          final frame = _frame();
          final animation = AnimationController(vsync: tester, value: .5);
          addTearDown(animation.dispose);
          addTearDown(frame.dispose);
          final boundary = GlobalKey();
          await tester.pumpWidget(
            _surface(boundary, frame, animation, axis: axis, reverse: reverse),
          );
          final pixels = await _pixels(tester, boundary);
          List<int> sample(double travel, double cross) {
            final x = reverse ? 1 - travel : travel;
            return axis == Axis.horizontal
                ? pixels.at(
                    (x * _size.width).round(),
                    (cross * _size.height).round(),
                  )
                : pixels.at(
                    (cross * _size.width).round(),
                    (x * _size.height).round(),
                  );
          }

          expect(sample(.9, .4), _rgba(_incoming));
          expect(sample(.1, .4), isNot(_rgba(_incoming)));
          final back = sample(.42, .5);
          expect(back, isNot(_rgba(_incoming)));
          final channels = back.take(3).toList()..sort();
          // The verso keeps visible, mirrored ink from the departing page.
          // An opaque paper fill would collapse these channels toward grey.
          expect(channels.last - channels.first, greaterThan(20));
          // The turned bottom corner has advanced farther than the top corner.
          // A flat wipe or slide cannot satisfy these two samples together.
          expect(sample(.51, .9), _rgba(_incoming));
          expect(sample(.51, .1), isNot(_rgba(_incoming)));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets(
    'animation repaints without rebuilding, relayout or pixel images',
    (tester) async {
      final frame = _frame();
      final animation = AnimationController(vsync: tester);
      addTearDown(animation.dispose);
      addTearDown(frame.dispose);
      var builds = 0;
      var layouts = 0;
      var imagesCreated = 0;
      final previousCreate = ui.Image.onCreate;
      ui.Image.onCreate = (image) {
        imagesCreated++;
        previousCreate?.call(image);
      };
      addTearDown(() => ui.Image.onCreate = previousCreate);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: _size,
              child: _LayoutCounter(
                onLayout: () => layouts++,
                child: Builder(
                  builder: (_) {
                    builds++;
                    return ReaderPageCurl(
                      outgoing: frame,
                      progress: animation,
                      paperColor: _paper,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final initialLayouts = layouts;
      for (var step = 1; step <= 24; step++) {
        animation.value = step / 24;
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(builds, 1);
      expect(layouts, initialLayouts);
      expect(imagesCreated, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'overlay does not intercept interaction or announce old content',
    (tester) async {
      final frame = _frame();
      addTearDown(frame.dispose);
      var taps = 0;
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                  child: Semantics(
                    label: '当前漫画页面',
                    child: const SizedBox.expand(),
                  ),
                ),
                ReaderPageCurl(
                  outgoing: frame,
                  progress: const AlwaysStoppedAnimation(.5),
                  paperColor: _paper,
                ),
              ],
            ),
          ),
        );
        await tester.tapAt(const Offset(100, 100));
        expect(taps, 1);
        expect(find.bySemanticsLabel('当前漫画页面'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('frame releases only its owned image handles exactly once', (
    tester,
  ) async {
    final source = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(_paper, BlendMode.srcOver);
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(8, 8);
      } finally {
        picture.dispose();
      }
    });
    final image = source!;
    addTearDown(image.dispose);
    final retained = image.clone();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(retained, Offset.zero, Paint());
    final picture = recorder.endRecording();
    final frame = ReaderCurlFrame(
      picture: picture,
      size: const Size(8, 8),
      images: [retained],
    );
    expect(retained.isCloneOf(image), isTrue);
    expect(frame.isDisposed, isFalse);
    frame.dispose();
    frame.dispose();
    expect(frame.isDisposed, isTrue);
    expect(picture.debugDisposed, isTrue);
    expect(retained.debugDisposed, isTrue);
    expect(image.debugDisposed, isFalse);
  });
}

ReaderCurlFrame _frame() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (var y = 0; y < 2; y++) {
    for (var x = 0; x < 2; x++) {
      canvas.drawRect(
        Rect.fromLTWH(x * 150, y * 200, 150, 200),
        Paint()..color = _quadrants[y * 2 + x],
      );
    }
  }
  return ReaderCurlFrame(picture: recorder.endRecording(), size: _size);
}

Widget _surface(
  GlobalKey boundary,
  ReaderCurlFrame frame,
  Animation<double> animation, {
  required Axis axis,
  required bool reverse,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      key: boundary,
      child: SizedBox.fromSize(
        size: _size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: _incoming),
            ReaderPageCurl(
              outgoing: frame,
              progress: animation,
              paperColor: _paper,
              axis: axis,
              reverse: reverse,
            ),
          ],
        ),
      ),
    ),
  ),
);

Future<_Pixels> _pixels(WidgetTester tester, GlobalKey boundary) async {
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return _Pixels(data!.buffer.asUint8List(), image.width);
    } finally {
      image.dispose();
    }
  }))!;
}

List<int> _rgba(Color color) => [
  (color.r * 255).round(),
  (color.g * 255).round(),
  (color.b * 255).round(),
  (color.a * 255).round(),
];

class _Pixels {
  const _Pixels(this.bytes, this.width);
  final Uint8List bytes;
  final int width;
  List<int> at(int x, int y) =>
      bytes.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);
}

class _LayoutCounter extends SingleChildRenderObjectWidget {
  const _LayoutCounter({required super.child, required this.onLayout});
  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _CountLayouts(onLayout);
}

class _CountLayouts extends RenderProxyBox {
  _CountLayouts(this.onLayout);
  final VoidCallback onLayout;

  @override
  void performLayout() {
    onLayout();
    super.performLayout();
  }
}
