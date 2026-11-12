import 'package:flutter/material.dart';

/// Keep the title width stable when the details button appears on hover.
class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({
    super.key,
    this.horizontal = false,
    this.details,
    this.readStatus,
    this.storage,
    this.selection,
  });

  final bool horizontal;
  final Widget? details, readStatus, storage, selection;

  @override
  Widget build(BuildContext context) => Flex(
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
