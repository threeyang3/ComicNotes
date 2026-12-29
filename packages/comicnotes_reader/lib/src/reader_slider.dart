import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'reader_preview_cache.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class ReaderPageScrubber extends StatefulWidget {
  static const _desktopBarHeight = 42.0;
  static const _cornerRadius = 22.0;
  static const _barPadding = EdgeInsets.fromLTRB(16, 10, 16, 16);
  static double _barHeight(BuildContext context) =>
      CNTheme.usesTouchLayout(context)
      ? CNLayout.minTouchTarget
      : _desktopBarHeight;
  static double overlayHeight(BuildContext context) =>
      _barHeight(context) + _barPadding.vertical;

  const ReaderPageScrubber({
    super.key,
    this.compact = false,
    required this.glass,
    required this.previews,
    required this.rotationFor,
    required this.page,
    required this.pageCount,
    required this.onChanged,
    required this.onChangeEnd,
    required this.pageLabel,
    required this.doublePage,
    required this.splitWidePages,
    required this.rightToLeft,
    required this.onPrevious,
    required this.onNext,
    required this.showVolumeControls,
    this.onPreviousVolume,
    this.onNextVolume,
    this.onChooseVolume,
    this.previousVolumeTitle,
    this.nextVolumeTitle,
  });

  final bool glass, compact;
  final ReaderPreviewCache previews;
  final int Function(int page) rotationFor;
  final String pageLabel;
  final bool doublePage, splitWidePages;
  final bool rightToLeft;
  final VoidCallback? onPrevious, onNext;
  final bool showVolumeControls;
  final VoidCallback? onPreviousVolume, onNextVolume, onChooseVolume;
  final String? previousVolumeTitle, nextVolumeTitle;
  final int page;
  final int pageCount;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  State<ReaderPageScrubber> createState() => _ReaderPageScrubberState();
}

// Keep the Material value indicator in the slider's semantics subtree while
// the Navigator animates the reader route (flutter/flutter#190357).
Widget readerSliderOverlay(Slider slider) => Overlay.wrap(
  alwaysSizeToContent: true,
  clipBehavior: Clip.none,
  child: slider,
);

class _ReaderPageScrubberState extends State<ReaderPageScrubber> {
  final _barStack = GlobalKey();
  final _slider = GlobalKey();
  Timer? _debounce;
  int? _previewPage;
  ui.Image? _previewImage;
  ReaderPreviewRequest? _request;
  bool _previewFailed = false;
  bool _dragging = false;
  double? _dragValue;
  (String, TextStyle, TextScaler, TextDirection)? _pageLabelMeasurement;
  double _pageLabelWidth = 0;

  bool get _usesMacSlider =>
      !kIsWeb &&
      CNNativeGlass.available &&
      Theme.of(context).platform == TargetPlatform.macOS;

  double _trackInset(double width) => _usesMacSlider
      ? _MacPageTrackShape.insetFor(width)
      : math.min(width / 2, 24);

  void _setDragging(bool dragging) {
    if (_dragging != dragging) setState(() => _dragging = dragging);
  }

  BoxDecoration _barBackground(BuildContext context) {
    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    return BoxDecoration(
      color: palette.surfaceElevated,
      borderRadius: BorderRadius.circular(ReaderPageScrubber._cornerRadius),
      border: Border.all(
        color: palette.separator,
        width: highContrast ? 1 : .7,
      ),
      boxShadow: highContrast
          ? const []
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: palette.dark ? .14 : .06),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
    );
  }

  double _trackFraction(double fraction) =>
      widget.rightToLeft ? 1 - fraction : fraction;

  void _preview(double? value) {
    final page = value?.round().clamp(0, widget.pageCount - 1);
    if (_previewPage == page) return;
    _debounce?.cancel();
    _releasePreview();
    setState(() {
      _previewPage = page;
      _previewFailed = false;
      _previewImage = page == null ? null : widget.previews.cached(page);
    });
    if (page != null && _previewImage == null) {
      _debounce = Timer(const Duration(milliseconds: 40), _loadPreview);
    }
  }

  void _releasePreview() {
    _request?.dispose();
    _request = null;
    _previewImage?.dispose();
    _previewImage = null;
  }

  Future<void> _loadPreview() async {
    final page = _previewPage;
    if (page == null || !mounted) return;
    final request = _request = widget.previews.request(page);
    try {
      final image = await request.future;
      if (mounted && identical(_request, request) && _previewPage == page) {
        setState(() => _previewImage = image);
      } else {
        image.dispose();
      }
    } catch (_) {
      if (mounted && identical(_request, request) && _previewPage == page) {
        setState(() => _previewFailed = true);
      }
    } finally {
      request.dispose();
      if (identical(_request, request)) _request = null;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _releasePreview();
    super.dispose();
  }

  Widget _buildPreview(BuildContext context) {
    final box = _slider.currentContext?.findRenderObject() as RenderBox?;
    final bar = _barStack.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || bar == null || !bar.hasSize) {
      return const SizedBox.shrink();
    }
    final origin = box.localToGlobal(Offset.zero);
    final barOrigin = bar.localToGlobal(Offset.zero);
    final width = MediaQuery.sizeOf(context).width;
    final fraction = widget.pageCount > 1
        ? (_previewPage ?? 0) / (widget.pageCount - 1)
        : 0.0;
    final trackInset = _trackInset(box.size.width);
    final left =
        (origin.dx +
                trackInset +
                _trackFraction(fraction) * (box.size.width - 2 * trackInset) -
                70)
            .clamp(8.0, (width - 148).clamp(8.0, double.infinity));
    return Positioned(
      left: left - barOrigin.dx,
      top: (origin.dy - 214).clamp(8.0, double.infinity) - barOrigin.dy,
      child: IgnorePointer(
        child: Material(
          elevation: 10,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: CNPalette.of(context).separator,
              width: MediaQuery.highContrastOf(context) ? 1.2 : .7,
            ),
          ),
          color: Theme.of(context).colorScheme.surface,
          child: SizedBox(
            width: 140,
            height: 202,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: _previewImage != null
                          ? RotatedBox(
                              quarterTurns: widget.rotationFor(
                                _previewPage ?? widget.page,
                              ),
                              child: RawImage(
                                image: _previewImage,
                                key: ValueKey('reader-preview-$_previewPage'),
                                fit: BoxFit.contain,
                              ),
                            )
                          : Center(
                              child: _previewFailed
                                  ? Text(
                                      tr('预览不可用'),
                                      style: TextStyle(fontSize: 11),
                                    )
                                  : const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    trf('第 {_previewPage} / {pageCount} 页', {
                      '_previewPage': (_previewPage ?? 0) + 1,
                      'pageCount': widget.pageCount,
                    }),
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _volumeButton(
    BuildContext context,
    String tooltip,
    String symbol,
    IconData fallback,
    VoidCallback? onPressed, {
    String? title,
  }) {
    final touch = CNTheme.usesTouchLayout(context);
    return Semantics(
      hint: title,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: CNSystemSymbol(symbol, fallback: fallback, size: 20),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: touch ? CNLayout.minTouchTarget : 34,
          height: touch ? CNLayout.minTouchTarget : 38,
        ),
      ),
    );
  }

  Widget _pageButton({required bool next}) {
    final pointsRight = next != widget.rightToLeft;
    final glyph = pointsRight
        ? CupertinoIcons.chevron_right
        : CupertinoIcons.chevron_left;
    return IconButton(
      tooltip: next ? tr('下一页') : tr('上一页'),
      onPressed: next ? widget.onNext : widget.onPrevious,
      style: CNTheme.usesTouchLayout(context)
          ? IconButton.styleFrom(
              fixedSize: const Size.square(CNLayout.minTouchTarget),
              visualDensity: VisualDensity.standard,
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
            )
          : null,
      icon: CNSystemSymbol(
        pointsRight ? 'chevron.right' : 'chevron.left',
        fallback: glyph,
        size: widget.compact ? 20 : 24,
      ),
    );
  }

  Widget _buildSlider(BuildContext context) {
    final slider = Directionality(
      textDirection: widget.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
      child: readerSliderOverlay(
        CNPreviewSlider(
          key: _slider,
          onPreview: _preview,
          min: 0,
          max: (widget.pageCount - 1).toDouble(),
          divisions: widget.pageCount > 1 && (!_usesMacSlider || !_dragging)
              ? widget.pageCount - 1
              : null,
          value: (_dragValue ?? widget.page.toDouble()).clamp(
            0,
            (widget.pageCount - 1).toDouble(),
          ),
          label: '${widget.page + 1} / ${widget.pageCount}',
          onChangeStart: _usesMacSlider ? (_) => _setDragging(true) : null,
          onChanged: (value) {
            if (_usesMacSlider) {
              setState(() {
                _dragValue = value;
                _dragging = true;
              });
            } else {
              _dragging = true;
            }
            _preview(value);
            widget.onChanged(value.round());
          },
          onChangeEnd: (value) {
            setState(() {
              _dragging = false;
              _dragValue = null;
            });
            _preview(null);
            widget.onChangeEnd(value.round());
          },
        ),
      ),
    );
    if (!_usesMacSlider) return slider;

    final palette = CNPalette.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final glass = widget.glass && CNLiquidGlassScope.isEnabled(context);
    final track = highContrast
        ? palette.textSecondary
        : palette.textPrimary.withValues(alpha: palette.dark ? .24 : .20);
    return ValueListenableBuilder<bool>(
      valueListenable: CNNativeGlass.systemAllowsGlass,
      child: SizedBox(
        height: ReaderPageScrubber._desktopBarHeight,
        child: slider,
      ),
      builder: (context, allowed, child) => TweenAnimationBuilder<double>(
        tween: Tween<double>(
          begin: 0,
          end: glass && allowed && _dragging ? 1 : 0,
        ),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (context, press, child) => SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: highContrast ? 5 : 4,
            trackShape: const _MacPageTrackShape(),
            activeTrackColor: palette.accent,
            inactiveTrackColor: track,
            disabledActiveTrackColor: track,
            disabledInactiveTrackColor: track,
            thumbColor: palette.dark ? const Color(0xFFE6E7EB) : Colors.white,
            disabledThumbColor: palette.dark
                ? const Color(0xFF929299)
                : const Color(0xFFBCBDC3),
            thumbShape: _MacPageThumbShape(
              press: glass && allowed ? press : 0,
              highContrast: highContrast,
              borderColor: highContrast
                  ? palette.textPrimary
                  : const Color(0x34000000),
            ),
            overlayShape: SliderComponentShape.noOverlay,
            overlayColor: WidgetStateColor.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? palette.accent
                  : Colors.transparent,
            ),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: child!,
        ),
      ),
    );
  }

  Widget _pageCountLabel(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium!.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: CNPalette.of(context).textSecondary,
    );
    final lastPage = widget.pageCount.toString();
    final widest = widget.doublePage
        ? '$lastPage-$lastPage / $lastPage'
        : widget.splitWidePages
        ? '${lastPage}b / $lastPage'
        : '$lastPage / $lastPage';
    // Reserve label width so a spread, split page or extra digit cannot move
    // the track under the pointer. Only remeasure when the label style changes.
    final measurement = (
      widest,
      style,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    if (measurement != _pageLabelMeasurement) {
      _pageLabelMeasurement = measurement;
      final label = TextPainter(
        text: TextSpan(text: widest, style: style),
        textDirection: measurement.$4,
        textScaler: measurement.$3,
        maxLines: 1,
      )..layout();
      _pageLabelWidth = label.width.ceilToDouble();
      label.dispose();
    }
    return SizedBox(
      width: widget.compact
          ? math.min(_pageLabelWidth, MediaQuery.sizeOf(context).width * .3)
          : _pageLabelWidth,
      child: Text(
        widget.pageLabel,
        style: style,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  // The hover preview can paint above the bar without joining the route overlay.
  @override
  Widget build(BuildContext context) => Stack(
    key: _barStack,
    clipBehavior: Clip.none,
    children: [
      MouseRegion(
        onExit: (_) {
          if (!_dragging) _preview(null);
        },
        onHover: (event) {
          if (_dragging) return;
          final box = _slider.currentContext?.findRenderObject() as RenderBox?;
          if (box == null) return;
          final local = box.globalToLocal(event.position);
          if (!box.size.contains(local)) {
            _preview(null);
            return;
          }
          final inset = _trackInset(box.size.width);
          final fraction =
              ((local.dx - inset) / math.max(1.0, box.size.width - 2 * inset))
                  .clamp(0.0, 1.0);
          _preview(_trackFraction(fraction) * (widget.pageCount - 1));
        },
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: widget.showVolumeControls ? 560 : 480,
              ),
              child: Padding(
                padding: ReaderPageScrubber._barPadding,
                child: CNLiquidGlass(
                  enabled: widget.glass,
                  radius: ReaderPageScrubber._cornerRadius,
                  fallbackDecoration: _barBackground(context),
                  child: SizedBox(
                    height: ReaderPageScrubber._barHeight(context),
                    child: Row(
                      children: [
                        if (widget.showVolumeControls) ...[
                          _volumeButton(
                            context,
                            tr('选择卷册'),
                            'square.stack',
                            CupertinoIcons.square_stack,
                            widget.onChooseVolume,
                          ),
                          _volumeButton(
                            context,
                            tr('上一卷'),
                            'backward.end',
                            CupertinoIcons.backward_end,
                            widget.onPreviousVolume,
                            title: widget.previousVolumeTitle,
                          ),
                          const VerticalDivider(
                            width: 6,
                            indent: 9,
                            endIndent: 9,
                          ),
                        ],
                        _pageButton(next: widget.rightToLeft),
                        Expanded(child: _buildSlider(context)),
                        _pageCountLabel(context),
                        _pageButton(next: !widget.rightToLeft),
                        if (widget.showVolumeControls) ...[
                          const VerticalDivider(
                            width: 6,
                            indent: 9,
                            endIndent: 9,
                          ),
                          _volumeButton(
                            context,
                            tr('下一卷'),
                            'forward.end',
                            CupertinoIcons.forward_end,
                            widget.onNextVolume,
                            title: widget.nextVolumeTitle,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (_previewPage != null) _buildPreview(context),
    ],
  );
}

class _MacPageTrackShape extends SliderTrackShape {
  const _MacPageTrackShape();

  static double insetFor(double width) =>
      math.min(18, math.max(0.0, (width - 1) / 2));

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final width = parentBox.size.width;
    return Rect.fromCenter(
      center: offset + Offset(width / 2, parentBox.size.height / 2),
      width: width - 2 * insetFor(width),
      height: sliderTheme.trackHeight!,
    );
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
    );
    final radius = Radius.circular(track.height / 2);
    final paint = Paint()
      ..color = Color.lerp(
        sliderTheme.disabledInactiveTrackColor,
        sliderTheme.inactiveTrackColor,
        enableAnimation.value,
      )!;
    context.canvas.drawRRect(RRect.fromRectAndRadius(track, radius), paint);
    final fill = textDirection == TextDirection.ltr
        ? Rect.fromLTRB(track.left, track.top, thumbCenter.dx, track.bottom)
        : Rect.fromLTRB(thumbCenter.dx, track.top, track.right, track.bottom);
    paint.color = Color.lerp(
      sliderTheme.disabledActiveTrackColor,
      sliderTheme.activeTrackColor,
      enableAnimation.value,
    )!;
    context.canvas.drawRRect(RRect.fromRectAndRadius(fill, radius), paint);
  }
}

class _MacPageThumbShape extends SliderComponentShape {
  const _MacPageThumbShape({
    required this.press,
    required this.highContrast,
    required this.borderColor,
  });

  final double press;
  final bool highContrast;
  final Color borderColor;

  static const _rest = Size(18, 12);
  static const _pressed = Size(32, 17);

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => _pressed;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final size = Size.lerp(_rest, _pressed, press)!;
    final rect = Rect.fromCenter(
      center: center,
      width: size.width,
      height: size.height,
    );
    final radius = Radius.circular(size.height / 2);
    final thumb = RRect.fromRectAndRadius(rect, radius);
    final canvas = context.canvas;
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highContrast ? 1.25 : .65
      ..color = borderColor;
    final fill = Paint()
      ..color = Color.lerp(
        sliderTheme.disabledThumbColor,
        sliderTheme.thumbColor,
        enableAnimation.value,
      )!;
    if (press > 0) {
      fill.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(fill.color, Colors.white, press * .8)!,
          fill.color.withValues(alpha: 1 - .29 * press),
        ],
      ).createShader(rect);
    }
    canvas.drawRRect(thumb, fill);
    canvas.drawRRect(thumb.deflate(border.strokeWidth / 2), border);
    if (sliderTheme.overlayColor case final focus? when focus.a > 0) {
      canvas.drawRRect(
        thumb.inflate(2),
        Paint()
          ..color = focus
          ..style = PaintingStyle.stroke
          ..strokeWidth = highContrast ? 2 : 1.5,
      );
    }
  }
}
