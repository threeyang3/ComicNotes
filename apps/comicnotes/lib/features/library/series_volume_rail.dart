import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'library_macos_chrome.dart';

/// A lazy rail for the current page of volumes. The caller supplies the same
/// cards and actions used by other layouts, and owns grouping and pagination.
class SeriesVolumeRail extends StatefulWidget {
  const SeriesVolumeRail({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.itemWidth,
    required this.itemHeight,
    this.spreadFittingItems = false,
  }) : assert(itemCount >= 0),
       assert(itemWidth > 0 && itemWidth < double.infinity),
       assert(itemHeight > 0 && itemHeight < double.infinity);

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double itemWidth, itemHeight;

  /// Center four to eight fitting cards with a bounded gap and fixed card sizes.
  final bool spreadFittingItems;

  @override
  State<SeriesVolumeRail> createState() => _SeriesVolumeRailState();
}

class _SeriesVolumeRailState extends State<SeriesVolumeRail> {
  static const _gap = 12.0;
  static const _maxFittingGap = 64.0;
  final _scroll = ScrollController();
  bool _canBack = false, _canForward = false, _metricsScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateControls);
  }

  @override
  void didUpdateWidget(SeriesVolumeRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount ||
        oldWidget.itemWidth != widget.itemWidth) {
      _scheduleControls();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_updateControls);
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleControls() {
    if (_metricsScheduled) return;
    _metricsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsScheduled = false;
      if (mounted) _updateControls();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _updateControls() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    final back = position.pixels > position.minScrollExtent + .5;
    final forward = position.pixels < position.maxScrollExtent - .5;
    if (back == _canBack && forward == _canForward) return;
    setState(() {
      _canBack = back;
      _canForward = forward;
    });
  }

  void _move(int direction) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    final distance = math.max(
      widget.itemWidth + _gap,
      position.viewportDimension * .8,
    );
    final target = (position.pixels + direction * distance).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final controlSize = touch ? 44.0 : 32.0;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final leftAvailable = rtl ? _canForward : _canBack;
    final rightAvailable = rtl ? _canBack : _canForward;
    final style = macLibraryIconStyle(context, size: Size.square(controlSize));
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = widget.itemCount;
        final overflows =
            count * (widget.itemWidth + _gap) > constraints.maxWidth + .5;
        final spread =
            widget.spreadFittingItems && count >= 4 && count <= 8 && !overflows;
        final spare = constraints.maxWidth - count * widget.itemWidth;
        final gap = spread
            ? (spare / (count - 1)).clamp(_gap, _maxFittingGap)
            : _gap;
        final inset = spread
            ? math.max(0.0, spare - gap * (count - 1)) / 2
            : 0.0;
        final itemExtent = widget.itemWidth + gap;
        return SizedBox(
          height: widget.itemHeight + 12 + (overflows ? 4 + controlSize : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: widget.itemHeight + 12,
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (notification) {
                    if (notification.depth == 0) _scheduleControls();
                    return false;
                  },
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: Scrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      interactive: true,
                      thickness: 4,
                      radius: const Radius.circular(2),
                      scrollbarOrientation: ScrollbarOrientation.bottom,
                      notificationPredicate: (notification) =>
                          notification.depth == 0,
                      child: ListView.builder(
                        controller: _scroll,
                        primary: false,
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
                        scrollCacheExtent: ScrollCacheExtent.pixels(itemExtent),
                        itemExtent: spread ? null : itemExtent,
                        itemExtentBuilder: spread
                            ? (index, _) => index == count - 1
                                  ? widget.itemWidth
                                  : itemExtent
                            : null,
                        itemCount: count,
                        itemBuilder: (context, index) => Padding(
                          padding: spread
                              ? EdgeInsetsDirectional.only(
                                  end: index == count - 1 ? 0 : gap,
                                )
                              : const EdgeInsets.only(right: _gap),
                          child: SizedBox(
                            width: widget.itemWidth,
                            height: widget.itemHeight,
                            child: widget.itemBuilder(context, index),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (overflows) ...[
                const SizedBox(height: 4),
                Row(
                  textDirection: TextDirection.ltr,
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 4,
                  children: [
                    IconButton(
                      key: const ValueKey('series-volume-rail-back'),
                      tooltip: tr('向左浏览卷册'),
                      style: style,
                      onPressed: leftAvailable
                          ? () => _move(rtl ? 1 : -1)
                          : null,
                      icon: CNSystemSymbol(
                        'chevron.left',
                        fallback: CupertinoIcons.chevron_left,
                        size: 19,
                        color: leftAvailable ? palette.textSecondary : null,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('series-volume-rail-forward'),
                      tooltip: tr('向右浏览卷册'),
                      style: style,
                      onPressed: rightAvailable
                          ? () => _move(rtl ? -1 : 1)
                          : null,
                      icon: CNSystemSymbol(
                        'chevron.right',
                        fallback: CupertinoIcons.chevron_right,
                        size: 19,
                        color: rightAvailable ? palette.textSecondary : null,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
