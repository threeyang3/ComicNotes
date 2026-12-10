import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'reader_gutter.dart';
import 'reader_page_rotation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef ReaderGutterPreviewPage = ({
  ui.Image image,
  ReaderPageRotation rotation,
});

class ReaderGutterDialog extends StatefulWidget {
  const ReaderGutterDialog({
    super.key,
    required this.mode,
    required this.pages,
    required this.bounds,
  });

  final ReaderGutterMode mode;
  final List<ReaderGutterPreviewPage> pages;
  final ReaderGutterBounds? bounds;

  @override
  State<ReaderGutterDialog> createState() => _ReaderGutterDialogState();
}

typedef ReaderGutterSelection = ({
  ReaderGutterMode mode,
  ReaderGutterBounds? bounds,
});

class _ReaderGutterDialogState extends State<ReaderGutterDialog> {
  late List<ReaderGutterPreviewPage> _pages;
  bool get _paired => _pages.length == 2;
  late ReaderGutterMode _mode = widget.mode;
  late ReaderGutterBounds _bounds =
      widget.bounds?.forSpread(paired: _paired) ??
      (_paired
          ? const ReaderGutterBounds(1, 0)
          : const ReaderGutterBounds(.5, .5));
  bool _preview = false;
  bool? _dragLeft;

  @override
  void initState() {
    super.initState();
    _pages = _clonePages(widget.pages);
  }

  @override
  void didUpdateWidget(ReaderGutterDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.pages, widget.pages)) {
      final oldPages = _pages;
      _pages = _clonePages(widget.pages);
      for (final page in oldPages) {
        page.image.dispose();
      }
    }
  }

  @override
  void dispose() {
    for (final page in _pages) {
      page.image.dispose();
    }
    super.dispose();
  }

  static List<ReaderGutterPreviewPage> _clonePages(
    List<ReaderGutterPreviewPage> pages,
  ) {
    final clones = <ReaderGutterPreviewPage>[];
    try {
      for (final page in pages) {
        clones.add((image: page.image.clone(), rotation: page.rotation));
      }
      return clones;
    } catch (_) {
      for (final page in clones) {
        page.image.dispose();
      }
      rethrow;
    }
  }

  double _aspect(ReaderGutterPreviewPage page) => page.rotation.aspectRatio;

  void _setBoundary({required bool left, required double value}) {
    setState(() {
      if (left) {
        _bounds = ReaderGutterBounds(
          _paired ? value.clamp(.65, 1) : value.clamp(.2, _bounds.right),
          _bounds.right,
        );
      } else {
        _bounds = ReaderGutterBounds(
          _bounds.left,
          _paired ? value.clamp(0, .35) : value.clamp(_bounds.left, .8),
        );
      }
    });
  }

  Widget _previewPane(BuildContext context) {
    final pages = _pages;
    final widest = pages.fold(0.0, (sum, page) => sum + _aspect(page));
    final maxHeight = math.min(290.0, MediaQuery.sizeOf(context).height * .28);
    final width = math.min(620.0, maxHeight * widest);
    final firstWidth = width * _aspect(pages.first) / widest;
    final left = _bounds.left * firstWidth;
    final right = _paired
        ? firstWidth + _bounds.right * (width - firstWidth)
        : _bounds.right * width;

    void move(double x) {
      final dragLeft = _dragLeft;
      if (dragLeft == null) return;
      _setBoundary(
        left: dragLeft,
        value: !_paired || dragLeft
            ? x / firstWidth
            : (x - firstWidth) / (width - firstWidth),
      );
    }

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: width,
          height: width / widest,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: _preview
                ? null
                : (event) {
                    final x = event.localPosition.dx;
                    _dragLeft = left == right
                        ? x < left
                        : (x - left).abs() < (x - right).abs();
                    move(x);
                  },
            onHorizontalDragUpdate: _preview
                ? null
                : (event) => move(event.localPosition.dx),
            onHorizontalDragEnd: (_) => _dragLeft = null,
            onHorizontalDragCancel: () => _dragLeft = null,
            child: CustomPaint(
              key: const ValueKey('reader-gutter-preview'),
              painter: _GutterPreviewPainter(
                pages: pages,
                bounds: _bounds,
                preview: _preview,
                guide: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _boundarySlider({required bool left}) => Row(
    children: [
      SizedBox(width: 76, child: Text(left ? tr('左侧边缘') : tr('右侧边缘'))),
      Expanded(
        child: Slider(
          value: left ? _bounds.left : _bounds.right,
          min: _paired ? (left ? .65 : 0) : .2,
          max: _paired ? (left ? 1 : .35) : .8,
          onChanged: (value) => _setBoundary(left: left, value: value),
          semanticFormatterCallback: (value) => trf('{left} {round}%', {
            'left': left ? '左侧边缘' : '右侧边缘',
            'round': (value * 100).round(),
          }),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => CNDialog(
    maxWidth: 660,
    title: Text(tr('跨页白缝')),
    content: SizedBox(
      width: 620,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final mode in ReaderGutterMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: _mode == mode,
                    onSelected: (_) => setState(() => _mode = mode),
                  ),
              ],
            ),
            if (_mode == ReaderGutterMode.automatic) ...[
              const SizedBox(height: 12),
              Text(tr('自动去除双页内侧或宽页中央连续的窄白缝。')),
            ],
            if (_mode == ReaderGutterMode.manual) ...[
              const SizedBox(height: 12),
              if (widget.pages.isEmpty)
                Text(tr('翻到已加载的双页或横向跨页，即可标注边缘。'))
              else ...[
                Text(tr('拖动两条边缘线，标出此跨页要去除的部分。')),
                const SizedBox(height: 8),
                _previewPane(context),
                _boundarySlider(left: true),
                _boundarySlider(left: false),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => setState(() => _preview = !_preview),
                      child: Text(_preview ? tr('查看标线') : tr('预览去缝')),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _bounds = _paired
                            ? const ReaderGutterBounds(1, 0)
                            : const ReaderGutterBounds(.5, .5);
                      }),
                      child: Text(tr('清除标注')),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      TextButton(
        onPressed: () => Navigator.pop<ReaderGutterSelection>(context, (
          mode: _mode,
          bounds: _mode == ReaderGutterMode.manual && widget.pages.isNotEmpty
              ? _bounds
              : null,
        )),
        child: Text(tr('应用')),
      ),
    ],
  );
}

class _GutterPreviewPainter extends CustomPainter {
  const _GutterPreviewPainter({
    required this.pages,
    required this.bounds,
    required this.preview,
    required this.guide,
  });

  final List<ReaderGutterPreviewPage> pages;
  final ReaderGutterBounds bounds;
  final bool preview;
  final Color guide;

  @override
  void paint(Canvas canvas, Size size) {
    final paired = pages.length == 2;
    final crops = !preview
        ? [for (final _ in pages) const ReaderPageCrop(0, 1)]
        : paired
        ? [ReaderPageCrop(0, bounds.left), ReaderPageCrop(bounds.right, 1)]
        : [ReaderPageCrop.removing(bounds)];
    final widths = [
      for (final (i, page) in pages.indexed)
        page.rotation.aspectRatio * crops[i].width,
    ];
    final scale = math.min(
      size.height,
      size.width / widths.reduce((a, b) => a + b),
    );
    var x = (size.width - widths.reduce((a, b) => a + b) * scale) / 2;
    for (final (i, page) in pages.indexed) {
      canvas.save();
      canvas.translate(x, (size.height - scale) / 2);
      ReaderCropPainter(
        image: page.image,
        rotation: page.rotation,
        crop: crops[i],
      ).paint(canvas, Size(widths[i] * scale, scale));
      canvas.restore();
      x += widths[i] * scale;
    }
    if (preview) return;
    final seam = widths.first * scale;
    final left = bounds.left * seam;
    final right = paired
        ? seam + bounds.right * (size.width - seam)
        : bounds.right * size.width;
    canvas.drawRect(
      Rect.fromLTRB(left, 0, right, size.height),
      Paint()..color = guide.withValues(alpha: .30),
    );
    final stroke = Paint()
      ..color = guide
      ..strokeWidth = 2;
    for (final line in [left, right]) {
      canvas.drawLine(Offset(line, 0), Offset(line, size.height), stroke);
    }
  }

  @override
  bool shouldRepaint(_GutterPreviewPainter oldDelegate) =>
      oldDelegate.bounds != bounds ||
      oldDelegate.preview != preview ||
      oldDelegate.guide != guide ||
      oldDelegate.pages != pages;
}
