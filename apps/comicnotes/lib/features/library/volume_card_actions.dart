import 'package:flutter/material.dart';

/// Keep the title width stable when the details button appears on hover.
class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({
    super.key,
    this.horizontal = false,
    this.anchored = false,
    this.details,
    this.readStatus,
    this.storage,
    this.selection,
    this.local,
  });

  final bool horizontal, anchored;
  final Widget? details, readStatus, storage, selection, local;

  @override
  Widget build(BuildContext context) {
    if (anchored && selection == null) {
      return Row(
        key: const ValueKey('volume-card-actions'),
        mainAxisSize: MainAxisSize.min,
        children: [
          ?readStatus,
          if (readStatus != null) const SizedBox(width: 2),
          SizedBox(
            width: 32,
            height: 72,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                ?storage,
                if (details != null) Positioned(top: 0, child: details!),
                if (local != null) Positioned(bottom: 1, child: local!),
              ],
            ),
          ),
        ],
      );
    }
    return Flex(
      key: const ValueKey('volume-card-actions'),
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action
            in selection == null
                ? [?details, ?readStatus, ?storage]
                : [selection!])
          SizedBox(width: 32, child: action),
      ],
    );
  }
}
