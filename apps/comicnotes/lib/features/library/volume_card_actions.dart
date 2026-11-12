import 'package:flutter/material.dart';

/// Information, reading status and storage share one trailing vertical axis.
/// The title never loses an additional icon-width when hovering the card.
class VolumeCardActions extends StatelessWidget {
  const VolumeCardActions({
    super.key,
    this.details,
    this.readStatus,
    this.storage,
    this.selection,
  });
  final Widget? details, readStatus, storage, selection;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('volume-card-actions'),
    width: 32,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: selection == null
          ? [
              if (details != null) SizedBox(width: 32, child: details),
              if (readStatus != null) SizedBox(width: 32, child: readStatus),
              if (storage != null) SizedBox(width: 32, child: storage),
            ]
          : [selection!],
    ),
  );
}
