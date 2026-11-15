import 'package:flutter/material.dart';

class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({
    super.key,
    this.reserveDetails = false,
    this.compact = false,
    this.details,
    this.readStatus,
    this.storage,
    this.selection,
    this.local,
  });

  final bool reserveDetails, compact;
  final Widget? details, readStatus, storage, selection, local;

  static const _controlSize = 30.0;
  static const _detailsSize = 22.0;
  static const _localSize = 14.0;
  static const _preferredGap = 6.0;

  double get _controlHeight => compact ? _detailsSize : _controlSize;

  List<({Widget? child, double height})> get _slots => selection != null
      ? [(child: selection, height: _controlHeight)]
      : [
          // Keep the other controls in place as the details button appears.
          if (reserveDetails || details != null)
            (child: details, height: _detailsSize),
          if (readStatus != null) (child: readStatus, height: _controlHeight),
          if (storage != null) (child: storage, height: _controlHeight),
          if (local != null) (child: local, height: _localSize),
        ];

  double get minimumHeight =>
      _slots.fold(0.0, (height, slot) => height + slot.height);

  @override
  Widget build(BuildContext context) {
    final slots = _slots;
    if (slots.isEmpty) return const SizedBox.shrink();
    final gap = compact ? 2.0 : _preferredGap;
    final height = minimumHeight + gap * (slots.length - 1);
    // The parent bounds the height, so spaceBetween reduces gaps before
    // there is any pressure on the fixed-size controls.
    return SizedBox(
      key: const ValueKey('volume-card-actions'),
      width: _controlSize,
      height: height,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final slot in slots)
            SizedBox(
              width: _controlSize,
              height: slot.height,
              child: Center(child: slot.child),
            ),
        ],
      ),
    );
  }
}
