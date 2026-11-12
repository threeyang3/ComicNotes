import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';

String noteLayoutDescription(NoteGalleryLayout layout) => switch (layout) {
  NoteGalleryLayout.grid => '网格：等宽缩略图整齐排列',
  NoteGalleryLayout.masonry => '等宽瀑布流：列宽一致，卡片高低随图片变化',
  NoteGalleryLayout.masonryHeight => '等高瀑布流：行高一致，卡片宽窄随图片变化',
  NoteGalleryLayout.list => '列表：缩略图旁显示笔记文字',
  NoteGalleryLayout.series => '按系列：同一作品的笔记归为一组',
};

/// Thumbnail, waterfall, image-and-text row and grouped books: each glyph
/// depicts the actual view rather than reusing ambiguous grid/list symbols.
class NoteLayoutGlyph extends StatelessWidget {
  const NoteLayoutGlyph({super.key, required this.layout, this.size = 20});
  final NoteGalleryLayout layout;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: noteLayoutDescription(layout),
    excludeFromSemantics: true,
    child: Semantics(
      label: noteLayoutDescription(layout),
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _LayoutPainter(
            layout,
            IconTheme.of(context).color ??
                Theme.of(context).colorScheme.onSurface,
            highContrast: MediaQuery.highContrastOf(context),
          ),
        ),
      ),
    ),
  );
}

class _LayoutPainter extends CustomPainter {
  const _LayoutPainter(this.layout, this.color, {required this.highContrast});
  final NoteGalleryLayout layout;
  final Color color;
  final bool highContrast;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..strokeWidth = (highContrast ? 1.8 : 1.45)
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    void frame(double x, double y, double w, double h) => canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, w, h),
        const Radius.circular(1.3),
      ),
      stroke,
    );
    void line(double x, double y, double right) =>
        canvas.drawLine(Offset(x, y), Offset(right, y), stroke);
    void photo(double x, double y, double w, double h) {
      frame(x, y, w, h);
      // A single mountain contour remains legible at 16–24 logical pixels.
      if (h >= 7) {
        canvas.drawPath(
          Path()
            ..moveTo(x + 1.5, y + h - 2)
            ..lineTo(x + w * .43, y + h * .55)
            ..lineTo(x + w - 1.5, y + h - 2),
          stroke,
        );
      }
    }

    switch (layout) {
      case NoteGalleryLayout.grid:
        for (final x in [2.0, 14.0]) {
          for (final y in [2.0, 14.0]) {
            photo(x, y, 8, 8);
          }
        }
      case NoteGalleryLayout.masonry:
        photo(2, 2, 8, 12);
        frame(2, 17, 8, 5);
        frame(14, 2, 8, 5);
        photo(14, 10, 8, 12);
      case NoteGalleryLayout.masonryHeight:
        frame(2, 2, 6, 8);
        photo(11, 2, 11, 8);
        photo(2, 14, 11, 8);
        frame(16, 14, 6, 8);
      case NoteGalleryLayout.list:
        for (final y in [3.0, 14.0]) {
          photo(2, y, 8, 7);
          line(13, y + 1.5, 22);
          line(13, y + 5.5, 19);
        }
      case NoteGalleryLayout.series:
        // A shared book spine with two visible covers identifies grouping by
        // works, unlike the row bars used for sorting or a flat text list.
        canvas.drawPath(
          Path()
            ..moveTo(7, 4)
            ..lineTo(7, 2)
            ..lineTo(22, 2)
            ..lineTo(22, 19)
            ..lineTo(19, 19),
          stroke,
        );
        frame(2, 6, 15, 16);
        canvas.drawLine(const Offset(6, 7.5), const Offset(6, 20.5), stroke);
        line(9, 11, 14);
        line(9, 15, 13);
        canvas.drawCircle(const Offset(11.5, 18.5), .75, fill);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LayoutPainter old) =>
      old.layout != layout ||
      old.color != color ||
      old.highContrast != highContrast;
}

/// A preset slider commits once on release, never on every pointer movement.
class NoteThumbnailScale extends StatefulWidget {
  const NoteThumbnailScale({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final double value;
  final ValueChanged<double> onChanged;
  @override
  State<NoteThumbnailScale> createState() => _NoteThumbnailScaleState();
}

class _NoteThumbnailScaleState extends State<NoteThumbnailScale> {
  double? _draft;
  int get _index {
    final sizes = AppPreferences.noteGalleryCardWidths;
    var best = 0;
    for (var i = 1; i < sizes.length; i++) {
      if ((sizes[i] - widget.value).abs() <
          (sizes[best] - widget.value).abs()) {
        best = i;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final sizes = AppPreferences.noteGalleryCardWidths;
    return SizedBox(
      width: 120,
      child: Row(
        children: [
          IconButton(
            tooltip: '缩小笔记卡片',
            constraints: const BoxConstraints.tightFor(width: 24, height: 32),
            padding: EdgeInsets.zero,
            onPressed: _index == 0
                ? null
                : () => widget.onChanged(sizes[_index - 1]),
            icon: const Icon(Icons.remove, size: 14),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              ),
              child: Slider(
                key: const ValueKey('notes-thumbnail-scale'),
                min: 0,
                max: (sizes.length - 1).toDouble(),
                divisions: sizes.length - 1,
                value: _draft ?? _index.toDouble(),
                label:
                    '卡片 ${sizes[(_draft ?? _index.toDouble()).round()].round()}',
                semanticFormatterCallback: (value) =>
                    '卡片大小 ${sizes[value.round()].round()}',
                onChanged: (value) => setState(() => _draft = value),
                onChangeEnd: (value) {
                  setState(() => _draft = null);
                  widget.onChanged(sizes[value.round()]);
                },
              ),
            ),
          ),
          IconButton(
            tooltip: '放大笔记卡片',
            constraints: const BoxConstraints.tightFor(width: 24, height: 32),
            padding: EdgeInsets.zero,
            onPressed: _index == sizes.length - 1
                ? null
                : () => widget.onChanged(sizes[_index + 1]),
            icon: const Icon(Icons.add, size: 14),
          ),
        ],
      ),
    );
  }
}

/// Hover changes visibility only, not the card's dimensions or hit targets.
class NoteCardHover extends StatefulWidget {
  const NoteCardHover({super.key, required this.builder});
  final Widget Function(BuildContext, bool) builder;
  @override
  State<NoteCardHover> createState() => _NoteCardHoverState();
}

class _NoteCardHoverState extends State<NoteCardHover> {
  bool _hovered = false;
  bool _focused = false;
  @override
  Widget build(BuildContext context) => Focus(
    skipTraversal: true,
    canRequestFocus: false,
    onFocusChange: (value) => setState(() => _focused = value),
    child: MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.builder(context, _hovered || _focused),
    ),
  );
}
