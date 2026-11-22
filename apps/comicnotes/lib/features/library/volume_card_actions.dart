import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({
    super.key,
    this.reserveDetails = false,
    this.onCover = false,
    this.compact = false,
    this.horizontal = false,
    this.details,
    this.readStatus,
    this.storage,
    this.selection,
    this.local,
  });

  final bool reserveDetails, onCover, compact, horizontal;
  final Widget? details, readStatus, storage, selection, local;

  static const _controlSize = 30.0;
  static const _touchSize = 44.0;
  static const _detailsSize = 22.0;
  static const _coverStatusHeight = 24.0;
  static const _localSize = 14.0;
  static const _preferredGap = 6.0;

  List<({Widget? child, double height})> _slots({required bool touch}) {
    final detailsHeight = touch ? _touchSize : _detailsSize;
    final controlHeight = touch || compact ? detailsHeight : _controlSize;
    final statusHeight = onCover && !touch ? _coverStatusHeight : controlHeight;
    final hasDetails = reserveDetails || details != null;
    final detailsSlot = (child: details, height: detailsHeight);
    return selection != null
        ? [(child: selection, height: controlHeight)]
        : [
            // Keep the other controls in place as the details button appears.
            if (hasDetails && !onCover) detailsSlot,
            if (readStatus != null) (child: readStatus, height: statusHeight),
            if (storage != null) (child: storage, height: statusHeight),
            if (local != null) (child: local, height: _localSize),
            if (hasDetails && onCover) detailsSlot,
          ];
  }

  double minimumHeightFor(BuildContext context) =>
      _minimumHeight(_slots(touch: CNTheme.usesTouchLayout(context)));

  double _minimumHeight(List<({Widget? child, double height})> slots) =>
      slots.fold(
        0.0,
        (height, slot) =>
            horizontal ? math.max(height, slot.height) : height + slot.height,
      );

  @override
  Widget build(BuildContext context) {
    final touch = CNTheme.usesTouchLayout(context);
    final slots = _slots(touch: touch);
    if (slots.isEmpty) return const SizedBox.shrink();
    final width = touch ? _touchSize : _controlSize;
    final gap = compact || onCover ? 2.0 : _preferredGap;
    const key = ValueKey('volume-card-actions');
    final children = [
      for (final slot in slots)
        SizedBox(
          width: width,
          height: slot.height,
          child: Center(child: slot.child),
        ),
    ];
    if (horizontal) {
      return Row(key: key, mainAxisSize: MainAxisSize.min, children: children);
    }
    final height = _minimumHeight(slots) + gap * (slots.length - 1);
    // The parent bounds the height, so spaceBetween reduces gaps before
    // there is any pressure on the fixed-size controls.
    return SizedBox(
      width: width,
      height: height,
      child: Column(
        key: key,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: children,
      ),
    );
  }
}
