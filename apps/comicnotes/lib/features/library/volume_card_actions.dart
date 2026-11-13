import 'package:flutter/material.dart';

/// Stable action alignment, with touch-sized slots rather than hover-only UI.
class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({super.key, this.horizontal = false,
    this.details, this.readStatus, this.storage, this.selection});
  final bool horizontal;
  final Widget? details, readStatus, storage, selection;

  @override
  Widget build(BuildContext context) {
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    return Flex(key: const ValueKey('volume-card-actions'),
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      children: [for (final action in selection == null
          ? [?details, ?readStatus, ?storage] : [selection!])
        SizedBox(width: touch ? 44 : 32, child: action)],
    );
  }
}
